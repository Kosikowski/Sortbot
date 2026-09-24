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

    /// The login item as the system currently has it, so a test can say
    /// whether the app is already set to open at login.
    var loginItem: LoginItemState = .off
    /// What `setLaunchAtLogin` will report having achieved, which is not always
    /// what was asked: macOS may want the item approved first.
    var loginItemAfterWrite: LoginItemState?
    private(set) var launchAtLoginWrites: [Bool] = []

    func snapshot() async -> SettingsSnapshot {
        SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: [],
            folders: [],
            loginItem: lock.withLock { loginItem }
        )
    }

    func folderRules(for id: FolderID) async -> [TidyRule] {
        lock.withLock { rulesByFolder[id] ?? [] }
    }

    func addFolderRule(_ rule: TidyRule, to id: FolderID, at placement: RulePlacement) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { rulesByFolder[id, default: []].place(rule, placement) }
    }

    func deleteFolderRule(_ ruleID: RuleID, from id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            deletedRules.append(ruleID)
            rulesByFolder[id]?.removeAll { $0.id == ruleID }
        }
    }

    func setFolderRuleOrder(_ ids: [RuleID], for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            let rules = rulesByFolder[id] ?? []
            rulesByFolder[id] = ids.compactMap { wanted in rules.first { $0.id == wanted } }
        }
    }

    /// The main list as it stands globally, and what each folder has taken
    /// over. Modelled rather than stubbed flat, because the whole point of a
    /// folder override is that it layers on top of something.
    var globalRules: [RuleSetting] = []
    private(set) var overridesByFolder: [FolderID: [RuleID: RuleSetting]] = [:]

    func folderRuleSettings(for id: FolderID) async -> [FolderRuleSetting] {
        lock.withLock {
            let overrides = overridesByFolder[id] ?? [:]
            return globalRules.map { global in
                FolderRuleSetting(
                    setting: overrides[global.id] ?? global,
                    isOverridden: overrides[global.id] != nil
                )
            }
        }
    }

    func setFolderRuleSetting(_ setting: RuleSetting, for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { overridesByFolder[id, default: [:]][setting.id] = setting }
    }

    func clearFolderRuleSetting(_ ruleID: RuleID, for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { overridesByFolder[id]?[ruleID] = nil }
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

    /// When set, the first watch-policy write waits for `releaseFirstWrite()`,
    /// standing in for a store write that happens to be slow.
    var holdsFirstWatchWrite = false
    private var watchWriteCount = 0
    let firstWatchWriteEntered = AsyncStream<Void>.makeStream()
    private let firstWatchWriteGate = AsyncStream<Void>.makeStream()

    func releaseFirstWrite() {
        firstWatchWriteGate.continuation.finish()
    }

    func setWatchPolicy(_ policy: WatchPolicy, for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        let isFirst = lock.withLock {
            watchWriteCount += 1
            return watchWriteCount == 1
        }
        if isFirst, holdsFirstWatchWrite {
            firstWatchWriteEntered.continuation.yield(())
            for await _ in firstWatchWriteGate.stream {}
        }
        lock.withLock { watchPolicies[id] = policy }
    }
    func setOptions(_ options: TidyOptions) async throws {}
    func setExclusions(_ exclusions: ExclusionPolicy) async throws {}
    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {}
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {}
    func deleteCustomRule(id: RuleID) async throws {}
    func updateCustomRule(_ rule: TidyRule) async throws {}
    func updateFolderRule(_ rule: TidyRule, in id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            guard let index = rulesByFolder[id]?.firstIndex(where: { $0.id == rule.id }) else { return }
            rulesByFolder[id]?[index] = rule
        }
    }
    func forgetFolder(id: FolderID) async throws {}
    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState {
        if failsWrites { throw Failure.scripted }
        return lock.withLock {
            launchAtLoginWrites.append(isEnabled)
            let achieved = loginItemAfterWrite ?? LoginItemState(isOn: isEnabled)
            loginItem = achieved
            return achieved
        }
    }


    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {}
    func resetRulesToShipped() async throws {}

    func setDestinationInPlace() async throws {}

    func setDestinationFolder(at url: URL) async throws {}

    func setDestinationIsDated(_ isDated: Bool) async throws {}


    // MARK: Where one folder files
    private(set) var folderDestinations: [FolderID: DestinationSetting?] = [:]
    private(set) var folderDestinationURLs: [FolderID: URL] = [:]

    func folderDestination(for id: FolderID) async -> FolderDestination {
        lock.withLock {
            guard let setting = folderDestinations[id] else { return .followingGlobal }
            return FolderDestination(
                setting: setting,
                folderPath: folderDestinationURLs[id]?.path
            )
        }
    }

    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { folderDestinations[id] = .some(setting) }
    }

    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            folderDestinationURLs[id] = url
            let wasDated = (folderDestinations[id] ?? nil)?.isDated ?? false
            folderDestinations[id] = .some(.folder(id: FolderID(), isDated: wasDated))
        }
    }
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

        #expect(viewModel.hasNoOwnRules)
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

    @Test("A folder's own rule can be switched off and kept")
    func ownRuleSwitchesOff() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.rulesByFolder[id] = [rule("Invoices")]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.load()

        await viewModel.setOwnRuleEnabled(false, id: viewModel.rules[0].id)

        #expect(viewModel.rules.map(\.isEnabled) == [false])
        #expect(store.rulesByFolder[id]?.count == 1)
    }

    @Test("A folder's own rules can be put in another order")
    func ownRulesReorder() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.rulesByFolder[id] = [rule("Invoices"), rule("Receipts")]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.load()

        await viewModel.moveOwnRules(fromOffsets: IndexSet(integer: 1), toOffset: 0)

        #expect(viewModel.rules.map(\.name) == ["Receipts", "Invoices"])
        #expect(store.rulesByFolder[id]?.map(\.name) == ["Receipts", "Invoices"])
    }

    @Test("A single rule is described in the singular")
    func singularSummary() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.rulesByFolder[id] = [rule("Invoices")]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)

        await viewModel.load()

        #expect(viewModel.summary.hasSuffix("adds a rule of its own, which takes priority."))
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
        #expect(viewModel.hasNoOwnRules)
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

/// Spec 03 §5.3 asks a folder profile to switch rules of the main list off
/// and give them other folders. `FolderProfile.ruleOverrides` was modelled,
/// persisted, correctly applied by the planner, and *counted in the Folders
/// tab* — with nothing anywhere able to set one, so the count was always zero.
@MainActor
@Suite("FolderProfileViewModel — the main list, for one folder")
struct FolderProfileRuleSettingTests {
    private let images = RuleID("builtin.images")
    private let pdfs = RuleID("builtin.pdfs")

    private func makeViewModel() -> (FolderProfileViewModel, ProfileStoreSpy) {
        let store = ProfileStoreSpy()
        store.globalRules = [
            RuleSetting(id: images, name: "Images", isEnabled: true, destinationSubpath: "Images"),
            RuleSetting(id: pdfs, name: "PDFs", isEnabled: true, destinationSubpath: "PDFs")
        ]
        let id = FolderID()
        return (FolderProfileViewModel(folder: summary(id), store: store), store)
    }

    @Test("A folder starts out following every rule in the main list")
    func startsInherited() async {
        let (viewModel, _) = makeViewModel()

        await viewModel.load()

        #expect(viewModel.ruleSettings.count == 2)
        #expect(viewModel.ruleSettings.allSatisfy { !$0.isOverridden })
        #expect(viewModel.overriddenRuleCount == 0)
    }

    @Test("Switching a rule off here leaves every other folder alone")
    func togglingOverridesOnlyThisFolder() async {
        let (viewModel, store) = makeViewModel()
        await viewModel.load()

        await viewModel.setRuleEnabled(false, id: images)

        let overridden = viewModel.ruleSettings.first { $0.id == self.images }
        #expect(overridden?.setting.isEnabled == false)
        #expect(overridden?.isOverridden == true)
        // The other one is untouched, and still following the global setting.
        #expect(viewModel.ruleSettings.first { $0.id == pdfs }?.isOverridden == false)
        #expect(store.globalRules.allSatisfy { $0.isEnabled })
    }

    @Test("A rule can be pointed somewhere else for this folder alone")
    func destinationOverrideIsSaved() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.load()

        await viewModel.setRuleDestination("Media/Pictures", id: images)

        #expect(viewModel.destination(forRule: images) == "Media/Pictures")
        #expect(viewModel.overriddenRuleCount == 1)
    }

    @Test("A destination that climbs out of the folder is refused, as it is globally")
    func aDestinationThatEscapesIsRefused() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.load()

        await viewModel.setRuleDestination("../Elsewhere", id: images)

        #expect(viewModel.destination(forRule: images) == "Images")
        #expect(viewModel.message != nil)
        #expect(viewModel.overriddenRuleCount == 0)
    }

    @Test("An empty destination is refused — it would file into the folder root")
    func anEmptyDestinationIsRefused() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.load()

        await viewModel.setRuleDestination("   ", id: images)

        #expect(viewModel.destination(forRule: images) == "Images")
        #expect(viewModel.message != nil)
    }

    @Test("Resetting hands the rule back to the main list")
    func resettingRestoresInheritance() async {
        let (viewModel, store) = makeViewModel()
        await viewModel.load()
        await viewModel.setRuleEnabled(false, id: images)
        #expect(viewModel.overriddenRuleCount == 1)

        await viewModel.resetRule(id: images)

        #expect(viewModel.overriddenRuleCount == 0)
        #expect(viewModel.ruleSettings.first { $0.id == images }?.setting.isEnabled == true)
        #expect(store.overridesByFolder.values.allSatisfy { $0.isEmpty })
    }

    @Test("An untouched rule follows a later change to the main list")
    func inheritanceIsLive() async {
        let (viewModel, store) = makeViewModel()
        await viewModel.load()

        store.globalRules = [
            RuleSetting(id: images, name: "Images", isEnabled: false, destinationSubpath: "Pics"),
            RuleSetting(id: pdfs, name: "PDFs", isEnabled: true, destinationSubpath: "PDFs")
        ]
        await viewModel.load()

        // That is the whole difference between inheriting and overriding, and
        // the reason the row says which it is.
        #expect(viewModel.destination(forRule: images) == "Pics")
        #expect(viewModel.ruleSettings.first { $0.id == images }?.isOverridden == false)
    }

    @Test("A write that fails leaves the folder as it was, and says so")
    func aFailedWriteIsReported() async {
        let (viewModel, store) = makeViewModel()
        await viewModel.load()
        store.failsWrites = true

        await viewModel.setRuleEnabled(false, id: images)

        #expect(viewModel.message != nil)
        #expect(viewModel.overriddenRuleCount == 0)
    }

    @Test("The summary counts changes to the main list, not only own rules")
    func theSummaryMentionsListChanges() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.load()
        let inherited = viewModel.summary

        await viewModel.setRuleEnabled(false, id: images)

        #expect(viewModel.summary != inherited)
        #expect(viewModel.summary.contains("Downloads"))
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
        store.scriptedReminderHint = "Turn on notifications for Tidy Folders in System Settings."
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


/// Spec 03 §4.8: launch-at-login is user-initiated and default off, and
/// enabling watch mode or a schedule "offers to turn it on with a one-line
/// explanation". Both are things a quit app cannot do, so the offer is the only
/// place the app says so.
@MainActor
@Suite("Offering to open at login")
struct LaunchAtLoginOfferTests {
    private func model(_ store: ProfileStoreSpy) -> FolderProfileViewModel {
        FolderProfileViewModel(folder: summary(FolderID()), store: store)
    }

    @Test("Nothing is offered until something needs the app to be running")
    func noOfferBeforeAnythingIsOn() async {
        let store = ProfileStoreSpy()
        let profile = model(store)

        await profile.load()

        #expect(profile.launchAtLoginOffer == nil)
    }

    @Test("Turning watching on offers it")
    func watchingOffersIt() async {
        let store = ProfileStoreSpy()
        let profile = model(store)

        await profile.setWatching(true)

        #expect(profile.launchAtLoginOffer != nil)
    }

    @Test("Turning a reminder on offers it")
    func scheduleOffersIt() async {
        let store = ProfileStoreSpy()
        let profile = model(store)

        await profile.setScheduleEnabled(true)

        #expect(profile.launchAtLoginOffer != nil)
    }

    /// An offer, not an action. Nothing is registered until the person says so.
    @Test("The offer alone registers nothing")
    func offeringWritesNothing() async {
        let store = ProfileStoreSpy()
        let profile = model(store)

        await profile.setWatching(true)

        #expect(store.launchAtLoginWrites.isEmpty)
    }

    @Test("Accepting registers it and clears the offer")
    func acceptingRegistersIt() async {
        let store = ProfileStoreSpy()
        let profile = model(store)
        await profile.setWatching(true)

        await profile.acceptLaunchAtLoginOffer()

        #expect(store.launchAtLoginWrites == [true])
        #expect(profile.launchAtLoginOffer == nil)
        #expect(profile.message == nil)
    }

    @Test("Declining registers nothing and clears the offer")
    func decliningRegistersNothing() async {
        let store = ProfileStoreSpy()
        let profile = model(store)
        await profile.setWatching(true)

        profile.declineLaunchAtLoginOffer()

        #expect(store.launchAtLoginWrites.isEmpty)
        #expect(profile.launchAtLoginOffer == nil)
    }

    /// macOS may register the item and then wait to be approved. Reporting that
    /// as done would leave the user believing something that is not yet true.
    @Test("An item macOS wants approved says so rather than reading as done")
    func approvalNeededIsReported() async {
        let store = ProfileStoreSpy()
        store.loginItemAfterWrite = LoginItemState(isOn: false, remediation: "Approve it.")
        let profile = model(store)
        await profile.setWatching(true)

        await profile.acceptLaunchAtLoginOffer()

        #expect(profile.message == "Approve it.")
    }

    @Test("An app already set to open at login is not asked about it")
    func noOfferWhenAlreadyOn() async {
        let store = ProfileStoreSpy()
        store.loginItem = LoginItemState(isOn: true)
        let profile = model(store)

        await profile.setWatching(true)

        #expect(profile.launchAtLoginOffer == nil)
    }

    /// Declined once is an answer. Switching watching off and on again while
    /// the same sheet is open must not read it as an invitation to ask again.
    @Test("Declining is not re-asked within the same editor")
    func declineIsNotReAsked() async {
        let store = ProfileStoreSpy()
        let profile = model(store)
        await profile.setWatching(true)
        profile.declineLaunchAtLoginOffer()

        await profile.setWatching(false)
        await profile.setWatching(true)

        #expect(profile.launchAtLoginOffer == nil)
    }

    /// Turning watching *off* is not a reason to ask for anything.
    @Test("Switching something off never offers")
    func switchingOffNeverOffers() async {
        let store = ProfileStoreSpy()
        let profile = model(store)

        await profile.setWatching(false)
        await profile.setScheduleEnabled(false)

        #expect(profile.launchAtLoginOffer == nil)
    }

    /// A change that could not be saved has not turned anything on, so there is
    /// nothing for the app to need to be running for.
    @Test("A watch that could not be saved offers nothing")
    func failedWriteOffersNothing() async {
        let store = ProfileStoreSpy()
        store.failsWrites = true
        let profile = model(store)

        await profile.setWatching(true)

        #expect(profile.launchAtLoginOffer == nil)
        #expect(profile.message != nil)
    }
}


/// Spec 03 §5.3 lets a folder profile change destination mode. The value worth
/// pinning is the third state: following the global setting is not the same as
/// filing in place, and the difference is what keeps a profile additive.
@MainActor
@Suite("Where one folder files")
struct FolderDestinationTests {
    private func model(_ store: ProfileStoreSpy, id: FolderID) -> FolderProfileViewModel {
        FolderProfileViewModel(folder: summary(id), store: store)
    }

    @Test("A folder that has never been told otherwise follows the global setting")
    func startsFollowingGlobal() async {
        let store = ProfileStoreSpy()
        let profile = model(store, id: FolderID())

        await profile.load()

        #expect(profile.destination.followsGlobal)
        #expect(profile.destination.setting == nil)
    }

    /// The distinction the whole feature turns on: "in this folder" is a
    /// decision this folder has made, and it stops listening to the global
    /// setting. Storing it as nil would make the two indistinguishable.
    @Test("Filing in this folder is a decision, not the absence of one")
    func inPlaceIsNotTheSameAsFollowing() async {
        let store = ProfileStoreSpy()
        let id = FolderID()
        let profile = model(store, id: id)

        await profile.setDestinationInPlace()

        #expect(!profile.destination.followsGlobal)
        #expect(profile.destination.setting == .inPlace)
    }

    @Test("Handing it back to the global setting forgets this folder's answer")
    func followingGlobalAgainForgetsIt() async {
        let store = ProfileStoreSpy()
        let profile = model(store, id: FolderID())
        await profile.setDestinationInPlace()

        await profile.setDestinationFollowsGlobal()

        #expect(profile.destination.followsGlobal)
    }

    @Test("Choosing a folder names it, and the path is what is shown")
    func choosingAFolderNamesIt() async {
        let store = ProfileStoreSpy()
        let profile = model(store, id: FolderID())

        await profile.setDestinationFolder(at: URL(fileURLWithPath: "/Users/tester/Archive"))

        #expect(profile.destination.setting?.folderID != nil)
        #expect(profile.destination.folderPath == "/Users/tester/Archive")
    }

    /// The dated wrapper is a preference about how tidies are filed, not about
    /// which folder they go into, so it survives a change of folder.
    @Test("The dated wrapper survives choosing a different folder")
    func datedWrapperSurvivesAChangeOfFolder() async {
        let store = ProfileStoreSpy()
        let profile = model(store, id: FolderID())
        await profile.setDestinationFolder(at: URL(fileURLWithPath: "/Users/tester/Archive"))
        await profile.setDestinationIsDated(true)
        #expect(profile.destination.setting?.isDated == true)

        await profile.setDestinationFolder(at: URL(fileURLWithPath: "/Users/tester/Other"))

        #expect(profile.destination.setting?.isDated == true)
    }

    /// A dated folder inside the folder being tidied is the archive sweep,
    /// which is its own rule — so there is no wrapper to date here.
    @Test("Filing in place has no wrapper to date")
    func inPlaceHasNoWrapper() async {
        let store = ProfileStoreSpy()
        let profile = model(store, id: FolderID())
        await profile.setDestinationInPlace()

        await profile.setDestinationIsDated(true)

        #expect(profile.destination.setting == .inPlace)
    }

    @Test("A change that could not be saved says so and leaves the setting alone")
    func failedWriteIsReported() async {
        let store = ProfileStoreSpy()
        store.failsWrites = true
        let profile = model(store, id: FolderID())

        await profile.setDestinationInPlace()

        #expect(profile.message != nil)
        #expect(profile.destination.followsGlobal)
    }

    @Test("One folder's answer is its own")
    func foldersDoNotShareAnAnswer() async {
        let store = ProfileStoreSpy()
        let downloads = FolderID()
        let desktop = FolderID()

        await model(store, id: downloads).setDestinationInPlace()
        let other = model(store, id: desktop)
        await other.load()

        #expect(other.destination.followsGlobal)
    }
}

@MainActor
@Suite("FolderProfileViewModel — writes land in the order they were made")
struct FolderProfileWriteOrderTests {
    @Test("A quick second change is not overtaken by a slow first one")
    func writesArriveInOrder() async {
        let store = ProfileStoreSpy()
        store.holdsFirstWatchWrite = true
        let id = FolderID()
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)

        let switchingOn = Task { await viewModel.setWatching(true) }
        for await _ in store.firstWatchWriteEntered.stream { break }
        let changingGrace = Task { await viewModel.setGracePeriod(seconds: 600) }
        // On its way: shown on screen, and given every chance to reach the
        // store ahead of the first write if nothing were holding it back.
        while viewModel.watchPolicy.gracePeriodSeconds != 600 { await Task.yield() }
        for _ in 0 ..< 100 { await Task.yield() }
        store.releaseFirstWrite()
        await switchingOn.value
        await changingGrace.value

        let stored = store.watchPolicies[id]
        #expect(stored?.isEnabled == true)
        #expect(stored?.gracePeriodSeconds == 600)
        #expect(stored == viewModel.watchPolicy)
    }
}

extension ProfileStoreSpy {
    func tidyAccess() async -> TidyAccess { .unlocked }
}

@MainActor
@Suite("FolderProfileViewModel — a rule asked for from the folder's plan")
struct FolderRuleOpeningTests {
    private let id = FolderID()

    private func model(opening rule: RuleID, own: [TidyRule] = []) async throws -> FolderProfileViewModel {
        let store = ProfileStoreSpy()
        store.rulesByFolder[id] = own
        store.globalRules = [RuleSetting(id: RuleID("builtin.pdfs"), name: "PDFs", isEnabled: true, destinationSubpath: "PDFs")]
        try await store.setFolderRuleSetting(
            RuleSetting(id: RuleID("builtin.pdfs"), name: "PDFs", isEnabled: true, destinationSubpath: "Docs"),
            for: id
        )
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store, opening: rule)
        await viewModel.load()
        return viewModel
    }

    @Test("One of its own rules opens in the editor, once")
    func ownRuleOpens() async throws {
        let local = rule("local")
        let viewModel = try await model(opening: local.id, own: [local])

        #expect(viewModel.takeRuleToOpen()?.isEditing == true)
        #expect(viewModel.takeRuleToOpen() == nil)
    }

    @Test("One the editor cannot hold says so")
    func ownRuleNotEditable() async throws {
        let odd = TidyRule(
            id: RuleID("custom.odd"), name: "Odd", destinationSubpath: "Odd", condition: .not(.nameContains("x"))
        )
        let viewModel = try await model(opening: odd.id, own: [odd])

        #expect(viewModel.takeRuleToOpen() == nil)
        #expect(viewModel.message?.contains("Odd") == true)
    }

    @Test("A main-list rule it has changed is drawn out where the change is made")
    func changedRuleIsHighlighted() async throws {
        let viewModel = try await model(opening: RuleID("builtin.pdfs"))

        #expect(viewModel.takeRuleToOpen() == nil)
        #expect(viewModel.highlightedRule == RuleID("builtin.pdfs"))
        #expect(viewModel.message?.contains("PDFs") == true)
    }
}
