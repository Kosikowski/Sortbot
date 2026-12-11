import Foundation
import Testing
import TidyApplication
import TidyDomain
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI
import TidyWorkflow
@testable import Sortbot

/// A login item that answers instantly, so these tests measure the settings
/// store rather than launchd.
private struct QuietLoginItem: LoginItemBackend {
    var currentStatus: LoginItemStatus { .notRegistered }
    func register() throws {}
    func unregister() throws {}
}

/// A notification centre that grants nothing and is never asked twice.
private struct QuietReminders: ReminderBackend {
    func currentAuthorization() async -> ReminderAuthorization { .denied }
    func requestAuthorization() async -> ReminderAuthorization { .denied }
    func replaceScheduled(
        _ reminders: [Reminder]
    ) async -> ReminderSchedulingOutcome { ReminderSchedulingOutcome() }
    func cancelAll() async {}
    func withdrawPending() async {}
}

/// Records when the watch re-read started and finished, and can be told to take
/// its time — which is what a re-scan of a large watched folder does.
private actor WatchNotifierSpy {
    private(set) var started = 0
    private(set) var finished = 0
    private var gate: CheckedContinuation<Void, Never>?

    /// Blocks until `release()`, standing in for the re-scan.
    func notify() async {
        started += 1
        await withCheckedContinuation { continuation in
            gate = continuation
        }
        finished += 1
    }

    func release() {
        gate?.resume()
        gate = nil
    }

    /// Waits for the re-read to have been asked for at all, so a test can tell
    /// "not finished" from "never started".
    func waitUntilStarted() async {
        while started == 0 {
            await Task.yield()
        }
    }
}

@Suite("AppSettingsStore — a settings write does not wait on the watch")
struct AppSettingsStoreTests {
    @MainActor
    private func makeStore(
        directory: URL,
        notifier: WatchNotifierSpy
    ) throws -> (AppSettingsStore, AppStateStore) {
        let state = try AppStateStore(directory: directory)
        let store = AppSettingsStore(
            state: state,
            loginItem: LoginItemService(backend: QuietLoginItem()),
            reminders: ReminderScheduler(backend: QuietReminders()),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            accessGate: AccessGateSpy(),
            onWatchedConfigurationChanged: { await notifier.notify() }
        )
        return (store, state)
    }

    /// The Major this closes. `SettingsViewModel` queues each write behind the
    /// last, so awaiting the re-read put an unbounded wait between two ticks of
    /// a checkbox — and quit is held for tidies, not for settings, so a write
    /// still queued behind a re-scan was lost after the switch had shown it
    /// applied.
    @Test("A change returns once it is on disk, not once every folder has been re-read")
    func writeDoesNotWaitForTheReRead() async throws {
        let directory = try TemporaryDirectory()
        let notifier = WatchNotifierSpy()
        let (store, state) = try await makeStore(directory: directory.url, notifier: notifier)

        var options = TidyOptions.standard
        options.removesEmptiedFolders.toggle()
        try await store.updateOptions { [options] in $0 = options }

        // Back already, with the re-read still in flight.
        await notifier.waitUntilStarted()
        #expect(await notifier.finished == 0)

        // And the change is durable, which is the half that must not be late.
        #expect(await state.currentState().options == options)

        await notifier.release()
    }

    /// The re-read still happens — not waiting for it is not the same as
    /// skipping it, and a folder counted by stale rules is the bug the funnel
    /// exists to prevent.
    @Test("The watch is still told, just not waited for")
    func theReReadStillHappens() async throws {
        let directory = try TemporaryDirectory()
        let notifier = WatchNotifierSpy()
        let (store, _) = try await makeStore(directory: directory.url, notifier: notifier)

        try await store.updateExclusions { $0.skipsHiddenFiles = false }
        await notifier.waitUntilStarted()
        await notifier.release()

        while await notifier.finished == 0 {
            await Task.yield()
        }
        #expect(await notifier.finished == 1)
    }

    /// A write that could not land must not look like one that did, and must
    /// not tell the watch to go and read a change that never happened.
    @Test("A refused write reports, and tells the watch nothing")
    func refusedWriteTellsTheWatchNothing() async throws {
        let directory = try TemporaryDirectory()
        let notifier = WatchNotifierSpy()
        let (store, _) = try await makeStore(directory: directory.url, notifier: notifier)

        await #expect(throws: (any Error).self) {
            // The home folder is one macOS needs left as it is.
            try await store.setDestinationFolder(at: URL(fileURLWithPath: "/Users/tester"))
        }

        #expect(await notifier.started == 0)
    }
}

/// Records how many folders still wanted a reminder each time the reminders
/// were re-applied.
private actor ScheduleSpy {
    private(set) var scheduledCounts: [Int] = []

    func record(_ count: Int) {
        scheduledCounts.append(count)
    }
}

@Suite("AppSettingsStore — reminders follow the folders")
struct AppSettingsStoreReminderTests {
    @MainActor
    @Test("Forgetting a folder takes its reminder with it")
    func forgettingAFolderCancelsItsReminder() async throws {
        let directory = try TemporaryDirectory()
        let state = try AppStateStore(directory: directory.url)
        let spy = ScheduleSpy()
        let store = AppSettingsStore(
            state: state,
            loginItem: LoginItemService(backend: QuietLoginItem()),
            reminders: ReminderScheduler(backend: QuietReminders()),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            accessGate: AccessGateSpy(),
            onSchedulesChanged: {
                await spy.record(await state.currentState().scheduledFolders.count)
            }
        )
        let folder = try await state.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data(),
            now: Date(timeIntervalSince1970: 0)
        )
        try await store.setSchedule(TidySchedule(isEnabled: true), for: folder.id)

        try await store.forgetFolder(id: folder.id)

        #expect(await spy.scheduledCounts == [1, 0])
    }
}

@Suite("AppSettingsStore — restoring the rules the app ships")
struct RestoreDefaultRulesTests {
    @Test("The list goes back as shipped, rules given to folders included; a folder's sweep stays")
    func restoresTheWholeList() async throws {
        let directory = try TemporaryDirectory()
        let state = try AppStateStore(directory: directory.url)
        let store = await AppSettingsStore(
            state: state,
            loginItem: LoginItemService(backend: QuietLoginItem()),
            reminders: ReminderScheduler(backend: QuietReminders()),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            accessGate: AccessGateSpy()
        )
        let own = TidyRule(
            id: RuleID("custom.mine"),
            name: "Mine",
            destinationSubpath: "Mine",
            condition: .nameContains("mine")
        )
        let folder = try await state.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data(),
            now: Date(timeIntervalSince1970: 0)
        )
        var scoped = own
        scoped.scope = .folders([folder.id])
        try await store.addCustomRule(scoped)
        try await store.deleteCustomRule(id: ExampleRules.invoices.id)
        try await store.setRule(KindRules.pdfs.id, appliesTo: folder.id, false)
        try await store.setArchiveSweep(true, for: folder.id)
        try await store.setCustomRuleEnabled(false, id: KindRules.images.id)
        try await store.setCustomRuleOrder([own.id])

        try await store.resetRulesToShipped()

        let restored = await store.snapshot()
        #expect(restored.customRules == ShippedRules.all)
        #expect(restored.customRules.allSatisfy { $0.scope == .allFolders })
        // Where a folder files, and whether it is swept, are the folder's own.
        #expect(restored.folders.first?.archivesInsteadOfSorting == true)
    }

    /// In a first-match list a rule's place is what it does. A rule the
    /// window had not seen used to go to the end, where it claims only what no
    /// other rule wants; it now stays beside the rule it followed.
    @Test("An order is stored, and a rule it did not know of keeps its place beside the rule it followed")
    func orderIsStored() async throws {
        let directory = try TemporaryDirectory()
        let state = try AppStateStore(directory: directory.url)
        let store = await AppSettingsStore(
            state: state,
            loginItem: LoginItemService(backend: QuietLoginItem()),
            reminders: ReminderScheduler(backend: QuietReminders()),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            accessGate: AccessGateSpy()
        )
        func rule(_ id: String) -> TidyRule {
            TidyRule(id: RuleID(id), name: id, destinationSubpath: id, condition: .nameContains(id))
        }
        let rules = [rule("a"), rule("b"), rule("added-since")]
        try await state.update { $0.customRules = rules }

        try await store.setCustomRuleOrder([RuleID("b"), RuleID("a")])

        let arranged = await state.currentState().customRules
        #expect(arranged.map(\.id.rawValue) == ["b", "added-since", "a"])
    }

    /// The case that made it matter: a rule made from the plan is put first,
    /// so it beats the kinds; a Rules tab that had not seen it reordered the
    /// rest, and the new rule went to the bottom and stopped claiming files.
    @Test("A rule put first since the order was read is still first after it")
    func newFirstRuleStaysFirst() async throws {
        func rule(_ id: String) -> TidyRule {
            TidyRule(id: RuleID(id), name: id, destinationSubpath: id, condition: .nameContains(id))
        }
        let ordered = AppSettingsStore.ordered(
            [rule("from-the-plan"), rule("images"), rule("documents"), rule("archives")],
            by: [RuleID("documents"), RuleID("images"), RuleID("archives")]
        )
        #expect(ordered.map(\.id.rawValue) == ["from-the-plan", "documents", "images", "archives"])
    }
}

@Suite("AppSettingsStore — giving rules to folders")
struct RuleScopeStoreTests {
    private struct Fixture {
        let store: AppSettingsStore
        let state: AppStateStore
        let downloads: FolderID
        let desktop: FolderID
        let notifier: WatchCounter
    }

    /// Counts how often the watch is told to read the settings again.
    private actor WatchCounter {
        private(set) var count = 0
        func notify() { count += 1 }
    }

    private func makeFixture(_ directory: URL) async throws -> Fixture {
        let state = try AppStateStore(directory: directory)
        let notifier = WatchCounter()
        let store = await AppSettingsStore(
            state: state,
            loginItem: LoginItemService(backend: QuietLoginItem()),
            reminders: ReminderScheduler(backend: QuietReminders()),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            accessGate: AccessGateSpy(),
            onWatchedConfigurationChanged: { await notifier.notify() }
        )
        let downloads = try await state.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: Date(timeIntervalSince1970: 0)
        )
        let desktop = try await state.remember(
            url: URL(fileURLWithPath: "/Users/tester/Desktop"), bookmark: Data(), now: Date(timeIntervalSince1970: 0)
        )
        return Fixture(store: store, state: state, downloads: downloads.id, desktop: desktop.id, notifier: notifier)
    }

    private func rule(_ id: String, scope: RuleScope = .allFolders) -> TidyRule {
        TidyRule(id: RuleID(id), name: id, destinationSubpath: id, condition: .nameContains(id), scope: scope)
    }

    private func scope(of id: String, in state: AppStateStore) async -> RuleScope? {
        await state.currentState().customRules.first { $0.id == RuleID(id) }?.scope
    }

    @Test("Taking a folder out of a rule for every folder leaves it on every other folder remembered")
    func untickFromEveryFolder() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        try await fixture.state.update { $0.customRules = [self.rule("a")] }

        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.downloads, false)

        #expect(await scope(of: "a", in: fixture.state) == .folders([fixture.desktop]))
        let state = await fixture.state.currentState()
        #expect(state.ruleSet(forFolder: fixture.downloads).custom.isEmpty)
        #expect(state.ruleSet(forFolder: fixture.desktop).custom.map(\.id) == [RuleID("a")])
    }

    @Test("Giving a rule for every folder to one of them changes nothing")
    func tickWhileEveryFolder() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        try await fixture.state.update { $0.customRules = [self.rule("a")] }

        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.downloads, true)

        #expect(await scope(of: "a", in: fixture.state) == .allFolders)
    }

    @Test("Ticking and unticking chosen folders adds and takes away only that folder")
    func tickAndUntickChosen() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        try await fixture.state.update { $0.customRules = [self.rule("a", scope: .folders([]))] }

        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.downloads, true)
        #expect(await scope(of: "a", in: fixture.state) == .folders([fixture.downloads]))

        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.desktop, true)
        #expect(await scope(of: "a", in: fixture.state) == .folders([fixture.downloads, fixture.desktop]))

        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.downloads, false)
        #expect(await scope(of: "a", in: fixture.state) == .folders([fixture.desktop]))

        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.desktop, false)
        #expect(await scope(of: "a", in: fixture.state) == .folders([]))
    }

    @Test("Only the rule asked about changes; the others, and the rule's own fields, stay")
    func onlyTheScopeChanges() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        var paused = rule("a", scope: .folders([fixture.desktop]))
        paused.isEnabled = false
        paused.destinationStyle = .dated(field: .modified, granularity: .month)
        let other = rule("b", scope: .folders([fixture.desktop]))
        try await fixture.state.update { [paused, other] in $0.customRules = [paused, other] }

        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.downloads, true)

        let rules = await fixture.state.currentState().customRules
        var expected = paused
        expected.scope = .folders([fixture.desktop, fixture.downloads])
        #expect(rules == [expected, other])
    }

    @Test("A folder remembered after a rule was taken from another does not pick the rule up")
    func laterFolderIsNotChosen() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        try await fixture.state.update { $0.customRules = [self.rule("a")] }
        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.downloads, false)

        let later = try await fixture.state.remember(
            url: URL(fileURLWithPath: "/Users/tester/Documents"), bookmark: Data(), now: Date(timeIntervalSince1970: 0)
        )

        let state = await fixture.state.currentState()
        #expect(state.ruleSet(forFolder: later.id).custom.isEmpty)
        #expect(await scope(of: "a", in: fixture.state) == .folders([fixture.desktop]))
    }

    @Test("A rule or folder that is not there is said to be gone, and nothing is written")
    func unknownRuleOrFolder() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        try await fixture.state.update { $0.customRules = [self.rule("a", scope: .folders([]))] }
        let store = fixture.store
        let downloads = fixture.downloads
        let stranger = FolderID()

        await #expect(throws: SettingsWriteError.ruleNoLongerExists(RuleID("gone"))) {
            try await store.setRule(RuleID("gone"), appliesTo: downloads, true)
        }
        await #expect(throws: SettingsWriteError.folderNoLongerRemembered(stranger)) {
            try await store.setRule(RuleID("a"), appliesTo: stranger, true)
        }

        #expect(await fixture.state.currentState().customRules.map(\.scope) == [.folders([])])
    }

    @Test("Giving a rule to a folder tells the watch to read the settings again")
    func scopeChangeTellsTheWatch() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        try await fixture.state.update { $0.customRules = [self.rule("a")] }

        try await fixture.store.setRule(RuleID("a"), appliesTo: fixture.downloads, false)
        try await fixture.store.setArchiveSweep(true, for: fixture.downloads)

        while await fixture.notifier.count < 2 { await Task.yield() }
        #expect(await fixture.notifier.count == 2)
    }

    @Test("A sweep is stored on the folder, said in the snapshot, and planned ahead of every rule")
    func sweepIsAFolderSetting() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)

        try await fixture.store.setArchiveSweep(true, for: fixture.downloads)

        let snapshot = await fixture.store.snapshot()
        #expect(snapshot.folders.first { $0.id == fixture.downloads }?.archivesInsteadOfSorting == true)
        #expect(snapshot.folders.first { $0.id == fixture.desktop }?.archivesInsteadOfSorting == false)
        #expect(!snapshot.customRules.contains { $0.id == KindRules.desktopArchive().id })
        let state = await fixture.state.currentState()
        #expect(state.ruleSet(forFolder: fixture.downloads).resolutionOrder.first?.id == KindRules.desktopArchive().id)

        try await fixture.store.setArchiveSweep(false, for: fixture.downloads)
        #expect(await fixture.state.profile(for: fixture.downloads).archivesInsteadOfSorting == false)
    }

    @Test("Deleting a rule given to folders takes it from every one of them")
    func deletingAScopedRule() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        try await fixture.state.update {
            $0.customRules = [self.rule("a", scope: .folders([fixture.downloads, fixture.desktop])), self.rule("b")]
        }

        try await fixture.store.deleteCustomRule(id: RuleID("a"))

        let state = await fixture.state.currentState()
        #expect(state.customRules.map(\.id) == [RuleID("b")])
        #expect(state.ruleSet(forFolder: fixture.downloads).custom.map(\.id) == [RuleID("b")])
        #expect(state.ruleSet(forFolder: fixture.desktop).custom.map(\.id) == [RuleID("b")])
    }

    @Test("Editing a rule given to two folders changes it for both, and it stays one rule")
    func editingASharedRule() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        let shared = rule("a", scope: .folders([fixture.downloads, fixture.desktop]))
        try await fixture.state.update { $0.customRules = [shared] }

        var edited = shared
        edited.destinationSubpath = "Elsewhere"
        try await fixture.store.updateCustomRule(edited)

        let state = await fixture.state.currentState()
        #expect(state.customRules.count == 1)
        #expect(state.ruleSet(forFolder: fixture.downloads).custom.first?.destinationSubpath == "Elsewhere")
        #expect(state.ruleSet(forFolder: fixture.desktop).custom.first?.destinationSubpath == "Elsewhere")
    }

    @Test("A rule added first is first in the list, and one added last is last")
    func addedFirst() async throws {
        let directory = try TemporaryDirectory()
        let fixture = try await makeFixture(directory.url)
        try await fixture.state.update { $0.customRules = [self.rule("a")] }

        try await fixture.store.addCustomRule(rule("b", scope: .folders([fixture.downloads])), at: .first)
        try await fixture.store.addCustomRule(rule("c"))

        let list = await fixture.state.currentState().customRules.map(\.id.rawValue)
        #expect(list == ["b", "a", "c"])
    }
}

/// Mints a fixed blob and says every folder is the one directory, as a folder
/// renamed since it was last handed over is.
private struct OneDirectoryBookmarks: BookmarkMaking {
    let identity: String

    func makeBookmark(for url: URL, origin: FolderOrigin) async throws -> Data { Data(url.path.utf8) }
    func setAside(_ url: URL, origin: FolderOrigin) {}
    func identity(of url: URL, origin: FolderOrigin) -> String? { identity }
    func isFolder(_ url: URL, origin: FolderOrigin) -> Bool { true }
}

@Suite("AppSettingsStore — a destination picked in settings")
struct DestinationPickingTests {
    private func makeStore(_ directory: URL) async throws -> (AppSettingsStore, AppStateStore, FolderID) {
        let state = try AppStateStore(directory: directory)
        let store = await AppSettingsStore(
            state: state,
            loginItem: LoginItemService(backend: QuietLoginItem()),
            reminders: ReminderScheduler(backend: QuietReminders()),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            accessGate: AccessGateSpy(),
            bookmarks: OneDirectoryBookmarks(identity: "volume:1")
        )
        let folder = try await state.remember(
            url: URL(fileURLWithPath: "/Users/tester/Archive"),
            bookmark: Data(),
            identity: "volume:1",
            now: Date(timeIntervalSince1970: 0)
        )
        return (store, state, folder.id)
    }

    @Test("A folder renamed since, picked as the destination, is the folder already remembered")
    func globalDestinationKnowsARenamedFolder() async throws {
        let directory = try TemporaryDirectory()
        let (store, state, archive) = try await makeStore(directory.url)

        try await store.setDestinationFolder(at: URL(fileURLWithPath: "/Users/tester/Old Archive"))

        let current = await state.currentState()
        #expect(current.folders.map(\.id) == [archive])
        #expect(current.folders.first?.lastKnownPath == "/Users/tester/Old Archive")
        #expect(current.destination.folderID == archive)
    }

    @Test("So is one picked as a folder's own destination")
    func folderDestinationKnowsARenamedFolder() async throws {
        let directory = try TemporaryDirectory()
        let (store, state, archive) = try await makeStore(directory.url)
        let downloads = try await state.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data(),
            identity: "volume:2",
            now: Date(timeIntervalSince1970: 0)
        )

        try await store.setFolderDestinationFolder(
            at: URL(fileURLWithPath: "/Users/tester/Old Archive"),
            for: downloads.id
        )

        #expect(await state.currentState().folders.count == 2)
        #expect(await state.profile(for: downloads.id).destination?.folderID == archive)
    }
}

/// A directory that removes itself, so a test writing real state leaves none.
private struct TemporaryDirectory: ~Copyable {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "SortbotSettings-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager().createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager().removeItem(at: url)
    }
}
