public import Foundation
public import TidyDomain

/// What a watched folder currently has waiting.
public struct WatchStatus: Hashable, Sendable, Identifiable {
    public let folderID: FolderID
    public let displayName: String
    /// Files past their grace period, which the user could tidy now.
    public let readyCount: Int
    /// Files still inside their grace period.
    public let waitingCount: Int
    public let checkedAt: Date
    /// Set when the folder could not be read at all — the grant no longer
    /// resolves, or the folder has gone. The counts beside it are then the last
    /// ones that were true, which is precisely why this has to be said rather
    /// than left for the counts to imply.
    public let hasLostAccess: Bool

    public var id: FolderID { folderID }

    /// A folder nobody can currently read has nothing to offer, whatever it had
    /// waiting the last time it could be read.
    public var hasSomethingToDo: Bool { !hasLostAccess && readyCount > 0 }

    public init(
        folderID: FolderID,
        displayName: String,
        readyCount: Int,
        waitingCount: Int,
        checkedAt: Date,
        hasLostAccess: Bool = false
    ) {
        self.folderID = folderID
        self.displayName = displayName
        self.readyCount = readyCount
        self.waitingCount = waitingCount
        self.checkedAt = checkedAt
        self.hasLostAccess = hasLostAccess
    }
}

/// A folder the service should keep an eye on.
public struct WatchedFolder: Hashable, Sendable {
    public let folder: FolderReference
    public let policy: WatchPolicy
    public let rules: RuleSet
    public let exclusions: ExclusionPolicy
    public let options: TidyOptions
    /// The folder a tidy of this one would file into, when that is not this
    /// folder itself.
    ///
    /// Counted with, not ignored: the destination decides what is already where
    /// it belongs, so a watch that left it out would count by a different rule
    /// than the preview the user is about to be shown.
    public let destination: FolderReference?

    public init(
        folder: FolderReference,
        policy: WatchPolicy,
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        destination: FolderReference? = nil
    ) {
        self.folder = folder
        self.policy = policy
        self.rules = rules
        self.exclusions = exclusions
        self.options = options
        self.destination = destination
    }
}

/// Watches folders and reports what is waiting in them.
///
/// It never moves anything. Watch mode's promise is that the app offers, and the
/// person decides — so the most this service does is count what a tidy *would*
/// take, and say so.
public actor FolderWatchService {
    private let observer: any FolderChangeObserving
    private let coordinator: TidyCoordinator
    private let access: any FolderAccessing
    private let now: @Sendable () -> Date
    /// Called when the user has put files back themselves. The service does not
    /// own settings, so persisting the lesson is the caller's job.
    private let onFilesRescued: @Sendable (FolderID, Set<String>) async -> Void
    /// Called when a watched folder can no longer be reached. Same division of
    /// labour: the service notices, the caller remembers.
    private let onAccessLost: @Sendable (FolderID) async -> Void

    /// How each watched folder is currently to be read.
    ///
    /// Held here rather than captured by the watching task. A task that closed
    /// over the folder it started with went on re-reading with the rules,
    /// exclusions and options that were in force when watching began: every
    /// later edit reached the interactive preview and never the watch, so the
    /// menu bar quietly counted by yesterday's settings.
    private var configurations: [FolderID: WatchedFolder] = [:]
    private var watchTasks: [FolderID: Task<Void, Never>] = [:]
    private var statuses: [FolderID: WatchStatus] = [:]
    private var continuations: [UUID: AsyncStream<[WatchStatus]>.Continuation] = [:]

    public init(
        observer: any FolderChangeObserving,
        coordinator: TidyCoordinator,
        access: any FolderAccessing,
        now: @escaping @Sendable () -> Date = Date.init,
        onFilesRescued: @escaping @Sendable (FolderID, Set<String>) async -> Void = { _, _ in },
        onAccessLost: @escaping @Sendable (FolderID) async -> Void = { _ in }
    ) {
        self.observer = observer
        self.coordinator = coordinator
        self.access = access
        self.now = now
        self.onFilesRescued = onFilesRescued
        self.onAccessLost = onAccessLost
    }

    /// Every watched folder's status, updated as folders change.
    public func statusUpdates() -> AsyncStream<[WatchStatus]> {
        AsyncStream { continuation in
            let id = UUID()
            continuations[id] = continuation
            continuation.yield(currentStatuses())
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeContinuation(id) }
            }
        }
    }

    public func currentStatuses() -> [WatchStatus] {
        Self.ordered(Array(statuses.values))
    }

    /// Ordered the way a person reading the menu would order them.
    ///
    /// `<` on `String` compares scalar values, which is not alphabetical in any
    /// language: it files "Zdjęcia" before "Zebra" and strands every accented
    /// name after "Z". `localizedStandardCompare` is what the Finder uses.
    static func ordered(_ statuses: [WatchStatus]) -> [WatchStatus] {
        statuses.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    public func status(for id: FolderID) -> WatchStatus? {
        statuses[id]
    }

    /// Replaces the watched set. Folders no longer wanted are torn down, so a
    /// folder the user stopped watching stops being read immediately; folders
    /// already watched keep their watch and pick up the new configuration.
    public func setWatchedFolders(_ folders: [WatchedFolder]) async {
        let wanted = folders.filter { $0.policy.isEnabled }
        let wantedIDs = Set(wanted.map(\.folder.id))

        for (id, task) in watchTasks where !wantedIDs.contains(id) {
            task.cancel()
            watchTasks[id] = nil
            configurations[id] = nil
            statuses[id] = nil
        }

        // Recorded before any task starts, and overwritten for folders already
        // being watched: a file-system event arriving a moment from now has to
        // be answered with the settings as they are, not the ones the watch was
        // born with.
        for watched in wanted {
            configurations[watched.folder.id] = watched
        }

        for watched in wanted where watchTasks[watched.folder.id] == nil {
            startWatch(for: watched.folder.id, at: watched.folder.url.path)
        }

        publish()
        await refreshAll(wanted.map(\.folder.id))
    }

    /// Stops watching everything and lets go of every subscriber.
    public func stopAll() {
        for task in watchTasks.values { task.cancel() }
        watchTasks.removeAll()
        configurations.removeAll()
        statuses.removeAll()

        publish()
        // Nothing will ever be published again, so a consumer still iterating
        // would sit in its `for await` for the rest of the process.
        for continuation in continuations.values { continuation.finish() }
        continuations.removeAll()
    }

    private func startWatch(for id: FolderID, at path: String) {
        watchTasks[id] = Task { [weak self] in
            await self?.watch(id, at: path)
        }
    }

    /// One folder's watch: re-read on anything the observer reports, and rebuild
    /// the watch itself when the observer says it can no longer account for the
    /// folder.
    private func watch(_ id: FolderID, at path: String) async {
        for await event in observer.events(forPath: path) {
            if Task.isCancelled { return }
            await refresh(id)

            // `eventsDropped` is answered by the re-read that just happened. The
            // other two mean the folder is no longer where this stream is
            // pointed, and the stream will go on reporting nothing for the rest
            // of the process — which reads exactly like a folder where nothing
            // happens.
            if event.needsFreshWatch {
                await reestablishWatch(for: id)
                return
            }
        }

        // The observer has given up on this path. Forgetting the task is what
        // lets a later re-apply start a fresh watch instead of finding this one
        // still on the books and concluding the folder is already covered.
        if !Task.isCancelled { watchTasks[id] = nil }
    }

    /// Points a watch at wherever its folder is now.
    ///
    /// The grant is re-resolved rather than the remembered path re-used: a
    /// rename is what put the watch in this state, so the remembered path is the
    /// one thing known to be wrong.
    private func reestablishWatch(for id: FolderID) async {
        guard let watched = configurations[id] else { return }

        guard let url = await currentURL(of: watched.folder) else {
            // Watching again would be a promise the app cannot keep. Said out
            // loud instead — silence here is indistinguishable from a folder
            // that simply has nothing in it.
            await reportAccessLost(for: watched)
            return
        }

        // Replaces this task with its successor rather than cancelling it: the
        // task being replaced is the one running this line.
        startWatch(for: id, at: url.path)
    }

    /// Where a folder's grant resolves to right now.
    ///
    /// Through the access port because resolving the bookmark is the only thing
    /// that follows a folder that has been renamed or moved — and, in the real
    /// implementation, what writes the new location down.
    private func currentURL(of folder: FolderReference) async -> URL? {
        try? await access.withAccess(to: [folder]) { urls in urls[folder.id] }
    }

    private func refreshAll(_ ids: [FolderID]) async {
        for id in ids {
            await refresh(id)
        }
    }

    /// Re-reads the folder through the coordinator, which means a refresh waits
    /// for any tidy of that folder to finish rather than reading it mid-move.
    ///
    /// The configuration is looked up here, at the moment of the read, so a
    /// refresh triggered by a file-system event uses the rules the user has now.
    private func refresh(_ id: FolderID) async {
        guard let watched = configurations[id] else { return }

        let plan: TidyPlan
        do {
            plan = try await coordinator.preview(
                folder: watched.folder,
                destination: watched.destination,
                rules: watched.rules,
                exclusions: watched.exclusions,
                options: watched.options
            )
        } catch let error as FolderAccessError {
            // The interactive path records this so the folder's chip can offer
            // to re-open it. A background refresh that swallowed it would leave
            // an unreachable folder looking merely quiet, which is the one thing
            // watching exists to prevent.
            let failure = error as NSError
            ApplicationLog.watch.error(
                "Watched folder unreachable: \(failure.domain, privacy: .public) \(failure.code)"
            )
            await reportAccessLost(for: watched)
            return
        } catch is CancellationError {
            // The watch is being torn down. Nothing to report, and no status
            // worth changing on the way out.
            return
        } catch {
            // A refused location, a scan that failed: this round only. The last
            // status stands rather than being replaced by a zero, which would
            // read as "nothing waiting" when the truth is "nobody looked".
            let failure = error as NSError
            ApplicationLog.watch.error(
                "Watched folder could not be read: \(failure.domain, privacy: .public) \(failure.code)"
            )
            return
        }

        await reportRescuedFiles(in: plan, watched: watched)

        let candidates = plan.movingEntries.map(\.candidate)
        let moment = now()
        statuses[id] = WatchStatus(
            folderID: id,
            displayName: watched.folder.displayName,
            readyCount: watched.policy.eligible(from: candidates, now: moment).count,
            waitingCount: watched.policy.waiting(from: candidates, now: moment).count,
            checkedAt: moment
        )
        publish()
    }

    /// Records that a folder cannot be reached, keeping whatever counts were
    /// last true rather than zeroing them: zero is a claim about a folder, and
    /// nobody can currently make one.
    private func reportAccessLost(for watched: WatchedFolder) async {
        let id = watched.folder.id
        let previous = statuses[id]
        statuses[id] = WatchStatus(
            folderID: id,
            displayName: watched.folder.displayName,
            readyCount: previous?.readyCount ?? 0,
            waitingCount: previous?.waitingCount ?? 0,
            checkedAt: previous?.checkedAt ?? now(),
            hasLostAccess: true
        )
        publish()
        await onAccessLost(id)
    }

    /// Notices files the user moved back out of a category folder and passes the
    /// lesson on, so the app stops proposing that move again.
    private func reportRescuedFiles(in plan: TidyPlan, watched: WatchedFolder) async {
        let records = ((try? await coordinator.history()) ?? [])
            .filter { $0.sourceFolderID == watched.folder.id }

        let rescued = RescuedFileDetector.rescuedPaths(
            candidates: plan.allCandidates,
            records: records
        )
        .subtracting(watched.policy.learnedExceptions)

        guard !rescued.isEmpty else { return }
        await onFilesRescued(watched.folder.id, rescued)
    }

    private func publish() {
        let snapshot = currentStatuses()
        for continuation in continuations.values {
            continuation.yield(snapshot)
        }
    }

    private func removeContinuation(_ id: UUID) {
        continuations[id] = nil
    }
}
