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
import TidyWorkflow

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

extension Bundle {
    var appVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
}
