public import Foundation
public import TidyDomain

/// What a watched folder currently has waiting.
public struct WatchStatus: Hashable, Sendable, Identifiable {
    /// Whether the folder could be read the last time anyone tried.
    ///
    /// Anything but `readable` means the counts beside it are the last ones
    /// that were true, not a claim about the folder now — which is precisely
    /// why it has to be said rather than left for the counts to imply.
    public enum Condition: Hashable, Sendable {
        case readable
        /// The grant stands, but the disk the folder is on is not connected or
        /// did not answer. It comes back with the disk, needing nothing from
        /// the user but that.
        case outOfReach
        /// The grant no longer resolves, or the folder has gone. Opening it
        /// again is what restores it.
        case accessLost
        /// The folder is now somewhere Sortbot will not tidy — in the Trash,
        /// most likely, where its bookmark followed it.
        case refused(ProtectedLocationReason)
        /// The folder itself is fine; the one it files into cannot be opened,
        /// is out of reach, or is somewhere Sortbot will not write. Said apart,
        /// because it is the destination that needs seeing to.
        case destinationUnavailable
    }

    public let folderID: FolderID
    public let displayName: String
    /// Files a tidy would move now.
    public let readyCount: Int
    /// Files a tidy would move once their grace period is over.
    public let waitingCount: Int
    public let checkedAt: Date
    public let condition: Condition

    public var id: FolderID { folderID }

    /// A folder nobody can currently read has nothing to offer, whatever it had
    /// waiting the last time it could be read.
    ///
    /// The menu bar's `WatchedFolderStatus.isReady` says the same thing about
    /// the same folder; they are kept in step by `WatchedFolderStatus`
    /// converting from this rather than by both being written out.
    public var isReady: Bool { condition == .readable && readyCount > 0 }

    public init(
        folderID: FolderID,
        displayName: String,
        readyCount: Int,
        waitingCount: Int,
        checkedAt: Date,
        condition: Condition = .readable
    ) {
        self.folderID = folderID
        self.displayName = displayName
        self.readyCount = readyCount
        self.waitingCount = waitingCount
        self.checkedAt = checkedAt
        self.condition = condition
    }

    /// The same counts, still from the moment they were true, under a
    /// different condition.
    func with(_ condition: Condition) -> WatchStatus {
        WatchStatus(
            folderID: folderID,
            displayName: displayName,
            readyCount: readyCount,
            waitingCount: waitingCount,
            checkedAt: checkedAt,
            condition: condition
        )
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

    /// The same folder, found somewhere else.
    func relocated(to url: URL) -> WatchedFolder {
        replacing(folder: FolderReference(id: folder.id, url: url))
    }

    /// The same folder, having learnt that the user moved these files back.
    func learning(_ movedBack: Set<String>) -> WatchedFolder {
        var policy = policy
        for path in movedBack { policy.learnException(path) }
        return replacing(policy: policy)
    }

    private func replacing(folder: FolderReference? = nil, policy: WatchPolicy? = nil) -> WatchedFolder {
        WatchedFolder(
            folder: folder ?? self.folder,
            policy: policy ?? self.policy,
            rules: rules,
            exclusions: exclusions,
            options: options,
            destination: destination,
            hasDatedDestination: hasDatedDestination
        )
    }
}

/// Watches folders and reports what is waiting in them.
///
/// It never moves anything. Watch mode's promise is that the app offers, and the
/// person decides — so the most this service does is count what a tidy *would*
/// take, and say so.
public actor FolderWatchService {
    /// Waits for a span of time, or throws when the wait is called off.
    public typealias Sleep = @Sendable (Duration) async throws -> Void

    private let observer: any FolderChangeObserving
    private let coordinator: TidyCoordinator
    private let access: any FolderAccessing
    private let now: @Sendable () -> Date
    private let sleep: Sleep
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

    /// One wake-up per folder, set for the moment its next waiting file
    /// settles.
    ///
    /// Without it a file that arrived quietly stayed "still settling" for as
    /// long as nothing else happened in the folder: the counts were only ever
    /// worked out again when the folder changed, and time passing is not a
    /// change any watch reports.
    private var settleTimers: [FolderID: (token: UUID, task: Task<Void, Never>)] = [:]

    /// The last configuration asked for, which the next one waits behind.
    ///
    /// Each one reads what to watch when its turn comes rather than when it was
    /// asked for, so the last to run is always the newest: two settings
    /// changes a moment apart used to land in whichever order their tasks
    /// happened to reach this actor, and the older could undo the newer.
    private var configurationTurn: Task<Void, Never>?
    /// Set by `stopAll`. A configuration still queued then would otherwise
    /// start watching again on the way out.
    private var isStopped = false

    /// How many times a watch that ended on its own is pointed at the folder
    /// again before the app gives up and says so.
    ///
    /// A watch that ends without being asked to has stopped covering a folder
    /// the user asked to be watched, so it is re-established rather than left —
    /// but a path the observer will not watch at all has to end in the app
    /// saying so, not in it trying for the rest of the session.
    static let watchRestartLimit = 3
    /// How long after a file settles the folder is read again: a moment late
    /// rather than a moment early, since a read a hair before the boundary
    /// would find the file still settling and have to wake again.
    static let settleSlack: Duration = .seconds(1)
    /// How soon a folder is read again after a read failed while a file in it
    /// was still settling — or the file would wait for the folder's next
    /// change to be counted ready, which is what the wake-up exists to prevent.
    static let retryAfterFailedRead: Duration = .seconds(60)
    private var statuses: [FolderID: WatchStatus] = [:]
    /// Which observation each folder's current status came from, success or
    /// failure, numbered in the order the observations began.
    ///
    /// Numbered rather than timed. The clock is the user's to change, and a
    /// clock set back an hour made every later read look older than the last,
    /// so nothing was counted again until the clock caught up — the clock
    /// change that is meant to prompt a fresh look included. Kept apart from
    /// `checkedAt`, which says when the counts were true: a folder found lost
    /// keeps its last counts *and* their moment.
    private var observedAt: [FolderID: Int] = [:]
    private var observationCount = 0
    private var continuations: [UUID: AsyncStream<[WatchStatus]>.Continuation] = [:]

    public init(
        observer: any FolderChangeObserving,
        coordinator: TidyCoordinator,
        access: any FolderAccessing,
        now: @escaping @Sendable () -> Date = Date.init,
        sleep: @escaping Sleep = { try await Task.sleep(for: $0) },
        onFilesRescued: @escaping @Sendable (FolderID, Set<String>) async -> Void = { _, _ in },
        onAccessLost: @escaping @Sendable (FolderID) async -> Void = { _ in }
    ) {
        self.observer = observer
        self.coordinator = coordinator
        self.access = access
        self.now = now
        self.sleep = sleep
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

    /// Whether a wake-up is set for the folder's next file to settle.
    func hasSettleTimer(for id: FolderID) -> Bool {
        settleTimers[id] != nil
    }

    /// Replaces the watched set. Folders no longer wanted are torn down, so a
    /// folder the user stopped watching stops being read immediately; folders
    /// already watched keep their watch and pick up the new configuration;
    /// and a folder whose watch had ended — its disk unplugged, its grant lost
    /// — is watched again from scratch. Every folder is then read afresh.
    public func setWatchedFolders(_ folders: [WatchedFolder]) async {
        await setWatchedFolders(reading: { folders })
    }

    /// Replaces the watched set with whatever `source` says when this call's
    /// turn comes.
    ///
    /// Calls are taken one at a time, in the order they were made, and each
    /// reads what to watch only once every earlier one has been applied. So
    /// however their callers' tasks happen to be scheduled, the last to be
    /// applied read the settings last — a folder switched off a moment after
    /// being switched on stays off.
    public func setWatchedFolders(reading source: @escaping @Sendable () async -> [WatchedFolder]) async {
        let previous = configurationTurn
        let turn = Task<[FolderID], Never> {
            await previous?.value
            let folders = await source()
            return self.configure(folders)
        }
        configurationTurn = Task { _ = await turn.value }
        await refreshAll(await turn.value)
    }

    /// Applies one configuration without suspending, so nothing can be
    /// interleaved with it: a file-system event arriving a moment from now is
    /// answered with the settings as they are, not the ones a watch was born
    /// with. Returns the folders to read afresh.
    private func configure(_ folders: [WatchedFolder]) -> [FolderID] {
        guard !isStopped else { return [] }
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
        for id in Set(configurations.keys).union(statuses.keys).union(settleTimers.keys)
        where !wantedIDs.contains(id) {
            configurations[id] = nil
            statuses[id] = nil
            observedAt[id] = nil
            cancelSettleTimer(for: id)
        }

        for watched in wanted {
            configurations[watched.folder.id] = watched
        }
        for watched in wanted where watchTasks[watched.folder.id] == nil {
            startWatch(for: watched.folder.id)
        }

        publish()
        return wanted.map(\.folder.id)
    }

    /// Stops watching everything and lets go of every subscriber.
    public func stopAll() {
        isStopped = true
        for task in watchTasks.values { task.cancel() }
        watchTasks.removeAll()
        watchGenerations.removeAll()
        configurations.removeAll()
        statuses.removeAll()
        observedAt.removeAll()
        for id in Array(settleTimers.keys) { cancelSettleTimer(for: id) }

        publish()
        // Nothing will ever be published again, so a consumer still iterating
        // would sit in its `for await` for the rest of the process.
        for continuation in continuations.values { continuation.finish() }
        continuations.removeAll()
    }

    /// Starts a watch. With no path, the watch first finds where the folder is
    /// now — which is where it is watched, not where it was last seen.
    private func startWatch(for id: FolderID, at path: String? = nil, attempt: Int = 0) {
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
    /// `configure` reads a non-nil slot as "already covered" — so the folder
    /// is never watched again for the rest of the process, however many times
    /// the user re-grants it.
    private func retireWatch(_ id: FolderID, generation: Int) {
        guard watchGenerations[id] == generation else { return }
        watchTasks[id] = nil
        watchGenerations[id] = nil
    }

    private func isCurrent(_ id: FolderID, generation: Int) -> Bool {
        configurations[id] != nil && watchGenerations[id] == generation
    }

    /// One folder's watch: re-read on anything the observer reports, and rebuild
    /// the watch itself when the observer says it can no longer account for the
    /// folder.
    /// - Parameter attempt: how many times in a row this watch has been started
    ///   without the previous one ever reporting anything. Reset by any event,
    ///   because a watch that worked and then broke deserves its own fresh run
    ///   of attempts.
    private func watch(_ id: FolderID, generation: Int, at knownPath: String?, attempt: Int) async {
        let path: String
        if let knownPath {
            path = knownPath
        } else {
            guard let found = await locate(id, generation: generation) else { return }
            path = found
        }

        var sawEvent = false
        for await event in observer.events(forPath: path) {
            if Task.isCancelled { break }
            sawEvent = true
            // The folder's volume went. Reading it, or finding it again with
            // mounting allowed, brought an ejected network share straight back
            // two seconds after the user ejected it. It is looked for without
            // mounting; a disk that is away parks the folder as out of reach,
            // and the mount catch-up watches it again when it returns.
            if event.disruptions.contains(.volumeUnmounted) {
                await reestablishWatch(for: id, replacing: generation, attempt: 0, mounting: false)
                return
            }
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
            // is precisely the condition `accessLost` exists to state.
            retireWatch(id, generation: generation)
            await reportAccessLost(for: watched, observation: beginObservation())
            return
        }
        await reestablishWatch(for: id, replacing: generation, attempt: next)
    }

    /// Finds where a folder is now, for a watch that is about to start, and
    /// says why when it cannot.
    ///
    /// Returns `nil` once the slot has been handed back: the folder cannot be
    /// watched from here, and a later configuration — the disk mounting, the
    /// grant given again — starts a fresh watch rather than finding this one.
    private func locate(_ id: FolderID, generation: Int, mounting: Bool = true) async -> String? {
        guard let watched = configurations[id] else {
            retireWatch(id, generation: generation)
            return nil
        }
        let observation = beginObservation()
        let location = await whereabouts(of: watched.folder, mounting: mounting)

        // Finding it suspends, and the folder may have been dropped meanwhile —
        // watching switched off, or the service stopped.
        guard isCurrent(id, generation: generation) else {
            retireWatch(id, generation: generation)
            return nil
        }

        switch location {
        case let .found(url):
            relocate(id, to: url)
            return url.path
        case .outOfReach:
            retireWatch(id, generation: generation)
            setCondition(.outOfReach, for: watched, observation: observation)
            return nil
        case .lost:
            retireWatch(id, generation: generation)
            await reportAccessLost(for: watched, observation: observation)
            return nil
        }
    }

    /// Points a watch at wherever its folder is now.
    ///
    /// The grant is re-resolved rather than the remembered path re-used: a
    /// rename is what put the watch in this state, so the remembered path is the
    /// one thing known to be wrong.
    ///
    /// Owns the task slot in both directions. When the folder cannot be found
    /// the slot is cleared, because the task calling this line is about to
    /// finish: leaving it on the books told every later configuration that the
    /// folder was already covered, so a folder whose volume came back — and
    /// whose grant the user re-gave — was never watched again for the rest of
    /// the process. That is the exact failure watching exists to prevent,
    /// wearing the appearance of a folder where nothing happens.
    private func reestablishWatch(
        for id: FolderID,
        replacing generation: Int,
        attempt: Int,
        mounting: Bool = true
    ) async {
        guard let path = await locate(id, generation: generation, mounting: mounting) else { return }

        // Replaces this task with its successor rather than cancelling it: the
        // task being replaced is the one running this line.
        startWatch(for: id, at: path, attempt: attempt)
    }

    /// Where a folder is, as far as its grant can say.
    private enum Whereabouts {
        case found(URL)
        /// The grant stands; its disk does not answer.
        case outOfReach
        /// The grant is gone, or the folder with it.
        case lost
    }

    /// Where a folder's grant resolves to right now.
    ///
    /// Through the access port because resolving the bookmark is the only thing
    /// that follows a folder that has been renamed or moved — and, in the real
    /// implementation, what writes the new location down.
    ///
    /// A disk that is unplugged is told apart from a grant that is gone. Both
    /// used to read as "cannot be found", so ejecting a disk flagged its
    /// watched folders for a re-grant they did not need.
    private func whereabouts(of folder: FolderReference, mounting: Bool = true) async -> Whereabouts {
        do {
            let url = mounting
                ? try await access.withAccess(to: [folder]) { urls in urls[folder.id] }
                : try await access.withAccessIfMounted(to: [folder]) { urls in urls[folder.id] }
            return url.map(Whereabouts.found) ?? .lost
        } catch FolderAccessError.unreachable {
            return .outOfReach
        } catch FolderAccessError.accessLost, FolderAccessError.notGranted, FolderAccessFailure.unresolved {
            return .lost
        } catch {
            // Anything else says nothing about the grant — a cancellation, a
            // store that could not write something down. Called lost, it was
            // written to the folder's record and asked the user to re-grant a
            // folder that was fine; parked as out of reach, the next catch-up
            // looks again.
            return .outOfReach
        }
    }

    /// Follows a folder to where its grant now resolves, so the name the menu
    /// bar shows for it is the name it has.
    private func relocate(_ id: FolderID, to url: URL) {
        guard let watched = configurations[id], watched.folder.url != url else { return }
        configurations[id] = watched.relocated(to: url)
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
        let observation = beginObservation()
        let moment = now()

        let reading: WatchReading
        do {
            reading = try await coordinator.watchReading(
                folder: watched.folder,
                destination: watched.destination,
                rules: watched.rules,
                exclusions: watched.exclusions,
                options: watched.filingOptions(on: moment),
                watch: watched.policy,
                at: moment
            )
        } catch let error as FolderAccessError where error.folderID != id {
            // The folder it files into, not the folder itself. Blaming the
            // watched folder flagged a healthy Downloads as lost when its
            // archive was the one that had gone — and the next read, opening
            // Downloads fine, cleared the flag only for the archive to set it
            // again, round and round. The archive is the one flagged, unless
            // its disk is merely away.
            ApplicationLog.watch.notice("The folder a watched folder files into cannot be opened")
            setCondition(.destinationUnavailable, for: watched, observation: observation)
            if case .unreachable = error { return }
            await onAccessLost(error.folderID)
            return
        } catch TidyError.destinationRefused {
            ApplicationLog.watch.notice("A watched folder files somewhere it cannot be filed")
            setCondition(.destinationUnavailable, for: watched, observation: observation)
            return
        } catch FolderAccessError.unreachable {
            // A disk that is unplugged or asleep: the grant still stands, and
            // the next event or mount tries again. Flagging it would ask the
            // user to re-grant a folder that needs nothing but its disk back.
            ApplicationLog.watch.notice("Watched folder is out of reach for now")
            setCondition(.outOfReach, for: watched, observation: observation)
            return
        } catch let TidyError.folderRefused(reason) {
            // Where the folder is now is somewhere it will not be tidied — the
            // Trash, followed there by its bookmark. Counting it would offer a
            // preview that can only be refused.
            ApplicationLog.watch.notice("Watched folder is somewhere it cannot be tidied")
            setCondition(.refused(reason), for: watched, observation: observation)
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
            await reportAccessLost(for: watched, observation: observation)
            return
        } catch is CancellationError {
            // The watch is being torn down. Nothing to report, and no status
            // worth changing on the way out.
            return
        } catch {
            // A scan that failed: this round only. The last status stands
            // rather than being replaced by a zero, which would read as
            // "nothing waiting" when the truth is "nobody looked".
            let failure = error as NSError
            ApplicationLog.watch.error(
                "Watched folder could not be read: \(failure.domain, privacy: .public) \(failure.code)"
            )
            retryIfSettling(id)
            return
        }

        // Read again, because the reading suspended: watching may have been
        // switched off for this folder meanwhile, and a status written now
        // would stand on the menu bar for a folder nobody is watching.
        guard configurations[id] != nil else { return }

        // Learnt here as well as passed on, so this count and the next read
        // already leave those files alone: the settings round trip that puts
        // the lesson into the folder's policy arrives in its own time, and
        // until it did every read reported the same files again.
        let fresh = reading.movedBack.subtracting(watched.policy.learnedExceptions)
        if !fresh.isEmpty {
            configurations[id] = configurations[id]?.learning(fresh)
            await onFilesRescued(id, fresh)
        }
        guard let current = configurations[id] else { return }

        // Two refreshes of one folder can be in flight at once — a file-system
        // event and a settings change, say — and they finish in whatever order
        // the reads happen to take. Without this the older answer can land last
        // and stand as the current count.
        guard isNewest(observation, for: id) else { return }

        // The plan was made before this read learnt anything, so a file it has
        // just found moved back is still among the moves; the count is of what
        // the next plan will propose.
        let held = current.policy.learnedExceptions
        let ready = reading.plan.movingEntries.filter { !held.contains($0.candidate.relativePath) }
        let settling = reading.plan.settlingEntries.filter { !held.contains($0.candidate.relativePath) }

        statuses[id] = WatchStatus(
            folderID: id,
            // The name the folder has now, which a rename followed by the watch
            // may have changed since this read began.
            displayName: current.folder.displayName,
            readyCount: ready.count,
            waitingCount: settling.count,
            checkedAt: moment
        )
        scheduleSettling(of: id, at: reading.plan.nextSettling(after: moment, leaving: held), from: moment)
        publish()
    }

    // MARK: Settling

    /// Sets the folder's one wake-up for the moment its next file settles,
    /// replacing any set before; with nothing left to settle, clears it.
    private func scheduleSettling(of id: FolderID, at date: Date?, from moment: Date) {
        cancelSettleTimer(for: id)
        guard let date else { return }
        armSettleTimer(for: id, after: .seconds(max(0, date.timeIntervalSince(moment))) + Self.settleSlack)
    }

    /// Tries the folder again in a minute when a read failed while something
    /// in it was still settling and no wake-up is set — which is the case when
    /// the failed read was the wake-up's own.
    private func retryIfSettling(_ id: FolderID) {
        guard settleTimers[id] == nil, let status = statuses[id], status.waitingCount > 0 else { return }
        armSettleTimer(for: id, after: Self.retryAfterFailedRead)
    }

    private func armSettleTimer(for id: FolderID, after delay: Duration) {
        cancelSettleTimer(for: id)
        let token = UUID()
        let sleep = self.sleep
        let task = Task { [weak self] in
            do {
                try await sleep(delay)
            } catch {
                return
            }
            await self?.settleTimerFired(for: id, token: token)
        }
        settleTimers[id] = (token, task)
    }

    /// Reads the folder again now that a file has settled — unless the wake-up
    /// was replaced or called off while it slept.
    private func settleTimerFired(for id: FolderID, token: UUID) async {
        guard settleTimers[id]?.token == token else { return }
        // Taken off the books before the read, which sets the next one: the
        // read must not cancel the very task it is running in.
        settleTimers[id] = nil
        await refresh(id)
    }

    private func cancelSettleTimer(for id: FolderID) {
        settleTimers.removeValue(forKey: id)?.task.cancel()
    }

    // MARK: Conditions

    /// Says that a folder could not be read, and why, keeping whatever counts
    /// were last true rather than zeroing them: zero is a claim about a folder,
    /// and nobody can currently make one.
    ///
    /// An observation that began after this one already stands and is not
    /// overwritten: a failure that took longer to report than a later success
    /// took to land would otherwise flag a folder that has just been read.
    /// - Returns: whether it was set — false for an observation a newer one
    ///   has already overtaken, or a folder no longer watched.
    @discardableResult
    private func setCondition(_ condition: WatchStatus.Condition, for watched: WatchedFolder, observation: Int) -> Bool {
        let id = watched.folder.id
        guard configurations[id] != nil, isNewest(observation, for: id) else { return false }
        // Nothing will settle in a folder nobody can read; the read that finds
        // it again sets a fresh wake-up.
        cancelSettleTimer(for: id)
        let previous = statuses[id] ?? WatchStatus(
            folderID: id,
            displayName: watched.folder.displayName,
            readyCount: 0,
            waitingCount: 0,
            checkedAt: now()
        )
        statuses[id] = previous.with(condition)
        publish()
        return true
    }

    /// The number of an observation about to begin. Every read, and every
    /// attempt to find a folder, takes one before it suspends.
    private func beginObservation() -> Int {
        observationCount += 1
        return observationCount
    }

    /// Whether `observation` is the newest of the folder's to land, recording
    /// it as such when it is.
    private func isNewest(_ observation: Int, for id: FolderID) -> Bool {
        if let last = observedAt[id], last > observation { return false }
        observedAt[id] = observation
        return true
    }

    /// Records that a folder cannot be reached, and tells the caller so the
    /// folder is flagged for re-opening.
    private func reportAccessLost(for watched: WatchedFolder, observation: Int) async {
        // Every caller suspended before reaching here; a folder dropped from
        // watching meanwhile has nothing left to report on.
        guard configurations[watched.folder.id] != nil else { return }
        // Only an observation that still stands is passed on. A slow failure
        // landing after a newer read had found the folder fine used to flag
        // it for re-granting anyway, until the next read cleared it.
        guard setCondition(.accessLost, for: watched, observation: observation) else { return }
        await onAccessLost(watched.folder.id)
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
