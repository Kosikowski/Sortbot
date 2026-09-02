import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyPersistence

/// A real directory, removed when the test finishes.
private final class TempDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "TidyPersistence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

private enum Sample {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func record(
        folder: String = "Downloads",
        entries: [TidyRecordEntry] = [
            TidyRecordEntry(
                sourceRelativePath: "photo.png",
                destinationRelativePath: "Images/photo.png",
                strategy: .move
            )
        ],
        at date: Date = Sample.now
    ) -> TidyRecord {
        TidyRecord(
            performedAt: date,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: folder,
            entries: entries,
            createdDirectories: ["Images"],
            appVersion: "1.0"
        )
    }
}

@Suite("JournalStore")
struct JournalStoreTests {
    @Test("An empty journal reads as no records rather than failing")
    func emptyJournal() async throws {
        let directory = try TempDirectory()
        let store = JournalStore(directory: directory.url)

        #expect(try await store.allRecords().isEmpty)
    }

    @Test("Appended records are readable back")
    func appendAndRead() async throws {
        let directory = try TempDirectory()
        let store = JournalStore(directory: directory.url)
        let record = Sample.record()

        try await store.append(record)

        #expect(try await store.allRecords() == [record])
    }

    @Test("Records survive a new store instance — undo works after relaunch")
    func survivesRelaunch() async throws {
        let directory = try TempDirectory()
        let record = Sample.record()

        try await JournalStore(directory: directory.url).append(record)
        let reopened = JournalStore(directory: directory.url)

        let records = try await reopened.allRecords()
        #expect(records.count == 1)
        #expect(records.first?.id == record.id)
        #expect(records.first?.entries.first?.destinationRelativePath == "Images/photo.png")
        #expect(records.first?.createdDirectories == ["Images"])
    }

    @Test("Replacing a record persists the undo state")
    func replaceRecord() async throws {
        let directory = try TempDirectory()
        let store = JournalStore(directory: directory.url)
        var record = Sample.record()
        try await store.append(record)

        record.markUndone(destinationRelativePaths: ["Images/photo.png"])
        try await store.replace(record)

        let reopened = JournalStore(directory: directory.url)
        #expect(try await reopened.allRecords().first?.undoState == .fullyUndone)
    }

    @Test("Replacing an unknown record leaves the journal untouched")
    func replaceUnknownRecord() async throws {
        let directory = try TempDirectory()
        let store = JournalStore(directory: directory.url)
        try await store.append(Sample.record())

        try await store.replace(Sample.record(folder: "Elsewhere"))

        #expect(try await store.allRecords().count == 1)
    }

    @Test("Clearing history empties the journal on disk too")
    func deleteAll() async throws {
        let directory = try TempDirectory()
        let store = JournalStore(directory: directory.url)
        try await store.append(Sample.record())

        try await store.deleteAll()

        #expect(try await store.allRecords().isEmpty)
        #expect(try await JournalStore(directory: directory.url).allRecords().isEmpty)
    }

    @Test("Multiple tidies accumulate in order")
    func multipleRecords() async throws {
        let directory = try TempDirectory()
        let store = JournalStore(directory: directory.url)

        try await store.append(Sample.record(folder: "First"))
        try await store.append(Sample.record(folder: "Second", at: Sample.now.addingTimeInterval(60)))

        #expect(try await store.allRecords().map(\.sourceFolderName) == ["First", "Second"])
    }
}

@Suite("AppStateStore")
struct AppStateStoreTests {
    private func makeStore(_ directory: TempDirectory) throws -> AppStateStore {
        try AppStateStore(directory: directory.url)
    }

    @Test("A fresh store starts from the documented defaults")
    func defaults() async throws {
        let directory = try TempDirectory()
        let state = await (try makeStore(directory)).currentState()

        #expect(state.schemaVersion == AppState.currentSchemaVersion)
        #expect(state.customRules.isEmpty)
        #expect(state.folders.isEmpty)
        #expect(!state.launchAtLoginEnabled)
        #expect(state.options == .standard)
    }

    @Test("Settings survive a relaunch")
    func persistsSettings() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        try await store.update { state in
            state.options.includesSubfolders = true
            state.launchAtLoginEnabled = true
        }

        let reopened = try makeStore(directory)
        let state = await reopened.currentState()
        #expect(state.options.includesSubfolders)
        #expect(state.launchAtLoginEnabled)
    }

    @Test("Category overrides rename and disable built-ins without reordering them")
    func categoryOverrides() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        try await store.update { state in
            state.categoryOverrides = [
                BuiltInCategoryOverride(
                    ruleID: RuleID("builtin.images"),
                    isEnabled: false,
                    destinationSubpath: "Media/Pictures"
                )
            ]
        }

        let rules = await store.currentState().effectiveBuiltInRules
        let images = try #require(rules.first { $0.id == RuleID("builtin.images") })
        #expect(!images.isEnabled)
        #expect(images.destinationSubpath == "Media/Pictures")
        #expect(rules.count == BuiltInCategories.defaultRules.count)
    }

    @Test("An explicit category order is applied to the rule set")
    func categoryOrdering() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        try await store.update { state in
            state.categoryOrder = [RuleID("builtin.archives"), RuleID("builtin.images")]
        }

        let rules = await store.currentState().effectiveBuiltInRules
        #expect(rules.first?.id == RuleID("builtin.archives"))
        #expect(rules.dropFirst().first?.id == RuleID("builtin.images"))
        #expect(rules.count == BuiltInCategories.defaultRules.count)
    }

    @Test("Custom rules outrank built-ins in the assembled rule set")
    func ruleSetLayering() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let custom = TidyRule(
            id: RuleID("custom.invoices"),
            name: "Invoices",
            destinationSubpath: "Finance",
            condition: .nameContains("invoice")
        )

        try await store.update { $0.customRules = [custom] }

        let ruleSet = await store.currentState().ruleSet
        #expect(ruleSet.resolutionOrder.first?.id == RuleID("custom.invoices"))
    }

    // MARK: Remembered folders

    @Test("A granted folder is remembered with its bookmark")
    func remembersFolder() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        )

        #expect(folder.displayName == "Downloads")
        #expect(folder.lastKnownPath == "/Users/tester/Downloads")
        #expect(await store.bookmark(for: folder.id) == Data("bookmark".utf8))
    }

    @Test("Re-granting the same folder refreshes it instead of duplicating it")
    func remembersFolderOnce() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let url = URL(fileURLWithPath: "/Users/tester/Downloads")

        let first = try await store.remember(url: url, bookmark: Data("a".utf8), now: Sample.now)
        let second = try await store.remember(
            url: url,
            bookmark: Data("b".utf8),
            now: Sample.now.addingTimeInterval(60)
        )

        let state = await store.currentState()
        #expect(state.folders.count == 1)
        #expect(first.id == second.id)
        #expect(await store.bookmark(for: first.id) == Data("b".utf8))
    }

    @Test("Only the five most recent folders are offered as chips")
    func capsTheChipList() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        for index in 0 ..< 7 {
            _ = try await store.remember(
                url: URL(fileURLWithPath: "/Users/tester/Folder\(index)"),
                bookmark: Data("b\(index)".utf8),
                now: Sample.now.addingTimeInterval(Double(index) * 60)
            )
        }

        let state = await store.currentState()
        #expect(state.chipFolders.count == AppStateStore.maximumRecentChips)
        #expect(state.chipFolders.first?.displayName == "Folder6")
    }

    @Test("A grant is never dropped to keep the chip list short — undo depends on it")
    func keepsEveryGrant() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        var firstID: FolderID?

        for index in 0 ..< 7 {
            let folder = try await store.remember(
                url: URL(fileURLWithPath: "/Users/tester/Folder\(index)"),
                bookmark: Data("b\(index)".utf8),
                now: Sample.now.addingTimeInterval(Double(index) * 60)
            )
            if index == 0 { firstID = folder.id }
        }

        let state = await store.currentState()
        #expect(state.folders.count == 7)
        // The oldest folder has fallen off the chips but its grant survives, so
        // a tidy journalled against it can still be undone.
        #expect(!state.chipFolders.contains { $0.displayName == "Folder0" })
        let oldest = try #require(firstID)
        #expect(await store.bookmark(for: oldest) == Data("b0".utf8))
    }

    @Test("Recent folders are ordered most recently used first")
    func recentOrdering() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        _ = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Old"),
            bookmark: Data(),
            now: Sample.now
        )
        _ = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/New"),
            bookmark: Data(),
            now: Sample.now.addingTimeInterval(600)
        )

        #expect(await store.currentState().recentFolders.map(\.displayName) == ["New", "Old"])
    }

    @Test("Forgetting a folder removes its bookmark as well")
    func forgetFolder() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        )

        try await store.forgetFolder(id: folder.id)

        #expect(await store.bookmark(for: folder.id) == nil)
        #expect(await store.currentState().folders.isEmpty)
    }

    @Test("A refreshed stale bookmark is written back and clears the lost flag")
    func refreshBookmark() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("stale".utf8),
            now: Sample.now
        )
        try await store.markAccessLost(id: folder.id)

        await store.setBookmark(
            Data("fresh".utf8),
            resolvedPath: "/Users/tester/Inbox",
            for: folder.id
        )

        #expect(await store.bookmark(for: folder.id) == Data("fresh".utf8))
        #expect(await store.currentState().folders.first?.hasLostAccess == false)
        // A refreshed bookmark means the folder moved or was renamed; the
        // remembered path has to follow it, or later moves aim at the old place.
        #expect(await store.currentState().folders.first?.lastKnownPath == "/Users/tester/Inbox")
        #expect(await store.currentState().folders.first?.displayName == "Inbox")
    }

    @Test("A lost grant is recorded so the UI can offer to re-open the folder")
    func markAccessLost() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data(),
            now: Sample.now
        )

        try await store.markAccessLost(id: folder.id)

        #expect(await store.currentState().folders.first?.hasLostAccess == true)
    }

    @Test("Remembered folders survive a relaunch")
    func foldersSurviveRelaunch() async throws {
        let directory = try TempDirectory()
        let folder = try await makeStore(directory).remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        )

        let reopened = try makeStore(directory)

        #expect(await reopened.bookmark(for: folder.id) == Data("bookmark".utf8))
    }
}

@Suite("JSONDocumentStore")
struct JSONDocumentStoreTests {
    private struct Sample: Codable, Sendable, Equatable {
        var name: String
        var count: Int
    }

    @Test("A missing document reads as nil rather than throwing")
    func missingDocument() throws {
        let directory = try TempDirectory()
        let store = JSONDocumentStore<Sample>(
            url: directory.url.appending(path: "missing.json")
        )

        #expect(try store.load() == nil)
    }

    @Test("Saved documents round-trip")
    func roundTrip() throws {
        let directory = try TempDirectory()
        let store = JSONDocumentStore<Sample>(url: directory.url.appending(path: "doc.json"))
        let document = Sample(name: "tidy", count: 42)

        try store.save(document)

        #expect(try store.load() == document)
    }

    @Test("Saving creates any missing intermediate directories")
    func createsDirectories() throws {
        let directory = try TempDirectory()
        let store = JSONDocumentStore<Sample>(
            url: directory.url.appending(path: "nested/deeper/doc.json")
        )

        try store.save(Sample(name: "a", count: 1))

        #expect(try store.load() != nil)
    }

    @Test("An empty file reads as nil instead of a decoding failure")
    func emptyFile() throws {
        let directory = try TempDirectory()
        let url = directory.url.appending(path: "empty.json")
        try Data().write(to: url)

        #expect(try JSONDocumentStore<Sample>(url: url).load() == nil)
    }

    @Test("Deleting removes the document and tolerates it being gone")
    func delete() throws {
        let directory = try TempDirectory()
        let store = JSONDocumentStore<Sample>(url: directory.url.appending(path: "doc.json"))
        try store.save(Sample(name: "a", count: 1))

        try store.delete()
        try store.delete()

        #expect(try store.load() == nil)
    }
}

@Suite("AppStateStore — damaged state")
struct DamagedStateTests {
    @Test("A corrupt state file is preserved, not silently overwritten")
    func preservesDamagedFile() async throws {
        let directory = try TempDirectory()
        let stateURL = directory.url.appending(path: "state.json")
        try Data("{ this is not valid json".utf8).write(to: stateURL)

        let store = try AppStateStore(directory: directory.url)

        // Starting fresh is the only way forward...
        #expect(await store.currentState().folders.isEmpty)
        #expect(await store.recoveredFromDamagedState)

        // ...but the previous file held every grant and rule, so it is kept.
        let survivors = try FileManager.default
            .contentsOfDirectory(atPath: directory.url.path)
            .filter { $0.contains("damaged") }
        #expect(survivors.count == 1)
    }

    @Test("State written by a newer version is refused rather than truncated")
    func refusesNewerSchema() throws {
        let directory = try TempDirectory()
        let stateURL = directory.url.appending(path: "state.json")
        let future = AppState.currentSchemaVersion + 1
        try Data("""
        {"schemaVersion": \(future), "options": {"includesSubfolders": false, \
        "movesFolders": false, "removesEmptiedFolders": false, \
        "defaultConflictResolution": "keepBoth", "datalessPolicy": "skip", \
        "destinationPrefix": ""}, "exclusions": {"ignoredRelativePaths": [], \
        "ignoredNameGlobs": [], "skipsHiddenFiles": true, "skipsSymbolicLinks": true}, \
        "customRules": [], "categoryOverrides": [], "categoryOrder": [], \
        "folders": [], "launchAtLoginEnabled": false}
        """.utf8).write(to: stateURL)

        #expect(throws: AppStateError.self) {
            _ = try AppStateStore(directory: directory.url)
        }
    }

    @Test("A first run with no file at all is not treated as damage")
    func freshStartIsNotDamage() async throws {
        let directory = try TempDirectory()

        let store = try AppStateStore(directory: directory.url)

        #expect(!(await store.recoveredFromDamagedState))
    }
}

@Suite("Folder profiles")
struct FolderProfileTests {
    private func makeStore(_ directory: TempDirectory) throws -> AppStateStore {
        try AppStateStore(directory: directory.url)
    }

    private func rememberFolder(_ store: AppStateStore) async throws -> FolderID {
        try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        ).id
    }

    private func rule(_ id: String, destination: String) -> TidyRule {
        TidyRule(
            id: RuleID(id),
            name: id,
            destinationSubpath: destination,
            condition: .pathExtensionIn(["pdf"])
        )
    }

    @Test("A folder with no profile uses the global rules unchanged")
    func defaultsToGlobalRules() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)

        let state = await store.currentState()

        #expect(await store.profile(for: id).isEmpty)
        #expect(state.ruleSet(forFolder: id).resolutionOrder == state.ruleSet.resolutionOrder)
    }

    @Test("A folder's own rules outrank the global ones")
    func folderRulesComeFirst() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)

        try await store.update { $0.customRules = [self.rule("global", destination: "Global")] }
        try await store.updateProfile(for: id) {
            $0.customRules = [TidyRule(
                id: RuleID("folder"),
                name: "folder",
                destinationSubpath: "Local",
                condition: .pathExtensionIn(["pdf"])
            )]
        }

        let ruleSet = await store.currentState().ruleSet(forFolder: id)
        let match = ruleSet.firstMatch(for: FileCandidate(relativePath: "a.pdf"), now: Sample.now)

        #expect(match?.id == RuleID("folder"))
        // The global rule is still there, just outranked.
        #expect(ruleSet.resolutionOrder.map(\.id.rawValue).prefix(2) == ["folder", "global"])
    }

    @Test("A folder can rename a category without affecting other folders")
    func categoryOverridesAreScoped() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)

        try await store.updateProfile(for: id) {
            $0.categoryOverrides = [
                BuiltInCategoryOverride(
                    ruleID: RuleID("builtin.images"),
                    isEnabled: true,
                    destinationSubpath: "Photos"
                )
            ]
        }

        let state = await store.currentState()
        let scoped = state.ruleSet(forFolder: id).builtIn
            .first { $0.id == RuleID("builtin.images") }
        let global = state.ruleSet.builtIn
            .first { $0.id == RuleID("builtin.images") }

        #expect(scoped?.destinationSubpath == "Photos")
        #expect(global?.destinationSubpath == "Images")
    }

    @Test("A folder override layers on top of a global one, it does not replace it")
    func folderOverrideLayersOverGlobal() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)

        try await store.update {
            $0.categoryOverrides = [
                BuiltInCategoryOverride(
                    ruleID: RuleID("builtin.pdfs"),
                    isEnabled: false,
                    destinationSubpath: "PDFs"
                )
            ]
        }
        try await store.updateProfile(for: id) {
            $0.categoryOverrides = [
                BuiltInCategoryOverride(
                    ruleID: RuleID("builtin.images"),
                    isEnabled: false,
                    destinationSubpath: "Images"
                )
            ]
        }

        let rules = await store.currentState().ruleSet(forFolder: id).builtIn
        // The global change still applies; the folder's change is added to it.
        #expect(rules.first { $0.id == RuleID("builtin.pdfs") }?.isEnabled == false)
        #expect(rules.first { $0.id == RuleID("builtin.images") }?.isEnabled == false)
    }

    @Test("Profiles survive a relaunch")
    func profilesPersist() async throws {
        let directory = try TempDirectory()
        let id = try await rememberFolder(try makeStore(directory))
        try await makeStore(directory).updateProfile(for: id) {
            $0.customRules = [self.rule("folder", destination: "Local")]
        }

        let reopened = try makeStore(directory)

        #expect(await reopened.profile(for: id).customRules.map(\.id.rawValue) == ["folder"])
    }

    @Test("An emptied profile is dropped rather than stored as noise")
    func emptyProfileIsNotStored() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)
        try await store.updateProfile(for: id) {
            $0.customRules = [self.rule("folder", destination: "Local")]
        }

        try await store.updateProfile(for: id) { $0.customRules = [] }

        #expect(await store.currentState().folders.first?.storedProfile == nil)
    }

    @Test("Updating an unknown folder is ignored")
    func unknownFolderIsIgnored() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        try await store.updateProfile(for: FolderID()) {
            $0.customRules = [self.rule("folder", destination: "Local")]
        }

        #expect(await store.currentState().folders.isEmpty)
    }
}
