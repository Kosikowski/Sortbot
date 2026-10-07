import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyPersistence

/// A real directory, removed when the test finishes — permissions put back
/// first, so a test that locked it can still be cleaned up after.
private final class StateTempDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "TidyPersistence-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    var stateFile: URL { url.appending(path: "state.json") }

    func damagedCopies() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).filter { $0.contains("damaged") }
    }

    func lock() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: url.path)
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try? FileManager.default.removeItem(at: url)
    }
}

private enum StateSample {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let watch = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3600, learnedExceptions: ["keep.pdf"])
    static let schedule = TidySchedule(isEnabled: true, cadence: .daily, hour: 9, minute: 30)

    static func folder(_ name: String, id: FolderID = FolderID(), profile: FolderProfile = .empty) -> RememberedFolder {
        RememberedFolder(
            id: id,
            bookmark: Data(name.utf8),
            lastKnownPath: "/Users/tester/\(name)",
            displayName: name,
            lastUsedAt: now,
            profile: profile
        )
    }

    /// A version-1 state file with the given `folders` array, as the first
    /// build wrote it.
    static func stateFile(schemaVersion: Int = 1, folders: String = "[]", extra: String = "") -> Data {
        Data("""
        {"schemaVersion": \(schemaVersion), "options": {"includesSubfolders": false, \
        "movesFolders": false, "removesEmptiedFolders": false, \
        "defaultConflictResolution": "keepBoth", "datalessPolicy": "skip", \
        "destinationPrefix": ""}, "exclusions": {"ignoredRelativePaths": [], \
        "ignoredNameGlobs": [], "skipsHiddenFiles": true, "skipsSymbolicLinks": true}, \
        "customRules": [], "folders": \(folders)\(extra)}
        """.utf8)
    }
}

@Suite("Folder profiles — watching and reminders")
struct FolderProfileSettingsTests {
    @Test("Switching watching or a reminder on makes a profile worth keeping, and off again empties it")
    func watchAndScheduleCountTowardsAProfile() {
        var profile = FolderProfile()

        profile.watchPolicy = StateSample.watch
        #expect(!profile.isEmpty)
        #expect(profile.storedWatchPolicy == StateSample.watch)

        profile.watchPolicy = .disabled
        #expect(profile.storedWatchPolicy == nil)
        #expect(profile.isEmpty)

        profile.schedule = StateSample.schedule
        #expect(!profile.isEmpty)
        #expect(profile.storedSchedule == StateSample.schedule)

        profile.schedule = .disabled
        #expect(profile.storedSchedule == nil)
        #expect(profile.isEmpty)
    }

    @Test("A watch switched off with a grace period of its own is still stored")
    func disabledButCustomisedWatchIsKept() {
        var profile = FolderProfile()
        let paused = WatchPolicy(isEnabled: false, gracePeriodSeconds: 3600)

        profile.watchPolicy = paused

        #expect(profile.storedWatchPolicy == paused)
        #expect(!profile.isEmpty)
    }

    @Test("A folder's own destination alone makes its profile worth keeping")
    func destinationAloneIsNotEmpty() {
        let profile = FolderProfile(destination: .inPlace)

        // In place here means "not wherever the global setting says", which is
        // different from having no destination of its own.
        #expect(!profile.isEmpty)
    }

    @Test("Watching, a reminder and a destination all survive a relaunch")
    func settingsSurviveRelaunch() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let archive = FolderID()
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: StateSample.now
        )
        try await store.updateProfile(for: folder.id) {
            $0.watchPolicy = StateSample.watch
            $0.schedule = StateSample.schedule
            $0.destination = .folder(id: archive, isDated: true)
        }

        let profile = await (try AppStateStore(directory: directory.url)).profile(for: folder.id)

        #expect(profile.watchPolicy == StateSample.watch)
        #expect(profile.schedule == StateSample.schedule)
        #expect(profile.destination == .folder(id: archive, isDated: true))
    }

    @Test("Only folders with watching on are watched, and only those with a reminder are reminded")
    func watchedAndScheduledFolders() {
        var watchedProfile = FolderProfile()
        watchedProfile.watchPolicy = StateSample.watch
        var scheduledProfile = FolderProfile()
        scheduledProfile.schedule = StateSample.schedule
        var pausedProfile = FolderProfile()
        pausedProfile.watchPolicy = WatchPolicy(isEnabled: false, gracePeriodSeconds: 60)
        pausedProfile.schedule = TidySchedule(isEnabled: false, cadence: .daily)
        let state = AppState(folders: [
            StateSample.folder("Plain"),
            StateSample.folder("Watched", profile: watchedProfile),
            StateSample.folder("Scheduled", profile: scheduledProfile),
            StateSample.folder("Paused", profile: pausedProfile),
        ])

        #expect(state.watchedFolders.map(\.displayName) == ["Watched"])
        #expect(state.scheduledFolders.map(\.displayName) == ["Scheduled"])
    }
}

@Suite("AppState — where a folder's tidies file")
struct FolderDestinationTests {
    @Test("A folder with a destination of its own files there, whatever the global setting")
    func ownDestinationWins() {
        let archive = FolderID()
        let elsewhere = FolderID()
        let folder = StateSample.folder("Downloads", profile: FolderProfile(destination: .inPlace))
        let state = AppState(folders: [folder], destination: .folder(id: archive, isDated: false))
        let other = StateSample.folder("Desktop", profile: FolderProfile(
            destination: .folder(id: elsewhere, isDated: true)
        ))
        let withOther = AppState(folders: [folder, other])

        #expect(state.destination(forFolder: folder.id) == .inPlace)
        #expect(withOther.destination(forFolder: other.id) == .folder(id: elsewhere, isDated: true))
    }

    @Test("A folder with none of its own follows the global setting, as does no folder at all")
    func fallsBackToTheGlobalSetting() {
        let archive = FolderID()
        let folder = StateSample.folder("Downloads")
        let state = AppState(folders: [folder], destination: .folder(id: archive, isDated: true))

        #expect(state.destination(forFolder: folder.id) == .folder(id: archive, isDated: true))
        #expect(state.destination(forFolder: nil) == .folder(id: archive, isDated: true))
        #expect(state.destination(forFolder: FolderID()) == .folder(id: archive, isDated: true))
    }

    @Test("Filing in place is stored as nothing at all, so a later default is followed")
    func inPlaceIsNotStored() {
        var state = AppState(destination: .folder(id: FolderID(), isDated: false))

        state.destination = .inPlace

        #expect(state.storedDestination == nil)
    }
}

@Suite("AppState — which rules a folder uses")
struct RuleScopeResolutionEdgeTests {
    private func rule(_ id: String, scope: RuleScope = .allFolders) -> TidyRule {
        TidyRule(
            id: RuleID(id),
            name: id,
            destinationSubpath: id,
            condition: .pathExtensionIn(["pdf"]),
            scope: scope
        )
    }

    @Test("A folder the state has never heard of sees only the rules for every folder")
    func unknownFolderSeesOnlyRulesForEveryFolder() {
        let known = FolderID()
        let state = AppState(
            customRules: [rule("scoped", scope: .folders([known])), rule("everywhere")],
            folders: [StateSample.folder("Downloads", id: known)]
        )

        #expect(state.ruleSet(forFolder: FolderID()).custom.map(\.id.rawValue) == ["everywhere"])
        #expect(state.ruleSet(forFolder: nil).custom.map(\.id.rawValue) == ["everywhere"])
    }

    @Test("A folder the state has never heard of is never swept")
    func unknownFolderIsNotSwept() {
        let swept = StateSample.folder("Desktop", profile: FolderProfile(archivesInsteadOfSorting: true))
        let state = AppState(customRules: [rule("everywhere")], folders: [swept])

        #expect(state.ruleSet(forFolder: swept.id).custom.first?.id == KindRules.desktopArchive().id)
        #expect(!state.ruleSet(forFolder: FolderID()).custom.contains { $0.id == KindRules.desktopArchive().id })
    }

    @Test("Each folder's set keeps the list's order, whichever rules it leaves out")
    func orderIsTheListsForEveryFolder() {
        let one = FolderID()
        let two = FolderID()
        let state = AppState(
            customRules: [
                rule("a", scope: .folders([two])),
                rule("b"),
                rule("c", scope: .folders([one, two])),
                rule("d", scope: .folders([one]))
            ],
            folders: [StateSample.folder("One", id: one), StateSample.folder("Two", id: two)]
        )

        #expect(state.ruleSet(forFolder: one).custom.map(\.id.rawValue) == ["b", "c", "d"])
        #expect(state.ruleSet(forFolder: two).custom.map(\.id.rawValue) == ["a", "b", "c"])
    }

    @Test("The folders a scope can name are exactly the ones remembered")
    func rememberedFolderIDs() {
        let one = StateSample.folder("One")
        let two = StateSample.folder("Two")

        #expect(AppState(folders: [one, two]).rememberedFolderIDs == [one.id, two.id])
        #expect(AppState().rememberedFolderIDs.isEmpty)
    }

    @Test("Folding duplicates points every rule at the folder kept, once")
    func reassigningScopes() {
        let kept = FolderID()
        let gone = FolderID()
        let other = FolderID()
        var state = AppState(customRules: [
            rule("gone", scope: .folders([gone])),
            rule("both", scope: .folders([gone, kept])),
            rule("other", scope: .folders([other])),
            rule("everywhere")
        ])

        state.reassigningRuleScopes(from: [gone], to: kept)

        #expect(state.customRules.map(\.scope) == [
            .folders([kept]),
            .folders([kept]),
            .folders([other]),
            .allFolders
        ])
    }

    @Test("A profile that only sweeps is not empty, and one that stops is")
    func sweepCountsTowardsAProfile() {
        var profile = FolderProfile()
        #expect(profile.isEmpty)

        profile.archivesInsteadOfSorting = true
        #expect(!profile.isEmpty)
        #expect(profile.storedArchivesInsteadOfSorting == true)

        profile.archivesInsteadOfSorting = false
        #expect(profile.isEmpty)
        #expect(profile.storedArchivesInsteadOfSorting == nil)
    }
}

@Suite("AppState — chips")
struct ChipEdgeTests {
    @Test(
        "Chips are every folder up to the cap, most recent first",
        arguments: [0, 1, AppStateStore.maximumRecentChips, AppStateStore.maximumRecentChips + 1]
    )
    func chipsUpToTheCap(count: Int) {
        let folders = (0 ..< count).map { index in
            RememberedFolder(
                bookmark: Data(),
                lastKnownPath: "/Users/tester/F\(index)",
                displayName: "F\(index)",
                lastUsedAt: StateSample.now.addingTimeInterval(Double(index))
            )
        }
        let state = AppState(folders: folders)

        let expected = (0 ..< count).reversed().prefix(AppStateStore.maximumRecentChips).map { "F\($0)" }
        #expect(state.chipFolders.map(\.displayName) == expected)
    }
}

@Suite("AppStateStore — remembering folders at the edges")
struct RememberEdgeTests {
    @Test(
        "One directory is one folder however its path is spelled",
        arguments: [
            ("/Users/tester/Caf\u{E9}", "/Users/tester/Cafe\u{301}"),
            ("/Users/tester/\u{C9}t\u{E9}", "/Users/tester/\u{E9}t\u{E9}"),
            ("/Users/tester/Downloads", "/Users/tester/Downloads/"),
            ("/Users/tester/Downloads", "/Users/tester/Inbox/../Downloads"),
            ("/Users/tester/Downloads", "/Users/tester/./Downloads"),
        ]
    )
    func spellingsOfOnePath(first: String, second: String) async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)

        let one = try await store.remember(url: URL(fileURLWithPath: first), bookmark: Data("1".utf8), now: StateSample.now)
        let two = try await store.remember(url: URL(fileURLWithPath: second), bookmark: Data("2".utf8), now: StateSample.now)

        #expect(one.id == two.id)
        #expect(await store.currentState().folders.count == 1)
        #expect(await store.bookmark(for: one.id) == Data("2".utf8))
    }

    @Test("A folder handed over again without an identity keeps the one it had")
    func identityIsNotForgotten() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let first = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(),
            identity: "volume:42", now: StateSample.now
        )

        let again = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: StateSample.now
        )

        #expect(again.id == first.id)
        #expect(again.identity == "volume:42")
    }

    @Test("A folder handed over again is no longer flagged unreachable, and counts as just used")
    func rememberingClearsTheLostFlag() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let url = URL(fileURLWithPath: "/Users/tester/Downloads")
        let folder = try await store.remember(url: url, bookmark: Data(), now: StateSample.now)
        try await store.markAccessLost(id: folder.id)

        let later = StateSample.now.addingTimeInterval(3600)
        let again = try await store.remember(url: url, bookmark: Data("new".utf8), now: later)

        #expect(again.hasLostAccess == false)
        #expect(again.lastUsedAt == later)
    }

    @Test("A folder's name in any script survives a relaunch exactly as spelled")
    func unicodeNameSurvivesRelaunch() async throws {
        let directory = try StateTempDirectory()
        let name = "Zdje\u{328}cia 📷 e\u{301}te\u{301}"
        let folder = try await AppStateStore(directory: directory.url).remember(
            url: URL(fileURLWithPath: "/Users/tester/\(name)"), bookmark: Data("b".utf8), now: StateSample.now
        )

        let reopened = await (try AppStateStore(directory: directory.url)).currentState().folders.first

        #expect(reopened?.id == folder.id)
        #expect(Array(reopened?.displayName.unicodeScalars ?? "".unicodeScalars) == Array(name.unicodeScalars))
    }

    @Test("A folder remembered by a build before identities and profiles still loads, with neither")
    func olderFolderEntryLoads() async throws {
        let directory = try StateTempDirectory()
        let id = UUID()
        try StateSample.stateFile(folders: """
        [{"id": {"rawValue": "\(id)"}, "bookmark": "Ym9va21hcms=", "lastKnownPath": "/Users/tester/Downloads", \
        "displayName": "Downloads", "lastUsedAt": "2027-01-15T08:00:00Z", "hasLostAccess": false}]
        """).write(to: directory.stateFile)

        let store = try AppStateStore(directory: directory.url)

        let folder = try #require(await store.currentState().folders.first)
        #expect(folder.id == FolderID(rawValue: id))
        #expect(folder.bookmark == Data("bookmark".utf8))
        #expect(folder.identity == nil)
        #expect(folder.profile.isEmpty)
        #expect(await store.damagedStateFile == nil)
    }
}

@Suite("AppStateStore — changes that find nothing to change")
struct AppStateNoOpTests {
    @Test("Changes addressed to a folder that is not remembered add nothing")
    func unknownFolderChangesAreIgnored() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let known = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data("b".utf8), now: StateSample.now
        )
        let stranger = FolderID()

        try await store.setBookmark(Data("x".utf8), for: stranger)
        try await store.markAccessLost(id: stranger)
        try await store.markResolved(id: stranger, at: "/Users/tester/Elsewhere")
        try await store.forgetFolder(id: stranger)

        let folders = await store.currentState().folders
        #expect(folders == [known])
        #expect(await store.bookmark(for: stranger) == nil)
        #expect(await store.profile(for: stranger).isEmpty)
    }

    @Test("A resolve that knows no path clears the flag and keeps the path it had")
    func emptyPathKeepsTheRememberedOne() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let folder = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: StateSample.now
        )
        try await store.markAccessLost(id: folder.id)

        try await store.markResolved(id: folder.id, at: "")

        let resolved = await store.currentState().folders.first
        #expect(resolved?.hasLostAccess == false)
        #expect(resolved?.lastKnownPath == "/Users/tester/Downloads")
        #expect(resolved?.displayName == "Downloads")
    }
}

@Suite("AppStateStore — saves it cannot make")
struct AppStateUnwritableTests {
    @Test("A free tidy that could not be written down is not counted either")
    func freeTidyIsNotCountedWhenUnsaved() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let kept = UUID()
        try await store.recordFreeTidy(kept)
        try directory.lock()

        await #expect(throws: (any Error).self) {
            try await store.recordFreeTidy(UUID())
        }
        await #expect(throws: (any Error).self) {
            try await store.returnFreeTidy(kept)
        }

        #expect(await store.currentState().freeTidiesUsed == [kept])
    }

    @Test("Remembering a folder that could not be written down remembers nothing")
    func rememberIsNotKeptWhenUnsaved() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        try directory.lock()

        await #expect(throws: (any Error).self) {
            try await store.remember(url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: StateSample.now)
        }

        #expect(await store.currentState().folders.isEmpty)
    }

    @Test("A first run in a folder it cannot write to still opens, and writes nothing until asked")
    func firstRunWritesNothing() async throws {
        let directory = try StateTempDirectory()
        try directory.lock()

        let store = try AppStateStore(directory: directory.url)

        #expect(await store.currentState().customRules.map(\.id) == ShippedRules.all.map(\.id))
        #expect(!FileManager.default.fileExists(atPath: directory.stateFile.path))
    }

    @Test("An older state file that cannot be written back at this version's number is not opened")
    func olderStateThatCannotBeRestampedIsRefused() throws {
        let directory = try StateTempDirectory()
        let written = StateSample.stateFile(schemaVersion: AppState.currentSchemaVersion - 1)
        try written.write(to: directory.stateFile)
        try directory.lock()

        #expect(throws: (any Error).self) {
            _ = try AppStateStore(directory: directory.url)
        }

        #expect(try Data(contentsOf: directory.stateFile) == written)
    }

    @Test("Changes made at the same moment are all kept")
    func concurrentUpdatesAreAllKept() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let tidies = (0 ..< 40).map { _ in UUID() }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for tidy in tidies {
                group.addTask { try await store.recordFreeTidy(tidy) }
            }
            try await group.waitForAll()
        }

        #expect(await (try AppStateStore(directory: directory.url)).currentState().freeTidiesUsed == Set(tidies))
    }
}

@Suite("AppStateStore — a state file from somewhere else")
struct ForeignStateFileTests {
    @Test("A state file written by a newer version is refused and left byte for byte as it was")
    func newerStateIsUntouched() throws {
        let directory = try StateTempDirectory()
        let future = AppState.currentSchemaVersion + 1
        let written = StateSample.stateFile(schemaVersion: future)
        try written.write(to: directory.stateFile)

        #expect(throws: RecordStoreError.unsupportedSchema(found: future, supported: AppState.currentSchemaVersion)) {
            _ = try AppStateStore(directory: directory.url)
        }

        #expect(try Data(contentsOf: directory.stateFile) == written)
        #expect(try directory.damagedCopies().isEmpty)
    }

    /// The case the number alone can catch: a newer build's file in a shape
    /// this one cannot decode. Decoded first, it failed, and a failed decode is
    /// how damage is recognised — so the newer build's folders, grants and
    /// rules were set aside and the older one started from nothing.
    @Test("A newer state file this version cannot even decode is refused by number, not set aside")
    func newerUndecodableStateIsUntouched() throws {
        let directory = try StateTempDirectory()
        let future = AppState.currentSchemaVersion + 1
        let written = Data(#"{"schemaVersion": \#(future), "customRules": [{"shape": "from the future"}], "folders": 7}"#.utf8)
        try written.write(to: directory.stateFile)

        #expect(throws: RecordStoreError.unsupportedSchema(found: future, supported: AppState.currentSchemaVersion)) {
            _ = try AppStateStore(directory: directory.url)
        }

        #expect(try Data(contentsOf: directory.stateFile) == written)
        #expect(try directory.damagedCopies().isEmpty)
    }

    @Test("A file of this version's number that will not decode is still damage, set aside")
    func currentUndecodableStateIsDamage() throws {
        let directory = try StateTempDirectory()
        let written = Data(#"{"schemaVersion": \#(AppState.currentSchemaVersion), "folders": 7}"#.utf8)
        try written.write(to: directory.stateFile)

        _ = try AppStateStore(directory: directory.url)

        #expect(try directory.damagedCopies().count == 1)
    }

    @Test("A folder sitting where the state file belongs is set aside like a damaged file")
    func folderInPlaceOfTheStateFile() async throws {
        let directory = try StateTempDirectory()
        try FileManager.default.createDirectory(at: directory.stateFile, withIntermediateDirectories: false)
        try Data("keep me".utf8).write(to: directory.stateFile.appending(path: "inside.txt"))

        let store = try AppStateStore(directory: directory.url)
        try await store.update { $0.options.includesSubfolders = true }

        let preserved = try #require(await store.damagedStateFile)
        #expect(try Data(contentsOf: preserved.appending(path: "inside.txt")) == Data("keep me".utf8))
        #expect(await (try AppStateStore(directory: directory.url)).currentState().options.includesSubfolders)
    }

    @Test("A state file with no permission to read it is set aside, not written over")
    func unreadableStateFileIsPreserved() async throws {
        let directory = try StateTempDirectory()
        let written = StateSample.stateFile()
        try written.write(to: directory.stateFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: directory.stateFile.path)

        let store = try AppStateStore(directory: directory.url)

        let preserved = try #require(await store.damagedStateFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: preserved.path)
        #expect(try Data(contentsOf: preserved) == written)
        #expect(await store.currentState().customRules.map(\.id) == KindRules.editableRules.map(\.id))
    }

    @Test("A state file at this version with a key it does not know is read, not taken for damage")
    func unknownKeyIsReadPast() async throws {
        let directory = try StateTempDirectory()
        try StateSample.stateFile(
            schemaVersion: AppState.currentSchemaVersion,
            extra: ", \"addedLater\": {\"x\": 1}"
        ).write(to: directory.stateFile)

        let store = try AppStateStore(directory: directory.url)
        try await store.update { $0.options.movesFolders = true }

        #expect(await store.damagedStateFile == nil)
        #expect(await (try AppStateStore(directory: directory.url)).currentState().options.movesFolders)
    }
}

@Suite("AppStateStore — telling others that something changed")
struct StateChangeTests {
    @Test("Every change written is announced, to every listener")
    func announcesWrites() async throws {
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        var first = store.changes().makeAsyncIterator()
        var second = store.changes().makeAsyncIterator()

        try await store.update { $0.options.includesSubfolders = true }

        #expect(await first.next() != nil)
        #expect(await second.next() != nil)
    }

    @Test("A change that throws saves nothing, keeps nothing, and announces nothing")
    func throwingChangeLeavesStateAlone() async throws {
        struct Refused: Error {}
        let directory = try StateTempDirectory()
        let store = try AppStateStore(directory: directory.url)
        let before = await store.currentState()
        let changes = store.changes()

        await #expect(throws: Refused.self) {
            try await store.update { state in
                state.options.includesSubfolders = true
                throw Refused()
            }
        }

        #expect(await store.currentState().options == before.options)
        #expect(await (try AppStateStore(directory: directory.url)).currentState().options == before.options)
        // Nothing waiting: a write after this is the first thing heard.
        try await store.update { $0.options.movesFolders = true }
        var iterator = changes.makeAsyncIterator()
        #expect(await iterator.next() != nil)
        #expect(await store.currentState().options.movesFolders)
    }
}
