import Foundation
import Testing
import TidyDomain
@testable import TidyUI

private final class ProfileStoreSpy: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    var rulesByFolder: [FolderID: [TidyRule]] = [:]
    var failsWrites = false
    private(set) var deletedRules: [RuleID] = []

    func snapshot() async -> SettingsSnapshot {
        SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            categories: [],
            customRules: [],
            folders: [],
            loginItem: .off
        )
    }

    func folderRules(for id: FolderID) async -> [TidyRule] {
        lock.withLock { rulesByFolder[id] ?? [] }
    }

    func addFolderRule(_ rule: TidyRule, to id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { rulesByFolder[id, default: []].append(rule) }
    }

    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            deletedRules.append(ruleID)
            rulesByFolder[id]?.removeAll { $0.id == ruleID }
        }
    }

    var watchPolicies: [FolderID: WatchPolicy] = [:]

    var schedules: [FolderID: TidySchedule] = [:]

    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { schedules[id] = schedule }
    }

    func reminderHint() async -> String? { scriptedReminderHint }
    /// Named apart from the method it answers: a stored property and a method
    /// sharing one name compiles, and then reads as a recursive call.
    var scriptedReminderHint: String?

    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { watchPolicies[id] = policy }
    }
    func setOptions(_ options: TidyOptions) async throws {}
    func setExclusions(_ exclusions: ExclusionPolicy) async throws {}
    func setCategory(_ setting: CategorySetting) async throws {}
    func setCategoryOrder(_ ids: [RuleID]) async throws {}
    func addCustomRule(_ rule: TidyRule) async throws {}
    func deleteCustomRule(id: RuleID) async throws {}
    func forgetFolder(id: FolderID) async throws {}
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState { .off }


    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {}

    func setDestinationInPlace() async throws {}

    func setDestinationFolder(at url: URL) async throws {}

    func setDestinationIsDated(_ isDated: Bool) async throws {}

}

private func summary(_ id: FolderID) -> FolderSummary {
    FolderSummary(
        id: id,
        displayName: "Downloads",
        path: "/Users/tester/Downloads",
        hasLostAccess: false
    )
}

private func rule(_ name: String) -> TidyRule {
    TidyRule(
        id: RuleID("custom.\(name)"),
        name: name,
        destinationSubpath: name,
        condition: .pathExtensionIn(["pdf"])
    )
}

@MainActor
@Suite("FolderProfileViewModel")
struct FolderProfileViewModelTests {
    @Test("A folder with no rules of its own says it uses the global ones")
    func defaultsToGlobal() async {
        let id = FolderID()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: ProfileStoreSpy())

        await viewModel.load()

        #expect(viewModel.usesGlobalRulesOnly)
        #expect(viewModel.summary == "Downloads uses the global rules.")
    }

    @Test("A folder's own rules are listed and described")
    func listsOwnRules() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.rulesByFolder[id] = [rule("Invoices"), rule("Receipts")]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)

        await viewModel.load()

        #expect(viewModel.rules.map(\.name) == ["Invoices", "Receipts"])
        #expect(viewModel.summary.contains("2 rules"))
        #expect(viewModel.summary.contains("take priority"))
    }

    @Test("A single rule is described in the singular")
    func singularSummary() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.rulesByFolder[id] = [rule("Invoices")]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)

        await viewModel.load()

        #expect(viewModel.summary.contains("1 rule"))
    }

    @Test("Deleting a rule removes it and refreshes the list")
    func deleteRule() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.rulesByFolder[id] = [rule("Invoices")]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.load()

        await viewModel.deleteRule(RuleID("custom.Invoices"))

        #expect(store.deletedRules == [RuleID("custom.Invoices")])
        #expect(viewModel.rules.isEmpty)
        #expect(viewModel.usesGlobalRulesOnly)
    }

    @Test("A failed delete is reported rather than silently ignored")
    func deleteFailureIsReported() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.rulesByFolder[id] = [rule("Invoices")]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.load()
        store.failsWrites = true

        await viewModel.deleteRule(RuleID("custom.Invoices"))

        #expect(viewModel.message != nil)
        #expect(viewModel.rules.count == 1)
    }

    @Test("A rule added through this editor lands on the folder, not globally")
    func editorSavesToTheFolder() async throws {
        let id = FolderID()
        let store = ProfileStoreSpy()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        let editor = viewModel.makeRuleEditor()

        var draft = editor.conditions[0]
        draft.kind = .fileKind
        draft.fileKind = .pdf
        editor.update(draft)
        editor.destination = "Finance"

        #expect(await editor.save())

        #expect(store.rulesByFolder[id]?.map(\.destinationSubpath) == ["Finance"])
        // The list refreshes through the editor's completion handler.
        #expect(viewModel.rules.count == 1)
    }

    @Test("The editor states which folder a scoped rule applies to")
    func editorStatesItsScope() {
        let id = FolderID()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: ProfileStoreSpy())

        #expect(viewModel.makeRuleEditor().scopeDescription == "Applies to Downloads only.")
    }

    @Test("A global rule editor says it applies everywhere")
    func globalEditorStatesItsScope() {
        let editor = RuleEditorViewModel(store: ProfileStoreSpy())

        #expect(editor.scopeDescription == "Applies to every folder you tidy.")
    }
}

@MainActor
@Suite("FolderProfileViewModel — watching")
struct FolderProfileWatchTests {
    @Test("Watching is off until the user turns it on")
    func watchingIsOptIn() {
        let viewModel = FolderProfileViewModel(
            folder: summary(FolderID()),
            store: ProfileStoreSpy()
        )

        #expect(!viewModel.watchPolicy.isEnabled)
    }

    @Test("Turning watching on is persisted")
    func enableWatching() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)

        await viewModel.setWatching(true)

        #expect(viewModel.watchPolicy.isEnabled)
        #expect(store.watchPolicies[id]?.isEnabled == true)
    }

    @Test("The grace period is persisted without disturbing anything else")
    func setGracePeriod() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.setWatching(true)

        await viewModel.setGracePeriod(seconds: 6 * 60 * 60)

        #expect(viewModel.watchPolicy.gracePeriodSeconds == 6 * 60 * 60)
        #expect(store.watchPolicies[id]?.isEnabled == true)
    }

    @Test("A failed write leaves the switch showing what is actually stored")
    func failedWriteIsRolledBack() async {
        let store = ProfileStoreSpy()
        store.failsWrites = true
        let viewModel = FolderProfileViewModel(folder: summary(FolderID()), store: store)

        await viewModel.setWatching(true)

        #expect(!viewModel.watchPolicy.isEnabled)
        #expect(viewModel.message != nil)
    }

    @Test("A rescued file can be un-rescued")
    func forgetException() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        var policy = WatchPolicy(isEnabled: true)
        policy.learnException("kept.png")
        let viewModel = FolderProfileViewModel(
            folder: FolderSummary(
                id: id,
                displayName: "Downloads",
                path: "/Users/tester/Downloads",
                hasLostAccess: false,
                watchPolicy: policy
            ),
            store: store
        )

        await viewModel.forgetException("kept.png")

        #expect(viewModel.watchPolicy.learnedExceptions.isEmpty)
        #expect(store.watchPolicies[id]?.learnedExceptions.isEmpty == true)
    }
}

@MainActor
@Suite("FolderProfileViewModel — reminders")
struct FolderProfileScheduleTests {
    @Test("No reminder is set until the user asks for one")
    func remindersAreOptIn() {
        let viewModel = FolderProfileViewModel(
            folder: summary(FolderID()),
            store: ProfileStoreSpy()
        )

        #expect(!viewModel.schedule.isEnabled)
        #expect(viewModel.scheduleDescription == "No reminder set")
    }

    @Test("Turning a reminder on is persisted and described")
    func enableReminder() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)

        await viewModel.setScheduleEnabled(true)

        #expect(viewModel.schedule.isEnabled)
        #expect(store.schedules[id]?.isEnabled == true)
        #expect(viewModel.scheduleDescription.hasPrefix("Every "))
    }

    @Test("Cadence and time are persisted without disturbing each other")
    func changeCadenceAndTime() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.setScheduleEnabled(true)

        await viewModel.setScheduleCadence(.daily)
        await viewModel.setScheduleTime(hour: 8, minute: 0)

        #expect(store.schedules[id]?.cadence == .daily)
        #expect(store.schedules[id]?.hour == 8)
        #expect(store.schedules[id]?.isEnabled == true)
    }

    @Test("A failed write leaves the switch showing what is actually stored")
    func failedWriteIsRolledBack() async {
        let store = ProfileStoreSpy()
        store.failsWrites = true
        let viewModel = FolderProfileViewModel(folder: summary(FolderID()), store: store)

        await viewModel.setScheduleEnabled(true)

        #expect(!viewModel.schedule.isEnabled)
        #expect(viewModel.message != nil)
    }

    @Test("When reminders are blocked the switch explains why")
    func explainsBlockedReminders() async {
        let store = ProfileStoreSpy()
        store.scriptedReminderHint = "Turn on notifications for TidyFolder in System Settings."
        let viewModel = FolderProfileViewModel(folder: summary(FolderID()), store: store)

        await viewModel.load()

        #expect(viewModel.reminderHint?.contains("System Settings") == true)
    }
}

@MainActor
@Suite("FolderProfileViewModel — archive sweep")
struct FolderProfileArchiveTests {
    @Test("Sweeping is off unless the folder asks for it")
    func sweepIsOptIn() async {
        let viewModel = FolderProfileViewModel(
            folder: summary(FolderID()),
            store: ProfileStoreSpy()
        )
        await viewModel.load()

        #expect(!viewModel.hasArchiveSweep)
    }

    @Test("Turning the sweep on adds it as a rule for that folder alone")
    func enableSweep() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)

        await viewModel.setArchiveSweep(true)

        #expect(viewModel.hasArchiveSweep)
        #expect(store.rulesByFolder[id]?.first?.id == RuleID("builtin.desktoparchive"))
    }

    @Test("Turning it off removes it again")
    func disableSweep() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.setArchiveSweep(true)

        await viewModel.setArchiveSweep(false)

        #expect(!viewModel.hasArchiveSweep)
        #expect(store.rulesByFolder[id]?.isEmpty == true)
    }
}
