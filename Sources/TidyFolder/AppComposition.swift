import Foundation
import TidyApplication
import TidyDomain
import TidyFileSystem
import TidyIntelligence
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI
import TidyWatch

/// The composition root: the one place that knows every concrete type.
///
/// Everything below this layer talks to protocols, which is what keeps the
/// domain testable without a file system and the UI testable without a sandbox.
@MainActor
final class AppComposition {
    let mainViewModel: MainViewModel
    let historyViewModel: HistoryViewModel
    let menuBarViewModel: MenuBarViewModel
    private let workflow: AppTidyWorkflow
    private let settingsStore: AppSettingsStore
    private let stateStore: AppStateStore
    private let watchService: FolderWatchService
    private let reminders: ReminderScheduler
    /// Kept so the app can ask whether a tidy is mid-flight before it quits.
    private let coordinator: TidyCoordinator

    /// - Parameter directory: where the app's state and journal live. Injectable
    ///   so a test can build the whole root against a temporary folder instead of
    ///   writing into the real `~/Library/Application Support`.
    init(directory: URL = ApplicationSupportLocation.directory()) throws {
        let stateStore = try AppStateStore(directory: directory)
        let journal = JournalStore(directory: directory)
        let reminders = ReminderScheduler(backend: UserNotificationBackend())
        self.reminders = reminders

        let coordinator = TidyCoordinator(
            scanner: FileSystemScanner(),
            mover: FileSystemMover(),
            journal: journal,
            access: SecurityScopedFolderAccess(store: stateStore),
            materializer: CloudFileMaterializer(),
            protectedLocations: ProtectedLocationPolicy(
                homeDirectoryPath: FileManager.default.homeDirectoryForCurrentUser.path
            ),
            appVersion: Bundle.main.appVersion
        )
        self.coordinator = coordinator

        let watchService = FolderWatchService(
            observer: FSEventsFolderObserver(),
            coordinator: coordinator,
            access: SecurityScopedFolderAccess(store: stateStore),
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
            }
        )
        self.watchService = watchService

        // Built after the watch service so it can hand every change straight to
        // it: settings used to reach only the interactive preview, and a folder
        // being watched went on counting by whatever was in force at launch.
        settingsStore = AppSettingsStore(
            state: stateStore,
            loginItem: LoginItemService(),
            reminders: reminders,
            onSchedulesChanged: { [stateStore] in
                await Self.applyReminders(stateStore: stateStore, reminders: reminders)
            },
            onWatchedConfigurationChanged: { [stateStore] in
                await Self.applyWatchedFolders(stateStore: stateStore, watchService: watchService)
            }
        )

        workflow = AppTidyWorkflow(
            coordinator: coordinator,
            stateStore: stateStore,
            suggestionService: CategorySuggestionService(
                access: SecurityScopedFolderAccess(store: stateStore),
                extractor: VisionTextExtractor(),
                categoriser: FoundationModelsFileCategoriser()
            ),
            access: SecurityScopedFolderAccess(store: stateStore)
        )
        mainViewModel = MainViewModel(workflow: workflow)
        historyViewModel = HistoryViewModel(workflow: workflow)

        self.stateStore = stateStore
        menuBarViewModel = MenuBarViewModel()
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
        // No capture list: the loop calls back into `self` anyway, so listing
        // the two properties only hid that.
        Task {
            await self.applyWatchedFolders()
            for await statuses in await self.watchService.statusUpdates() {
                self.menuBarViewModel.update(
                    statuses.map {
                        WatchedFolderStatus(
                            id: $0.folderID,
                            displayName: $0.displayName,
                            readyCount: $0.readyCount,
                            waitingCount: $0.waitingCount,
                            hasLostAccess: $0.hasLostAccess
                        )
                    }
                )
            }
        }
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
        // The same filing the interactive preview would use, so the menu bar
        // counts by the rule it is about to offer rather than by an older one.
        var options = state.options
        options.destinationPrefix = state.destination.wrapperDirectory(on: Date())
        let destination = state.destination.folderID.flatMap { id in
            state.folders.first { $0.id == id }.map {
                FolderReference(id: id, url: URL(fileURLWithPath: $0.lastKnownPath))
            }
        }

        let watched = state.watchedFolders.map { folder in
            WatchedFolder(
                folder: FolderReference(
                    id: folder.id,
                    url: URL(fileURLWithPath: folder.lastKnownPath)
                ),
                policy: folder.profile.watchPolicy,
                rules: state.ruleSet(forFolder: folder.id),
                exclusions: state.exclusions,
                options: destination == nil ? state.options : options,
                destination: destination
            )
        }
        await watchService.setWatchedFolders(watched)
    }

    func stopWatching() async {
        await watchService.stopAll()
    }

    /// Lets go of the folders and waits for anything mid-move to finish.
    ///
    /// Watching stops first so nothing new can be started while waiting, and
    /// only then does the app wait on what was already under way: a tidy
    /// interrupted between the move and the record is the one thing that leaves
    /// a folder rearranged with no way back.
    func finishWorkBeforeQuitting() async {
        await stopWatching()
        await coordinator.waitUntilWorkCompletes()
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

    func openFolder(_ url: URL, origin: FolderOrigin = .openPanel) {
        Task { await mainViewModel.open(url: url, origin: origin) }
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

    /// Built on demand so the settings window always opens on current state,
    /// including a login item the user may have revoked in System Settings.
    func makeSettingsViewModel() async -> SettingsViewModel {
        SettingsViewModel(
            store: settingsStore,
            snapshot: await settingsStore.snapshot(),
            suggester: FoundationModelsRuleSuggester()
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
    private let now: @Sendable () -> Date

    init(
        coordinator: any TidyCoordinating,
        stateStore: any FolderStateStoring,
        suggestionService: any SuggestionProviding,
        access: any FolderAccessing,
        bookmarks: any BookmarkMaking = SecurityScopedBookmarks(),
        finder: any FinderRevealing = WorkspaceFinder(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.coordinator = coordinator
        self.stateStore = stateStore
        self.suggestionService = suggestionService
        self.access = access
        self.bookmarks = bookmarks
        self.finder = finder
        self.now = now
    }

    /// Where a tidy files, and how, as the settings currently stand.
    ///
    /// Read fresh for every preview and every tidy rather than captured once:
    /// the wrapper folder's name is a date, and an app left open overnight would
    /// otherwise go on filing into yesterday.
    private func filing(from state: AppState) throws -> (
        destination: FolderReference?,
        options: TidyOptions
    ) {
        guard let id = state.destination.folderID else {
            // Filing in place: no wrapper either, since a dated folder inside the
            // folder being tidied is the archive sweep, which is its own rule.
            return (nil, state.options)
        }
        guard let remembered = state.folders.first(where: { $0.id == id }) else {
            // Refused, not quietly replaced with the source folder. Forgetting a
            // folder resets this setting, so reaching here means the state names
            // a destination the app cannot find — and filing in place instead
            // would move a user's files somewhere the visible setting denies.
            throw FolderAccessError.notGranted(id)
        }

        var options = state.options
        options.destinationPrefix = state.destination.wrapperDirectory(on: now())
        return (
            FolderReference(id: id, url: URL(fileURLWithPath: remembered.lastKnownPath)),
            options
        )
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        // Only a dropped URL arrives with its scope already started; balancing a
        // panel URL that was never started would be an unbalanced stop.
        defer {
            if origin == .drop {
                bookmarks.balanceDroppedURL(url)
            }
        }

        let bookmark = try bookmarks.makeBookmark(for: url)
        let remembered = try await stateStore.remember(
            url: url,
            bookmark: bookmark,
            now: now()
        )
        return try await preview(folderID: remembered.id, url: url)
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview {
        let state = await stateStore.currentState()
        guard let folder = state.folders.first(where: { $0.id == id }) else {
            throw FolderAccessError.notGranted(id)
        }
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

    func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        let state = await stateStore.currentState()
        return await suggestionService.suggestions(
            for: plan,
            rules: state.ruleSet(forFolder: folder.id),
            folder: folder
        )
    }

    private func preview(
        folderID: FolderID,
        url: URL,
        acceptedSuggestions: [String: String] = [:]
    ) async throws -> FolderPreview {
        let state = await stateStore.currentState()
        let folder = FolderReference(id: folderID, url: url)
        let rules = state.ruleSet(forFolder: folderID)
        let filing = try filing(from: state)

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
                folderScopedRuleCount: rules.folderScoped.count,
                destinationFolderName: filing.destination?.displayName
            )
        } catch FolderAccessError.accessLost {
            // Surface it on the chip rather than failing silently: the user can
            // re-open the folder to re-grant.
            try? await stateStore.markAccessLost(id: folderID)
            throw FolderAccessError.accessLost(folderID)
        }
    }

    func execute(plan: TidyPlan, folder: FolderReference) async throws -> TidyReceipt {
        let filing = try filing(from: await stateStore.currentState())
        return try await coordinator.execute(
            plan: plan,
            folder: folder,
            destination: filing.destination,
            options: filing.options
        )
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
    private static func chip(for folder: RememberedFolder) -> RecentFolder {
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
