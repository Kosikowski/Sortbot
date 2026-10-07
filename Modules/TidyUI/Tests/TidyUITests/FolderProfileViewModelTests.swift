import Foundation
import Testing
import TidyDomain
@testable import TidyUI

private final class ProfileStoreSpy: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    /// The one list, each rule saying which folders it applies to.
    var customRules: [TidyRule] = []
    /// Every folder the app remembers.
    var folders: [FolderSummary] = []
    var failsWrites = false
    /// Every rule given to a folder or taken away, in order.
    private(set) var scopeWrites: [(RuleID, FolderID, Bool)] = []

    /// The login item as the system currently has it, so a test can say
    /// whether the app is already set to open at login.
    var loginItem: LoginItemState = .off
    /// What `setLaunchAtLogin` will report having achieved, which is not always
    /// what was asked: macOS may want the item approved first.
    var loginItemAfterWrite: LoginItemState?
    private(set) var launchAtLoginWrites: [Bool] = []

    /// The folders as stored, each with the watch and reminder written for
    /// it since — what the app's store reads back.
    func snapshot() async -> SettingsSnapshot {
        lock.withLock {
            SettingsSnapshot(
                options: .standard,
                exclusions: .standard,
                customRules: customRules,
                folders: folders.map { folder in
                    FolderSummary(
                        id: folder.id,
                        displayName: folder.displayName,
                        path: folder.path,
                        hasLostAccess: folder.hasLostAccess,
                        watchPolicy: watchPolicies[folder.id] ?? folder.watchPolicy,
                        schedule: schedules[folder.id] ?? folder.schedule,
                        archivesInsteadOfSorting: folder.archivesInsteadOfSorting
                    )
                },
                loginItem: loginItem
            )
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

    /// When set, the first watch-policy write waits for `releaseFirstWrite()`,
    /// standing in for a store write that happens to be slow.
    var holdsFirstWatchWrite = false
    private var watchWriteCount = 0
    let firstWatchWriteEntered = AsyncStream<Void>.makeStream()
    private let firstWatchWriteGate = AsyncStream<Void>.makeStream()

    func releaseFirstWrite() {
        firstWatchWriteGate.continuation.finish()
    }

    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws {
        if failsWrites { throw Failure.scripted }
        let isFirst = lock.withLock {
            watchWriteCount += 1
            return watchWriteCount == 1
        }
        if isFirst, holdsFirstWatchWrite {
            firstWatchWriteEntered.continuation.yield(())
            for await _ in firstWatchWriteGate.stream {}
        }
        lock.withLock {
            var policy = watchPolicies[id] ?? folders.first { $0.id == id }?.watchPolicy ?? .disabled
            edit(&policy)
            watchPolicies[id] = policy
        }
    }
    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {}
    /// When set, a scope write waits for `releaseScopeWrite()`, standing in
    /// for a store that has not answered yet.
    var holdsScopeWrite = false
    let scopeWriteEntered = AsyncStream<Void>.makeStream()
    private let scopeWriteGate = AsyncStream<Void>.makeStream()

    func releaseScopeWrite() {
        scopeWriteGate.continuation.finish()
    }

    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {
        if holdsScopeWrite {
            scopeWriteEntered.continuation.yield(())
            for await _ in scopeWriteGate.stream {}
        }
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            scopeWrites.append((ruleID, folder, applies))
            guard let index = customRules.firstIndex(where: { $0.id == ruleID }) else { return }
            let scope = customRules[index].scope
            customRules[index].scope = applies
                ? scope.adding(folder)
                : scope.removing(folder, known: Set(folders.map(\.id)))
        }
    }

    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            folders = folders.map { folder in
                guard folder.id == id else { return folder }
                return FolderSummary(
                    id: folder.id, displayName: folder.displayName, path: folder.path,
                    hasLostAccess: folder.hasLostAccess, archivesInsteadOfSorting: isEnabled
                )
            }
        }
    }

    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {}
    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { customRules.place(rule, placement) }
    }
    func setCustomRuleOrder(_ ids: [RuleID]) async throws {}
    func deleteCustomRule(id: RuleID) async throws {}
    func updateCustomRule(_ rule: TidyRule) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            guard let index = customRules.firstIndex(where: { $0.id == rule.id }) else { return }
            customRules[index] = rule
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

private func rule(_ name: String, scope: RuleScope = .allFolders, isEnabled: Bool = true) -> TidyRule {
    TidyRule(
        id: RuleID("custom.\(name)"),
        name: name,
        destinationSubpath: name,
        condition: .pathExtensionIn(["pdf"]),
        isEnabled: isEnabled,
        scope: scope
    )
}

private func desktop(_ id: FolderID = FolderID()) -> FolderSummary {
    FolderSummary(id: id, displayName: "Desktop", path: "/Users/tester/Desktop", hasLostAccess: false)
}

@MainActor
@Suite("FolderProfileViewModel")
struct FolderProfileViewModelTests {
    private func model(
        rules: [TidyRule] = [],
        folders extra: [FolderSummary] = []
    ) async -> (FolderProfileViewModel, ProfileStoreSpy, FolderID) {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.customRules = rules
        store.folders = [summary(id)] + extra
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.load()
        return (viewModel, store, id)
    }

    // MARK: The watch, as the store holds it

    @Test("Files the watch learnt while the sheet was open are kept when it changes something")
    func learntWhileOpenSurvives() async {
        let (viewModel, store, id) = await model()
        await viewModel.setWatching(true)
        // The watch, by itself, while the sheet is open.
        store.watchPolicies[id]?.learnException("rescued.pdf")

        await viewModel.setGracePeriod(seconds: 6 * 3_600)

        #expect(store.watchPolicies[id]?.learnedExceptions == ["rescued.pdf"])
        #expect(store.watchPolicies[id]?.gracePeriodSeconds == 6 * 3_600)
        // And shown, once the sheet reads the store again.
        await viewModel.load()
        #expect(viewModel.watchPolicy.learnedExceptions == ["rescued.pdf"])
    }

    @Test("A reminder set elsewhere is what the sheet shows after it reads again")
    func scheduleRefreshed() async {
        let (viewModel, store, id) = await model()
        store.schedules[id] = TidySchedule(isEnabled: true, cadence: .daily, hour: 7, minute: 15)

        await viewModel.load()

        #expect(viewModel.schedule.isEnabled)
        #expect(viewModel.schedule.hour == 7)
    }

    @Test("Forgetting a file moved back is stamped with the sheet's clock, so it sticks")
    func forgetIsStamped() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.folders = [summary(id)]
        store.watchPolicies[id] = WatchPolicy(isEnabled: true, learnedExceptions: ["x.pdf"])
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store, now: { moment })
        await viewModel.load()

        await viewModel.forgetException("x.pdf")

        #expect(store.watchPolicies[id]?.learnedExceptions.isEmpty == true)
        #expect(store.watchPolicies[id]?.forgottenReturns["x.pdf"] == moment)
        #expect(viewModel.watchPolicy.learnedExceptions.isEmpty)
    }

    @Test("A folder that every rule applies to says it uses every rule")
    func defaultsToEveryRule() async {
        let (viewModel, _, _) = await model(rules: [rule("Invoices"), rule("Receipts")])

        #expect(viewModel.summary == "Downloads uses every rule in the list.")
        #expect(viewModel.rules.allSatisfy(viewModel.applies))
    }

    @Test("Every rule of the list is shown, in the list's order, ticked or not")
    func listsTheWholeList() async {
        let (viewModel, _, id) = await model(rules: [
            rule("Invoices", scope: .folders([FolderID()])),
            rule("Receipts", scope: .folders([])),
            rule("Scans")
        ])

        #expect(viewModel.rules.map(\.name) == ["Invoices", "Receipts", "Scans"])
        #expect(viewModel.rules.map(viewModel.applies) == [false, false, true])
        #expect(viewModel.ruleUse == RuleUse(applied: 1, listed: 3))
        #expect(viewModel.id == id)
    }

    @Test("Ticking a rule gives it to this folder, and nothing else changes")
    func tickingGivesTheRuleToTheFolder() async {
        let other = FolderID()
        let (viewModel, store, id) = await model(rules: [
            rule("Invoices", scope: .folders([other])),
            rule("Scans")
        ])

        await viewModel.setApplies(true, rule: RuleID("custom.Invoices"))

        #expect(store.customRules[0].scope == .folders([other, id]))
        #expect(store.customRules[1].scope == .allFolders)
        // The rule itself is untouched: one rule, now given to one more folder.
        #expect(store.customRules[0].destinationSubpath == "Invoices")
        #expect(viewModel.rules.map(viewModel.applies) == [true, true])
        #expect(viewModel.summary == "Downloads uses every rule in the list.")
    }

    @Test("Unticking a rule takes it from this folder and leaves the others theirs")
    func untickingTakesItFromThisFolderOnly() async {
        let desk = desktop()
        let (viewModel, store, _) = await model(rules: [rule("Scans")], folders: [desk])

        await viewModel.setApplies(false, rule: RuleID("custom.Scans"))

        #expect(store.customRules[0].scope == .folders([desk.id]))
        #expect(viewModel.summary == "Rules Downloads uses: 0 of 1.")
    }

    @Test("A tick shows at once, before the store has answered")
    func tickShowsAtOnce() async {
        let desk = desktop()
        let (viewModel, store, _) = await model(rules: [rule("Scans")], folders: [desk])
        store.holdsScopeWrite = true

        let ticking = Task { await viewModel.setApplies(false, rule: RuleID("custom.Scans")) }
        for await _ in store.scopeWriteEntered.stream { break }

        #expect(viewModel.rules.map(viewModel.applies) == [false])
        #expect(viewModel.rules.first?.scope == .folders([desk.id]))

        store.releaseScopeWrite()
        await ticking.value
        #expect(store.customRules.first?.scope == .folders([desk.id]))
    }

    @Test("A failed tick is reported, and the box shows what was stored")
    func tickFailureIsReported() async {
        let (viewModel, store, _) = await model(rules: [rule("Invoices", scope: .folders([]))])
        store.failsWrites = true

        await viewModel.setApplies(true, rule: RuleID("custom.Invoices"))

        #expect(viewModel.message != nil)
        #expect(viewModel.rules.map(viewModel.applies) == [false])
    }

    @Test("A rule added through this editor is given to this folder, at the top of the list")
    func editorSavesToTheFolder() async throws {
        let (viewModel, store, id) = await model(rules: [rule("Scans")])
        let editor = viewModel.makeRuleEditor()

        var draft = editor.conditions[0]
        draft.kind = .fileKind
        draft.fileKind = .pdf
        editor.update(draft)
        editor.destination = "Finance"

        #expect(await editor.save())

        #expect(store.customRules.map(\.destinationSubpath) == ["Finance", "Scans"])
        #expect(store.customRules[0].scope == .folders([id]))
        // The list refreshes through the editor's completion handler.
        #expect(viewModel.rules.count == 2)
        #expect(viewModel.rules.first.map(viewModel.applies) == true)
    }

    @Test("A rule added here and widened to every folder is for every folder")
    func editorWidenedSavesForEveryFolder() async throws {
        let (viewModel, store, _) = await model()
        let editor = viewModel.makeRuleEditor()
        var draft = editor.conditions[0]
        draft.text = "invoice"
        editor.update(draft)
        editor.destination = "Finance"

        editor.appliesToEveryFolder = true
        #expect(await editor.save())

        #expect(store.customRules.map(\.scope) == [.allFolders])
    }

    @Test("The editor states which folder a new rule applies to")
    func editorStatesItsScope() async {
        let (viewModel, _, _) = await model()

        #expect(viewModel.makeRuleEditor().scopeDescription == "Applies to Downloads only.")
    }

    @Test("A global rule editor says it applies everywhere")
    func globalEditorStatesItsScope() {
        let editor = RuleEditorViewModel(store: ProfileStoreSpy())

        #expect(editor.scopeDescription == "Applies to every folder you tidy.")
    }

    @Test("Editing a shared rule from a folder changes it for every folder, and says so first")
    func editingASharedRule() async throws {
        let desk = desktop()
        let (viewModel, store, id) = await model(
            rules: [rule("Scans", scope: .folders([desk.id]))],
            folders: [desk]
        )
        await viewModel.setApplies(true, rule: RuleID("custom.Scans"))

        let editor = try #require(viewModel.makeRuleEditor(editing: viewModel.rules[0]))
        #expect(editor.scope == .folders([id, desk.id]))
        #expect(editor.sharedChangeNote == "Changes reach every folder this rule applies to.")
        editor.destination = "Scanned"
        #expect(await editor.save())

        #expect(store.customRules.count == 1)
        #expect(store.customRules[0].destinationSubpath == "Scanned")
        #expect(store.customRules[0].scope == .folders([id, desk.id]))
    }

    @Test("A rule only this folder has needs no warning about other folders")
    func editingAFolderOnlyRule() async throws {
        let (viewModel, _, id) = await model(rules: [rule("Scans")])
        await viewModel.setApplies(false, rule: RuleID("custom.Scans"))
        await viewModel.setApplies(true, rule: RuleID("custom.Scans"))

        let editor = try #require(viewModel.makeRuleEditor(editing: viewModel.rules[0]))

        #expect(editor.scope == .folders([id]))
        #expect(editor.sharedChangeNote == nil)
    }

    @Test("Switching the sweep on is stored and said")
    func sweepIsStored() async {
        let (viewModel, store, id) = await model(rules: [rule("Scans")])

        await viewModel.setArchiveSweep(true)

        #expect(viewModel.hasArchiveSweep)
        #expect(store.folders.first { $0.id == id }?.archivesInsteadOfSorting == true)
        #expect(viewModel.summary == "Downloads is swept into dated folders instead of being sorted.")
        #expect(viewModel.ruleUse.differs)

        await viewModel.setArchiveSweep(false)

        #expect(!viewModel.hasArchiveSweep)
        #expect(viewModel.summary == "Downloads uses every rule in the list.")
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
        store.scriptedReminderHint = "Turn on notifications for Sortbot in System Settings."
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

    @Test("Turning the sweep on is a switch on that folder alone, not a rule in the list")
    func enableSweep() async {
        let id = FolderID()
        let other = FolderID()
        let store = ProfileStoreSpy()
        store.folders = [summary(id), summary(other)]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)

        await viewModel.setArchiveSweep(true)

        #expect(viewModel.hasArchiveSweep)
        #expect(store.folders.first { $0.id == id }?.archivesInsteadOfSorting == true)
        #expect(store.folders.first { $0.id == other }?.archivesInsteadOfSorting == false)
        #expect(store.customRules.isEmpty)
    }

    @Test("Turning it off switches it off again")
    func disableSweep() async {
        let id = FolderID()
        let store = ProfileStoreSpy()
        store.folders = [summary(id)]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store)
        await viewModel.setArchiveSweep(true)

        await viewModel.setArchiveSweep(false)

        #expect(!viewModel.hasArchiveSweep)
        #expect(store.folders.first?.archivesInsteadOfSorting == false)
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

    private func model(opening rule: RuleID, rules: [TidyRule] = []) async -> FolderProfileViewModel {
        let store = ProfileStoreSpy()
        store.customRules = rules
        store.folders = [summary(id)]
        let viewModel = FolderProfileViewModel(folder: summary(id), store: store, opening: rule)
        await viewModel.load()
        return viewModel
    }

    @Test("A rule of the list opens in the editor, once")
    func ruleOpens() async {
        let local = rule("local", scope: .folders([id]))
        let viewModel = await model(opening: local.id, rules: [local])

        #expect(viewModel.takeRuleToOpen()?.isEditing == true)
        #expect(viewModel.takeRuleToOpen() == nil)
    }

    @Test("One the editor cannot hold says so, and is drawn out")
    func ruleNotEditable() async {
        let odd = TidyRule(
            id: RuleID("custom.odd"), name: "Odd", destinationSubpath: "Odd", condition: .not(.nameContains("x"))
        )
        let viewModel = await model(opening: odd.id, rules: [odd])

        #expect(viewModel.takeRuleToOpen() == nil)
        #expect(viewModel.message?.contains("Odd") == true)
        #expect(viewModel.highlightedRule == odd.id)
    }

    @Test("The archive sweep is drawn out where it is switched")
    func sweepIsHighlighted() async {
        let viewModel = await model(opening: KindRules.desktopArchive().id)

        #expect(viewModel.takeRuleToOpen() == nil)
        #expect(viewModel.highlightedRule == KindRules.desktopArchive().id)
        #expect(viewModel.message == nil)
    }
}
