public import Foundation
public import TidyApplication
public import TidyDomain
public import TidyFileSystem
public import TidyPersistence
public import TidyUI


/// Adapts the coordinator and the stores to what the UI needs, and owns the one
/// piece neither of them can do alone: turning a URL the user just handed us
/// into a persisted grant.
public final class AppTidyWorkflow: TidyWorkflowProviding {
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

    public init(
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

    public func tidyAccess() async -> TidyAccess {
        await accessGate.access()
    }

    public func setAside(_ urls: [URL], origin: FolderOrigin) {
        for url in urls {
            bookmarks.setAside(url, origin: origin)
        }
    }

    public func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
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

    public func openRecentFolder(id: FolderID) async throws -> FolderPreview {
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

    public func reopenFolder(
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

    public func canSuggestCategories() async -> Bool {
        await suggestionService.availability.isAvailable
    }

    public func suggestions(for plan: TidyPlan, folder: FolderReference) async -> [CategorySuggestion] {
        let state = await stateStore.currentState()
        return await suggestionService.suggestions(
            for: plan,
            rules: state.ruleSet(forFolder: folder.id),
            folder: folder
        )
    }

    /// What a preview of the folder would be planned with now, to compare with
    /// the one on screen.
    public func planInputs(forFolder id: FolderID) async -> PlanInputs? {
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
    public static func watchPolicy(in state: AppState, forFolder id: FolderID) -> WatchPolicy {
        state.folders.first { $0.id == id }?.profile.watchPolicy ?? .disabled
    }

    /// How much of the list a folder's plan was made with, for the preview
    /// to say.
    public static func ruleUse(in state: AppState, forFolder id: FolderID) -> RuleUse {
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
    public func execute(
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
    public func showInFinder(folderID: FolderID) async -> Bool {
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
    public func neverMove(relativePath: String) async throws {
        try await stateStore.addIgnoredPath(relativePath)
        onWatchedReadingChanged()
    }

    public func clashComparison(
        of entry: PlanEntry,
        in plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async -> ClashComparison? {
        await comparisonService.comparison(of: entry, in: plan, source: folder, destination: filing.destination)
    }

    public func clashHasSameContents(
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
    public func undo(recordID: UUID) async throws -> UndoReceipt {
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
    public func recentFolders() async -> [RecentFolder] {
        await stateStore.currentState().chipFolders.map(Self.chip(for:))
    }

    /// Every folder the app has a grant for, most recently used first.
    ///
    /// Separate from `recentFolders()` on purpose. That list is a presentation
    /// cap; anything that has to *resolve* a folder the user named earlier — a
    /// Shortcuts action, a menu-bar row, a reminder — has to look at all of
    /// them, or a folder falling off the end of a five-item list silently stops
    /// working.
    public func grantedFolders() async -> [RecentFolder] {
        await stateStore.currentState().recentFolders.map(Self.chip(for:))
    }

    /// The one mapping from a remembered folder to what the UI shows. Written
    /// once because two copies of it is how one of them ends up carrying a
    /// field the other has since started to set.
    public static func chip(for folder: RememberedFolder) -> RecentFolder {
        RecentFolder(
            id: folder.id,
            displayName: folder.displayName,
            path: folder.lastKnownPath,
            hasLostAccess: folder.hasLostAccess
        )
    }

    public func history() async throws -> [TidyRecord] {
        try await coordinator.history()
    }

    public func unfinishedTidies() async throws -> [TidyIntent] {
        try await coordinator.unfinishedTidies()
    }

    public func historyWasLost() async -> Bool {
        await coordinator.historyWasLost()
    }

    /// Empties History, and lets go of the grants it was the last to need.
    public func clearHistory() async throws {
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
    public func pruneRetiredGrants() async {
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
