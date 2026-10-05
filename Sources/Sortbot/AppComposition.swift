import Foundation
import PurchaseCore
import PurchaseLaunch
import TidyApplication
import TidyDomain
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI

/// The composition root: the one place that knows every concrete type.
///
/// Everything below this layer talks to protocols, which is what keeps the
/// domain testable without a file system and the UI testable without a sandbox.
@MainActor
final class AppComposition {
    let mainViewModel: MainViewModel
    let historyViewModel: HistoryViewModel
    let menuBarViewModel: MenuBarViewModel
    /// Shared by the main window and Settings, so a rule in the plan can be
    /// opened where it is edited.
    let settingsNavigator = SettingsNavigator()
    /// The App Store, or in a debug build given a scenario, a simulated one.
    let storeLaunch: StoreLaunch
    /// Put into every window that can show the unlock.
    var purchaseStore: PurchaseStore { storeLaunch.store }
    #if DEBUG
    /// Settings › StoreKit.
    let storeKitTesting: StoreKitTesting
    #endif
    private let workflow: AppTidyWorkflow
    private let settingsStore: AppSettingsStore
    private let stateStore: AppStateStore
    private let watchService: FolderWatchService
    private let reminders: ReminderScheduler
    private let ruleSuggester: any RuleSuggesting
    /// Kept so the app can ask whether a tidy is mid-flight before it quits.
    ///
    /// Held as the narrow port rather than as the coordinator: the delegate's
    /// only business with a tidy is whether one is happening, and it has no
    /// reason to be able to start another. That is what the port says it is for,
    /// and this is the one place that was supposed to use it.
    private let uninterruptibleWork: any UninterruptibleWorkReporting

    /// - Parameter directory: where the app's state and journal live. Injectable
    ///   so a test can build the whole root against a temporary folder instead of
    ///   writing into the real `~/Library/Application Support`.
    convenience init(directory: URL) throws {
        try self.init(adapters: .live(directory: directory))
    }

    init(adapters: AppAdapters, menuBarViewModel: MenuBarViewModel = MenuBarViewModel()) throws {
        let stateStore = try AppStateStore(directory: adapters.stateDirectory)
        let journal = adapters.journal
        let reminders = ReminderScheduler(backend: adapters.reminders)
        self.reminders = reminders

        let purchases = adapters.store
        storeLaunch = purchases
        if purchases.isSimulated {
            AppLog.purchases.notice("This launch runs on a simulated store")
        }
        let accessGate = StoreTidyAccessGate(store: purchases.store, freeTidies: stateStore)

        // The menu bar lists the folders the app remembers, so anything that
        // changes which those are, or whether one can be opened, tells it.
        let foldersChanged: @Sendable () async -> Void = { [stateStore] in
            await Self.refreshMenuBarFolders(stateStore: stateStore, menuBar: menuBarViewModel)
        }

        // One policy, shared: the coordinator refuses a folder it is asked to
        // read or write, and the settings store refuses one being chosen as a
        // destination. Two copies is how they would come to disagree.
        let protectedLocations = ProtectedLocationPolicy(
            homeDirectoryPath: adapters.homeDirectoryPath
        )

        let coordinator = TidyCoordinator(
            scanner: adapters.scanner,
            mover: adapters.mover,
            journal: journal,
            access: adapters.folderAccess(stateStore),
            materializer: adapters.materializer,
            protectedLocations: protectedLocations,
            appVersion: Bundle.main.appVersion
        )
        self.uninterruptibleWork = coordinator

        let watchService = FolderWatchService(
            observer: adapters.folderChanges,
            coordinator: coordinator,
            access: adapters.folderAccess(stateStore),
            onFilesRescued: { [stateStore] folderID, paths in
                // The user put these back themselves, so stop proposing the move.
                try? await stateStore.updateProfile(for: folderID) { profile in
                    for path in paths {
                        profile.watchPolicy.learnException(path)
                    }
                }
            },
            onAccessLost: { [stateStore] folderID in
                // The same note the interactive path leaves, so a folder the
                // watch found shut is flagged for re-granting instead of just
                // going quiet.
                try? await stateStore.markAccessLost(id: folderID)
                await foldersChanged()
            }
        )
        self.watchService = watchService

        workflow = AppTidyWorkflow(
            coordinator: coordinator,
            stateStore: stateStore,
            suggestionService: CategorySuggestionService(
                access: adapters.folderAccess(stateStore),
                extractor: adapters.textExtractor,
                categoriser: adapters.categoriser
            ),
            access: adapters.folderAccess(stateStore),
            accessGate: accessGate,
            bookmarks: adapters.bookmarks,
            finder: adapters.finder,
            onFoldersChanged: foldersChanged
        )
        let mainViewModel = MainViewModel(workflow: workflow)
        self.mainViewModel = mainViewModel

        // Built after the watch service and the main window's view model so it
        // can hand every change straight to both: settings used to reach only the interactive preview, and a folder
        // being watched went on counting by whatever was in force at launch.
        settingsStore = AppSettingsStore(
            state: stateStore,
            loginItem: LoginItemService(backend: adapters.loginItems),
            reminders: reminders,
            protectedLocations: protectedLocations,
            accessGate: accessGate,
            bookmarks: adapters.bookmarks,
            onSchedulesChanged: { [stateStore] in
                await Self.applyReminders(stateStore: stateStore, reminders: reminders)
            },
            onWatchedConfigurationChanged: { [stateStore] in
                await Self.applyWatchedFolders(stateStore: stateStore, watchService: watchService)
                // Forgetting a folder and choosing where tidies file both come
                // through here, and both change the folders the main window
                // offers as well as the menu bar's: a forgotten one left there
                // failed on a click, the app no longer holding it.
                await foldersChanged()
                await mainViewModel.refreshRecentFolders()
                // And the plan on screen, which is where a rule someone wants to
                // change is noticed: it shows the change without the folder
                // being opened again.
                await mainViewModel.planInputsChanged()
            }
        )

        // The plan can make a rule from files picked in it. The editor saves
        // through the settings store, whose change re-plans the preview.
        mainViewModel.ruleEditorFactory = { [settingsStore, ruleSuggester = adapters.ruleSuggester] seed, folder, onCreated in
            let knownFolders = RuleEditorViewModel.knownFolders(
                in: await settingsStore.snapshot().customRules.map(\.destinationSubpath)
            )
            return RuleEditorViewModel(
                seed: seed,
                store: settingsStore,
                suggester: ruleSuggester,
                folderID: folder.id,
                folderName: folder.displayName,
                knownFolders: knownFolders,
                onSaved: onCreated
            )
        }
        historyViewModel = HistoryViewModel(workflow: workflow)
        #if DEBUG
        storeKitTesting = StoreKitTesting(
            launch: purchases,
            freeTidies: stateStore,
            gate: accessGate,
            changed: { await mainViewModel.refreshAccess() }
        )
        #endif

        self.stateStore = stateStore
        self.ruleSuggester = adapters.ruleSuggester
        self.menuBarViewModel = menuBarViewModel
    }

    /// Where the unreadable settings file was left, when this launch found one.
    ///
    /// Asked at launch and said out loud: a user whose rules and folder grants
    /// were destroyed opens a settings window that looks exactly like a first
    /// run, and nothing else in the app would ever mention it.
    func damagedSettingsFile() async -> URL? {
        await stateStore.damagedStateFile
    }

    /// Starts watching whatever the user has opted into, and keeps the menu bar
    /// in step with it.
    func startWatching() {
        Task { await self.applyReminders() }
        Task { await Self.refreshMenuBarFolders(stateStore: self.stateStore, menuBar: self.menuBarViewModel) }
        // No capture list: the loop calls back into `self` anyway, so listing
        // the two properties only hid that.
        Task {
            await self.applyWatchedFolders()
            for await statuses in await self.watchService.statusUpdates() {
                self.menuBarViewModel.update(statuses.map(WatchedFolderStatus.init(watch:)))
            }
        }
    }

    /// The folders the window offers as chips, for the menu bar to list the
    /// first of: the same order, and without the folder tidies file into.
    private static func refreshMenuBarFolders(
        stateStore: AppStateStore,
        menuBar: MenuBarViewModel
    ) async {
        let recent = await stateStore.currentState().chipFolders.map(AppTidyWorkflow.chip(for:))
        menuBar.updateRecentFolders(recent)
    }

    /// Re-reads which folders should be watched, and how.
    ///
    /// Called at launch and after every settings change that watching reads, so
    /// turning watching off — or editing the rules it counts by — takes effect
    /// at once rather than at the next launch.
    func applyWatchedFolders() async {
        await Self.applyWatchedFolders(stateStore: stateStore, watchService: watchService)
    }

    private static func applyWatchedFolders(
        stateStore: AppStateStore,
        watchService: FolderWatchService
    ) async {
        let state = await stateStore.currentState()

        // The same filing the interactive preview would use — the same
        // function, not a second copy of it. Two copies is how the menu bar
        // came to badge a folder as ready for a tidy the preview would then
        // refuse.
        //
        // Resolved per folder rather than once, because a folder can now file
        // somewhere of its own (spec 03 §5.3). That also narrows what a missing
        // destination costs: it used to stop watching everything, and now it
        // stops watching the folders that were actually filing into it.
        let moment = Date()
        var watched: [WatchedFolder] = []
        var unreachable = 0

        for folder in state.watchedFolders {
            let filing: Filing
            do {
                filing = try Filing.resolve(from: state, forFolder: folder.id, now: moment)
            } catch {
                // Counting "N files ready" for a folder whose destination has
                // gone would be offering a preview that can only fail, which is
                // what watching exists not to do.
                unreachable += 1
                continue
            }

            watched.append(
                WatchedFolder(
                    folder: FolderReference(
                        id: folder.id,
                        url: URL(fileURLWithPath: folder.lastKnownPath)
                    ),
                    policy: folder.profile.watchPolicy,
                    rules: state.ruleSet(forFolder: folder.id),
                    exclusions: state.exclusions,
                    options: filing.options,
                    destination: filing.destination,
                    hasDatedDestination: state.destination(forFolder: folder.id).isDated
                )
            )
        }

        if unreachable > 0 {
            AppLog.watching.error(
                "Stopped watching \(unreachable) folders whose destination cannot be found"
            )
        }
        await watchService.setWatchedFolders(watched)
    }

    func stopWatching() async {
        await watchService.stopAll()
    }

    /// True while a tidy or undo is somewhere between being asked for and having
    /// its outcome recorded.
    var isWorkInFlight: Bool {
        get async { await uninterruptibleWork.isWorkInFlight }
    }

    /// Lets go of the folders and waits for anything mid-move to finish.
    ///
    /// Watching stops first so nothing new can be started while waiting, and
    /// only then does the app wait on what was already under way: a tidy
    /// interrupted between the move and the record is the one thing that leaves
    /// a folder rearranged with no way back.
    func finishWorkBeforeQuitting() async {
        await stopWatching()
        await uninterruptibleWork.waitUntilWorkCompletes()
    }

    func applyReminders() async {
        await Self.applyReminders(stateStore: stateStore, reminders: reminders)
    }

    /// Keeps the system's reminders in step with the folders that want them.
    private static func applyReminders(
        stateStore: AppStateStore,
        reminders: ReminderScheduler
    ) async {
        let scheduled = await stateStore.currentState().scheduledFolders.map {
            Reminder(
                folderID: $0.id,
                folderName: $0.displayName,
                schedule: $0.profile.schedule
            )
        }
        await reminders.apply(scheduled)
    }

    func openFolders(_ urls: [URL], origin: FolderOrigin) {
        Task { await mainViewModel.open(urls: urls, origin: origin) }
    }

    /// Every folder the app holds a grant for.
    ///
    /// The full list, not the chips. `chipFolders` caps at five and leaves the
    /// destination folder out, which is right for a row of buttons and wrong for
    /// everything else: a Shortcuts action built against a folder that later
    /// dropped out of the top five stopped resolving, and the menu bar could
    /// offer a preview of a watched folder it then could not open.
    func rememberedFolders() async -> [RecentFolder] {
        await workflow.grantedFolders()
    }

    func openRecentFolder(id: FolderID) async {
        guard let folder = await workflow.grantedFolders().first(where: { $0.id == id }) else {
            return
        }
        await mainViewModel.openRecent(folder)
    }

    /// The settings window's view model, built once and then kept by the scene.
    ///
    /// Current state is `SettingsView`'s job, not this one's: it reloads when it
    /// appears and again whenever the app becomes active, which is what catches
    /// a login item the user revoked in System Settings. This used to claim to
    /// be built on demand, which is not what the `Settings` scene does with it.
    func makeSettingsViewModel() async -> SettingsViewModel {
        SettingsViewModel(
            store: settingsStore,
            snapshot: await settingsStore.snapshot(),
            suggester: ruleSuggester
        )
    }
}

/// Adapts the coordinator and the stores to what the UI needs, and owns the one
/// piece neither of them can do alone: turning a URL the user just handed us
/// into a persisted grant.
final class AppTidyWorkflow: TidyWorkflowProviding {
    private let coordinator: any TidyCoordinating
    private let stateStore: any FolderStateStoring
    private let suggestionService: any SuggestionProviding
    private let bookmarks: any BookmarkMaking
    private let access: any FolderAccessing
    private let finder: any FinderRevealing
    private let accessGate: any TidyAccessGating
    private let now: @Sendable () -> Date
    /// Told when a folder is remembered or found shut, so the menu bar's list
    /// of recent folders is never one behind the window's.
    private let onFoldersChanged: @Sendable () async -> Void

    init(
        coordinator: any TidyCoordinating,
        stateStore: any FolderStateStoring,
        suggestionService: any SuggestionProviding,
        access: any FolderAccessing,
        accessGate: any TidyAccessGating,
        bookmarks: any BookmarkMaking = SecurityScopedBookmarks(),
        finder: any FinderRevealing = WorkspaceFinder(),
        now: @escaping @Sendable () -> Date = Date.init,
        onFoldersChanged: @escaping @Sendable () async -> Void = {}
    ) {
        self.coordinator = coordinator
        self.stateStore = stateStore
        self.suggestionService = suggestionService
        self.access = access
        self.accessGate = accessGate
        self.bookmarks = bookmarks
        self.finder = finder
        self.now = now
        self.onFoldersChanged = onFoldersChanged
    }

    func tidyAccess() async -> TidyAccess {
        await accessGate.access()
    }

    func setAside(_ urls: [URL], origin: FolderOrigin) {
        for url in urls {
            bookmarks.setAside(url, origin: origin)
        }
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        // Read first, while the grant is open: minting gives it back.
        let identity = bookmarks.identity(of: url, origin: origin)
        // The grant is given back inside, balanced by where it came from, so
        // from here on only the bookmark is used.
        let bookmark = try await bookmarks.makeBookmark(for: url, origin: origin)
        let remembered = try await stateStore.remember(
            url: url,
            bookmark: bookmark,
            identity: identity,
            now: now()
        )
        await onFoldersChanged()
        return try await preview(folderID: remembered.id, url: url)
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        let state = await stateStore.currentState()
        guard let folder = state.folders.first(where: { $0.id == id }) else {
            throw FolderAccessError.notGranted(id)
        }
        // Opening a folder is using it, wherever it was opened from — a chip,
        // the menu bar, a reminder or Shortcuts — so it goes to the top of the
        // lists that offer folders. Not thrown on: the order is a convenience,
        // and refusing to open a folder over it would be the tail wagging.
        try? await stateStore.markUsed(id: id, now: now())
        await onFoldersChanged()
        return try await preview(
            folderID: id,
            url: URL(fileURLWithPath: folder.lastKnownPath)
        )
    }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        let state = await stateStore.currentState()
        guard let folder = state.folders.first(where: { $0.id == id }) else {
            throw FolderAccessError.notGranted(id)
        }
        return try await preview(
            folderID: id,
            url: URL(fileURLWithPath: folder.lastKnownPath),
            acceptedSuggestions: accepted
        )
    }

    func canSuggestCategories() async -> Bool {
        await suggestionService.availability.isAvailable
    }

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        let state = await stateStore.currentState()
        return await suggestionService.suggestions(
            for: plan,
            rules: state.ruleSet(forFolder: folder.id),
            folder: folder
        )
    }

    /// The folder's changes to rules still in the main list. One left behind
    /// by a rule since deleted changes nothing, and is not counted.
    func planInputs(forFolder id: FolderID) async -> PlanInputs? {
        let state = await stateStore.currentState()
        guard state.folders.contains(where: { $0.id == id }),
              let filing = try? Filing.resolve(from: state, forFolder: id, now: now())
        else { return nil }
        return Self.planInputs(rules: state.ruleSet(forFolder: id), state: state, filing: filing)
    }

    /// The one mapping from what a preview is planned with to what it is
    /// compared by, so the two cannot come to differ.
    private static func planInputs(rules: RuleSet, state: AppState, filing: Filing) -> PlanInputs {
        PlanInputs(
            rules: rules,
            exclusions: state.exclusions,
            destination: filing.destination,
            options: filing.options
        )
    }

    static func changedListRuleCount(in state: AppState, forFolder id: FolderID) -> Int {
        let listed = Set(state.customRules.map(\.id))
        let profile = state.folders.first { $0.id == id }?.profile ?? .empty
        return profile.ruleOverrides.filter { listed.contains($0.ruleID) }.count
    }

    private func preview(
        folderID: FolderID,
        url: URL,
        acceptedSuggestions: [String: String] = [:]
    ) async throws -> FolderPreview {
        let state = await stateStore.currentState()
        let folder = FolderReference(id: folderID, url: url)
        let rules = state.ruleSet(forFolder: folderID)
        let filing = try Filing.resolve(from: state, forFolder: folderID, now: now())

        do {
            let plan = try await coordinator.preview(
                folder: folder,
                destination: filing.destination,
                rules: rules,
                exclusions: state.exclusions,
                options: filing.options,
                acceptedSuggestions: acceptedSuggestions
            )
            return FolderPreview(
                folder: folder,
                plan: plan,
                // Carried, so the tidy runs against this answer rather than
                // whatever the settings say by the time Tidy is pressed.
                filing: PreviewedFiling(
                    destination: filing.destination,
                    options: filing.options
                ),
                // Only the ones switched on: one switched off applies to
                // nothing, and the plan must not say it is using it.
                folderRuleIDs: Set(rules.folderScoped.filter(\.isEnabled).map(\.id)),
                changedListRuleCount: Self.changedListRuleCount(in: state, forFolder: folderID),
                inputs: Self.planInputs(rules: rules, state: state, filing: filing),
                destinationFolderName: filing.destination?.displayName
            )
        } catch FolderAccessError.accessLost {
            // Surface it on the chip rather than failing silently: the user can
            // re-open the folder to re-grant.
            try? await stateStore.markAccessLost(id: folderID)
            await onFoldersChanged()
            throw FolderAccessError.accessLost(folderID)
        }
    }

    /// Runs the plan against the filing it was previewed with.
    ///
    /// Nothing is re-derived here. This used to resolve the destination afresh
    /// from the settings as they stood when Tidy was pressed, so changing where
    /// tidies file while a preview was on screen sent the files somewhere the
    /// approved plan denied — and the plan's paths, fixed when it was made,
    /// were the only thing that still described what the user had agreed to.
    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        // The last gate: the window asks first and offers the unlock, but every
        // tidy comes through here, whatever asked for it.
        //
        // Asked before the move and counted after it, so two tidies running at
        // once could both take the last free one. Nothing runs two: the window
        // runs one at a time, and Shortcuts and watching only open a preview. A
        // caller that would run tidies side by side has to hold the free tidy
        // before moving anything, not count it afterwards.
        let access = await accessGate.access()
        guard access.allowsTidy else { throw TidyAccessError.unlockRequired }

        let receipt = try await coordinator.execute(
            plan: plan,
            folder: folder,
            destination: filing.destination,
            options: filing.options
        )
        // Only a tidy that moved something uses a free one up: one where every
        // file failed delivered nothing.
        if case .free = access, receipt.movedCount > 0 {
            await accessGate.useFreeTidy(receipt.recordID)
        }
        return receipt
    }

    /// Opens a folder in the Finder, following its grant rather than the
    /// remembered path: a folder that has been renamed still resolves, and
    /// showing the user the old location would be showing them nothing.
    func showInFinder(folderID: FolderID) async -> Bool {
        let state = await stateStore.currentState()
        guard let remembered = state.folders.first(where: { $0.id == folderID }) else {
            return false
        }
        let folder = FolderReference(
            id: folderID,
            url: URL(fileURLWithPath: remembered.lastKnownPath)
        )
        let resolved = try? await access.withAccess(to: [folder]) { $0[folderID] }
        guard let url = resolved ?? nil else { return false }
        finder.reveal(url)
        return true
    }

    func neverMove(relativePath: String) async throws {
        try await stateStore.addIgnoredPath(relativePath)
    }

    /// Puts one tidy back, resolving every folder it names from the record
    /// itself rather than from whatever reference the caller happens to hold.
    ///
    /// The receipt screen used to have a path of its own that passed no
    /// destination at all, so every undo of a tidy that filed into a second
    /// folder was refused. There is one path now, and it reads the record first.
    func undo(recordID: UUID) async throws -> UndoReceipt {
        let receipt = try await restore(recordID: recordID)
        // Put back in full, the tidy delivered nothing, so the free one it
        // used is given back. Not for a partial undo: some of it stands.
        if receipt.state == .fullyUndone {
            await accessGate.returnFreeTidy(recordID)
        }
        return receipt
    }

    private func restore(recordID: UUID) async throws -> UndoReceipt {
        guard let record = try await coordinator.history().first(where: { $0.id == recordID }) else {
            throw TidyError.recordNotFound(recordID)
        }

        let state = await stateStore.currentState()
        guard let remembered = state.folders.first(where: { $0.id == record.sourceFolderID }) else {
            throw FolderAccessError.notGranted(record.sourceFolderID)
        }
        let folder = FolderReference(
            id: remembered.id,
            url: URL(fileURLWithPath: remembered.lastKnownPath)
        )

        // A tidy that filed into a second folder is put back by reading that
        // folder, so its grant has to be resolved too — the coordinator refuses
        // rather than guessing if it is not offered one.
        guard record.destinationFolderID != record.sourceFolderID else {
            return try await coordinator.undo(
                recordID: record.id,
                folder: folder,
                destination: nil
            )
        }
        guard let destination = state.folders.first(
            where: { $0.id == record.destinationFolderID }
        ) else {
            throw FolderAccessError.notGranted(record.destinationFolderID)
        }
        return try await coordinator.undo(
            recordID: record.id,
            folder: folder,
            destination: FolderReference(
                id: destination.id,
                url: URL(fileURLWithPath: destination.lastKnownPath)
            )
        )
    }

    /// The folders offered as one-click chips: recent, capped, and without the
    /// folder tidies file *into* — which is a destination, not somewhere the
    /// user wants to be offered a tidy of.
    func recentFolders() async -> [RecentFolder] {
        await stateStore.currentState().chipFolders.map(Self.chip(for:))
    }

    /// Every folder the app has a grant for, most recently used first.
    ///
    /// Separate from `recentFolders()` on purpose. That list is a presentation
    /// cap; anything that has to *resolve* a folder the user named earlier — a
    /// Shortcuts action, a menu-bar row, a reminder — has to look at all of
    /// them, or a folder falling off the end of a five-item list silently stops
    /// working.
    func grantedFolders() async -> [RecentFolder] {
        await stateStore.currentState().recentFolders.map(Self.chip(for:))
    }

    /// The one mapping from a remembered folder to what the UI shows. Written
    /// once because two copies of it is how one of them ends up carrying a
    /// field the other has since started to set.
    static func chip(for folder: RememberedFolder) -> RecentFolder {
        RecentFolder(
            id: folder.id,
            displayName: folder.displayName,
            path: folder.lastKnownPath,
            hasLostAccess: folder.hasLostAccess
        )
    }

    func history() async throws -> [TidyRecord] {
        try await coordinator.history()
    }

    func unfinishedTidies() async throws -> [TidyIntent] {
        try await coordinator.unfinishedTidies()
    }

    func historyWasLost() async -> Bool {
        await coordinator.historyWasLost()
    }

    func clearHistory() async throws {
        try await coordinator.clearHistory()
    }
}

extension Bundle {
    var appVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
}
