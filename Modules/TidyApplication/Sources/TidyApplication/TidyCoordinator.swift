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

/// Raised when a grant that was expected to be open could not be resolved.
public enum FolderAccessFailure: Error, Equatable, Sendable {
    case unresolved(FolderID)
}

public enum TidyError: Error, Equatable, Sendable {
    case folderRefused(ProtectedLocationReason)
    case recordNotFound(UUID)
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
    private var waiters: [FolderID: [CheckedContinuation<Void, Never>]] = [:]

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
    private func beginExclusive(_ ids: [FolderID]) async {
        for id in Self.acquisitionOrder(ids) {
            await beginExclusive(id)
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

    private func beginExclusive(_ id: FolderID) async {
        while busyFolders.contains(id) {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                waiters[id, default: []].append(continuation)
            }
        }
        busyFolders.insert(id)
    }

    private func endExclusive(_ id: FolderID) {
        busyFolders.remove(id)
        guard var queue = waiters[id], !queue.isEmpty else { return }
        let next = queue.removeFirst()
        waiters[id] = queue.isEmpty ? nil : queue
        next.resume()
    }

    // MARK: Preview

    public func preview(
        folder: FolderReference,
        destination: FolderReference? = nil,
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        acceptedSuggestions: [String: String] = [:]
    ) async throws -> TidyPlan {
        let destination = destination ?? folder
        // Both folders, because a shared destination must not be written by two
        // operations at once.
        await beginExclusive([folder.id, destination.id])
        defer { endExclusive([folder.id, destination.id]) }

        return try await withResolvedRoots(source: folder, destination: destination) { roots in
            // Checked against the resolved path, not the remembered one: a
            // folder that has been renamed still resolves through its bookmark,
            // and the guard must judge where it actually is now.
            if let reason = protectedLocations.rejectionReason(forPath: roots.source.path) {
                throw TidyError.folderRefused(reason)
            }

            let result = try await scanner.scan(
                ScanRequest(
                    sourceRoot: roots.source,
                    destinationRoot: roots.destination,
                    options: options,
                    destinationDirectories: Self.destinationDirectories(
                        for: rules,
                        options: options
                    )
                )
            )

            // Classify first, then inventory exactly where the files are headed:
            // a dated rule's folder is only knowable once the files are known.
            let moment = now()
            let directories = planner.destinationDirectories(
                candidates: result.candidates,
                rules: rules,
                exclusions: exclusions,
                options: options,
                acceptedSuggestions: acceptedSuggestions,
                now: moment
            )
            let inventory = await scanner.inventory(
                at: roots.destination,
                directories: directories
            )

            return planner.makePlan(
                candidates: result.candidates,
                rules: rules,
                exclusions: exclusions,
                options: options,
                inventory: inventory,
                acceptedSuggestions: acceptedSuggestions,
                now: moment
            )
        }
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
        await beginExclusive([folder.id, destination.id])
        defer { endExclusive([folder.id, destination.id]) }

        let startedAt = now()
        let plannedOperations = plan.operations()

        let mover = self.mover
        let materializer = self.materializer

        let outcome = try await withResolvedRoots(source: folder, destination: destination) { roots in
            let prepared = await Self.operationsAfterMaterializing(
                plannedOperations,
                plan: plan,
                sourceRoot: roots.source,
                options: options,
                materializer: materializer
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
            performedAt: startedAt,
            sourceFolderID: folder.id,
            destinationFolderID: destination.id,
            sourceFolderName: folder.displayName,
            entries: outcome.completed.map {
                TidyRecordEntry(
                    sourceRelativePath: $0.operation.sourceRelativePath,
                    destinationRelativePath: $0.operation.destinationRelativePath,
                    strategy: $0.strategy
                )
            },
            createdDirectories: outcome.createdDirectories,
            appVersion: appVersion
        )

        // The files have already moved. A failure to write the journal must not
        // be reported as a failed tidy — it is reported as a tidy that cannot be
        // undone, which is the truth.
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

    /// Every directory the enabled rules can send a file to, so the inventory
    /// can spot a name clash before anything moves — including nested
    /// destinations a shallow listing of the root would miss.
    private static func destinationDirectories(
        for rules: RuleSet,
        options: TidyOptions
    ) -> [String] {
        let directories = rules.resolutionOrder.map {
            RelativePath.joining(options.destinationPrefix, $0.destinationSubpath)
        }
        return Array(Set(directories)).sorted()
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

    public func history() async throws -> [TidyRecord] {
        try await journal.allRecords().sorted { $0.performedAt > $1.performedAt }
    }

    public func undo(recordID: UUID, folder: FolderReference) async throws -> UndoReceipt {
        await beginExclusive([folder.id])
        defer { endExclusive([folder.id]) }

        guard var record = try await journal.allRecords().first(where: { $0.id == recordID }) else {
            throw TidyError.recordNotFound(recordID)
        }

        let directoriesToRemove = record.directoriesToRemoveOnUndo
        let mover = self.mover
        let outcome = try await access.withAccess(to: [folder]) { urls in
            guard let root = urls[folder.id] else {
                throw FolderAccessFailure.unresolved(folder.id)
            }
            let outcome = try await mover.perform(
                MoveRequest(
                    operations: record.undoOperations(),
                    sourceRoot: root,
                    destinationRoot: root
                )
            )
            // Inside the grant: outside it the directory cannot even be read, so
            // every folder the tidy created would silently survive the undo.
            if outcome.failures.isEmpty, !directoriesToRemove.isEmpty {
                await mover.removeEmptyDirectories(directoriesToRemove, under: root)
            }
            return outcome
        }

        // Restored files are matched by where they were moved to, which is the
        // undo operation's *source*.
        record.markUndone(
            destinationRelativePaths: Set(outcome.completed.map(\.operation.sourceRelativePath))
        )
        try await journal.replace(record)

        return UndoReceipt(
            recordID: record.id,
            restoredCount: outcome.completed.count,
            failures: outcome.failures,
            state: record.undoState
        )
    }

    public func clearHistory() async throws {
        try await journal.deleteAll()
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
