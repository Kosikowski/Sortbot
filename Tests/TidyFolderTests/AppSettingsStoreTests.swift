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
    @Test("The global rules and categories go back; a folder's own rules stay")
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
        try await store.setCategory(
            CategorySetting(
                id: BuiltInCategories.images.id,
                name: "Images",
                isEnabled: false,
                destinationSubpath: "Pictures"
            )
        )
        try await store.arrangeCustomRules(before: [], after: [own.id])

        try await store.resetRulesToShipped()

        let restored = await store.snapshot()
        #expect(restored.customRules == ExampleRules.all)
        #expect(restored.categories.map(\.id) == BuiltInCategories.defaultRules.map(\.id))
        #expect(restored.categories.allSatisfy { $0.isEnabled })
        #expect(
            restored.categories.map(\.destinationSubpath)
                == BuiltInCategories.defaultRules.map(\.destinationSubpath)
        )
        #expect(await store.folderRules(for: folder.id) == [own])
    }

    @Test("An arrangement sets each rule's order and its side of the built-in rules")
    func arrangementIsStored() async throws {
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

        try await store.arrangeCustomRules(before: [RuleID("b")], after: [RuleID("a")])

        let arranged = await state.currentState().customRules
        #expect(arranged.map(\.id.rawValue) == ["b", "a", "added-since"])
        #expect(arranged.map(\.placement) == [.beforeBuiltIns, .afterBuiltIns, .beforeBuiltIns])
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
