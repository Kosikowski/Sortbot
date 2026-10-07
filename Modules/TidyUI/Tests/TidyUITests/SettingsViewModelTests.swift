import Foundation
import Testing
import TidyDomain
@testable import TidyUI

private final class SettingsStoreSpy: SettingsStoring, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    var stored: SettingsSnapshot
    var failsWrites = false
    /// What the system actually applies, which may differ from what was asked.
    var launchAtLoginResult: LoginItemState?
    var launchAtLoginThrows = false

    private(set) var savedOptions: [TidyOptions] = []
    private(set) var forgottenFolders: [FolderID] = []

    /// The store's own word that something changed, which a test says.
    let changeSignal = AsyncStream<Void>.makeStream()
    func changes() -> AsyncStream<Void> { changeSignal.stream }

    init(snapshot: SettingsSnapshot) {
        self.stored = snapshot
    }

    func snapshot() async -> SettingsSnapshot { lock.withLock { stored } }

    /// Makes each write take long enough for an unqueued pair to overlap.
    var writeDelay: Duration = .zero
    private var writesInFlight = 0
    /// The most writes ever inside the store at once. More than one means the
    /// order they land in is the order they happen to finish in.
    private(set) var maximumConcurrentWrites = 0

    func updateOptions(_ edit: @escaping @Sendable (inout TidyOptions) -> Void) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            writesInFlight += 1
            maximumConcurrentWrites = max(maximumConcurrentWrites, writesInFlight)
        }
        if writeDelay > .zero { try? await Task.sleep(for: writeDelay) }
        lock.withLock {
            edit(&stored.options)
            savedOptions.append(stored.options)
            writesInFlight -= 1
        }
    }

    private(set) var savedExclusions: [ExclusionPolicy] = []

    func setRule(_ ruleID: RuleID, appliesTo folder: FolderID, _ applies: Bool) async throws {}
    func setArchiveSweep(_ isEnabled: Bool, for id: FolderID) async throws {}
    func updateExclusions(_ edit: @escaping @Sendable (inout ExclusionPolicy) -> Void) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            edit(&stored.exclusions)
            savedExclusions.append(stored.exclusions)
        }
    }


    func addCustomRule(_ rule: TidyRule, at placement: RulePlacement) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { stored.customRules.place(rule, placement) }
    }

    private(set) var savedOrders: [[RuleID]] = []

    func setCustomRuleOrder(_ ids: [RuleID]) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { savedOrders.append(ids) }
    }

    private(set) var updatedRules: [TidyRule] = []

    func updateCustomRule(_ rule: TidyRule) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            updatedRules.append(rule)
            guard let index = stored.customRules.firstIndex(where: { $0.id == rule.id })
            else { return }
            stored.customRules[index] = rule
        }
    }

    func deleteCustomRule(id: RuleID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { stored.customRules.removeAll { $0.id == id } }
    }

    func forgetFolder(id: FolderID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            forgottenFolders.append(id)
            stored.folders.removeAll { $0.id == id }
            // The real store resets the setting with the grant: a destination
            // the app no longer has is not a destination.
            if stored.destination.folderID == id {
                stored.destination = .inPlace
                stored.destinationFolder = nil
            }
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

    func updateWatchPolicy(for id: FolderID, _ edit: @escaping @Sendable (inout WatchPolicy) -> Void) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            var policy = watchPolicies[id] ?? stored.folders.first { $0.id == id }?.watchPolicy ?? .disabled
            edit(&policy)
            watchPolicies[id] = policy
        }
    }

    func setLaunchAtLogin(_ isEnabled: Bool) async throws -> LoginItemState {
        if launchAtLoginThrows { throw Failure.scripted }
        let result = launchAtLoginResult ?? LoginItemState(isOn: isEnabled)
        lock.withLock { stored.loginItem = result }
        return result
    }


    private(set) var enabledRules: [(id: RuleID, isEnabled: Bool)] = []
    private(set) var chosenDestinations: [URL] = []

    /// What a reset puts back, in the spy's terms.
    var shippedRules: [TidyRule] = []
    private(set) var resetCount = 0

    func resetRulesToShipped() async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            resetCount += 1
            stored.customRules = shippedRules
        }
    }

    func setCustomRuleEnabled(_ isEnabled: Bool, id: RuleID) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            enabledRules.append((id, isEnabled))
            if let index = stored.customRules.firstIndex(where: { $0.id == id }) {
                stored.customRules[index].isEnabled = isEnabled
            }
        }
    }

    func setDestinationInPlace() async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock {
            stored.destination = .inPlace
            stored.destinationFolder = nil
        }
    }

    func setDestinationFolder(at url: URL) async throws {
        if failsWrites { throw Failure.scripted }
        let id = FolderID()
        lock.withLock {
            chosenDestinations.append(url)
            stored.destination = .folder(id: id, isDated: stored.destination.isDated)
            stored.destinationFolder = FolderSummary(
                id: id,
                displayName: url.lastPathComponent,
                path: url.path,
                hasLostAccess: false
            )
        }
    }

    func setDestinationIsDated(_ isDated: Bool) async throws {
        if failsWrites { throw Failure.scripted }
        lock.withLock { stored.destination = stored.destination.settingDated(isDated) }
    }


    // MARK: Where one folder files
    func folderDestination(for id: FolderID) async -> FolderDestination { .followingGlobal }
    func setFolderDestination(_ setting: DestinationSetting?, for id: FolderID) async throws {}
    func setFolderDestinationFolder(at url: URL, for id: FolderID) async throws {}
}

private enum Sample {
    static func snapshot(
        folders: [FolderSummary] = []
    ) -> SettingsSnapshot {
        SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: [],
            folders: folders,
            loginItem: .off
        )
    }
}

@MainActor
@Suite("SettingsViewModel")
struct SettingsViewModelTests {
    private func makeViewModel(
        _ snapshot: SettingsSnapshot = Sample.snapshot()
    ) -> (SettingsViewModel, SettingsStoreSpy) {
        let store = SettingsStoreSpy(snapshot: snapshot)
        return (SettingsViewModel(store: store, snapshot: snapshot), store)
    }

    // MARK: Writes from a window that had not caught up

    @Test("A file put on the ignore list elsewhere survives a change made here")
    func neverMoveSurvivesAStaleWindow() async {
        let (viewModel, store) = makeViewModel()
        // The preview's "Never Move This", while Settings sat open.
        store.stored.exclusions.ignoredRelativePaths.insert("taxes.pdf")

        await viewModel.setSkipsHiddenFiles(false)

        #expect(store.stored.exclusions.ignoredRelativePaths.contains("taxes.pdf"))
        #expect(!store.stored.exclusions.skipsHiddenFiles)
    }

    @Test("An option changed elsewhere survives a different option changed here")
    func optionsAreEditedNotReplaced() async {
        let (viewModel, store) = makeViewModel()
        store.stored.options.includesSubfolders = true

        await viewModel.setMovesFolders(true)

        #expect(store.stored.options.includesSubfolders)
        #expect(store.stored.options.movesFolders)
    }

    @Test("A pattern another window already added is not added twice")
    func patternAddedOnce() async {
        let (viewModel, store) = makeViewModel()
        store.stored.exclusions.ignoredNameGlobs.append("*.tmp")

        await viewModel.addIgnoredPattern("*.tmp")

        #expect(store.stored.exclusions.ignoredNameGlobs.filter { $0 == "*.tmp" }.count == 1)
    }

    @Test("The window reads the settings again when the store says they changed")
    func followsTheStore() async {
        let (viewModel, store) = makeViewModel()
        await viewModel.reload()
        store.stored.exclusions.ignoredRelativePaths.insert("from-the-preview.pdf")

        store.changeSignal.continuation.yield()
        for _ in 0 ..< 1_000 where !viewModel.ignoredPaths.contains("from-the-preview.pdf") {
            await Task.yield()
        }

        #expect(viewModel.ignoredPaths.contains("from-the-preview.pdf"))
    }

    // MARK: General options

    @Test("Sorting loose folders is a setting, not only a field on a struct")
    func setsMovesFolders() async {
        let (viewModel, store) = makeViewModel()

        // The planner has honoured this since it was written, and nothing in
        // the app could set it — so every tidy left loose folders alone whether
        // the user wanted that or not.
        await viewModel.setMovesFolders(true)

        #expect(viewModel.snapshot.options.movesFolders)
        #expect(store.savedOptions.last?.movesFolders == true)
    }

    @Test("Changing an option persists it and updates what the UI shows")
    func setsOption() async {
        let (viewModel, store) = makeViewModel()

        await viewModel.setIncludesSubfolders(true)

        #expect(viewModel.snapshot.options.includesSubfolders)
        #expect(store.savedOptions.last?.includesSubfolders == true)
    }

    @Test("Conflict and cloud policies are persisted")
    func setsPolicies() async {
        let (viewModel, store) = makeViewModel()

        await viewModel.setConflictResolution(.skip)
        await viewModel.setDatalessPolicy(.download)

        #expect(store.savedOptions.last?.defaultConflictResolution == .skip)
        #expect(store.savedOptions.last?.datalessPolicy == .download)
    }

    @Test("A failed write surfaces a warning and re-reads the real state")
    func failedWriteIsReported() async {
        let (viewModel, store) = makeViewModel()
        store.failsWrites = true

        await viewModel.setIncludesSubfolders(true)

        #expect(viewModel.warning != nil)
        #expect(!viewModel.snapshot.options.includesSubfolders)
    }

    // MARK: Launch at login

    @Test("Enabling launch at login reflects the state the system actually applied")
    func launchAtLoginEnabled() async {
        let (viewModel, _) = makeViewModel()

        await viewModel.setLaunchAtLogin(true)

        #expect(viewModel.snapshot.loginItem.isOn)
        #expect(viewModel.warning == nil)
    }

    @Test("An item awaiting approval shows as off, with the system's own instruction")
    func launchAtLoginRequiresApproval() async {
        let (viewModel, store) = makeViewModel()
        store.launchAtLoginResult = LoginItemState(
            isOn: false,
            remediation: "Approve Sortbot in System Settings › General › Login Items."
        )

        await viewModel.setLaunchAtLogin(true)

        #expect(!viewModel.snapshot.loginItem.isOn)
        #expect(viewModel.warning?.contains("Approve Sortbot") == true)
    }

    @Test("A silent refusal still tells the user something happened")
    func launchAtLoginRefused() async {
        let (viewModel, store) = makeViewModel()
        store.launchAtLoginResult = LoginItemState(isOn: false)

        await viewModel.setLaunchAtLogin(true)

        #expect(!viewModel.snapshot.loginItem.isOn)
        #expect(viewModel.warning != nil)
    }

    /// What the store says when macOS refused, in the login item's own
    /// words, is what the person reads — not the generic complaint, which
    /// is for a refusal nobody explained.
    @Test("A refusal the store explains is shown as it explains it")
    func launchAtLoginRefusalIsExplained() async {
        let (viewModel, store) = makeViewModel()
        let refusal = "macOS didn't add Sortbot to your login items. Try again, or add it in System Settings › General › Login Items."
        store.launchAtLoginResult = LoginItemState(isOn: false, remediation: refusal)

        await viewModel.setLaunchAtLogin(true)

        #expect(viewModel.warning == refusal)
        #expect(viewModel.snapshot.loginItem.remediation == refusal)
    }

    @Test("Turning the item off raises no warning, whatever the system still says about approving it")
    func launchAtLoginOffNeedsNoAdvice() async {
        let (viewModel, store) = makeViewModel()
        store.launchAtLoginResult = LoginItemState(
            isOn: false,
            remediation: "Approve Sortbot in System Settings › General › Login Items."
        )

        await viewModel.setLaunchAtLogin(false)

        #expect(!viewModel.snapshot.loginItem.isOn)
        #expect(viewModel.warning == nil)
    }

    @Test("A switch that ends up where it was put clears the warning left by an earlier refusal")
    func launchAtLoginSuccessClearsTheWarning() async {
        let (viewModel, store) = makeViewModel()
        store.launchAtLoginResult = LoginItemState(isOn: false, remediation: "refused")
        await viewModel.setLaunchAtLogin(true)
        #expect(viewModel.warning == "refused")

        store.launchAtLoginResult = LoginItemState(isOn: true)
        await viewModel.setLaunchAtLogin(true)

        #expect(viewModel.warning == nil)
    }

    @Test("A thrown login-item error never leaves the switch lying")
    func launchAtLoginThrows() async {
        let (viewModel, store) = makeViewModel()
        store.launchAtLoginThrows = true

        await viewModel.setLaunchAtLogin(true)

        #expect(!viewModel.snapshot.loginItem.isOn)
        #expect(viewModel.warning != nil)
    }

    // MARK: The rule list

    private func customRule(_ id: String, folder: String = "Somewhere") -> TidyRule {
        TidyRule(
            id: RuleID(id),
            name: id,
            destinationSubpath: folder,
            condition: .nameContains(id)
        )
    }

    private func withRules(_ rules: [TidyRule]) -> SettingsSnapshot {
        var snapshot = Sample.snapshot()
        snapshot.customRules = rules
        return snapshot
    }

    @Test("Dragging a rule persists the whole list's new order")
    func reorderRules() async {
        let (viewModel, store) = makeViewModel(withRules([
            customRule("design"),
            customRule("images")
        ]))

        await viewModel.moveCustomRules(fromOffsets: IndexSet(integer: 1), toOffset: 0)

        #expect(viewModel.snapshot.customRules.map(\.id.rawValue) == ["images", "design"])
        #expect(store.savedOrders.last == [RuleID("images"), RuleID("design")])
    }

    @Test("The editor is offered every folder already in use, once each")
    func knownFoldersAreDeduplicated() {
        let (viewModel, _) = makeViewModel(withRules([
            customRule("a", folder: "images"),
            customRule("b", folder: "Finance/Invoices")
        ]))

        #expect(viewModel.knownFolders == ["Finance/Invoices", "images"])
    }

    @Test("Restoring the default rules asks the store, then shows what it kept")
    func restoreDefaultRules() async {
        let (viewModel, store) = makeViewModel()
        let shipped = TidyRule(
            id: RuleID("example.invoices"),
            name: "Invoices",
            destinationSubpath: "Finance/Invoices",
            condition: .nameContains("invoice"),
            isEnabled: false
        )
        store.shippedRules = [shipped]

        await viewModel.resetRulesToShipped()

        #expect(store.resetCount == 1)
        #expect(viewModel.snapshot.customRules == [shipped])
    }

    // MARK: Exclusions

    @Test("Name patterns are added, de-duplicated and removed")
    func ignoredPatterns() async {
        let (viewModel, _) = makeViewModel()

        await viewModel.addIgnoredPattern("*.tmp")
        await viewModel.addIgnoredPattern("*.tmp")
        await viewModel.addIgnoredPattern("  ")

        #expect(viewModel.snapshot.exclusions.ignoredNameGlobs == ["*.tmp"])

        await viewModel.removeIgnoredPattern("*.tmp")
        #expect(viewModel.snapshot.exclusions.ignoredNameGlobs.isEmpty)
    }

    @Test("Clearing the pinned tag removes it rather than storing an empty string")
    func pinnedTag() async {
        let (viewModel, _) = makeViewModel()

        await viewModel.setPinnedTag("Pinned")
        #expect(viewModel.snapshot.exclusions.pinnedTag == "Pinned")

        await viewModel.setPinnedTag("   ")
        #expect(viewModel.snapshot.exclusions.pinnedTag == nil)
    }

    @Test("Hidden-file and alias policies are persisted")
    func exclusionToggles() async {
        let (viewModel, store) = makeViewModel()

        await viewModel.setSkipsHiddenFiles(false)
        await viewModel.setSkipsSymbolicLinks(false)

        let stored = await store.snapshot()
        #expect(!stored.exclusions.skipsHiddenFiles)
        #expect(!stored.exclusions.skipsSymbolicLinks)
    }

    // MARK: Folders

    @Test("Forgetting a folder removes it from the list and the store")
    func forgetFolder() async {
        let folderID = FolderID()
        let (viewModel, store) = makeViewModel(
            Sample.snapshot(folders: [
                FolderSummary(
                    id: folderID,
                    displayName: "Downloads",
                    path: "/Users/tester/Downloads",
                    hasLostAccess: false
                )
            ])
        )

        await viewModel.forgetFolder(id: folderID)

        #expect(viewModel.snapshot.folders.isEmpty)
        #expect(store.forgottenFolders == [folderID])
    }

    @Test("Reload picks up state changed elsewhere")
    func reload() async {
        let (viewModel, store) = makeViewModel()
        store.stored.options.includesSubfolders = true

        await viewModel.reload()

        #expect(viewModel.snapshot.options.includesSubfolders)
    }

    @Test("A warning can be dismissed")
    func dismissWarning() async {
        let (viewModel, store) = makeViewModel()
        store.failsWrites = true
        await viewModel.setIncludesSubfolders(true)
        #expect(viewModel.warning != nil)

        viewModel.dismissWarning()

        #expect(viewModel.warning == nil)
    }
}

@MainActor
@Suite("SettingsViewModel — exclusion hygiene")
struct SettingsExclusionTests {
    @Test("An empty ignored path is refused — it would exclude every file")
    func rejectsEmptyIgnoredPath() async {
        let snapshot = SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: [],
            folders: [],
            loginItem: .off
        )
        let store = SettingsStoreSpy(snapshot: snapshot)
        let viewModel = SettingsViewModel(store: store, snapshot: snapshot)

        await viewModel.addIgnoredPath("   ")

        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths.isEmpty)

        await viewModel.addIgnoredPath("  Projects  ")
        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths == ["Projects"])
    }
}

@MainActor
@Suite("SettingsViewModel — one settings write at a time")
struct SettingsWriteOrderTests {
    @Test("One write finishes before the next begins, so the store cannot reorder them")
    func writesNeverOverlap() async {
        let snapshot = Sample.snapshot()
        let store = SettingsStoreSpy(snapshot: snapshot)
        store.writeDelay = .milliseconds(20)
        let viewModel = SettingsViewModel(store: store, snapshot: snapshot)

        // Fired and forgotten, exactly as the SwiftUI bindings do it. Left
        // unqueued, both are inside the store at once and whichever finishes
        // last is the value that stays — which need not be the one set last.
        async let first: Void = viewModel.setIncludesSubfolders(true)
        async let second: Void = viewModel.setRemovesEmptiedFolders(true)
        _ = await (first, second)

        #expect(store.savedOptions.count == 2)
        #expect(store.maximumConcurrentWrites == 1)
    }

    @Test("Every change made is still the change saved")
    func nothingIsLostToTheQueue() async {
        let snapshot = Sample.snapshot()
        let store = SettingsStoreSpy(snapshot: snapshot)
        store.writeDelay = .milliseconds(5)
        let viewModel = SettingsViewModel(store: store, snapshot: snapshot)

        await viewModel.setIncludesSubfolders(true)
        await viewModel.setRemovesEmptiedFolders(true)
        await viewModel.setConflictResolution(.skip)

        #expect(store.savedOptions.last?.includesSubfolders == true)
        #expect(store.savedOptions.last?.removesEmptiedFolders == true)
        #expect(store.savedOptions.last?.defaultConflictResolution == .skip)
    }

    @Test("Forgetting the destination folder stops the window naming it")
    func forgettingTheDestinationRefreshesTheWindow() async {
        let archive = FolderSummary(
            id: FolderID(),
            displayName: "Archive",
            path: "/Users/tester/Archive",
            hasLostAccess: false
        )
        var snapshot = Sample.snapshot()
        snapshot.folders = [archive]
        snapshot.destination = .folder(id: archive.id, isDated: false)
        snapshot.destinationFolder = archive
        let store = SettingsStoreSpy(snapshot: snapshot)
        let viewModel = SettingsViewModel(store: store, snapshot: snapshot)

        await viewModel.forgetFolder(id: archive.id)

        // The store resets the setting when the grant goes; the window used to
        // go on offering the folder until it was reopened.
        #expect(viewModel.snapshot.destination.folderID == nil)
        #expect(viewModel.snapshot.destinationFolder == nil)
    }
}

/// "Never Move This" put files on this list and nothing ever took them off:
/// there was no ignore-list UI at all, in an app whose promise is that nothing
/// it does is a one-way door.
@MainActor
@Suite("SettingsViewModel — the ignore list")
struct IgnoreListTests {
    private func makeViewModel(
        ignored: Set<String> = [],
        folders: [FolderSummary] = []
    ) -> (SettingsViewModel, SettingsStoreSpy) {
        let snapshot = SettingsSnapshot(
            options: .standard,
            exclusions: ExclusionPolicy(ignoredRelativePaths: ignored),
            customRules: [],
            folders: folders,
            loginItem: .off
        )
        let store = SettingsStoreSpy(snapshot: snapshot)
        return (SettingsViewModel(store: store, snapshot: snapshot), store)
    }

    private func folder(_ path: String) -> FolderSummary {
        FolderSummary(
            id: FolderID(),
            displayName: URL(filePath: path).lastPathComponent,
            path: path,
            hasLostAccess: false
        )
    }

    @Test("A file taken off the list is moved again, and the change is saved")
    func removingAPathPersists() async {
        let (viewModel, store) = makeViewModel(ignored: ["Taxes 2025.pdf", "Projects"])

        await viewModel.removeIgnoredPath("Projects")

        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths == ["Taxes 2025.pdf"])
        #expect(store.savedExclusions.last?.ignoredRelativePaths == ["Taxes 2025.pdf"])
    }

    @Test("Removing something that is not on the list changes nothing")
    func removingAnAbsentPathIsHarmless() async {
        let (viewModel, _) = makeViewModel(ignored: ["Projects"])

        await viewModel.removeIgnoredPath("Nothing")

        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths == ["Projects"])
    }

    @Test("The list reads in the order the Finder would put it in")
    func theListIsSortedTheWayPeopleRead() async {
        let (viewModel, _) = makeViewModel(
            ignored: ["Item 10", "Item 2", "Zebra", "Zdjęcia"]
        )

        // `<` on String compares scalar values: it puts "Item 10" before
        // "Item 2" and strands every accented name after "Z".
        #expect(viewModel.ignoredPaths == ["Item 2", "Item 10", "Zdjęcia", "Zebra"])
    }

    @Test("A file dropped in from a folder the app knows is kept relative to it")
    func aDroppedFileIsMeasuredAgainstAKnownFolder() async {
        let (viewModel, _) = makeViewModel(folders: [folder("/Users/tester/Downloads")])

        await viewModel.addIgnoredFile(at: URL(filePath: "/Users/tester/Downloads/Taxes/2025.pdf"))

        // The list is written in paths relative to whatever folder is being
        // tidied, which is also what "Never Move This" stores.
        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths == ["Taxes/2025.pdf"])
    }

    @Test("A file from outside every known folder is kept by name")
    func aStrangerIsKeptByName() async {
        let (viewModel, _) = makeViewModel(folders: [folder("/Users/tester/Downloads")])

        await viewModel.addIgnoredFile(at: URL(filePath: "/Users/tester/Documents/Notes.txt"))

        // Which is what its relative path would be if it sat at the top of a
        // folder the user later tidies.
        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths == ["Notes.txt"])
    }

    @Test("A folder inside another remembered folder gives the shorter path")
    func theDeepestKnownFolderWins() {
        let path = SettingsViewModel.ignorePath(
            for: URL(filePath: "/Users/tester/Downloads/Taxes/2025.pdf"),
            in: [folder("/Users/tester"), folder("/Users/tester/Downloads")]
        )

        #expect(path == "Taxes/2025.pdf")
    }

    @Test("A folder is added as itself, taking its whole subtree with it")
    func aDroppedFolderIsAddedWhole() async {
        let (viewModel, _) = makeViewModel(folders: [folder("/Users/tester/Downloads")])

        await viewModel.addIgnoredFile(at: URL(filePath: "/Users/tester/Downloads/Taxes"))

        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths == ["Taxes"])
        // `ExclusionPolicy` treats an ignored folder as covering everything
        // under it, so one entry is the whole subtree.
        #expect(
            viewModel.snapshot.exclusions.excludes(
                FileCandidate(relativePath: "Taxes/2025.pdf")
            )
        )
    }

    @Test("Adding the same file twice leaves one entry")
    func addingTwiceIsIdempotent() async {
        let (viewModel, _) = makeViewModel(folders: [folder("/Users/tester/Downloads")])
        let url = URL(filePath: "/Users/tester/Downloads/Notes.txt")

        await viewModel.addIgnoredFile(at: url)
        await viewModel.addIgnoredFile(at: url)

        #expect(viewModel.snapshot.exclusions.ignoredRelativePaths == ["Notes.txt"])
    }
}

@MainActor
@Suite("SettingsViewModel — where tidied files go")
struct SettingsDestinationTests {
    private func makeViewModel(
        rules: [TidyRule] = []
    ) -> (SettingsViewModel, SettingsStoreSpy) {
        let snapshot = SettingsSnapshot(
            options: .standard,
            exclusions: .standard,
            customRules: rules,
            folders: [],
            loginItem: .off
        )
        let spy = SettingsStoreSpy(snapshot: snapshot)
        return (SettingsViewModel(store: spy, snapshot: snapshot), spy)
    }

    @Test("Filing in place is the default")
    func defaultsToInPlace() {
        let (viewModel, _) = makeViewModel()

        #expect(viewModel.snapshot.destination == .inPlace)
        #expect(viewModel.snapshot.destinationFolder == nil)
    }

    @Test("Choosing a folder files into it, and names it for the reader")
    func choosingAFolder() async {
        let (viewModel, spy) = makeViewModel()
        let url = URL(fileURLWithPath: "/Users/tester/Archive", isDirectory: true)

        await viewModel.setDestinationFolder(at: url)

        #expect(spy.chosenDestinations == [url])
        #expect(viewModel.snapshot.destination.folderID != nil)
        // The setting holds an id; a path is what a person recognises.
        #expect(viewModel.snapshot.destinationFolder?.path == url.path)
    }

    @Test("Going back to in place drops the folder with it")
    func backToInPlace() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.setDestinationFolder(at: URL(fileURLWithPath: "/Users/tester/Archive"))

        await viewModel.setDestinationInPlace()

        #expect(viewModel.snapshot.destination == .inPlace)
        #expect(viewModel.snapshot.destinationFolder == nil)
    }

    @Test("The dated wrapper is kept when the folder is changed")
    func datedSurvivesAChangeOfFolder() async {
        let (viewModel, _) = makeViewModel()
        await viewModel.setDestinationFolder(at: URL(fileURLWithPath: "/Users/tester/Archive"))
        await viewModel.setDestinationIsDated(true)

        await viewModel.setDestinationFolder(at: URL(fileURLWithPath: "/Users/tester/Other"))

        // It is a preference about how tidies are filed, not about which folder.
        #expect(viewModel.snapshot.destination.isDated)
    }

    @Test("Filing in place has no dated wrapper to turn on")
    func inPlaceIsNeverDated() async {
        let (viewModel, _) = makeViewModel()

        await viewModel.setDestinationIsDated(true)

        // A dated folder inside the folder being tidied is the archive sweep,
        // which is its own rule.
        #expect(!viewModel.snapshot.destination.isDated)
    }

    @Test("The dated folder example is this tidy's, not a date written into the copy")
    func datedExampleIsComputed() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try! #require(TimeZone(identifier: "UTC"))

        let example = SettingsViewModel.datedFolderExample(now: day, calendar: calendar)

        #expect(example == "Sorted 2027-01-15")
    }

    @Test("An example rule is taken up by switching it on")
    func enablingACustomRule() async {
        let rule = ExampleRules.invoices
        let (viewModel, spy) = makeViewModel(rules: [rule])

        await viewModel.setCustomRuleEnabled(true, id: rule.id)

        #expect(spy.enabledRules.map(\.id) == [rule.id])
        #expect(spy.enabledRules.map(\.isEnabled) == [true])
        #expect(viewModel.snapshot.customRules.first?.isEnabled == true)
    }

    @Test("A rule that could not be switched on says so and shows what is stored")
    func enablingAFailedRuleResyncs() async {
        let rule = ExampleRules.invoices
        let (viewModel, spy) = makeViewModel(rules: [rule])
        spy.failsWrites = true

        await viewModel.setCustomRuleEnabled(true, id: rule.id)

        #expect(viewModel.warning != nil)
        // Reloaded from the store, so the row cannot go on showing a change
        // that was refused.
        #expect(viewModel.snapshot.customRules.first?.isEnabled == false)
    }
}

extension SettingsStoreSpy {
    func tidyAccess() async -> TidyAccess { .unlocked }
}

@MainActor
@Suite("SettingsViewModel — a rule asked for from a folder's plan")
struct RuleOpeningTests {
    private let folder = FolderID()
    private let pdfs = TidyRule(id: RuleID("builtin.pdfs"), name: "PDFs", destinationSubpath: "PDFs", condition: .pathExtensionIn(["pdf"]))
    /// More than the sentence builder can show: a clause turned inside out.
    private let notDrafts = TidyRule(
        id: RuleID("custom.notdrafts"), name: "Finished", destinationSubpath: "Finished",
        condition: .not(.nameContains("draft"))
    )
    private var local: TidyRule {
        TidyRule(
            id: RuleID("custom.local"), name: "Local", destinationSubpath: "Local",
            condition: .nameContains("x"), scope: .folders([folder])
        )
    }

    private func model() -> SettingsViewModel {
        let snapshot = SettingsSnapshot(
            options: .standard, exclusions: .standard, customRules: [pdfs, notDrafts, local], folders: [], loginItem: .off
        )
        return SettingsViewModel(store: SettingsStoreSpy(snapshot: snapshot), snapshot: snapshot)
    }

    @Test("A rule of the list opens in the editor, from a folder's plan or none")
    func listRule() async {
        #expect(await model().opening(rule: pdfs.id, from: folder) == .editor(pdfs))
        #expect(await model().opening(rule: pdfs.id, from: nil) == .editor(pdfs))
    }

    /// One rule wherever it applies: there is no copy of it in the folder to
    /// change instead.
    @Test("A rule given to the folder alone opens in the same editor as any other")
    func folderOnlyRuleOpensInTheEditor() async {
        #expect(await model().opening(rule: local.id, from: folder) == .editor(local))
    }

    @Test("The archive sweep is changed in the folder's settings, where its switch is")
    func sweepOpensInTheFolder() async {
        #expect(await model().opening(rule: KindRules.desktopArchive().id, from: folder) == .inFolder(folder))
    }

    @Test("The archive sweep asked for with no folder has nowhere to open")
    func sweepWithoutAFolder() async {
        let viewModel = model()

        #expect(await viewModel.opening(rule: KindRules.desktopArchive().id, from: nil) == .unavailable)
        #expect(viewModel.ruleNotice != nil)
    }

    @Test("A rule the editor cannot hold says so, rather than nothing happening")
    func notEditable() async {
        let viewModel = model()

        #expect(await viewModel.opening(rule: notDrafts.id, from: folder) == .unavailable)
        #expect(viewModel.ruleNotice?.contains("Finished") == true)

        viewModel.dismissRuleNotice()
        #expect(viewModel.ruleNotice == nil)
    }

    @Test("A rule gone since the plan was made says so")
    func missing() async {
        let viewModel = model()

        #expect(await viewModel.opening(rule: RuleID("custom.gone"), from: nil) == .unavailable)
        #expect(viewModel.ruleNotice != nil)
    }
}
