import Foundation
import Testing
import TidyApplication
import TidyDomain
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI
@testable import TidyFolder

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
        try await store.setOptions(options)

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

        try await store.setExclusions(ExclusionPolicy(skipsHiddenFiles: false))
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
    @Test("The list goes back as shipped; a folder's own rules stay")
    func restoresGlobalRulesOnly() async throws {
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
        try await store.addCustomRule(own)
        try await store.deleteCustomRule(id: ExampleRules.invoices.id)
        try await store.addFolderRule(own, to: folder.id)
        try await store.setCustomRuleEnabled(false, id: KindRules.images.id)
        try await store.setCustomRuleOrder([own.id])

        try await store.resetRulesToShipped()

        let restored = await store.snapshot()
        #expect(restored.customRules == ShippedRules.all)
        #expect(await store.folderRules(for: folder.id) == [own])
    }

    @Test("An order is stored, and a rule it did not know of keeps its place at the end")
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
        #expect(arranged.map(\.id.rawValue) == ["b", "a", "added-since"])
    }
}

@Suite("AppSettingsStore — a folder's changes to the main list")
struct FolderRuleSettingTests {
    private func makeStore(_ directory: URL) async throws -> (AppSettingsStore, AppStateStore, FolderID) {
        let state = try AppStateStore(directory: directory)
        let store = await AppSettingsStore(
            state: state,
            loginItem: LoginItemService(backend: QuietLoginItem()),
            reminders: ReminderScheduler(backend: QuietReminders()),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            accessGate: AccessGateSpy()
        )
        let folder = try await state.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"),
            bookmark: Data(),
            now: Date(timeIntervalSince1970: 0)
        )
        return (store, state, folder.id)
    }

    @Test("Switching a rule off stores no folder, so the folder keeps following the list")
    func switchingOffStoresNoFolder() async throws {
        let directory = try TemporaryDirectory()
        let (store, state, folder) = try await makeStore(directory.url)

        try await store.setFolderRuleSetting(
            RuleSetting(id: KindRules.pdfs.id, name: "PDFs", isEnabled: false, destinationSubpath: "PDFs"),
            for: folder
        )

        let override = await state.profile(for: folder).ruleOverrides.first
        #expect(override?.isEnabled == false)
        #expect(override?.destinationSubpath == nil)
    }

    @Test("A folder's own rules are stored in the order asked for")
    func folderRuleOrder() async throws {
        let directory = try TemporaryDirectory()
        let (store, state, folder) = try await makeStore(directory.url)
        func rule(_ id: String) -> TidyRule {
            TidyRule(id: RuleID(id), name: id, destinationSubpath: id, condition: .nameContains(id))
        }
        try await store.addFolderRule(rule("a"), to: folder)
        try await store.addFolderRule(rule("b"), to: folder)

        try await store.setFolderRuleOrder([RuleID("b"), RuleID("a")], for: folder)

        #expect(await state.profile(for: folder).customRules.map(\.id.rawValue) == ["b", "a"])
    }

    @Test("A rule added first is first, in the main list and among a folder's own")
    func addedFirst() async throws {
        let directory = try TemporaryDirectory()
        let (store, state, folder) = try await makeStore(directory.url)
        func rule(_ id: String) -> TidyRule {
            TidyRule(id: RuleID(id), name: id, destinationSubpath: id, condition: .nameContains(id))
        }
        try await store.addFolderRule(rule("a"), to: folder)

        try await store.addFolderRule(rule("b"), to: folder, at: .first)
        try await store.addCustomRule(rule("c"), at: .first)
        try await store.addCustomRule(rule("d"))

        #expect(await state.profile(for: folder).customRules.map(\.id.rawValue) == ["b", "a"])
        let list = await state.currentState().customRules.map(\.id.rawValue)
        #expect(list.first == "c")
        #expect(list.last == "d")
    }

    @Test("A change that leaves nothing different is no change at all")
    func noDifferenceNoOverride() async throws {
        let directory = try TemporaryDirectory()
        let (store, state, folder) = try await makeStore(directory.url)

        try await store.setFolderRuleSetting(
            RuleSetting(id: KindRules.pdfs.id, name: "PDFs", isEnabled: true, destinationSubpath: "PDFs"),
            for: folder
        )

        #expect(await state.profile(for: folder).ruleOverrides.isEmpty)
    }
}

/// Mints a fixed blob and says every folder is the one directory, as a folder
/// renamed since it was last handed over is.
private struct OneDirectoryBookmarks: BookmarkMaking {
    let identity: String

    func makeBookmark(for url: URL, origin: FolderOrigin) async throws -> Data { Data(url.path.utf8) }
    func setAside(_ url: URL, origin: FolderOrigin) {}
    func identity(of url: URL, origin: FolderOrigin) -> String? { identity }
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
            .appending(path: "TidyFolderSettings-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager().createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager().removeItem(at: url)
    }
}
