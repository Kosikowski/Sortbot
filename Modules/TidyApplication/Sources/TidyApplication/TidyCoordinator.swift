public import Foundation
public import TidyDomain

public struct TidyReceipt: Sendable {
    public let recordID: UUID
    public let movedCount: Int
    public let folderCount: Int
    public let failures: [MoveFailure]
    public let duration: TimeInterval
    /// False when the files moved but the journal could not be written, which
    /// means this tidy cannot be undone. The move already happened, so this is
    /// reported rather than thrown.
    public let isRecorded: Bool

    public var hasFailures: Bool { !failures.isEmpty }

    public init(
        recordID: UUID,
        movedCount: Int,
        folderCount: Int,
        failures: [MoveFailure],
        duration: TimeInterval,
        isRecorded: Bool = true
    ) {
        self.recordID = recordID
        self.movedCount = movedCount
        self.folderCount = folderCount
        self.failures = failures
        self.duration = duration
        self.isRecorded = isRecorded
    }
}

public struct UndoReceipt: Sendable {
    public let recordID: UUID
    public let restoredCount: Int
    public let failures: [MoveFailure]
    public let state: UndoState

    public init(
        recordID: UUID,
        restoredCount: Int,
        failures: [MoveFailure],
        state: UndoState
    ) {
        self.recordID = recordID
        self.restoredCount = restoredCount
        self.failures = failures
        self.state = state
    }
}

/// One look at a watched folder: what a tidy of it would do now, and which of
/// its files the user has moved back since a tidy filed them away.
///
/// The two are read together, under the folder's lock, because they answer
/// one question about one moment. Read apart, a tidy finishing in between
/// leaves a plan that still shows a file at its old address beside a journal
/// that says it has just been moved — which is exactly what a file moved back
/// looks like.
public struct WatchReading: Sendable {
    public let plan: TidyPlan
    /// Paths, relative to the folder, of files the user put back.
    public let movedBack: Set<String>

    public init(plan: TidyPlan, movedBack: Set<String> = []) {
        self.plan = plan
        self.movedBack = movedBack
    }
}

/// Raised when a grant that was expected to be open could not be resolved.
public enum FolderAccessFailure: Error, Equatable, Sendable {
    case unresolved(FolderID)
}

public enum TidyError: Error, Equatable, Sendable {
    case folderRefused(ProtectedLocationReason)
    /// The folder the tidy would file into is somewhere Sortbot will not
    /// write. Apart from `folderRefused`, so the folder being tidied is not
    /// blamed for its destination: a watch flagged a healthy folder, and the
    /// preview's message read as though the folder dropped were the problem.
    case destinationRefused(ProtectedLocationReason)
    case recordNotFound(UUID)
    /// Undo needs a live reference to every folder the record names and was not
    /// given one for this folder.
    ///
    /// Refused rather than approximated: a tidy that filed files into a second
    /// folder is restored by reading *that* folder, and undoing it against the
    /// source root alone would look for every file in the one place it is not.
    case undoFolderUnavailable(FolderID)
}

/// Orchestrates the one flow the app exists for: scan, plan, execute, journal —
/// and put it all back.
///
/// An actor because a folder's operations must serialise: while a folder is
/// being previewed or tidied, nothing else may move its files.
public actor TidyCoordinator {
    private let scanner: any FolderScanning
    private let mover: any FileMoving
    private let materializer: (any FileMaterializing)?
    private let journal: any JournalStoring
    private let access: any FolderAccessing
    private let planner: TidyPlanner
    private let protectedLocations: ProtectedLocationPolicy
    private let now: @Sendable () -> Date
    private let appVersion: String

    /// Folders with an operation in flight, and who is waiting on them.
    ///
    /// Actor isolation alone does not give this: an actor method suspends at
    /// every `await`, letting a second call in. Without an explicit gate two
    /// tidies of one folder interleave their moves.
    private var busyFolders: Set<FolderID> = []
    private var waiters: [FolderID: [Waiter]] = [:]

    /// One caller queued behind a folder, identified so cancellation can find
    /// and retire exactly that caller's turn.
    private struct Waiter {
        let ticket: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    /// Tidies and undos asked for and not yet finished.
    ///
    /// Counted because these are the operations that move files: quitting
    /// between a move and the write that records it is what leaves a folder
    /// rearranged with nothing saying how to put it back.
    private var operationsInFlight = 0
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    public init(
        scanner: any FolderScanning,
        mover: any FileMoving,
        journal: any JournalStoring,
        access: any FolderAccessing,
        materializer: (any FileMaterializing)? = nil,
        planner: TidyPlanner = TidyPlanner(),
        protectedLocations: ProtectedLocationPolicy,
        appVersion: String,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.scanner = scanner
        self.mover = mover
        self.materializer = materializer
        self.journal = journal
        self.access = access
        self.planner = planner
        self.protectedLocations = protectedLocations
        self.appVersion = appVersion
        self.now = now
    }

    /// Holds every folder an operation touches.
    ///
    /// Acquired in a stable order so two operations that share a folder can
    /// never deadlock waiting on each other.
    private func beginExclusive(_ ids: [FolderID]) async throws {
        var acquired: [FolderID] = []
        do {
            for id in Self.acquisitionOrder(ids) {
                try await beginExclusive(id)
                acquired.append(id)
            }
        } catch {
            // A caller cancelled partway through must not walk away holding the
            // folders it did get: nothing could ever touch them again.
            for id in acquired.reversed() { endExclusive(id) }
            throw error
        }
    }

    private func endExclusive(_ ids: [FolderID]) {
        for id in Self.acquisitionOrder(ids).reversed() {
            endExclusive(id)
        }
    }

    private static func acquisitionOrder(_ ids: [FolderID]) -> [FolderID] {
        Array(Set(ids)).sorted { $0.rawValue.uuidString < $1.rawValue.uuidString }
    }

    /// Waits for the folder to be free, then claims it.
    ///
    /// Throws `CancellationError` instead of claiming it when the caller has
    /// been cancelled: a queued preview or tidy nobody is waiting for any more
    /// should stop, not run late against a folder the user has moved on from.
    private func beginExclusive(_ id: FolderID) async throws {
        var holdsTurn = false
        while busyFolders.contains(id) {
            // Throws only when cancelled while queued, and the cancellation
            // path takes this caller out of the queue itself — so no turn is
            // owed to anyone here.
            try await waitForTurn(id)
            holdsTurn = true
        }

        if Task.isCancelled {
            // A turn handed over and then dropped is a turn nobody gets: the
            // callers behind this one are only ever woken by whoever holds it.
            if holdsTurn { resumeNextWaiter(for: id) }
            throw CancellationError()
        }
        busyFolders.insert(id)
    }

    /// Sleeps until whoever holds the folder hands it on, or this caller is
    /// cancelled.
    private func waitForTurn(_ id: FolderID) async throws {
        let ticket = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters[id, default: []].append(Waiter(ticket: ticket, continuation: continuation))
            }
        } onCancel: {
            // Unstructured on purpose: it must reach the actor even though the
            // task it belongs to is already cancelled. It cannot overtake the
            // append above, which runs to completion on this actor before the
            // first suspension.
            Task { await self.abandonTurn(ticket: ticket, for: id) }
        }
    }

    private func abandonTurn(ticket: UUID, for id: FolderID) {
        guard var queue = waiters[id],
              let index = queue.firstIndex(where: { $0.ticket == ticket }) else { return }
        let waiter = queue.remove(at: index)
        waiters[id] = queue.isEmpty ? nil : queue
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func endExclusive(_ id: FolderID) {
        busyFolders.remove(id)
        resumeNextWaiter(for: id)
    }

    /// Hands the folder to whoever has been waiting longest. They re-check that
    /// it is still free: a caller arriving fresh can take it in between, which
    /// is why waiting is a loop rather than a single sleep.
    ///
    /// So the queue is ordered but not a guarantee. A waiter that loses the
    /// folder to a fresh caller rejoins at the back, and with enough arrivals
    /// could in principle wait indefinitely. Left as it is deliberately: the
    /// callers are a preview, a tidy, an undo and a watch refresh, at most a
    /// handful at once, and a ticketed hand-off would be more machinery than
    /// the contention warrants. Worth revisiting if anything ever queues in
    /// bulk.
    private func resumeNextWaiter(for id: FolderID) {
        guard var queue = waiters[id], !queue.isEmpty else { return }
        let next = queue.removeFirst()
        waiters[id] = queue.isEmpty ? nil : queue
        next.continuation.resume()
    }

    // MARK: Work in flight

    /// Brackets an operation that moves files, so the app can be told whether
    /// anything is mid-flight before it lets the process go away.
    private func beginOperation() {
        operationsInFlight += 1
    }

    private func endOperation() {
        operationsInFlight -= 1
        guard operationsInFlight == 0, !idleWaiters.isEmpty else { return }
        let waiting = idleWaiters
        idleWaiters = []
        for waiter in waiting { waiter.resume() }
    }

    // MARK: Preview

    /// What a tidy of the folder would do, as it stands now.
    ///
    /// - Parameter watch: the folder's watch, whose grace period and files
    ///   moved back are left where they are. Passed for every preview of a
    ///   watched folder, however it was opened, so the plan a person approves
    ///   is the one the menu bar counted.
    public func preview(
        folder: FolderReference,
        destination: FolderReference? = nil,
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        watch: WatchPolicy = .disabled,
        acceptedSuggestions: [String: String] = [:]
    ) async throws -> TidyPlan {
        try await read(
            folder: folder,
            destination: destination,
            rules: rules,
            exclusions: exclusions,
            options: options,
            watch: watch,
            acceptedSuggestions: acceptedSuggestions,
            findsMovedBack: false
        ).plan
    }

    /// What a watched folder has waiting, and which of its files the user has
    /// moved back — read together, under the folder's lock.
    ///
    /// - Parameter moment: the instant the reading is taken as of. The watch
    ///   passes its own, so the counts, the moment they are stamped with and
    ///   the wake-up it sets for the next file to settle all agree on what
    ///   "now" was.
    public func watchReading(
        folder: FolderReference,
        destination: FolderReference? = nil,
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        watch: WatchPolicy,
        at moment: Date? = nil
    ) async throws -> WatchReading {
        try await read(
            folder: folder,
            destination: destination,
            rules: rules,
            exclusions: exclusions,
            options: options,
            watch: watch,
            acceptedSuggestions: [:],
            findsMovedBack: true,
            at: moment
        )
    }

    private func read(
        folder: FolderReference,
        destination: FolderReference?,
        rules: RuleSet,
        exclusions: ExclusionPolicy,
        options: TidyOptions,
        watch: WatchPolicy,
        acceptedSuggestions: [String: String],
        findsMovedBack: Bool,
        at fixedMoment: Date? = nil
    ) async throws -> WatchReading {
        let destination = destination ?? folder
        // Both folders, because a shared destination must not be written by two
        // operations at once.
        try await beginExclusive([folder.id, destination.id])
        defer { endExclusive([folder.id, destination.id]) }

        // Read under the lock, so no tidy or undo of this folder can land
        // between the journal and the scan. A journal that cannot be read has
        // nothing to say about files moved back, which is no reason to stop
        // counting what is waiting: History already says it was lost.
        let records = findsMovedBack
            ? ((try? await journal.allRecords()) ?? []).filter { $0.sourceFolderID == folder.id }
            : []

        return try await withResolvedRoots(source: folder, destination: destination) { roots in
            // Checked against the resolved path, not the remembered one: a
            // folder that has been renamed still resolves through its bookmark,
            // and the guard must judge where it actually is now.
            if let reason = protectedLocations.rejectionReason(forPath: roots.source.path) {
                throw TidyError.folderRefused(reason)
            }
            // The folder being filed *into* is judged by the same rule. Filing
            // into the home folder or a Library scatters files exactly as
            // tidying one would, and the guard would have missed it entirely
            // because nothing was being read from there.
            if destination.id != folder.id,
               let reason = protectedLocations.rejectionReason(forPath: roots.destination.path) {
                throw TidyError.destinationRefused(reason)
            }

            // A rule set carrying one id twice would file the same file under
            // two headings and move it twice. `resolutionOrder` makes that
            // unrepresentable in a plan, and this is the line that stops the
            // fact being absorbed in silence — the type's own doc says a bug
            // only ever swallowed is one nobody fixes.
            let duplicates = rules.duplicateRuleIDs
            if !duplicates.isEmpty {
                ApplicationLog.rules.error(
                    "Rule set carries \(duplicates.count) duplicated ids; the first of each wins"
                )
            }

            // Sizes are read only when this folder's rules ask about one —
            // the one place it is decided, so the preview, the tidy and the
            // watch all read them, or all do not.
            let result = try await scanner.scan(
                ScanRequest(
                    sourceRoot: roots.source,
                    options: options,
                    readsPixelSizes: rules.readsPixelSizes,
                    exclusions: exclusions
                )
            )

            // Classify first, then inventory exactly where the files are headed:
            // a dated rule's folder is only knowable once the files are known.
            let moment = fixedMoment ?? now()
            let planner = self.planner
            let directories = await Self.offActor {
                planner.destinationDirectories(
                    candidates: result.candidates,
                    rules: rules,
                    exclusions: exclusions,
                    options: options,
                    acceptedSuggestions: acceptedSuggestions,
                    now: moment
                )
            }
            let inventoried = await scanner.inventory(
                at: roots.destination,
                directories: directories
            )

            let plan = await Self.offActor {
                planner.makePlan(
                    candidates: result.candidates,
                    rules: rules,
                    exclusions: exclusions,
                    options: options,
                    inventory: inventoried.inventory,
                    acceptedSuggestions: acceptedSuggestions,
                    destinationIsSourceFolder: destination.id == folder.id,
                    // Both halves: what the folder would not give up, and what
                    // the destination would not. A name already sitting in a
                    // directory nobody could list is a clash the plan cannot
                    // predict, so the caution has to say the directory was not
                    // read rather than let it surface as a failed move.
                    unreadableItems: result.unreadableItems + inventoried.unreadableItems,
                    watch: watch,
                    now: moment
                )
            }

            guard findsMovedBack else { return WatchReading(plan: plan) }
            let movedBack = await Self.movedBack(
                in: plan,
                records: records,
                folder: folder.id,
                destination: destination.id,
                roots: roots,
                scanner: scanner
            )
            return WatchReading(plan: plan, movedBack: movedBack)
        }
    }

    /// Files the user has put back since a tidy filed them away.
    ///
    /// A file at an address a tidy took one from counts only once the one it
    /// filed has gone from where it was filed: a second download of a common
    /// name, arriving while the first is still in its category folder, is a
    /// newcomer and not a rescue. Only the folders this reading has open can be
    /// looked in; a move into any other is judged without that look, which the
    /// detector treats cautiously.
    private static func movedBack(
        in plan: TidyPlan,
        records: [TidyRecord],
        folder: FolderID,
        destination: FolderID,
        roots: ResolvedRoots,
        scanner: any FolderScanning
    ) async -> Set<String> {
        let possible = RescuedFileDetector.possibleReturns(candidates: plan.allCandidates, records: records)
        guard !possible.isEmpty else { return [] }

        func root(for id: FolderID) -> URL? {
            switch id {
            case folder: roots.source
            case destination: roots.destination
            default: nil
            }
        }

        // Only the directories those moves filed into, listed once per root.
        var directories: [URL: Set<String>] = [:]
        for candidate in possible {
            guard let root = root(for: candidate.record.destinationFolderID) else { continue }
            directories[root, default: []].insert(RelativePath.parent(of: candidate.entry.destinationRelativePath))
        }
        var listings: [URL: InventoryResult] = [:]
        for (root, wanted) in directories {
            listings[root] = await scanner.inventory(at: root, directories: wanted.sorted())
        }

        return RescuedFileDetector.rescuedPaths(from: possible) { record, entry in
            guard let root = root(for: record.destinationFolderID), let listing = listings[root] else {
                return .unknown
            }
            let directory = RelativePath.parent(of: entry.destinationRelativePath)
            let name = RelativePath.lastComponent(of: entry.destinationRelativePath)
            if listing.inventory.contains(name, in: directory) { return .stillFiled }
            // A directory that exists and could not be listed says nothing
            // about what is in it.
            let unlisted = !directory.isEmpty
                && listing.unreadableItems.contains(RelativePath.lastComponent(of: directory))
            return unlisted ? .unknown : .gone
        }
    }

    /// Runs a pure computation somewhere other than this actor.
    ///
    /// `nonisolated` and `async`, which is what moves it: the body of such a
    /// function runs on the generic executor rather than the caller's actor.
    /// Planning is O(candidates × rules), it runs twice for every preview, and
    /// left inline it ran *on the coordinator* — holding up every other folder's
    /// preview, undo and watch refresh for its duration. This actor exists to
    /// serialise one folder's operations, not to be the queue for everyone's
    /// arithmetic.
    private nonisolated static func offActor<T: Sendable>(
        _ work: @Sendable () -> T
    ) async -> T {
        work()
    }

    /// Resolves both roots through their live grants.
    ///
    /// The destination must never come from a remembered path: if the folder has
    /// been renamed since, that path points somewhere outside the open scope, so
    /// every move would fail — or worse, land in a different folder that has
    /// since taken the old name.
    private func withResolvedRoots<T: Sendable>(
        source: FolderReference,
        destination: FolderReference,
        perform: sending (ResolvedRoots) async throws -> T
    ) async throws -> T {
        let body = perform
        let folders = destination.id == source.id ? [source] : [source, destination]

        return try await access.withAccess(to: folders) { urls in
            guard let sourceRoot = urls[source.id] else {
                throw FolderAccessFailure.unresolved(source.id)
            }
            let destinationRoot = urls[destination.id] ?? sourceRoot
            return try await body(
                ResolvedRoots(source: sourceRoot, destination: destinationRoot)
            )
        }
    }

    // MARK: Execute

    public func execute(
        plan: TidyPlan,
        folder: FolderReference,
        destination: FolderReference? = nil,
        options: TidyOptions = .standard
    ) async throws -> TidyReceipt {
        let destination = destination ?? folder
        beginOperation()
        defer { endOperation() }

        try await beginExclusive([folder.id, destination.id])
        defer { endExclusive([folder.id, destination.id]) }

        let startedAt = now()
        let plannedOperations = plan.operations()
        // Settled before anything moves so the intent written down first and the
        // record written down afterwards are the same tidy seen twice.
        let recordID = UUID()

        let mover = self.mover
        let materializer = self.materializer
        let journal = self.journal
        let appVersion = self.appVersion

        let protectedLocations = self.protectedLocations
        let outcome = try await withResolvedRoots(source: folder, destination: destination) { roots in
            // The same guard the preview applies, applied again at the last
            // gate before anything moves. The preview is a promise about a plan
            // and not a lock on the settings behind it: a destination chosen
            // after the plan was made would otherwise reach the file system
            // with nothing having judged it.
            if let reason = protectedLocations.rejectionReason(forPath: roots.source.path) {
                throw TidyError.folderRefused(reason)
            }
            if destination.id != folder.id,
               let reason = protectedLocations.rejectionReason(forPath: roots.destination.path) {
                throw TidyError.destinationRefused(reason)
            }

            let prepared = await Self.operationsAfterMaterializing(
                plannedOperations,
                plan: plan,
                sourceRoot: roots.source,
                options: options,
                materializer: materializer
            )

            // Write-ahead: what this tidy is about to attempt goes on disk
            // before the first file moves. Without it a crash, a force quit or a
            // flat battery in the middle leaves a folder rearranged and nothing
            // at all saying so.
            //
            // Thrown rather than absorbed, unlike a failed record: nothing has
            // moved yet, so refusing costs the user only the tidy, whereas going
            // on knowing it cannot be written down manufactures the very state
            // this exists to prevent.
            try await journal.beginIntent(
                TidyIntent(
                    id: recordID,
                    startedAt: startedAt,
                    sourceFolderID: folder.id,
                    destinationFolderID: destination.id,
                    sourceFolderName: folder.displayName,
                    plannedMoves: prepared.operations.map {
                        PlannedMove(
                            sourceRelativePath: $0.sourceRelativePath,
                            destinationRelativePath: $0.destinationRelativePath
                        )
                    },
                    appVersion: appVersion
                )
            )

            var outcome = try await mover.perform(
                MoveRequest(
                    operations: prepared.operations,
                    sourceRoot: roots.source,
                    destinationRoot: roots.destination
                )
            )
            // Files that could not be downloaded are reported, never quietly
            // dropped from the count.
            outcome = MoveOutcome(
                completed: outcome.completed,
                failures: outcome.failures + prepared.failures,
                createdDirectories: outcome.createdDirectories
            )

            // Folders the tidy emptied are the ones it took files out of; the
            // mover removes only those that are genuinely empty afterwards. This
            // has to happen inside the grant, or the directory cannot be read.
            if options.removesEmptiedFolders {
                let emptied = Set(
                    outcome.completed
                        .map { RelativePath.parent(of: $0.operation.sourceRelativePath) }
                        .filter { !$0.isEmpty }
                )
                .sorted {
                    RelativePath.components(of: $0).count > RelativePath.components(of: $1).count
                }
                if !emptied.isEmpty {
                    await mover.removeEmptyDirectories(emptied, under: roots.source)
                }
            }
            return outcome
        }

        let record = TidyRecord(
            id: recordID,
            performedAt: startedAt,
            sourceFolderID: folder.id,
            destinationFolderID: destination.id,
            sourceFolderName: folder.displayName,
            entries: outcome.completed.map {
                TidyRecordEntry(
                    sourceRelativePath: $0.operation.sourceRelativePath,
                    destinationRelativePath: $0.operation.destinationRelativePath,
                    strategy: $0.strategy,
                    replaced: $0.replacedItem.map { ReplacedItem(trashedPath: $0.path) }
                )
            },
            createdDirectories: outcome.createdDirectories,
            appVersion: appVersion
        )

        // The files have already moved. A failure to write the journal must not
        // be reported as a failed tidy — it is reported as a tidy that cannot be
        // undone, which is the truth. The intent written before the moves stays
        // unfinalised, which is how the next launch learns this happened.
        var isRecorded = true
        do {
            try await journal.append(record)
        } catch {
            isRecorded = false
        }

        return TidyReceipt(
            recordID: record.id,
            movedCount: outcome.completed.count,
            folderCount: Set(outcome.completed.map {
                RelativePath.parent(of: $0.operation.destinationRelativePath)
            }).count,
            failures: outcome.failures,
            duration: now().timeIntervalSince(startedAt),
            isRecorded: isRecorded
        )
    }

    /// What survived preparation, and what did not.
    struct PreparedOperations: Sendable {
        var operations: [FileOperation]
        var failures: [MoveFailure]
    }

    /// Downloads cloud placeholders the user asked to be downloaded.
    ///
    /// A file that never arrives is not moved — relocating a placeholder while
    /// claiming to have downloaded it would be a lie — but it is returned as a
    /// failure so the receipt can say what happened, rather than the file simply
    /// vanishing from the count.
    private static func operationsAfterMaterializing(
        _ operations: [FileOperation],
        plan: TidyPlan,
        sourceRoot: URL,
        options: TidyOptions,
        materializer: (any FileMaterializing)?
    ) async -> PreparedOperations {
        guard options.datalessPolicy == .download, let materializer else {
            return PreparedOperations(operations: operations, failures: [])
        }

        let cloudPaths = Set(
            plan.movingEntries
                .filter { $0.candidate.cloudStatus != .local }
                .map(\.candidate.relativePath)
        )
        guard !cloudPaths.isEmpty else {
            return PreparedOperations(operations: operations, failures: [])
        }

        let downloaded = await materializer.materialize(
            Array(cloudPaths),
            under: sourceRoot,
            timeout: Self.materializationTimeout
        )

        var kept: [FileOperation] = []
        var failures: [MoveFailure] = []
        for operation in operations {
            let path = operation.sourceRelativePath
            if !cloudPaths.contains(path) || downloaded.contains(path) {
                kept.append(operation)
            } else {
                failures.append(
                    MoveFailure(
                        operation: operation,
                        reason: localised(
                            "Could not be downloaded from the cloud, so it was left where it is"
                        )
                    )
                )
            }
        }
        return PreparedOperations(operations: kept, failures: failures)
    }

    private static let materializationTimeout = Duration.seconds(60)

    // MARK: Undo

    /// True when the journal could not be read and the history it held is gone.
    ///
    /// Asked separately from `history()` because an empty list is the same shape
    /// whether nothing was ever tidied or everything was lost, and the app must
    /// not present the second as the first.
    public func historyWasLost() async -> Bool {
        await journal.hasLostItsHistory()
    }

    public func history() async throws -> [TidyRecord] {
        try await journal.allRecords().sorted { $0.performedAt > $1.performedAt }
    }

    /// Tidies that were written down as about to happen and never finished.
    ///
    /// Each one is a tidy the app was in the middle of when it stopped, so the
    /// files it names may be where they started, where they were headed, or
    /// some of each. Read at launch so the history can say so.
    public func unfinishedTidies() async throws -> [TidyIntent] {
        try await journal.unfinalisedIntents().sorted { $0.startedAt > $1.startedAt }
    }

    /// Puts a tidy back.
    ///
    /// `destination` is the folder the tidy filed into, when that was a
    /// different folder from the one it read. It is required in that case and
    /// ignored otherwise: the record's own ids decide which live reference is
    /// which, so handing them over in the wrong order cannot silently restore
    /// files into the wrong folder.
    public func undo(
        recordID: UUID,
        folder: FolderReference,
        destination: FolderReference? = nil
    ) async throws -> UndoReceipt {
        beginOperation()
        defer { endOperation() }

        // Read before locking, because which folders have to be held is written
        // in the record: a tidy that filed into a second folder is undone by
        // reading that folder, and both must be still while it happens.
        guard let recorded = try await journal.allRecords().first(where: { $0.id == recordID }) else {
            throw TidyError.recordNotFound(recordID)
        }
        let folders = try Self.foldersForUndo(
            of: recorded,
            offered: [folder, destination].compactMap { $0 }
        )

        try await beginExclusive([folders.source.id, folders.destination.id])
        defer { endExclusive([folders.source.id, folders.destination.id]) }

        // Re-read inside the lock. The copy above only said which folders to
        // hold; an undo that finished while this one queued has moved it on,
        // and restoring from the stale copy would try to put back files that
        // are already back.
        guard let record = try await journal.allRecords().first(where: { $0.id == recordID }) else {
            throw TidyError.recordNotFound(recordID)
        }

        let directoriesToRemove = record.directoriesToRemoveOnUndo
        let operations = record.undoOperations()
        let mover = self.mover
        let undone = try await withResolvedRoots(
            source: folders.source,
            destination: folders.destination
        ) { [record] roots in
            var record = record
            // An undo runs the tidy backwards: it reads the folder the files
            // were filed into and writes back to the one they came from. With
            // one root for both, every restore of a cross-folder tidy looked in
            // the one place the files were not.
            let outcome = try await mover.perform(
                MoveRequest(
                    operations: operations,
                    sourceRoot: roots.destination,
                    destinationRoot: roots.source
                )
            )
            record.markUndone(by: outcome.completed.map(\.operation))

            // A file a Replace sent to the Trash can only go back once the file
            // that replaced it has left, which is what the moves above did.
            var restoredReplaced = 0
            var failures = outcome.failures
            for (path, item) in record.replacedItemsToRestore {
                do {
                    try await mover.restoreReplaced(
                        trashedPath: item.trashedPath,
                        to: path,
                        under: roots.destination
                    )
                    record.markReplacedItemRestored(trashedPath: item.trashedPath)
                    restoredReplaced += 1
                } catch {
                    failures.append(
                        MoveFailure(
                            operation: FileOperation(
                                sourceRelativePath: path,
                                destinationRelativePath: path,
                                resolution: .keepBoth
                            ),
                            reason: error.localizedDescription
                        )
                    )
                }
            }

            // Inside the grant: outside it the directory cannot even be read, so
            // every folder the tidy created would silently survive the undo.
            // They were created under the destination root, which is where they
            // are looked for. Attempted even after a partial undo: `rmdir`
            // refuses any folder a file is still in, and a folder the undo did
            // empty should not outlive it for the sake of another that failed.
            if !directoriesToRemove.isEmpty {
                await mover.removeEmptyDirectories(directoriesToRemove, under: roots.destination)
            }
            return (
                record: record,
                restoredCount: outcome.completed.count + restoredReplaced,
                failures: failures
            )
        }

        try await journal.replace(undone.record)

        return UndoReceipt(
            recordID: undone.record.id,
            restoredCount: undone.restoredCount,
            failures: undone.failures,
            state: undone.record.undoState
        )
    }

    /// Matches the live folder references an undo was given to the ones its
    /// record names, by identity rather than by the order they arrived.
    ///
    /// A record whose two ids are the same is a tidy that stayed inside one
    /// folder — which is every record written before a tidy could target a
    /// second one — and needs only that folder.
    private static func foldersForUndo(
        of record: TidyRecord,
        offered: [FolderReference]
    ) throws -> (source: FolderReference, destination: FolderReference) {
        guard let source = offered.first(where: { $0.id == record.sourceFolderID }) else {
            throw TidyError.undoFolderUnavailable(record.sourceFolderID)
        }
        guard record.destinationFolderID != record.sourceFolderID else {
            return (source, source)
        }
        guard let destination = offered.first(where: {
            $0.id == record.destinationFolderID
        }) else {
            throw TidyError.undoFolderUnavailable(record.destinationFolderID)
        }
        return (source, destination)
    }

    public func clearHistory() async throws {
        try await journal.deleteAll()
    }
}

extension TidyCoordinator: UninterruptibleWorkReporting {
    public var isWorkInFlight: Bool {
        operationsInFlight > 0
    }

    public func waitUntilWorkCompletes() async {
        guard operationsInFlight > 0 else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            idleWaiters.append(continuation)
        }
    }
}

/// The two roots an operation works against, resolved through live grants.
public struct ResolvedRoots: Sendable {
    public let source: URL
    public let destination: URL

    public init(source: URL, destination: URL) {
        self.source = source
        self.destination = destination
    }
}
