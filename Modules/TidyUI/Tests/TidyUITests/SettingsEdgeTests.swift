import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// A settings store with one switch per kind of write, so a test can refuse
/// exactly the write it is about and let the rest through.
private final class SettingsEdgeStore: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    private var stored: SettingsSnapshot
    private var destinations: [FolderID: DestinationSetting?] = [:]
    private var _orders: [[RuleID]] = []
    private var _deleted: [RuleID] = []

    var access: TidyAccess = .free(remaining: 2)
    var failing: Set<String> = []
    var loginItemThrows = false
    /// What the system makes of a request to change the login item, when it
    /// is not simply what was asked.
    var loginItemAchieved: LoginItemState?

    init(rules: [TidyRule] = [], folders: [FolderSummary] = []) {
        stored = SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: rules,
            folders: folders,
            loginItem: .off
        )
    }

    var orders: [[RuleID]] { lock.withLock { _orders } }
    var deleted: [RuleID] { lock.withLock { _deleted } }
    var customRules: [TidyRule] { lock.withLock { stored.customRules } }
    var folders: [FolderSummary] { lock.withLock { stored.folders } }

    private func check(_ write: String) throws {
        if failing.contains(write) { throw Failure.scripted }
    }

    // MARK: Writes held open, and changes announced

    private var heldWrites: Set<String> = []
    private var waitingWrites: [CheckedContinuation<Void, Never>] = []
    private var listeners: [AsyncStream<Void>.Continuation] = []
    private var _snapshotReads = 0

    /// How many times the settings have been read.
    var snapshotReads: Int { lock.withLock { _snapshotReads } }
    var isHoldingAWrite: Bool { lock.withLock { !waitingWrites.isEmpty } }

    /// Holds every write of this kind until `releaseWrites()`, as a slow disk
    /// would, so a reading can be taken while one is on its way.
    func hold(_ write: String) {
        lock.withLock { _ = heldWrites.insert(write) }
    }

    func releaseWrites() {
        let waiting = lock.withLock {
            heldWrites = []
            defer { waitingWrites = [] }
            return waitingWrites
        }
        for write in waiting { write.resume() }
    }

    /// Something else — another window, the watch — changed what is stored.
    func announce() {
        for listener in lock.withLock({ listeners }) { listener.yield() }
    }

    private var _endedListeners = 0

    /// Subscriptions still open: asked for and not yet let go.
    var openListeners: Int { lock.withLock { listeners.count - _endedListeners } }

    func changes() -> AsyncStream<Void> {
        AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                lock.withLock { _endedListeners += 1 }
            }
            lock.withLock { listeners.append(continuation) }
        }
    }

    private func pass(_ write: String) async throws {
        try check(write)
        await withCheckedContinuation { (waiting: CheckedContinuation<Void, Never>) in
            let holds = lock.withLock {
                guard heldWrites.contains(write) else { return false }
                waitingWrites.append(waiting)
                return true
            }
            if !holds { waiting.resume() }
        }
    }

    func snapshot() async -> SettingsSnapshot {
        lock.withLock {
            _snapshotReads += 1
            return stored
        }
    }
    func tidyAccess() async -> TidyAccess { access }

    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {
        try await pass("options")
        lock.withLock { edit(&stored.options) }
        announce()
    }

    /// The same arithmetic the app's store does, so a folder's settings can be
    /// tested against what a scope really becomes.
    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {
        try check("ruleScope")
        lock.withLock {
            guard let index = stored.customRules.firstIndex(where: { $0.id == ruleID }) else { return }
            let scope = stored.customRules[index].scope
            stored.customRules[index].scope = applies
                ? scope.adding(folder)
                : scope.removing(folder, known: Set(stored.folders.map(\.id)))
        }
    }

    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {
        try check("sweep")
        lock.withLock {
            stored.folders = stored.folders.map { folder in
                guard folder.id == id else { return folder }
                return FolderSummary(
                    id: folder.id,
                    displayName: folder.displayName,
                    path: folder.path,
                    hasLostAccess: folder.hasLostAccess,
                    archivesInsteadOfSorting: isEnabled
                )
            }
        }
    }

    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {
        try check("exclusions")
        lock.withLock { edit(&stored.exclusions) }
    }

    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        try check("addCustomRule")
        lock.withLock {
            switch placement {
            case .last: stored.customRules.append(rule)
            case .first: stored.customRules.insert(rule, at: 0)
            }
        }
    }

    func setCustomRuleOrder(_ ids: [RuleID]) async throws {
        try check("order")
        lock.withLock {
            _orders.append(ids)
            stored.customRules = ids.compactMap { id in stored.customRules.first { $0.id == id } }
        }
    }

    func updateCustomRule(_ rule: TidyRule) async throws {
        try check("updateCustomRule")
        lock.withLock {
            guard let index = stored.customRules.firstIndex(where: { $0.id == rule.id }) else { return }
            stored.customRules[index] = rule
        }
    }

    func deleteCustomRule(id: RuleID) async throws {
        try check("deleteCustomRule")
        lock.withLock {
            _deleted.append(id)
            stored.customRules.removeAll { $0.id == id }
        }
    }

    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {
        try check("enabled")
        lock.withLock {
            guard let index = stored.customRules.firstIndex(where: { $0.id == id }) else { return }
            stored.customRules[index].isEnabled = isEnabled
        }
    }

    func resetRulesToShipped() async throws { try check("reset") }
    func setDestinationInPlace() async throws { try check("destination") }
    func setDestinationFolder(at url: URL) async throws { try check("destination") }
    func setDestinationIsDated(_ isDated: Bool) async throws { try check("destination") }

    func forgetFolder(id: FolderID) async throws {
        try check("forget")
        lock.withLock {
            stored.folders.removeAll { $0.id == id }
            for index in stored.customRules.indices {
                stored.customRules[index].scope = stored.customRules[index].scope.forgetting(id)
            }
        }
    }

    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws {
        try await pass("watch")
        lock.withLock {
            guard let index = stored.folders.firstIndex(where: { $0.id == id }) else { return }
            let folder = stored.folders[index]
            var policy = folder.watchPolicy
            edit(&policy)
            stored.folders[index] = FolderSummary(
                id: folder.id,
                displayName: folder.displayName,
                path: folder.path,
                hasLostAccess: folder.hasLostAccess,
                watchPolicy: policy,
                schedule: folder.schedule,
                archivesInsteadOfSorting: folder.archivesInsteadOfSorting
            )
        }
        announce()
    }
    func setSchedule(_ schedule: TidySchedule, for id: FolderID) async throws { try check("schedule") }

    func folderDestination(for id: FolderID) async -> FolderDestination {
        lock.withLock {
            guard let setting = destinations[id] else { return .followingGlobal }
            return FolderDestination(setting: setting)
        }
    }

    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {
        try check("folderDestination")
        lock.withLock { destinations[id] = .some(setting) }
    }

    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {
        try check("folderDestination")
        lock.withLock { destinations[id] = .some(.folder(id: FolderID(), isDated: false)) }
    }

    func reminderHint() async -> String? { nil }

    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState {
        if loginItemThrows { throw Failure.scripted }
        let achieved = loginItemAchieved ?? LoginItemState(isOn: isEnabled)
        lock.withLock { stored.loginItem = achieved }
        return achieved
    }

    /// Stands in for the person switching the login item in System Settings.
    func setLoginItem(_ state: LoginItemState) {
        lock.withLock { stored.loginItem = state }
    }
}

private func rule(
    _ name: String,
    to destination: String? = nil,
    isEnabled: Bool = true,
    scope: RuleScope = .allFolders
) -> TidyRule {
    TidyRule(
        id: RuleID("custom.\(name)"),
        name: name,
        destinationSubpath: destination ?? name,
        condition: .nameContains(name),
        isEnabled: isEnabled,
        scope: scope
    )
}

private func downloads(_ id: FolderID = FolderID()) -> FolderSummary {
    FolderSummary(id: id, displayName: "Downloads", path: "/Users/tester/Downloads", hasLostAccess: false)
}

/// Yields until `condition` holds, or ten seconds pass, so a state that never
/// arrives fails the test rather than hanging it.
@MainActor
private func until(_ condition: @MainActor () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(10)
    while !condition(), ContinuousClock.now < deadline {
        await Task.yield()
    }
}

@MainActor
private func settings(_ store: SettingsEdgeStore) async -> SettingsViewModel {
    SettingsViewModel(store: store, snapshot: await store.snapshot())
}

@MainActor
@Suite("SettingsViewModel — the rule list at its ends")
struct SettingsRuleListEdgeTests {
    private let rules = [rule("a"), rule("b"), rule("c")]

    @Test("The first rule dragged to the end becomes the last to be checked")
    func firstToLast() async {
        let store = SettingsEdgeStore(rules: rules)
        let viewModel = await settings(store)

        await viewModel.moveCustomRules(fromOffsets: IndexSet(integer: 0), toOffset: 3)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["b", "c", "a"])
        #expect(store.orders == [[RuleID("custom.b"), RuleID("custom.c"), RuleID("custom.a")]])
    }

    @Test("The last rule dragged to the top is checked first")
    func lastToFirst() async {
        let store = SettingsEdgeStore(rules: rules)
        let viewModel = await settings(store)

        await viewModel.moveCustomRules(fromOffsets: IndexSet(integer: 2), toOffset: 0)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["c", "a", "b"])
        #expect(store.customRules.map(\.name) == ["c", "a", "b"])
    }

    @Test("Several rules dragged together keep their order among themselves")
    func severalTogether() async {
        let store = SettingsEdgeStore(rules: rules + [rule("d")])
        let viewModel = await settings(store)

        await viewModel.moveCustomRules(fromOffsets: IndexSet([0, 2]), toOffset: 4)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["b", "d", "a", "c"])
    }

    @Test("A reorder the store refuses shows the order it kept, and says so")
    func refusedReorder() async {
        let store = SettingsEdgeStore(rules: rules)
        store.failing = ["order"]
        let viewModel = await settings(store)

        await viewModel.moveCustomRules(fromOffsets: IndexSet(integer: 0), toOffset: 3)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["a", "b", "c"])
        #expect(viewModel.warning?.hasPrefix("That change could not be saved") == true)
    }

    @Test("Deleting the last rule leaves an empty list, here and in the store")
    func deleteTheLastRule() async {
        let store = SettingsEdgeStore(rules: [rule("only")])
        let viewModel = await settings(store)

        await viewModel.deleteCustomRule(id: RuleID("custom.only"))

        #expect(viewModel.snapshot.customRules.isEmpty)
        #expect(store.customRules.isEmpty)
        #expect(viewModel.knownFolders.isEmpty)
        #expect(viewModel.warning == nil)
    }

    @Test("A delete the store refuses puts the rule back, and says so")
    func refusedDelete() async {
        let store = SettingsEdgeStore(rules: rules)
        store.failing = ["deleteCustomRule"]
        let viewModel = await settings(store)

        await viewModel.deleteCustomRule(id: RuleID("custom.b"))

        #expect(viewModel.snapshot.customRules.map(\.name) == ["a", "b", "c"])
        #expect(viewModel.warning != nil)
    }

    @Test("Switching on a rule that is not in the list writes nothing")
    func enableUnknownRule() async {
        let store = SettingsEdgeStore(rules: rules)
        store.failing = ["enabled"]
        let viewModel = await settings(store)

        await viewModel.setCustomRuleEnabled(true, id: RuleID("custom.gone"))

        // A write would have been refused, and said so.
        #expect(viewModel.warning == nil)
    }

    @Test("A restore the store refuses says so, and shows the list it still has")
    func refusedRestore() async {
        let store = SettingsEdgeStore(rules: rules)
        store.failing = ["reset"]
        let viewModel = await settings(store)

        await viewModel.resetRulesToShipped()

        #expect(viewModel.warning != nil)
        #expect(viewModel.snapshot.customRules.map(\.name) == ["a", "b", "c"])
    }
}

@MainActor
@Suite("SettingsViewModel — the editors it hands out")
struct SettingsEditorFactoryTests {
    @Test("A new rule's editor offers the folders in use, and its save shows in the list")
    func newRuleEditor() async {
        let store = SettingsEdgeStore(rules: [rule("a", to: "Finance"), rule("b", to: "finance")])
        let viewModel = await settings(store)

        let editor = viewModel.makeRuleEditor()
        #expect(editor.knownFolders == ["Finance"])
        #expect(!editor.canChooseScope)

        editor.destination = "Photos"
        editor.update(RuleConditionDraft(id: editor.conditions[0].id, kind: .fileKind))
        #expect(await editor.save())

        #expect(viewModel.snapshot.customRules.map(\.destinationSubpath) == ["Finance", "finance", "Photos"])
    }

    @Test("An existing rule's editor knows the rules sharing its folder, and its save shows in the list")
    func existingRuleEditor() async throws {
        let invoices = rule("invoices", to: "Finance")
        let receipts = rule("receipts", to: "Finance")
        let store = SettingsEdgeStore(rules: [invoices, receipts])
        let viewModel = await settings(store)

        let editor = try #require(viewModel.makeRuleEditor(editing: invoices))
        editor.destination = "Money"
        #expect(editor.rulesLeftBehind.map(\.id) == [receipts.id])

        #expect(await editor.save())
        #expect(viewModel.snapshot.customRules.first?.destinationSubpath == "Money")
    }

    @Test("A rule the editor cannot hold gets no editor")
    func unholdableRule() async {
        let odd = TidyRule(id: RuleID("custom.odd"), name: "Odd", destinationSubpath: "Odd", condition: .isPackage)
        let viewModel = await settings(SettingsEdgeStore(rules: [odd]))

        #expect(viewModel.makeRuleEditor(editing: odd) == nil)
    }

    @Test("A folder's settings open on that folder and its rule, and a change there shows here")
    func profileEditor() async throws {
        let id = FolderID()
        let own = rule("local", scope: .folders([id]))
        let store = SettingsEdgeStore(rules: [own], folders: [downloads(id)])
        let viewModel = await settings(store)

        let profile = viewModel.makeProfileEditor(for: downloads(id), opening: own.id)
        #expect(profile.id == id)
        #expect(profile.displayName == "Downloads")
        await profile.load()
        #expect(profile.takeRuleToOpen()?.isEditing == true)

        // Changed behind the window's back, and picked up because the
        // folder's settings changed something and the window reloaded.
        try await store.addCustomRule(rule("added elsewhere"))
        await profile.setWatching(true)

        #expect(viewModel.snapshot.customRules.map(\.name) == ["local", "added elsewhere"])
    }

    @Test("What the free tidies stand at is unknown until asked, then what the store says")
    func tidyAccess() async {
        let store = SettingsEdgeStore()
        let viewModel = await settings(store)
        #expect(viewModel.tidyAccess == nil)

        await viewModel.refreshTidyAccess()
        #expect(viewModel.tidyAccess == .free(remaining: 2))

        store.access = .exhausted
        await viewModel.refreshTidyAccess()
        #expect(viewModel.tidyAccess == .exhausted)
    }
}

@MainActor
@Suite("SettingsViewModel — folders, exclusions and switches")
struct SettingsFolderEdgeTests {
    @Test("Forgetting a folder that is not where tidies go leaves the others listed")
    func forgetOrdinaryFolder() async {
        let kept = downloads()
        let forgotten = FolderSummary(id: FolderID(), displayName: "Desktop", path: "/Users/tester/Desktop", hasLostAccess: false)
        let store = SettingsEdgeStore(folders: [kept, forgotten])
        let viewModel = await settings(store)

        await viewModel.forgetFolder(id: forgotten.id)

        #expect(viewModel.snapshot.folders == [kept])
        #expect(store.folders == [kept])
    }

    @Test("Forgetting a folder a rule was given to shows the rule on no folder at once")
    func forgetFolderWithRules() async {
        let kept = downloads()
        let forgotten = FolderSummary(id: FolderID(), displayName: "Desktop", path: "/Users/tester/Desktop", hasLostAccess: false)
        let only = rule("only", scope: .folders([forgotten.id]))
        let both = rule("both", scope: .folders([forgotten.id, kept.id]))
        let store = SettingsEdgeStore(rules: [only, both], folders: [kept, forgotten])
        let viewModel = await settings(store)
        #expect(viewModel.scopeSummary(for: only) == "Desktop")

        await viewModel.forgetFolder(id: forgotten.id)

        let rules = viewModel.snapshot.customRules
        #expect(rules.map(\.scope) == [.folders([]), .folders([kept.id])])
        #expect(viewModel.scopeSummary(for: rules[0]) == "No folder")
        #expect(viewModel.scopeSummary(for: rules[1]) == "Downloads")
    }

    @Test("A forget the store refuses puts the folder back, and says so")
    func refusedForget() async {
        let folder = downloads()
        let store = SettingsEdgeStore(folders: [folder])
        store.failing = ["forget"]
        let viewModel = await settings(store)

        await viewModel.forgetFolder(id: folder.id)

        #expect(viewModel.snapshot.folders == [folder])
        #expect(viewModel.warning != nil)
    }

    @Test("A switch the store refuses snaps back, and the next that works clears the warning")
    func refusedSwitchThenAccepted() async {
        let store = SettingsEdgeStore()
        store.failing = ["options"]
        let viewModel = await settings(store)

        await viewModel.setRemovesEmptiedFolders(true)
        #expect(!viewModel.snapshot.options.removesEmptiedFolders)
        #expect(viewModel.warning != nil)

        store.failing = []
        await viewModel.setRemovesEmptiedFolders(true)
        #expect(viewModel.snapshot.options.removesEmptiedFolders)
        #expect(viewModel.warning == nil)
    }

    @Test("A login item approved in System Settings takes down the warning about it")
    func loginWarningClearsOnceApproved() async {
        let store = SettingsEdgeStore()
        store.loginItemAchieved = LoginItemState(isOn: false, remediation: "Approve Sortbot in Login Items.")
        let viewModel = await settings(store)

        await viewModel.setLaunchAtLogin(true)
        #expect(viewModel.warning == "Approve Sortbot in Login Items.")

        // Reading again before anything changed leaves it up: still true.
        await viewModel.reload()
        #expect(viewModel.warning == "Approve Sortbot in Login Items.")

        store.setLoginItem(LoginItemState(isOn: true))
        await viewModel.reload()

        #expect(viewModel.snapshot.loginItem.isOn)
        #expect(viewModel.warning == nil)
    }

    @Test("A login item that failed outright is cleared the same way once it is as asked")
    func loginFailureClearsOnceTrue() async {
        let store = SettingsEdgeStore()
        store.loginItemThrows = true
        let viewModel = await settings(store)
        await viewModel.setLaunchAtLogin(true)
        #expect(viewModel.warning != nil)

        store.setLoginItem(LoginItemState(isOn: true))
        await viewModel.reload()

        #expect(viewModel.warning == nil)
    }

    @Test("A reload never takes down a warning about something other than the login item")
    func otherWarningsSurviveReload() async {
        let store = SettingsEdgeStore()
        store.failing = ["options"]
        let viewModel = await settings(store)
        await viewModel.setRemovesEmptiedFolders(true)
        let warning = viewModel.warning
        #expect(warning != nil)

        // The login item happens to be off, as nothing ever asked otherwise.
        await viewModel.reload()

        #expect(viewModel.warning == warning)
    }

    @Test("A warning about turning the login item off clears when it is found off")
    func loginWarningForOff() async {
        let store = SettingsEdgeStore()
        store.setLoginItem(LoginItemState(isOn: true))
        store.loginItemAchieved = LoginItemState(isOn: true)
        let viewModel = await settings(store)

        await viewModel.setLaunchAtLogin(false)
        #expect(viewModel.warning != nil)

        store.setLoginItem(.off)
        await viewModel.reload()

        #expect(viewModel.warning == nil)
    }

    /// The change of one edit, landing while the next is still on its way,
    /// used to read the store and show the next edit undone until it landed.
    @Test("A reading taken while an edit is on its way leaves the edit on screen, and the store is read once it lands")
    func readingWhileAnEditIsOnItsWay() async {
        let store = SettingsEdgeStore()
        let viewModel = await settings(store)
        await viewModel.reload()
        store.hold("options")

        let editing = Task { await viewModel.setRemovesEmptiedFolders(true) }
        await until { store.isHoldingAWrite }
        let reads = store.snapshotReads
        store.announce()
        await until { store.snapshotReads > reads }
        for _ in 0 ..< 20 { await Task.yield() }

        #expect(viewModel.snapshot.options.removesEmptiedFolders)

        store.releaseWrites()
        await editing.value
        await until { store.snapshotReads > reads + 1 }
        #expect(viewModel.snapshot.options.removesEmptiedFolders)
        #expect(viewModel.warning == nil)
    }

    @Test("Settings closed stops following the store at once, not at its next change")
    func followingEndsWithTheWindow() async {
        let store = SettingsEdgeStore()
        var viewModel: SettingsViewModel? = await settings(store)
        await viewModel?.reload()
        #expect(store.openListeners == 1)

        viewModel = nil

        await until { store.openListeners == 0 }
        #expect(store.openListeners == 0)
    }

    @Test("An edit refused while another waits behind it is read back once both have finished")
    func refusedEditReadBackAfterTheQueue() async {
        let store = SettingsEdgeStore()
        store.failing = ["options"]
        let viewModel = await settings(store)

        await viewModel.setRemovesEmptiedFolders(true)

        #expect(!viewModel.snapshot.options.removesEmptiedFolders)
        #expect(viewModel.warning != nil)
    }

    @Test("A pinned tag is kept without the spaces around it")
    func pinnedTagIsTrimmed() async {
        let viewModel = await settings(SettingsEdgeStore())

        await viewModel.setPinnedTag("  Keep \n")

        #expect(viewModel.snapshot.exclusions.pinnedTag == "Keep")
    }

    @Test("A pattern typed with spaces around it is the same pattern as without")
    func patternIsTrimmed() async {
        let viewModel = await settings(SettingsEdgeStore())

        await viewModel.addIgnoredPattern("*.tmp")
        await viewModel.addIgnoredPattern("  *.tmp  ")

        #expect(viewModel.snapshot.exclusions.ignoredNameGlobs == ["*.tmp"])
    }

    @Test("A path of spaces is never added: it would stop every tidy")
    func blankPath() async {
        let store = SettingsEdgeStore()
        let viewModel = await settings(store)

        await viewModel.addIgnoredPath(" \n ")

        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths.isEmpty)
    }

    private func folder(_ path: String) -> FolderSummary {
        FolderSummary(id: FolderID(), displayName: URL(filePath: path).lastPathComponent, path: path, hasLostAccess: false)
    }

    @Test("A folder whose name only begins the same is not the folder the file is in")
    func sharedPrefixIsNotInside() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Downloads/a.pdf"),
            in: [folder("/Users/tester/Down")]
        )

        #expect(path == "a.pdf")
    }

    @Test("A remembered folder dropped in whole is kept by its name")
    func knownFolderItself() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Downloads"),
            in: [folder("/Users/tester/Downloads")]
        )

        #expect(path == "Downloads")
    }

    @Test("A path with dots in it is measured once they are resolved")
    func dottedPath() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Downloads/Taxes/../Receipts/r.pdf"),
            in: [folder("/Users/tester/Downloads/")]
        )

        #expect(path == "Receipts/r.pdf")
    }

    @Test("A folder named in another script finds the files inside it")
    func unicodeFolder() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Zdjęcia/Wakacje/plaża.jpg"),
            in: [folder("/Users/tester/Zdjęcia")]
        )

        #expect(path == "Wakacje/plaża.jpg")
    }

    @Test("The dated folder is named for the day where the reader is, across a year's end")
    func datedExampleFollowsTheTimeZone() throws {
        // 23:30 on New Year's Eve in London is already New Year's Day in Auckland.
        let instant = try Date("2026-12-31T23:30:00Z", strategy: .iso8601)
        var london = Calendar(identifier: .gregorian)
        london.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        var auckland = Calendar(identifier: .gregorian)
        auckland.timeZone = try #require(TimeZone(identifier: "Pacific/Auckland"))

        #expect(SettingsViewModel.datedFolderExample(now: instant, calendar: london) == "Tidied 2026-12-31")
        #expect(SettingsViewModel.datedFolderExample(now: instant, calendar: auckland) == "Tidied 2027-01-01")
    }
}

@MainActor
@Suite("FolderProfileViewModel — writes refused, and rules that are not there")
struct FolderProfileEdgeTests {
    private let id = FolderID()

    private func profile(
        _ store: SettingsEdgeStore,
        onChange: @escaping @MainActor () async -> Void = {}
    ) async -> FolderProfileViewModel {
        let viewModel = FolderProfileViewModel(folder: downloads(id), store: store, onChange: onChange)
        await viewModel.load()
        return viewModel
    }

    private func store(rules: [TidyRule], others: [FolderSummary] = []) -> SettingsEdgeStore {
        SettingsEdgeStore(rules: rules, folders: [downloads(id)] + others)
    }

    @Test("A change made elsewhere while a watch edit is on its way shows once it lands, and the edit never flickers back")
    func changeElsewhereWhileWatchEditIsOnItsWay() async throws {
        let edge = store(rules: [rule("a")])
        let viewModel = await profile(edge)
        edge.hold("watch")

        let editing = Task { await viewModel.setWatching(true) }
        await until { edge.isHoldingAWrite }
        // Another window adds a rule and says so.
        try await edge.addCustomRule(rule("b"), at: .last)
        let reads = edge.snapshotReads
        edge.announce()
        await until { edge.snapshotReads > reads }
        for _ in 0 ..< 20 { await Task.yield() }

        #expect(viewModel.watchPolicy.isEnabled)
        #expect(viewModel.rules.count == 1)

        edge.releaseWrites()
        await editing.value
        await until { viewModel.rules.count == 2 }
        #expect(viewModel.rules.count == 2)
        #expect(viewModel.watchPolicy.isEnabled)
    }

    @Test("A folder's settings closed stop following the store at once")
    func profileFollowingEndsWithTheSheet() async {
        let edge = store(rules: [rule("a")])
        var viewModel: FolderProfileViewModel? = await profile(edge)
        #expect(viewModel?.rules.count == 1)
        #expect(edge.openListeners == 1)

        viewModel = nil

        await until { edge.openListeners == 0 }
        #expect(edge.openListeners == 0)
    }

    @Test("A folder that uses every rule says so")
    func summaryEveryRule() async {
        let viewModel = await profile(store(rules: [rule("a"), rule("b")]))

        #expect(viewModel.summary == "Downloads uses every rule in the list.")
        #expect(!viewModel.ruleUse.differs)
    }

    @Test("A folder that leaves rules out counts the ones it uses")
    func summaryLeavesSomeOut() async {
        let other = FolderID()
        let viewModel = await profile(store(rules: [
            rule("a"),
            rule("b", scope: .folders([other])),
            rule("c", scope: .folders([id]))
        ]))

        #expect(viewModel.summary == "Rules Downloads uses: 2 of 3.")
    }

    @Test("A rule switched off in the list is counted by nobody, here or in the total")
    func summaryIgnoresSwitchedOffRules() async {
        let viewModel = await profile(store(rules: [
            rule("a"),
            rule("off", isEnabled: false, scope: .folders([FolderID()]))
        ]))

        #expect(viewModel.summary == "Downloads uses every rule in the list.")
    }

    @Test("A swept folder says it is swept, whatever its rules")
    func summarySwept() async {
        let swept = SettingsEdgeStore(
            rules: [rule("a", scope: .folders([]))],
            folders: [FolderSummary(
                id: id, displayName: "Downloads", path: "/Users/tester/Downloads",
                hasLostAccess: false, archivesInsteadOfSorting: true
            )]
        )
        let viewModel = await profile(swept)

        #expect(viewModel.hasArchiveSweep)
        #expect(viewModel.summary == "Downloads is swept into dated folders instead of being sorted.")
    }

    @Test("Unticking a rule for every folder leaves it on every other folder")
    func untickingARuleForEveryFolder() async {
        let desktop = FolderSummary(id: FolderID(), displayName: "Desktop", path: "/d", hasLostAccess: false)
        let edge = store(rules: [rule("a")], others: [desktop])
        let viewModel = await profile(edge)

        await viewModel.setApplies(false, rule: RuleID("custom.a"))

        #expect(edge.customRules.first?.scope == .folders([desktop.id]))
        #expect(viewModel.rules.first.map(viewModel.applies) == false)
        #expect(viewModel.message == nil)
    }

    @Test("Ticking a rule given to another folder adds this one and keeps that one")
    func tickingKeepsTheOtherFolders() async {
        let other = FolderID()
        let edge = store(rules: [rule("a", scope: .folders([other]))])
        let viewModel = await profile(edge)

        await viewModel.setApplies(true, rule: RuleID("custom.a"))

        #expect(edge.customRules.first?.scope == .folders([other, id]))
    }

    @Test("Unticking the only folder a rule has leaves the rule on no folder, not deleted")
    func untickingTheLastFolder() async {
        let edge = store(rules: [rule("a", scope: .folders([id]))])
        let viewModel = await profile(edge)

        await viewModel.setApplies(false, rule: RuleID("custom.a"))

        #expect(edge.customRules.map(\.name) == ["a"])
        #expect(edge.customRules.first?.scope.appliesNowhere == true)
    }

    @Test("A tick the store refuses says so, and the box shows what is stored")
    func refusedTick() async {
        let edge = store(rules: [rule("a", scope: .folders([]))])
        edge.failing = ["ruleScope"]
        var changes = 0
        let viewModel = await profile(edge) { changes += 1 }

        await viewModel.setApplies(true, rule: RuleID("custom.a"))

        #expect(viewModel.message?.hasPrefix("That rule could not be changed") == true)
        #expect(viewModel.rules.first.map(viewModel.applies) == false)
        // Told anyway: what is on screen elsewhere must be read again either way.
        #expect(changes == 1)
    }

    @Test("A rule that is no longer in the list is ticked for nothing, and nothing is said")
    func tickingAGoneRule() async {
        let edge = store(rules: [rule("a")])
        let viewModel = await profile(edge)

        await viewModel.setApplies(false, rule: RuleID("custom.gone"))

        #expect(viewModel.message == nil)
        #expect(edge.customRules.first?.scope == .allFolders)
    }

    @Test("A destination folder the store refuses says so, and the folder goes on following the global setting")
    func refusedDestinationFolder() async {
        let store = SettingsEdgeStore()
        store.failing = ["folderDestination"]
        var changes = 0
        let viewModel = await profile(store) { changes += 1 }

        await viewModel.setDestinationFolder(at: URL(filePath: "/Users/tester/Sorted"))

        #expect(viewModel.message?.hasPrefix("That folder could not be set as the destination") == true)
        #expect(viewModel.destination.followsGlobal)
        #expect(changes == 1)
    }

    @Test("A folder that follows the global setting, or files in place, has no wrapper to date")
    func datingWithNoFolder() async {
        let store = SettingsEdgeStore()
        store.failing = ["folderDestination"]
        let viewModel = await profile(store)

        await viewModel.setDestinationIsDated(true)
        #expect(viewModel.message == nil)

        store.failing = []
        await viewModel.setDestinationInPlace()
        store.failing = ["folderDestination"]
        await viewModel.setDestinationIsDated(true)
        #expect(viewModel.message == nil)
        #expect(viewModel.destination.setting == .inPlace)
    }

    @Test("A sweep the store refuses says so and stays as it was")
    func refusedSweep() async {
        let store = SettingsEdgeStore(folders: [downloads(id)])
        store.failing = ["sweep"]
        let viewModel = await profile(store)

        await viewModel.setArchiveSweep(true)

        #expect(!viewModel.hasArchiveSweep)
        #expect(viewModel.message?.hasPrefix("The archive sweep could not be changed") == true)
    }

    @Test("Taking up the login offer when the system refuses outright says so")
    func loginOfferThrows() async {
        let store = SettingsEdgeStore()
        store.loginItemThrows = true
        let viewModel = await profile(store)
        await viewModel.setWatching(true)
        #expect(viewModel.launchAtLoginOffer != nil)

        await viewModel.acceptLaunchAtLoginOffer()

        #expect(viewModel.launchAtLoginOffer == nil)
        #expect(viewModel.message?.hasPrefix("Could not change the login item") == true)
    }

    @Test("A rule asked for that this folder has nowhere opens nothing and says nothing")
    func ruleToOpenIsGone() async {
        let store = SettingsEdgeStore()
        let viewModel = FolderProfileViewModel(folder: downloads(id), store: store, opening: RuleID("custom.gone"))
        await viewModel.load()

        #expect(viewModel.takeRuleToOpen() == nil)
        #expect(viewModel.message == nil)
        #expect(viewModel.highlightedRule == nil)
    }

    @Test("The archive sweep asked for from the plan is pointed at, not opened")
    func sweepToOpenIsHighlighted() async {
        let store = SettingsEdgeStore(folders: [downloads(id)])
        let viewModel = FolderProfileViewModel(
            folder: downloads(id), store: store, opening: KindRules.desktopArchive().id
        )
        await viewModel.load()

        #expect(viewModel.takeRuleToOpen() == nil)
        #expect(viewModel.highlightedRule == KindRules.desktopArchive().id)
        #expect(viewModel.message == nil)
    }

    @Test("A rule asked for from the plan opens in the editor, as the rule it is everywhere")
    func ruleToOpenOpensTheSharedRule() async throws {
        let other = FolderID()
        let store = SettingsEdgeStore(
            rules: [rule("a", scope: .folders([id, other]))],
            folders: [downloads(id)]
        )
        let viewModel = FolderProfileViewModel(folder: downloads(id), store: store, opening: RuleID("custom.a"))
        await viewModel.load()

        let editor = try #require(viewModel.takeRuleToOpen())

        #expect(editor.scope == .folders([id, other]))
        #expect(editor.sharedChangeNote != nil)
        #expect(viewModel.takeRuleToOpen() == nil)
    }

    @Test("A rule edited from a folder is the list's rule, changed for every folder it has")
    func editingFromAFolderChangesTheOneRule() async throws {
        let store = SettingsEdgeStore(rules: [rule("pdfs", to: "PDFs"), rule("a", to: "Local")], folders: [downloads(id)])
        var changes = 0
        let viewModel = await profile(store) { changes += 1 }

        let shared = try #require(viewModel.rules.last)
        let editor = try #require(viewModel.makeRuleEditor(editing: shared))
        #expect(editor.knownFolders == ["Local", "PDFs"])
        #expect(editor.scope == .allFolders)
        editor.destination = "Elsewhere"

        #expect(await editor.save())

        #expect(store.customRules.map(\.destinationSubpath) == ["PDFs", "Elsewhere"])
        #expect(store.customRules.last?.scope == .allFolders)
        #expect(viewModel.rules.last?.destinationSubpath == "Elsewhere")
        #expect(changes == 1)
    }

    @Test("A rule added from a folder is given to it alone, and checked first")
    func addingFromAFolder() async throws {
        let store = SettingsEdgeStore(rules: [rule("pdfs")], folders: [downloads(id)])
        let viewModel = await profile(store)

        let editor = viewModel.makeRuleEditor()
        editor.destination = "Receipts"
        var clause = try #require(editor.conditions.first)
        clause.text = "receipt"
        editor.update(clause)

        #expect(await editor.save())

        #expect(store.customRules.map(\.destinationSubpath) == ["Receipts", "pdfs"])
        #expect(store.customRules.first?.scope == .folders([id]))
        #expect(viewModel.rules.first.map(viewModel.applies) == true)
    }

    @Test("A reminder off reads as none set, whatever time it holds")
    func reminderOff() async {
        let store = SettingsEdgeStore()
        let viewModel = await profile(store)

        await viewModel.setScheduleTime(hour: 3, minute: 15)

        #expect(viewModel.scheduleDescription == "No reminder set")
    }

    private var american: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test(
        "A reminder at either end of the day and the week reads as that time and day",
        arguments: [
            (TidySchedule.Cadence.weekly(weekday: 1), 0, 0, "Sunday", "12:00"),
            (.weekly(weekday: 7), 23, 59, "Saturday", "11:59"),
            (.daily, 12, 0, "day", "12:00")
        ]
    )
    func reminderAtTheEnds(cadence: TidySchedule.Cadence, hour: Int, minute: Int, day: String, time: String) {
        let schedule = TidySchedule(isEnabled: true, cadence: cadence, hour: hour, minute: minute)
        let sentence = FolderProfileViewModel.describe(schedule, calendar: american)

        #expect(sentence.hasPrefix("Every \(day) at "))
        #expect(sentence.contains(time))
    }

    /// A weekday no week has is clamped into the week by the schedule itself,
    /// so the sentence names a real day rather than falling back.
    @Test("A weekday outside the week reads as the nearest day in it", arguments: [(0, "Sunday"), (8, "Saturday")])
    func weekdayClamped(weekday: Int, day: String) {
        let schedule = TidySchedule(isEnabled: true, cadence: .weekly(weekday: weekday), hour: 9, minute: 0)

        #expect(FolderProfileViewModel.describe(schedule, calendar: american).hasPrefix("Every \(day) at "))
    }
}
