import Foundation
import PurchaseCore
import PurchaseLaunch
import TidyApplication
import TidyDomain
import TidyFileSystem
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
    /// Says that something about the remembered folders changed which every
    /// view of them has to catch up with: a folder granted again, found under
    /// a new name, opened again after being unreachable, or found to have a
    /// file the user moved back.
    ///
    /// A stream rather than a callback, because what changes is noticed deep
    /// inside parts built before the ones that have to hear about it. Keeps
    /// only the newest: a burst of changes is one catch-up.
    private let folderChanges: AsyncStream<Void>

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
        let (folderChanges, folderChanged) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.folderChanges = folderChanges

        // Resolving a grant is what notices a folder renamed, or reachable
        // again; every folder access reports that through here.
        let grants = ReportingGrantStore(store: stateStore) { folderChanged.yield() }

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
            access: adapters.folderAccess(grants),
            materializer: adapters.materializer,
            protectedLocations: protectedLocations,
            appVersion: Bundle.main.appVersion
        )
        self.uninterruptibleWork = coordinator

        let watchService = FolderWatchService(
            observer: adapters.folderChanges,
            coordinator: coordinator,
            access: adapters.folderAccess(grants),
            onFilesRescued: { [stateStore] folderID, paths in
                // The user put these back themselves, so stop proposing the
                // move — in the watch, which already knows, and in the plan
                // on screen and the folder's settings, which are told below.
                do {
                    try await stateStore.updateProfile(for: folderID) { profile in
                        for path in paths {
                            profile.watchPolicy.learnException(path)
                        }
                    }
                    folderChanged.yield()
                } catch {
                    let failure = error as NSError
                    AppLog.watching.error(
                        "A file moved back could not be written down: \(failure.domain, privacy: .public) \(failure.code)"
                    )
                }
            },
            onAccessLost: { [stateStore] folderID in
                // The same note the interactive path leaves, so a folder the
                // watch found shut is flagged for re-granting instead of just
                // going quiet. Only the lists are told: re-applying the watch
                // from here would look for the folder again, find it shut
                // again, and come straight back.
                do {
                    try await stateStore.markAccessLost(id: folderID)
                } catch {
                    let failure = error as NSError
                    AppLog.watching.error(
                        "A folder found shut could not be flagged: \(failure.domain, privacy: .public) \(failure.code)"
                    )
                }
                await foldersChanged()
            }
        )
        self.watchService = watchService

        let workflow = AppTidyWorkflow(
            coordinator: coordinator,
            stateStore: stateStore,
            suggestionService: CategorySuggestionService(
                access: adapters.folderAccess(grants),
                extractor: adapters.textExtractor,
                categoriser: adapters.categoriser
            ),
            access: adapters.folderAccess(grants),
            inspector: adapters.inspector,
            accessGate: accessGate,
            protectedLocations: protectedLocations,
            bookmarks: adapters.bookmarks,
            finder: adapters.finder,
            onFoldersChanged: foldersChanged,
            onFolderGranted: { folderChanged.yield() },
            onWatchedReadingChanged: { [stateStore] in
                Task { await Self.applyWatchedFolders(stateStore: stateStore, watchService: watchService) }
            }
        )
        self.workflow = workflow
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
                // Queued, not awaited: the first reminder asks macOS for
                // permission, and the settings write that queued it must not
                // wait on a person answering the prompt. Queued before this
                // returns, though, so the hint read straight after waits for it.
                _ = await Self.enqueueReminders(stateStore: stateStore, reminders: reminders)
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
            },
            onFolderForgotten: { await workflow.pruneRetiredGrants() }
        )

        // The plan can make a rule from files picked in it. The editor saves
        // through the settings store, whose change re-plans the preview.
        mainViewModel.ruleEditorFactory = { [settingsStore, ruleSuggester = adapters.ruleSuggester] seed, folder, onCreated in
            let snapshot = await settingsStore.snapshot()
            let knownFolders = RuleEditorViewModel.knownFolders(
                in: snapshot.customRules.map(\.destinationSubpath)
            )
            return RuleEditorViewModel(
                seed: seed,
                store: settingsStore,
                suggester: ruleSuggester,
                folderID: folder.id,
                folderName: folder.displayName,
                folders: snapshot.folders,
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
        Task { await self.workflow.pruneRetiredGrants() }
        // No capture list: the loop calls back into `self` anyway, so listing
        // the two properties only hid that.
        Task {
            // Listening before the first read, not after it: after, the menu bar
            // showed nothing until the slowest watched folder — a network
            // volume, say — had been read.
            let updates = await self.watchService.statusUpdates()
            Task { await self.applyWatchedFolders() }
            for await statuses in updates {
                self.menuBarViewModel.update(statuses.map(WatchedFolderStatus.init(watch:)))
            }
        }
        Task {
            for await _ in self.folderChanges {
                await self.catchUpWithFolders()
            }
        }
    }

    /// Brings every view of the remembered folders up to date: the lists that
    /// offer them, what is watched and how, the reminders that name them, and
    /// the plan on screen.
    ///
    /// Re-granting a folder used to refresh only the menu bar's list, so a
    /// watch that had stopped when the folder was lost — or its disk ejected —
    /// stayed stopped until the next launch, and the menu bar went on saying
    /// it could not open the folder the user had just opened.
    func catchUpWithFolders() async {
        await Self.refreshMenuBarFolders(stateStore: stateStore, menuBar: menuBarViewModel)
        await mainViewModel.refreshRecentFolders()
        await applyWatchedFolders()
        // A folder's reminder names it, and a renamed folder's should say so.
        await Self.enqueueReminders(stateStore: stateStore, reminders: reminders)
        await mainViewModel.planInputsChanged()
        // And the folders Siri and Spotlight offer in the "Tidy … with Sortbot"
        // phrase, which are read from the remembered folders and kept by the
        // system until told they changed.
        TidyFolderShortcuts.updateAppShortcutParameters()
    }

    /// The Mac woke, a disk mounted, or the clock was changed: every watched
    /// folder is looked at again.
    ///
    /// Sleep is not something any watch reports, and grace periods are
    /// measured on the clock — a file that settled while the lid was closed is
    /// ready, and nothing else would say so until the folder next changed. A
    /// disk that mounts brings back the folders on it, whose watches stopped
    /// when it went.
    func systemDidChange() async {
        await applyWatchedFolders()
    }

    /// A disk mounted: only a watched folder that could not be read has
    /// anything to gain, so the rest are not read again for every disk image
    /// opened or backup volume that comes and goes.
    func volumeDidMount() async {
        guard menuBarViewModel.statuses.contains(where: { $0.condition != .readable }) else { return }
        await applyWatchedFolders()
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

    /// Reads what to watch when the service's turn comes rather than now, so
    /// whichever of two quick settings changes is applied last is the one that
    /// read the settings last.
    private static func applyWatchedFolders(
        stateStore: AppStateStore,
        watchService: FolderWatchService
    ) async {
        await watchService.setWatchedFolders(reading: {
            await watchedFolders(in: stateStore.currentState())
        })
    }

    /// The folders to watch, and how, as the settings stand.
    static func watchedFolders(in state: AppState) -> [WatchedFolder] {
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
        return watched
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
    ///
    /// The reminders still to come go too. Quitting stops everything (spec 03
    /// §4.8), and a reminder is the system's to deliver whether or not Sortbot
    /// is running — so one left registered went on arriving after the user had
    /// quit to make it stop. Delivered ones stay in Notification Centre, and
    /// the next launch registers the rest again.
    func finishWorkBeforeQuitting() async {
        await stopWatching()
        await reminders.withdrawPending()
        await uninterruptibleWork.waitUntilWorkCompletes()
    }

    func applyReminders() async {
        _ = await Self.enqueueReminders(stateStore: stateStore, reminders: reminders).value
    }

    /// Keeps the system's reminders in step with the folders that want them,
    /// reading which those are when the scheduler's turn comes. Returns once
    /// queued; the task it hands back finishes when they are registered.
    @discardableResult
    private static func enqueueReminders(
        stateStore: AppStateStore,
        reminders: ReminderScheduler
    ) async -> Task<ReminderSchedulingOutcome, Never> {
        await reminders.enqueue(reading: {
            await stateStore.currentState().scheduledFolders.map {
                Reminder(
                    folderID: $0.id,
                    folderName: $0.displayName,
                    schedule: $0.profile.schedule
                )
            }
        })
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

    /// Opens a remembered folder in the window.
    ///
    /// - Returns: nil once its preview is on screen, or what the window says
    ///   instead — why it could not be read, or that a tidy is still moving
    ///   files — so a shortcut can fail with the same words rather than end as
    ///   a success over a screen that says otherwise. Nil too when something
    ///   opened since overtook the read — a second shortcut, a chip: nothing
    ///   about this folder went wrong, and it used to be said to have lost
    ///   its access.
    @discardableResult
    func openRecentFolder(id: FolderID) async -> String? {
        guard let folder = await workflow.grantedFolders().first(where: { $0.id == id }) else {
            return FailureMessage.text(for: FolderAccessError.notGranted(id))
        }
        await mainViewModel.openRecent(folder)
        if mainViewModel.previewedFolderID == id { return nil }
        if case let .failure(message) = mainViewModel.state { return message }
        // Refused while a tidy moves files, which the notice says.
        if mainViewModel.isBusy { return mainViewModel.notice }
        return nil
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
    private let comparisonService: ClashComparisonService
    private let finder: any FinderRevealing
    private let accessGate: any TidyAccessGating
    /// The same policy the coordinator refuses folders with, applied before a
    /// folder handed over is remembered.
    private let protectedLocations: ProtectedLocationPolicy
    private let now: @Sendable () -> Date
    /// Told when a folder is remembered or found shut, so the menu bar's list
    /// of recent folders is never one behind the window's.
    private let onFoldersChanged: @Sendable () async -> Void
    /// Told when a folder has been granted — for the first time, or again
    /// after its grant was lost — so a watch that stopped with the old grant
    /// starts again with the new one.
    private let onFolderGranted: @Sendable () -> Void
    /// Told when something the watch counts by has changed here — a file put
    /// on the ignore list from the plan — so the menu bar stops counting it.
    private let onWatchedReadingChanged: @Sendable () -> Void

    init(
        coordinator: any TidyCoordinating,
        stateStore: any FolderStateStoring,
        suggestionService: any SuggestionProviding,
        access: any FolderAccessing,
        inspector: any FileInspecting = FileSystemInspector(),
        accessGate: any TidyAccessGating,
        protectedLocations: ProtectedLocationPolicy = ProtectedLocationPolicy(
            homeDirectoryPath: UserHome.path
        ),
        bookmarks: any BookmarkMaking = SecurityScopedBookmarks(),
        finder: any FinderRevealing = WorkspaceFinder(),
        now: @escaping @Sendable () -> Date = Date.init,
        onFoldersChanged: @escaping @Sendable () async -> Void = {},
        onFolderGranted: @escaping @Sendable () -> Void = {},
        onWatchedReadingChanged: @escaping @Sendable () -> Void = {}
    ) {
        self.onWatchedReadingChanged = onWatchedReadingChanged
        self.coordinator = coordinator
        self.stateStore = stateStore
        self.suggestionService = suggestionService
        self.access = access
        self.comparisonService = ClashComparisonService(access: access, inspector: inspector)
        self.accessGate = accessGate
        self.protectedLocations = protectedLocations
        self.bookmarks = bookmarks
        self.finder = finder
        self.now = now
        self.onFoldersChanged = onFoldersChanged
        self.onFolderGranted = onFolderGranted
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
        // Refused before it is remembered. The coordinator refuses it too, but
        // only once the preview is asked for — by which time the folder had
        // been granted for good, and a dropped Library or a folder dragged out
        // of the Trash sat in the chips, the menu bar and Settings as one to
        // tidy. Judged on the path alone, which touches nothing: inspecting a
        // dropped URL is what voids its grant.
        if let reason = protectedLocations.rejectionReason(forPath: url.standardizedFileURL.path) {
            bookmarks.setAside(url, origin: origin)
            throw TidyError.folderRefused(reason)
        }
        // And a file is not a folder. Taken as one, it was granted and
        // remembered — a chip, a menu-bar row, a Settings entry called
        // "report.pdf" — before the scan found it could not be read, and it
        // failed on every click after.
        guard bookmarks.isFolder(url, origin: origin) else {
            bookmarks.setAside(url, origin: origin)
            throw TidyError.notAFolder(name: url.lastPathComponent)
        }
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
        onFolderGranted()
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

    /// What a preview of the folder would be planned with now, to compare with
    /// the one on screen.
    func planInputs(forFolder id: FolderID) async -> PlanInputs? {
        let state = await stateStore.currentState()
        guard state.folders.contains(where: { $0.id == id }),
              let filing = try? Filing.resolve(from: state, forFolder: id, now: now())
        else { return nil }
        return Self.planInputs(forFolder: id, state: state, filing: filing)
    }

    /// The one mapping from what a preview is planned with to what it is
    /// compared by, so the two cannot come to differ.
    private static func planInputs(forFolder id: FolderID, state: AppState, filing: Filing) -> PlanInputs {
        PlanInputs(
            rules: state.ruleSet(forFolder: id),
            exclusions: state.exclusions,
            destination: filing.destination,
            options: filing.options,
            ruleUse: ruleUse(in: state, forFolder: id),
            watch: watchPolicy(in: state, forFolder: id)
        )
    }

    /// The folder's watch, which every preview of it honours however it was
    /// opened: the plan a person approves is the one the menu bar counted.
    static func watchPolicy(in state: AppState, forFolder id: FolderID) -> WatchPolicy {
        state.folders.first { $0.id == id }?.profile.watchPolicy ?? .disabled
    }

    /// How much of the list a folder's plan was made with, for the preview
    /// to say.
    static func ruleUse(in state: AppState, forFolder id: FolderID) -> RuleUse {
        let sweeps = state.folders.first { $0.id == id }?.profile.archivesInsteadOfSorting ?? false
        return RuleUse.counting(list: state.customRules, folder: id, sweeps: sweeps)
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
                watch: Self.watchPolicy(in: state, forFolder: folderID),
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
                ruleUse: Self.ruleUse(in: state, forFolder: folderID),
                inputs: Self.planInputs(forFolder: folderID, state: state, filing: filing),
                destinationFolderName: filing.destination?.displayName
            )
        } catch let FolderAccessError.accessLost(lost) {
            // Surface it on the chip rather than failing silently: the user can
            // re-open the folder to re-grant. On the folder that was lost —
            // the one filed into, as often as not — rather than the one being
            // previewed, which was flagged for a grant it still had.
            try? await stateStore.markAccessLost(id: lost)
            await onFoldersChanged()
            throw FolderAccessError.accessLost(lost)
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
        // runs one at a time — it opens nothing, and so offers no second Tidy,
        // while files are moving (`MainViewModel.isBusy`) — and Shortcuts and
        // watching only open a preview. A
        // caller that would run tidies side by side has to hold the free tidy
        // before moving anything, not count it afterwards.
        let access = await accessGate.access()
        guard access.allowsTidy else { throw TidyAccessError.unlockRequired }

        // Counted inside the work a quit waits for: counted after it, a Quit
        // landing between the tidy and the count let the app exit with a free
        // tidy used and never written down.
        let coordinator = self.coordinator
        let accessGate = self.accessGate
        return try await coordinator.holdingQuit {
            let receipt = try await coordinator.execute(
                plan: plan,
                folder: folder,
                destination: filing.destination,
                options: filing.options
            )
            // Only a tidy that moved something uses a free one up: one where
            // every file failed delivered nothing.
            if case .free = access, receipt.movedCount > 0 {
                await accessGate.useFreeTidy(receipt.recordID)
            }
            return receipt
        }
    }

    /// Opens a folder in the Finder, following its grant rather than the
    /// remembered path: a folder that has been renamed still resolves, and
    /// showing the user the old location would be showing them nothing.
    func showInFinder(folderID: FolderID) async -> Bool {
        let state = await stateStore.currentState()
        guard let remembered = state.grantedFolder(id: folderID) else {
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

    /// Puts one file on the ignore list, and has the watch read again: a file
    /// the user excluded from the plan was still counted as ready in the menu
    /// bar, which reads the same list.
    func neverMove(relativePath: String) async throws {
        try await stateStore.addIgnoredPath(relativePath)
        onWatchedReadingChanged()
    }

    func clashComparison(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> ClashComparison? {
        await comparisonService.comparison(of: entry, in: plan, source: folder, destination: filing.destination)
    }

    func clashHasSameContents(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> Bool? {
        await comparisonService.sameContents(of: entry, in: plan, source: folder, destination: filing.destination)
    }

    /// Puts one tidy back, resolving every folder it names from the record
    /// itself rather than from whatever reference the caller happens to hold.
    ///
    /// The receipt screen used to have a path of its own that passed no
    /// destination at all, so every undo of a tidy that filed into a second
    /// folder was refused. There is one path now, and it reads the record first.
    func undo(recordID: UUID) async throws -> UndoReceipt {
        let accessGate = self.accessGate
        return try await coordinator.holdingQuit {
            let receipt = try await self.restore(recordID: recordID)
            // Put back in full, the tidy delivered nothing, so the free one it
            // used is given back. Not for a partial undo: some of it stands.
            // Inside the work a quit waits for, as the count is.
            if receipt.state == .fullyUndone {
                await accessGate.returnFreeTidy(recordID)
            }
            return receipt
        }
    }

    private func restore(recordID: UUID) async throws -> UndoReceipt {
        guard let record = try await coordinator.history().first(where: { $0.id == recordID }) else {
            throw TidyError.recordNotFound(recordID)
        }

        // Forgotten folders too: forgetting one keeps its grant for exactly
        // this, for as long as History names it.
        let state = await stateStore.currentState()
        guard let remembered = state.grantedFolder(id: record.sourceFolderID) else {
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
        guard let destination = state.grantedFolder(id: record.destinationFolderID) else {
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

    /// Empties History, and lets go of the grants it was the last to need.
    func clearHistory() async throws {
        try await coordinator.clearHistory()
        // Through the guarded path: a tidy under way may be about to write a
        // record naming a folder forgotten since, and its grant is what that
        // record's undo will need.
        await pruneRetiredGrants()
    }

    /// Lets go of every forgotten folder's grant History no longer names.
    ///
    /// Asked at launch, and when a folder is forgotten: a grant kept for undo
    /// is kept only while a tidy could want it. Kept, every one, when that
    /// cannot be told — a history that cannot be read, or a tidy part way
    /// through, whose record may be about to name a folder just forgotten.
    /// Losing a grant undo still needs is the one mistake that cannot be put
    /// right; keeping one a little longer costs nothing.
    func pruneRetiredGrants() async {
        guard await !coordinator.isWorkInFlight,
              let records = try? await coordinator.history(),
              let unfinished = try? await coordinator.unfinishedTidies()
        else { return }
        // An unfinished tidy is listed in History too, with its folder to
        // show in the Finder.
        let referenced = Set(
            records.flatMap { [$0.sourceFolderID, $0.destinationFolderID] }
                + unfinished.flatMap { [$0.sourceFolderID, $0.destinationFolderID] }
        )
        try? await stateStore.pruneRetiredFolders(keeping: referenced)
    }
}

extension Bundle {
    var appVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
}
