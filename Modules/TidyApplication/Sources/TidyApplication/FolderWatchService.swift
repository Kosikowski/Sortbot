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

    public var id: FolderID { folderID }

    public var hasSomethingToDo: Bool { readyCount > 0 }

    public init(
        folderID: FolderID,
        displayName: String,
        readyCount: Int,
        waitingCount: Int,
        checkedAt: Date
    ) {
        self.folderID = folderID
        self.displayName = displayName
        self.readyCount = readyCount
        self.waitingCount = waitingCount
        self.checkedAt = checkedAt
    }
}

/// A folder the service should keep an eye on.
public struct WatchedFolder: Hashable, Sendable {
    public let folder: FolderReference
    public let policy: WatchPolicy
    public let rules: RuleSet
    public let exclusions: ExclusionPolicy
    public let options: TidyOptions

    public init(
        folder: FolderReference,
        policy: WatchPolicy,
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard
    ) {
        self.folder = folder
        self.policy = policy
        self.rules = rules
        self.exclusions = exclusions
        self.options = options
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
    private let now: @Sendable () -> Date
    /// Called when the user has put files back themselves. The service does not
    /// own settings, so persisting the lesson is the caller's job.
    private let onFilesRescued: @Sendable (FolderID, Set<String>) async -> Void

    private var watchTasks: [FolderID: Task<Void, Never>] = [:]
    private var statuses: [FolderID: WatchStatus] = [:]
    private var continuations: [UUID: AsyncStream<[WatchStatus]>.Continuation] = [:]

    public init(
        observer: any FolderChangeObserving,
        coordinator: TidyCoordinator,
        now: @escaping @Sendable () -> Date = Date.init,
        onFilesRescued: @escaping @Sendable (FolderID, Set<String>) async -> Void = { _, _ in }
    ) {
        self.observer = observer
        self.coordinator = coordinator
        self.now = now
        self.onFilesRescued = onFilesRescued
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
    /// folder the user stopped watching stops being read immediately.
    public func setWatchedFolders(_ folders: [WatchedFolder]) async {
        let wanted = Set(folders.filter { $0.policy.isEnabled }.map(\.folder.id))

        for (id, task) in watchTasks where !wanted.contains(id) {
            task.cancel()
            watchTasks[id] = nil
            statuses[id] = nil
        }

        for watched in folders where watched.policy.isEnabled {
            guard watchTasks[watched.folder.id] == nil else { continue }
            watchTasks[watched.folder.id] = Task { [weak self] in
                await self?.watch(watched)
            }
        }

        publish()
        await refreshAll(folders)
    }

    public func stopAll() {
        for task in watchTasks.values { task.cancel() }
        watchTasks.removeAll()
        statuses.removeAll()
        publish()
    }

    private func watch(_ watched: WatchedFolder) async {
        await refresh(watched)

        for await _ in observer.changes(forPath: watched.folder.url.path) {
            if Task.isCancelled { return }
            await refresh(watched)
        }
    }

    private func refreshAll(_ folders: [WatchedFolder]) async {
        for watched in folders where watched.policy.isEnabled {
            await refresh(watched)
        }
    }

    /// Re-reads the folder through the coordinator, which means a refresh waits
    /// for any tidy of that folder to finish rather than reading it mid-move.
    private func refresh(_ watched: WatchedFolder) async {
        guard let plan = try? await coordinator.preview(
            folder: watched.folder,
            rules: watched.rules,
            exclusions: watched.exclusions,
            options: watched.options
        ) else {
            return
        }

        await reportRescuedFiles(in: plan, watched: watched)

        let candidates = plan.movingEntries.map(\.candidate)
        let moment = now()
        let status = WatchStatus(
            folderID: watched.folder.id,
            displayName: watched.folder.displayName,
            readyCount: watched.policy.eligible(from: candidates, now: moment).count,
            waitingCount: watched.policy.waiting(from: candidates, now: moment).count,
            checkedAt: moment
        )

        statuses[watched.folder.id] = status
        publish()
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
