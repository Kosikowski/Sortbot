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

        record.markUndone(by: record.undoOperations())
        try await store.replace(record)

        let reopened = JournalStore(directory: directory.url)
        #expect(try await reopened.allRecords().first?.undoState == .fullyUndone)
    }

    @Test("A file a tidy replaced survives the journal's round trip")
    func replacedItemPersists() async throws {
        let directory = try TempDirectory()
        let store = JournalStore(directory: directory.url)
        let record = Sample.record(entries: [
            TidyRecordEntry(
                sourceRelativePath: "photo.png",
                destinationRelativePath: "Images/photo.png",
                strategy: .move,
                replaced: ReplacedItem(trashedPath: "/Users/tester/.Trash/photo.png")
            )
        ])
        try await store.append(record)

        let reopened = JournalStore(directory: directory.url)
        let entry = try #require(try await reopened.allRecords().first?.entries.first)
        #expect(entry.replaced == ReplacedItem(trashedPath: "/Users/tester/.Trash/photo.png"))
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
        #expect(state.folders.isEmpty)
        #expect(state.options == .standard)
        #expect(state.destination == .inPlace)
    }

    @Test("A first run arrives with the shipped list: the kinds on, every example off")
    func firstRunSeedsExamples() async throws {
        let directory = try TempDirectory()
        let state = await (try makeStore(directory)).currentState()

        #expect(state.customRules.map(\.id) == ShippedRules.all.map(\.id))
        // Off is the whole point: an example that did something would be the app
        // filing a user's files by a rule they never wrote.
        let exampleIDs = Set(ExampleRules.all.map(\.id))
        #expect(state.customRules.filter { exampleIDs.contains($0.id) }.allSatisfy { !$0.isEnabled })
        #expect(state.customRules.filter { !exampleIDs.contains($0.id) }.allSatisfy { $0.isEnabled })
    }

    @Test("Examples are seeded once, not put back after the user deletes them")
    func examplesAreNotReseeded() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        for rule in ShippedRules.all {
            try await store.update { $0.customRules.removeAll { $0.id == rule.id } }
        }

        let relaunched = try makeStore(directory)

        #expect(await relaunched.currentState().customRules.isEmpty)
    }

    @Test("Starting fresh after damage does not put the examples back")
    func damageDoesNotReseedExamples() async throws {
        let directory = try TempDirectory()
        try Data("not json".utf8).write(to: directory.url.appending(path: "state.json"))

        let store = try makeStore(directory)

        // The user has just lost every rule they wrote. Handing them back a set
        // of examples they may have deleted years ago would be the app claiming
        // to have restored something.
        #expect(await store.damagedStateFile != nil)
        // But it still sorts by kind: with the kinds now rules in the list, an
        // empty list would be an app that tidies nothing at all.
        #expect(
            await store.currentState().customRules.map(\.id)
                == KindRules.defaultRules.map(\.id)
        )
    }

    @Test("A chosen destination folder survives a relaunch")
    func destinationPersists() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = FolderID()
        try await store.update { $0.destination = .folder(id: folder, isDated: true) }

        let relaunched = try makeStore(directory)

        #expect(await relaunched.currentState().destination == .folder(id: folder, isDated: true))
    }

    @Test("State written before destinations existed still loads, filing in place")
    func olderStateHasNoDestination() async throws {
        let directory = try TempDirectory()
        let stateURL = directory.url.appending(path: "state.json")
        // Exactly what the previous version wrote: no destination key at all.
        try Data("""
        {"schemaVersion": 1, "options": {"includesSubfolders": false, \
        "movesFolders": false, "removesEmptiedFolders": false, \
        "defaultConflictResolution": "keepBoth", "datalessPolicy": "skip", \
        "destinationPrefix": ""}, "exclusions": {"ignoredRelativePaths": [], \
        "ignoredNameGlobs": [], "skipsHiddenFiles": true, "skipsSymbolicLinks": true}, \
        "customRules": [], \
        "folders": [], "launchAtLoginEnabled": false}
        """.utf8).write(to: stateURL)

        let store = try makeStore(directory)

        #expect(await store.damagedStateFile == nil)
        #expect(await store.currentState().destination == .inPlace)
    }

    @Test("Forgetting the folder tidies filed into stops filing into it")
    func forgettingTheDestinationResetsIt() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/tmp/archive"),
            bookmark: Data("bookmark".utf8),
            now: Date()
        )
        try await store.update { $0.destination = .folder(id: folder.id, isDated: false) }

        try await store.forgetFolder(id: folder.id)

        // Left set, every later tidy would fail to resolve a grant the user
        // deliberately gave up, and be reported as an unreachable folder.
        #expect(await store.currentState().destination == .inPlace)
    }

    @Test("The folder tidies file into is not offered as one to tidy")
    func theDestinationIsNotAChip() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let downloads = try await store.remember(
            url: URL(fileURLWithPath: "/tmp/downloads"),
            bookmark: Data("a".utf8),
            now: Date(timeIntervalSince1970: 1)
        )
        // Granted second, so it is the most recently used of the two.
        let archive = try await store.remember(
            url: URL(fileURLWithPath: "/tmp/archive"),
            bookmark: Data("b".utf8),
            now: Date(timeIntervalSince1970: 2)
        )
        try await store.update { $0.destination = .folder(id: archive.id, isDated: false) }

        let state = await store.currentState()

        // It would otherwise take the first chip, ahead of the folder the user
        // actually tidies, and offer to tidy the archive.
        #expect(state.chipFolders.map(\.id) == [downloads.id])
        // The grant is untouched: still listed, still droppable.
        #expect(state.folders.map(\.id).contains(archive.id))
    }

    @Test("Settings survive a relaunch")
    func persistsSettings() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        try await store.update { state in
            state.options.includesSubfolders = true
            state.options.movesFolders = true
        }

        let reopened = try makeStore(directory)
        let state = await reopened.currentState()
        #expect(state.options.includesSubfolders)
        #expect(state.options.movesFolders)
    }

    @Test("A state file that still carries a key this version dropped decodes anyway")
    func aRetiredKeyIsIgnoredRatherThanFatal() async throws {
        let directory = try TempDirectory()
        let stateURL = directory.url.appending(path: "state.json")

        // `launchAtLoginEnabled` was written by every earlier version and read
        // by none of them: the login item's real state is `SMAppService`'s to
        // know. Dropping the field must not make an existing file unreadable.
        try Data("""
        {"schemaVersion": 1, "options": {"includesSubfolders": true, \
        "movesFolders": false, "removesEmptiedFolders": false, \
        "defaultConflictResolution": "keepBoth", "datalessPolicy": "skip", \
        "destinationPrefix": ""}, "exclusions": {"ignoredRelativePaths": [], \
        "ignoredNameGlobs": [], "skipsHiddenFiles": true, "skipsSymbolicLinks": true}, \
        "customRules": [], \
        "folders": [], "launchAtLoginEnabled": true}
        """.utf8).write(to: stateURL)

        let store = try makeStore(directory)

        #expect(await store.damagedStateFile == nil)
        #expect(await store.currentState().options.includesSubfolders)
    }

    @Test("A rule about an image's size survives a relaunch, scope and all")
    func sizeRuleSurvivesRelaunch() async throws {
        let directory = try TempDirectory()
        let rule = TidyRule(
            id: RuleID("custom.thumbs"), name: "Thumbs", destinationSubpath: "Thumbs",
            condition: .any([.all([.narrowerThan(pixels: 800), .shorterThan(pixels: 600)]), .not(.widerThan(pixels: 10))]),
            scope: .folders([FolderID()])
        )
        try await AppStateStore(directory: directory.url).update { $0.customRules = [rule] }

        let reopened = try AppStateStore(directory: directory.url)

        #expect(await reopened.currentState().customRules == [rule])
        #expect(await reopened.damagedStateFile == nil)
    }

    @Test("A rule given to one folder applies to that folder only")
    func scopedRuleAppliesToItsFolderOnly() {
        let downloads = FolderID()
        let desktop = FolderID()
        var invoices = ExampleRules.invoices
        invoices.isEnabled = true
        invoices.scope = .folders([downloads])
        let state = AppState(
            customRules: [invoices] + KindRules.editableRules,
            folders: [downloads, desktop].map {
                RememberedFolder(
                    id: $0, bookmark: Data(), lastKnownPath: "/f/\($0.rawValue)",
                    displayName: "F", lastUsedAt: Sample.now
                )
            }
        )

        #expect(state.ruleSet(forFolder: downloads).custom.contains { $0.id == invoices.id })
        #expect(!state.ruleSet(forFolder: desktop).custom.contains { $0.id == invoices.id })
        #expect(!state.ruleSet.custom.contains { $0.id == invoices.id })
    }

    @Test("The assembled rule set is the list, in its order, and nothing else")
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
        #expect(ruleSet.resolutionOrder.map(\.id) == [RuleID("custom.invoices")])
    }

    // MARK: Remembered folders

    @Test("A folder renamed, then handed over again, is the folder it was")
    func renamedFolderKeepsItsProfile() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let first = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("before".utf8),
            identity: "volume:42",
            now: Sample.now
        )
        let rule = TidyRule(
            id: RuleID("custom.statements"), name: "Statements",
            destinationSubpath: "Finance", condition: .nameContains("statement"),
            scope: .folders([first.id])
        )
        try await store.update { $0.customRules = [rule] }
        try await store.updateProfile(for: first.id) { $0.archivesInsteadOfSorting = true }

        let again = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Old Downloads"),
            bookmark: Data("after".utf8),
            identity: "volume:42",
            now: Sample.now
        )

        let folders = await store.currentState().folders
        #expect(again.id == first.id)
        #expect(folders.count == 1)
        #expect(folders.first?.lastKnownPath == "/Users/tester/Old Downloads")
        #expect(folders.first?.displayName == "Old Downloads")
        #expect(folders.first?.profile.archivesInsteadOfSorting == true)
        #expect(await store.currentState().ruleSet(forFolder: again.id).custom.map(\.id).contains(rule.id))
    }

    @Test("Without an identity, a folder is still recognised by its path")
    func pathStillMatches() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let first = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: Sample.now
        )

        let again = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/downloads"),
            bookmark: Data(),
            identity: "volume:7",
            now: Sample.now
        )

        #expect(again.id == first.id)
        #expect(await store.currentState().folders.first?.identity == "volume:7")
    }

    @Test("Two folders that swapped names are both still remembered, rules and all")
    func swappedNamesKeepBothFolders() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let downloads = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("a".utf8), identity: "volume:1", now: Sample.now
        )
        let old = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads Old"),
            bookmark: Data("b".utf8), identity: "volume:2", now: Sample.now
        )
        let rule = TidyRule(
            id: RuleID("custom.statements"), name: "Statements",
            destinationSubpath: "Finance", condition: .nameContains("statement"),
            scope: .folders([old.id])
        )
        try await store.update {
            $0.customRules = [rule]
            $0.destination = .folder(id: old.id, isDated: true)
        }

        // The two traded names on disk; the first is handed over at its new one,
        // which is the path the second was last seen at.
        let again = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads Old"),
            bookmark: Data("c".utf8), identity: "volume:1", now: Sample.now
        )

        let state = await store.currentState()
        #expect(again.id == downloads.id)
        #expect(Set(state.folders.map(\.id)) == [downloads.id, old.id])
        #expect(state.customRules.first?.scope == .folders([old.id]))
        #expect(state.ruleSet(forFolder: old.id).custom.map(\.id) == [rule.id])
        #expect(state.ruleSet(forFolder: downloads.id).custom.isEmpty)
        #expect(await store.bookmark(for: old.id) == Data("b".utf8))
        #expect(state.destination == .folder(id: old.id, isDated: true))
    }

    @Test("Another directory at a remembered folder's old path is not taken for it")
    func differentDirectoryAtOldPathIsNew() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let renamed = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("a".utf8), identity: "volume:1", now: Sample.now
        )

        // Renamed away, and a new folder made under the old name.
        let newcomer = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("b".utf8), identity: "volume:9", now: Sample.now
        )

        #expect(newcomer.id != renamed.id)
        #expect(await store.currentState().folders.count == 2)
        #expect(await store.bookmark(for: renamed.id) == Data("a".utf8))
    }

    @Test("A folder remembered twice folds into one, keeping what either held")
    func duplicateFoldsIntoTheMatch() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let known = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Inbox"),
            bookmark: Data("a".utf8), identity: "volume:1", now: Sample.now
        )
        // The same directory, renamed and then remembered where its identity
        // could not be read.
        let twice = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Archive"),
            bookmark: Data("b".utf8), now: Sample.now
        )
        let rule = TidyRule(
            id: RuleID("custom.scans"), name: "Scans",
            destinationSubpath: "Scans", condition: .nameContains("scan"),
            scope: .folders([twice.id])
        )
        try await store.updateProfile(for: twice.id) { $0.archivesInsteadOfSorting = true }
        try await store.update {
            $0.customRules = [rule]
            $0.destination = .folder(id: twice.id, isDated: true)
        }

        let again = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Archive"),
            bookmark: Data("c".utf8), identity: "volume:1", now: Sample.now
        )

        let state = await store.currentState()
        #expect(again.id == known.id)
        #expect(state.folders.map(\.id) == [known.id])
        #expect(again.profile.archivesInsteadOfSorting)
        // The rule given to the copy that went is given to the folder kept.
        #expect(state.customRules.first?.scope == .folders([known.id]))
        #expect(state.destination == .folder(id: known.id, isDated: true))
    }

    @Test("Forgetting a folder another files into sends that one back to the global setting")
    func forgettingAFoldersOwnDestination() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let downloads = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: Sample.now
        )
        let archive = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Archive"), bookmark: Data(), now: Sample.now
        )
        try await store.updateProfile(for: downloads.id) {
            $0.destination = .folder(id: archive.id, isDated: false)
        }

        try await store.forgetFolder(id: archive.id)

        #expect(await store.profile(for: downloads.id).destination == nil)
    }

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

    @Test("Forgetting a folder removes it, and its bookmark once History no longer needs it")
    func forgetFolder() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        )

        try await store.forgetFolder(id: folder.id)
        #expect(await store.currentState().folders.isEmpty)

        try await store.pruneRetiredFolders(keeping: [])
        #expect(await store.bookmark(for: folder.id) == nil)
    }

    @Test("A bookmark minted afresh replaces the stored one")
    func refreshBookmark() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("stale".utf8),
            now: Sample.now
        )

        try await store.setBookmark(Data("fresh".utf8), for: folder.id)

        #expect(await store.bookmark(for: folder.id) == Data("fresh".utf8))
    }

    @Test("A folder that resolves again stops being flagged unreachable")
    func resolvingClearsTheLostFlag() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        )
        try await store.markAccessLost(id: folder.id)

        // A disk unplugged for an afternoon would otherwise go on asking to be
        // granted again for the rest of the app's life.
        try await store.markResolved(id: folder.id, at: "/Users/tester/Downloads")

        #expect(await store.currentState().folders.first?.hasLostAccess == false)
    }

    @Test("A folder that has moved has its remembered path and name follow it")
    func resolvingFollowsARename() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        )

        try await store.markResolved(id: folder.id, at: "/Users/tester/Inbox")

        // The grant follows the folder; the name in the chips, the settings and
        // every record written afterwards has to follow it too.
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

        #expect(try store.load(newestSchema: 1) == nil)
    }

    @Test("Saved documents round-trip")
    func roundTrip() throws {
        let directory = try TempDirectory()
        let store = JSONDocumentStore<Sample>(url: directory.url.appending(path: "doc.json"))
        let document = Sample(name: "tidy", count: 42)

        try store.save(document)

        #expect(try store.load(newestSchema: 1) == document)
    }

    @Test("Saving creates any missing intermediate directories")
    func createsDirectories() throws {
        let directory = try TempDirectory()
        let store = JSONDocumentStore<Sample>(
            url: directory.url.appending(path: "nested/deeper/doc.json")
        )

        try store.save(Sample(name: "a", count: 1))

        #expect(try store.load(newestSchema: 1) != nil)
    }

    @Test("An empty file reads as nil instead of a decoding failure")
    func emptyFile() throws {
        let directory = try TempDirectory()
        let url = directory.url.appending(path: "empty.json")
        try Data().write(to: url)

        #expect(try JSONDocumentStore<Sample>(url: url).load(newestSchema: 1) == nil)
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
        #expect(await store.damagedStateFile != nil)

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
        "customRules": [], \
        "folders": [], "launchAtLoginEnabled": false}
        """.utf8).write(to: stateURL)

        #expect(throws: RecordStoreError.self) {
            _ = try AppStateStore(directory: directory.url)
        }
    }

    @Test("A first run with no file at all is not treated as damage")
    func freshStartIsNotDamage() async throws {
        let directory = try TempDirectory()

        let store = try AppStateStore(directory: directory.url)

        #expect(await store.damagedStateFile == nil)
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

    private func rule(
        _ id: String,
        destination: String,
        isEnabled: Bool = true,
        scope: RuleScope = .allFolders
    ) -> TidyRule {
        TidyRule(
            id: RuleID(id),
            name: id,
            destinationSubpath: destination,
            condition: .pathExtensionIn(["pdf"]),
            isEnabled: isEnabled,
            scope: scope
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

    @Test("A rule given to a folder sits where it is in the list, not ahead of it")
    func scopedRuleKeepsItsPlace() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)

        let local = rule("local", destination: "Local", scope: .folders([id]))
        try await store.update {
            $0.customRules = [self.rule("global", destination: "Global"), local]
        }

        let ruleSet = await store.currentState().ruleSet(forFolder: id)
        let match = ruleSet.firstMatch(for: FileCandidate(relativePath: "a.pdf"), now: Sample.now)

        // One list, one order: the higher rule wins wherever the lower one applies.
        #expect(match?.id == RuleID("global"))
        #expect(ruleSet.resolutionOrder.map(\.id.rawValue) == ["global", "local"])
    }

    @Test("A rule given to other folders is not in this folder's set at all")
    func otherFoldersRulesAreLeftOut() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)

        let elsewhere = rule("elsewhere", destination: "Elsewhere", scope: .folders([FolderID()]))
        let nowhere = rule("nowhere", destination: "Nowhere", scope: .folders([]))
        try await store.update {
            $0.customRules = [elsewhere, nowhere, self.rule("global", destination: "Global")]
        }

        let ruleSet = await store.currentState().ruleSet(forFolder: id)

        #expect(ruleSet.custom.map(\.id.rawValue) == ["global"])
        #expect(ruleSet.duplicateRuleIDs.isEmpty)
    }

    @Test("A folder swept into dated folders has the sweep ahead of every rule")
    func sweepGoesFirst() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)
        try await store.updateProfile(for: id) { $0.archivesInsteadOfSorting = true }

        let state = await store.currentState()
        let swept = state.ruleSet(forFolder: id)

        #expect(swept.resolutionOrder.first?.id == KindRules.desktopArchive().id)
        #expect(
            swept.firstMatch(for: FileCandidate(relativePath: "a.pdf"), now: Sample.now)?.id
                == KindRules.desktopArchive().id
        )
        // The list is still there behind it, and no other folder is swept.
        #expect(swept.custom.count == state.customRules.count + 1)
        #expect(!state.ruleSet.custom.contains { $0.id == KindRules.desktopArchive().id })
    }

    @Test("A rule switched off stays off in a folder it is given to")
    func switchedOffRuleStaysOffInItsFolder() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)

        let paused = rule("paused", destination: "Paused", isEnabled: false, scope: .folders([id]))
        try await store.update { $0.customRules = [paused] }

        let ruleSet = await store.currentState().ruleSet(forFolder: id)

        #expect(ruleSet.custom.map(\.id.rawValue) == ["paused"])
        #expect(ruleSet.resolutionOrder.isEmpty)
    }

    @Test("Forgetting a folder takes it out of every rule's scope and keeps the rules")
    func forgettingAFolderUnassignsIt() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)
        let other = FolderID()

        let only = rule("only", destination: "Only", scope: .folders([id]))
        let shared = rule("shared", destination: "Shared", scope: .folders([id, other]))
        let everywhere = rule("everywhere", destination: "Everywhere")
        try await store.update { $0.customRules = [only, shared, everywhere] }

        try await store.forgetFolder(id: id)

        let rules = await store.currentState().customRules
        #expect(rules.map(\.id.rawValue) == ["only", "shared", "everywhere"])
        #expect(rules[0].scope == .folders([]))
        #expect(rules[1].scope == .folders([other]))
        #expect(rules[2].scope == .allFolders)
    }

    @Test("A folder remembered again after being forgotten does not pick up its old rules")
    func reRememberedFolderStartsWithoutOldAssignments() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)
        let only = rule("only", destination: "Only", scope: .folders([id]))
        try await store.update { $0.customRules = [only] }

        try await store.forgetFolder(id: id)
        let again = try await rememberFolder(store)

        let ruleSet = await store.currentState().ruleSet(forFolder: again)
        #expect(ruleSet.custom.isEmpty)
    }

    @Test("Profiles survive a relaunch")
    func profilesPersist() async throws {
        let directory = try TempDirectory()
        let id = try await rememberFolder(try makeStore(directory))
        let scoped = rule("folder", destination: "Local", scope: .folders([id]))
        try await makeStore(directory).update { $0.customRules = [scoped] }
        try await makeStore(directory).updateProfile(for: id) { $0.archivesInsteadOfSorting = true }

        let reopened = try makeStore(directory)

        #expect(await reopened.profile(for: id).archivesInsteadOfSorting)
        #expect(await reopened.currentState().customRules == [scoped])
    }

    @Test("An emptied profile is dropped rather than stored as noise")
    func emptyProfileIsNotStored() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)
        let id = try await rememberFolder(store)
        try await store.updateProfile(for: id) { $0.archivesInsteadOfSorting = true }

        try await store.updateProfile(for: id) { $0.archivesInsteadOfSorting = false }

        #expect(await store.currentState().folders.first?.storedProfile == nil)
    }

    @Test("Updating an unknown folder is ignored")
    func unknownFolderIsIgnored() async throws {
        let directory = try TempDirectory()
        let store = try makeStore(directory)

        try await store.updateProfile(for: FolderID()) { $0.archivesInsteadOfSorting = true }

        #expect(await store.currentState().folders.isEmpty)
    }
}

@Suite("JournalStore — a journal it cannot read")
struct DamagedJournalTests {
    private func damagedFiles(in directory: TempDirectory) throws -> [String] {
        try FileManager.default
            .contentsOfDirectory(atPath: directory.url.path)
            .filter { $0.contains("damaged") }
    }

    @Test("A corrupt journal is set aside and a new one started")
    func recoversFromCorruptJournal() async throws {
        let directory = try TempDirectory()
        let journal = directory.url.appending(path: "journal.json")
        try Data("{ this is not valid json".utf8).write(to: journal)
        let store = JournalStore(directory: directory.url)

        #expect(try await store.allRecords().isEmpty)
        // The history is gone, and the app is told so rather than showing an
        // empty list as if the user had never tidied anything.
        #expect(await store.recoveredFromDamagedJournal)
        // Whatever it held may still be readable by hand.
        #expect(try damagedFiles(in: directory).count == 1)
    }

    @Test("The next tidy is recorded, instead of failing for the rest of the run")
    func appendWorksAfterRecovery() async throws {
        let directory = try TempDirectory()
        try Data("{ truncated".utf8).write(to: directory.url.appending(path: "journal.json"))
        let store = JournalStore(directory: directory.url)
        let record = Sample.record()

        try await store.append(record)

        // Every append reads the journal first, so an unrecovered file would
        // stop undo recording anything, permanently and without a word.
        #expect(try await store.allRecords() == [record])
        #expect(try await JournalStore(directory: directory.url).allRecords() == [record])
    }

    @Test("A truncated journal is recovered like any other unreadable one")
    func recoversFromTruncatedJournal() async throws {
        let directory = try TempDirectory()
        let journal = directory.url.appending(path: "journal.json")
        try await JournalStore(directory: directory.url).append(Sample.record())
        let whole = try Data(contentsOf: journal)
        try whole.prefix(whole.count / 2).write(to: journal)

        let store = JournalStore(directory: directory.url)

        #expect(try await store.allRecords().isEmpty)
        #expect(await store.recoveredFromDamagedJournal)
        #expect(try damagedFiles(in: directory).count == 1)
    }

    @Test("A first run is not mistaken for damage")
    func freshJournalIsNotDamage() async throws {
        let directory = try TempDirectory()
        let store = JournalStore(directory: directory.url)

        #expect(try await store.allRecords().isEmpty)
        #expect(!(await store.recoveredFromDamagedJournal))
    }

    @Test("A journal written by a newer version is refused, not rewritten")
    func refusesNewerSchema() async throws {
        let directory = try TempDirectory()
        let journal = directory.url.appending(path: "journal.json")
        let future = JournalStore.currentSchemaVersion + 1
        try Data("{\"schemaVersion\": \(future), \"records\": []}".utf8).write(to: journal)
        let store = JournalStore(directory: directory.url)

        await #expect(throws: RecordStoreError.self) {
            _ = try await store.allRecords()
        }
        // Refused means untouched: reading it as this version understands it
        // would drop whatever it did not, and an undo built from that would put
        // files somewhere they never were.
        #expect(try Data(contentsOf: journal).isEmpty == false)
        #expect(try damagedFiles(in: directory).isEmpty)
    }

    @Test("A journal from an older version is read, not discarded")
    func acceptsOlderSchema() async throws {
        let directory = try TempDirectory()
        let journal = directory.url.appending(path: "journal.json")
        let record = Sample.record()
        try await JournalStore(directory: directory.url).append(record)
        try rewriteSchemaVersion(of: journal, to: JournalStore.currentSchemaVersion - 1)

        let store = JournalStore(directory: directory.url)

        #expect(try await store.allRecords().map(\.id) == [record.id])
        #expect(!(await store.recoveredFromDamagedJournal))

        // The next write stamps it with the number this version writes.
        try await store.append(Sample.record(folder: "Second"))
        #expect(try schemaVersion(of: journal) == JournalStore.currentSchemaVersion)
    }
}

/// Rewrites just the version number of a stored document, so a test can present
/// a file that a past — or future — build would have written.
private func rewriteSchemaVersion(of url: URL, to version: Int) throws {
    var document = try #require(
        JSONSerialization.jsonObject(with: try Data(contentsOf: url)) as? [String: Any]
    )
    document["schemaVersion"] = version
    try JSONSerialization.data(withJSONObject: document).write(to: url)
}

private func schemaVersion(of url: URL) throws -> Int? {
    let document = try JSONSerialization.jsonObject(with: try Data(contentsOf: url))
    return (document as? [String: Any])?["schemaVersion"] as? Int
}

@Suite("AppStateStore — a store it cannot write to")
struct FailingSaveTests {
    /// A directory the store cannot create, because a plain file is sitting
    /// where it would go. Every save from here on fails, at the same place a
    /// full disk or a revoked container would fail.
    private func blockStoreDirectory(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try Data("not a directory".utf8).write(to: url)
    }

    @Test("A change that could not be saved is not kept in memory either")
    func failedSaveIsNotCommitted() async throws {
        let temp = try TempDirectory()
        let storeDirectory = temp.url.appending(path: "state", directoryHint: .isDirectory)
        let store = try AppStateStore(directory: storeDirectory)
        try blockStoreDirectory(storeDirectory)

        await #expect(throws: (any Error).self) {
            try await store.update { $0.options.includesSubfolders = true }
        }

        // Memory that had moved on from the file would be written out whole by
        // the next save that worked, quietly making the divergence permanent.
        #expect(await store.currentState().options.includesSubfolders == false)
    }

    @Test("A folder that resolves where it always has is not written down again")
    func resolvingWritesNothingWhenNothingChanged() async throws {
        let temp = try TempDirectory()
        let storeDirectory = temp.url.appending(path: "state", directoryHint: .isDirectory)
        let store = try AppStateStore(directory: storeDirectory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        )
        try blockStoreDirectory(storeDirectory)

        // Every resolve says where the folder is — every preview, every tidy,
        // every watch refresh — so a save each time would be the state file
        // rewritten for nothing. A store that cannot write at all must still
        // be able to hear it.
        try await store.markResolved(id: folder.id, at: "/Users/tester/Downloads")

        // A folder that has actually moved is a different matter, and that
        // write is reported.
        await #expect(throws: (any Error).self) {
            try await store.markResolved(id: folder.id, at: "/Users/tester/Inbox")
        }
    }

    @Test("A bookmark refresh that could not be saved is reported, not swallowed")
    func failedBookmarkRefreshIsReported() async throws {
        let temp = try TempDirectory()
        let storeDirectory = temp.url.appending(path: "state", directoryHint: .isDirectory)
        let store = try AppStateStore(directory: storeDirectory)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("bookmark".utf8),
            now: Sample.now
        )
        try blockStoreDirectory(storeDirectory)

        await #expect(throws: (any Error).self) {
            try await store.setBookmark(Data("fresh".utf8), for: folder.id)
        }

        // A refresh nobody managed to write leaves on record the very blob
        // macOS has already said to replace.
        #expect(await store.bookmark(for: folder.id) == Data("bookmark".utf8))
    }
}

@Suite("Preserving a damaged document")
struct PreserveDamagedFileTests {
    private struct Document: Codable, Sendable, Equatable {
        var name: String
    }

    @Test("Two failures inside the same second keep two copies")
    func backupNamesDoNotCollide() throws {
        let directory = try TempDirectory()
        let url = directory.url.appending(path: "state.json")
        let store = JSONDocumentStore<Document>(url: url)

        try Data("first".utf8).write(to: url)
        let first = try #require(try store.preserveDamagedFile())
        try Data("second".utf8).write(to: url)
        let second = try #require(try store.preserveDamagedFile())

        // The timestamp is only good to the second: without a unique name the
        // second failure would overwrite the copy the user is recovering from.
        #expect(first != second)
        #expect(try Data(contentsOf: first) == Data("first".utf8))
        #expect(try Data(contentsOf: second) == Data("second".utf8))
    }

    @Test("Nothing to preserve is not a failure")
    func nothingToPreserve() throws {
        let directory = try TempDirectory()
        let store = JSONDocumentStore<Document>(url: directory.url.appending(path: "missing.json"))

        #expect(try store.preserveDamagedFile() == nil)
    }

    @Test("A damaged file that cannot be moved aside is left exactly where it is")
    func refusesToStartOverWithoutACopy() throws {
        let directory = try TempDirectory()
        let url = directory.url.appending(path: "state.json")
        let contents = Data("{ this is not valid json".utf8)
        try contents.write(to: url)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)

        #expect(throws: RecordStoreError.self) {
            _ = try AppStateStore(directory: directory.url)
        }

        // Starting fresh would have overwritten the only copy of the user's
        // rules and grants on the very next save.
        #expect(try Data(contentsOf: url) == contents)
    }

    @Test("A path that cannot be read is an error, not an empty document")
    func unreadablePathIsNotEmptiness() throws {
        let directory = try TempDirectory()
        let file = directory.url.appending(path: "afile")
        try Data("x".utf8).write(to: file)
        let store = JSONDocumentStore<Document>(url: file.appending(path: "state.json"))

        #expect(throws: (any Error).self) {
            _ = try store.load(newestSchema: 1)
        }
    }
}

@Suite("AppStateStore — older state files")
struct SchemaMigrationTests {
    @Test("State from an older version keeps its rules instead of starting over")
    func acceptsOlderSchema() async throws {
        let directory = try TempDirectory()
        let stateURL = directory.url.appending(path: "state.json")
        let rule = TidyRule(
            id: RuleID("custom.invoices"),
            name: "Invoices",
            destinationSubpath: "Finance",
            condition: .nameContains("invoice")
        )
        try await AppStateStore(directory: directory.url).update { $0.customRules = [rule] }
        try rewriteSchemaVersion(of: stateURL, to: AppState.currentSchemaVersion - 1)

        let store = try AppStateStore(directory: directory.url)

        // Age is not damage: treating it as damage discards every rule and
        // folder grant the user has built up.
        #expect(await store.currentState().customRules.first?.id == rule.id)
        #expect(await store.damagedStateFile == nil)
        // And it is written back at the current number, so it migrates once.
        #expect(try schemaVersion(of: stateURL) == AppState.currentSchemaVersion)
        #expect(await store.currentState().schemaVersion == AppState.currentSchemaVersion)
    }
}


/// The default macOS volume format is case-insensitive, and the store compared
/// remembered paths byte for byte — so one directory could become two remembered
/// folders, each with its own id, profile and watch.
@Suite("AppStateStore — one folder, however it is spelled")
struct FolderIdentityTests {
    @Test("Opening the same folder under a different case updates it, not duplicates it")
    func caseDoesNotMakeASecondFolder() async throws {
        let directory = try TempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let first = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("one".utf8),
            now: now
        )
        let second = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/downloads"),
            bookmark: Data("two".utf8),
            now: now.addingTimeInterval(60)
        )

        #expect(first.id == second.id)
        #expect(await store.currentState().folders.count == 1)
        // And it is the newer grant that is kept.
        #expect(await store.bookmark(for: first.id) == Data("two".utf8))
    }

    @Test("Two genuinely different folders are still two")
    func differentFoldersStayApart() async throws {
        let directory = try TempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        _ = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data("one".utf8),
            now: now
        )
        _ = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Desktop"),
            bookmark: Data("two".utf8),
            now: now
        )

        #expect(await store.currentState().folders.count == 2)
    }
}

@Suite("AppStateStore — free tidies")
struct FreeTidyTests {
    @Test("A free tidy used is remembered across launches")
    func recordedTidiesPersist() async throws {
        let directory = try TempDirectory()
        let tidy = UUID()
        try await AppStateStore(directory: directory.url).recordFreeTidy(tidy)

        let reopened = try AppStateStore(directory: directory.url)

        #expect(await reopened.currentState().freeTidiesUsed == [tidy])
    }

    @Test("One tidy counts once, and gives back only what it used")
    func recordingAndReturningAreIdempotent() async throws {
        let directory = try TempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let first = UUID()
        let second = UUID()

        try await store.recordFreeTidy(first)
        try await store.recordFreeTidy(first)
        try await store.recordFreeTidy(second)
        try await store.returnFreeTidy(first)
        try await store.returnFreeTidy(first)
        try await store.returnFreeTidy(UUID())

        #expect(await store.currentState().freeTidiesUsed == [second])
    }

    @Test("State written before free tidies were counted still loads, with none used")
    func olderStateHasNoneUsed() async throws {
        let directory = try TempDirectory()
        let stateURL = directory.url.appending(path: "state.json")
        try await AppStateStore(directory: directory.url).update { $0.customRules = [] }
        let written = try String(contentsOf: stateURL, encoding: .utf8)
        #expect(!written.contains("storedFreeTidies"))

        let store = try AppStateStore(directory: directory.url)

        #expect(await store.currentState().freeTidiesUsed.isEmpty)
        #expect(await store.damagedStateFile == nil)
    }
}
