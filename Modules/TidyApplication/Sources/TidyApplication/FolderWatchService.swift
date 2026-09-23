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
    ///
    /// The menu bar's `WatchedFolderStatus.isReady` says the same thing about
    /// the same folder; they are kept in step by `WatchedFolderStatus`
    /// converting from this rather than by both being written out.
    public var isReady: Bool { !hasLostAccess && readyCount > 0 }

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
    /// Whether each tidy into that destination gets a dated folder of its own.
    ///
    /// Carried as the *setting* rather than as the folder name it produces. The
    /// name is a date: a watch handed one at launch would go on counting against
    /// yesterday's folder for as long as the app stayed open, which is precisely
    /// the trap the interactive path recomputes its filing to avoid.
    public let hasDatedDestination: Bool

    public init(
        folder: FolderReference,
        policy: WatchPolicy,
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        destination: FolderReference? = nil,
        hasDatedDestination: Bool = false
    ) {
        self.folder = folder
        self.policy = policy
        self.rules = rules
        self.exclusions = exclusions
        self.options = options
        self.destination = destination
        self.hasDatedDestination = hasDatedDestination
    }

    /// How this folder is filed today.
    ///
    /// Worked out per read rather than stored, so an app left open overnight
    /// counts against the folder a tidy would write into now.
    func filingOptions(on date: Date, calendar: Calendar = .current) -> TidyOptions {
        guard destination != nil, hasDatedDestination else { return options }
        var options = options
        options.destinationPrefix = DestinationSetting.datedWrapperDirectory(
            on: date,
            calendar: calendar
        )
        return options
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
    /// Which watch currently owns each folder's slot.
    ///
    /// A watch that is winding down has to put its slot back, or the folder
    /// looks permanently covered and is never watched again; but it must put
    /// back only *its own*, because by the time it gets there the user may have
    /// switched watching off and on and a fresh watch may already hold it.
    private var watchGenerations: [FolderID: Int] = [:]
    private var nextWatchGeneration = 0

    /// How many times a watch that ended on its own is pointed at the folder
    /// again before the app gives up and says so.
    ///
    /// A watch that ends without being asked to has stopped covering a folder
    /// the user asked to be watched, so it is re-established rather than left —
    /// but a path the observer will not watch at all has to end in the app
    /// saying so, not in it trying for the rest of the session.
    static let watchRestartLimit = 3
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

    /// One folder's status. Kept beside `currentStatuses()` rather than folded
    /// into it: asking about a folder by name is what a caller with a folder in
    /// hand means, and the alternative reads as a search through a list.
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
            watchGenerations[id] = nil
        }
        // Every folder no longer wanted, not only those with a watch running: a
        // folder whose watch had already ended still has a status, and nothing
        // else would ever take it off the menu bar.
        for id in Set(configurations.keys).union(statuses.keys) where !wantedIDs.contains(id) {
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
            // Watched where the folder actually is, not where it was last seen.
            // A folder renamed while the app was closed leaves a remembered path
            // that no longer exists; `FSEventStreamCreate` accepts it happily,
            // reports nothing ever after, and the rename event that would
            // rebuild the watch can never arrive because there is no root there
            // to change.
            let path = await currentURL(of: watched.folder)?.path ?? watched.folder.url.path
            startWatch(for: watched.folder.id, at: path)
        }

        publish()
        await refreshAll(wanted.map(\.folder.id))
    }

    /// Stops watching everything and lets go of every subscriber.
    public func stopAll() {
        for task in watchTasks.values { task.cancel() }
        watchTasks.removeAll()
        watchGenerations.removeAll()
        configurations.removeAll()
        statuses.removeAll()

        publish()
        // Nothing will ever be published again, so a consumer still iterating
        // would sit in its `for await` for the rest of the process.
        for continuation in continuations.values { continuation.finish() }
        continuations.removeAll()
    }

    private func startWatch(for id: FolderID, at path: String, attempt: Int = 0) {
        nextWatchGeneration += 1
        let generation = nextWatchGeneration
        watchGenerations[id] = generation
        watchTasks[id] = Task { [weak self] in
            await self?.watch(id, generation: generation, at: path, attempt: attempt)
        }
    }

    /// Gives a folder's slot back, but only while it is still this watch's.
    ///
    /// Every way a watch can end has to come through here. A watch that ends
    /// without releasing its slot leaves a finished task on the books, and
    /// `setWatchedFolders` reads a non-nil slot as "already covered" — so the
    /// folder is never watched again for the rest of the process, however many
    /// times the user re-grants it.
    private func retireWatch(_ id: FolderID, generation: Int) {
        guard watchGenerations[id] == generation else { return }
        watchTasks[id] = nil
        watchGenerations[id] = nil
    }

    /// One folder's watch: re-read on anything the observer reports, and rebuild
    /// the watch itself when the observer says it can no longer account for the
    /// folder.
    /// - Parameter attempt: how many times in a row this watch has been started
    ///   without the previous one ever reporting anything. Reset by any event,
    ///   because a watch that worked and then broke deserves its own fresh run
    ///   of attempts.
    private func watch(_ id: FolderID, generation: Int, at path: String, attempt: Int) async {
        var sawEvent = false
        for await event in observer.events(forPath: path) {
            if Task.isCancelled { break }
            sawEvent = true
            await refresh(id)

            // `eventsDropped` is answered by the re-read that just happened. The
            // other two mean the folder is no longer where this stream is
            // pointed, and the stream will go on reporting nothing for the rest
            // of the process — which reads exactly like a folder where nothing
            // happens.
            if event.needsFreshWatch {
                await reestablishWatch(for: id, replacing: generation, attempt: 0)
                return
            }
        }

        // Cancelled, or the folder is no longer wanted: hand the slot back and
        // stop. Nothing to report — this is the app doing what it was told.
        guard !Task.isCancelled, let watched = configurations[id] else {
            retireWatch(id, generation: generation)
            return
        }

        // The observer gave up on this path without being asked to. Handing the
        // slot back is not enough on its own: whether a later re-apply happens
        // to find the slot free is a race, and losing it leaves a folder the
        // user asked to watch with nobody watching it and nothing said. So the
        // watch points itself at the folder again.
        let next = sawEvent ? 1 : attempt + 1
        guard next <= Self.watchRestartLimit else {
            // Out of attempts. Whatever the cause, this folder cannot be watched
            // and the counts beside it are the last ones that were true — which
            // is precisely the condition `hasLostAccess` exists to state.
            retireWatch(id, generation: generation)
            await reportAccessLost(for: watched)
            return
        }
        await reestablishWatch(for: id, replacing: generation, attempt: next)
    }

    /// Points a watch at wherever its folder is now.
    ///
    /// The grant is re-resolved rather than the remembered path re-used: a
    /// rename is what put the watch in this state, so the remembered path is the
    /// one thing known to be wrong.
    ///
    /// Owns the task slot in both directions. When the folder cannot be found
    /// the slot is cleared, because the task calling this line is about to
    /// finish: leaving it on the books told every later `setWatchedFolders` that
    /// the folder was already covered, so a folder whose volume came back — and
    /// whose grant the user re-gave — was never watched again for the rest of
    /// the process. That is the exact failure watching exists to prevent, wearing
    /// the appearance of a folder where nothing happens.
    private func reestablishWatch(
        for id: FolderID,
        replacing generation: Int,
        attempt: Int
    ) async {
        guard let watched = configurations[id] else {
            retireWatch(id, generation: generation)
            return
        }

        guard let url = await currentURL(of: watched.folder) else {
            // Watching again would be a promise the app cannot keep. Said out
            // loud instead — silence here is indistinguishable from a folder
            // that simply has nothing in it. The slot goes back first, so
            // re-granting the folder and re-applying starts a fresh watch
            // instead of finding this dead one and stopping.
            retireWatch(id, generation: generation)
            await reportAccessLost(for: watched)
            return
        }

        // Resolving the grant suspends, and the folder may have been dropped in
        // the meantime — watching switched off, or the service stopped. Starting
        // a successor then would revive a watch nobody asked for.
        guard configurations[id] != nil, watchGenerations[id] == generation else {
            retireWatch(id, generation: generation)
            return
        }

        // Replaces this task with its successor rather than cancelling it: the
        // task being replaced is the one running this line.
        startWatch(for: id, at: url.path, attempt: attempt)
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
        let moment = now()

        let plan: TidyPlan
        do {
            plan = try await coordinator.preview(
                folder: watched.folder,
                destination: watched.destination,
                rules: watched.rules,
                exclusions: watched.exclusions,
                options: watched.filingOptions(on: moment)
            )
        } catch FolderAccessError.unreachable {
            // A disk that is unplugged or asleep: the grant still stands, and
            // the next event or mount tries again. Flagging it would ask the
            // user to re-grant a folder that needs nothing but its disk back.
            ApplicationLog.watch.notice("Watched folder is out of reach for now")
            return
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

        // Read again, because the preview suspended: watching may have been
        // switched off for this folder meanwhile, and a status written now
        // would stand on the menu bar for a folder nobody is watching.
        guard configurations[id] != nil else { return }

        await reportRescuedFiles(in: plan, watched: watched)
        guard configurations[id] != nil else { return }

        // Two refreshes of one folder can be in flight at once — a file-system
        // event and a settings change, say — and they finish in whatever order
        // the reads happen to take. Without this the older answer can land last
        // and stand as the current count.
        if let previous = statuses[id], previous.checkedAt > moment { return }

        let candidates = plan.movingEntries.map(\.candidate)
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
        // Every caller suspended before reaching here; a folder dropped from
        // watching meanwhile has nothing left to report on.
        guard configurations[id] != nil else { return }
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
