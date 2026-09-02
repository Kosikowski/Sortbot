public import Foundation
public import TidyDomain

public struct TidyReceipt: Sendable {
    public let recordID: UUID
    public let movedCount: Int
    public let folderCount: Int
    public let failures: [MoveFailure]
    public let duration: TimeInterval

    public var hasFailures: Bool { !failures.isEmpty }

    public init(
        recordID: UUID,
        movedCount: Int,
        folderCount: Int,
        failures: [MoveFailure],
        duration: TimeInterval
    ) {
        self.recordID = recordID
        self.movedCount = movedCount
        self.folderCount = folderCount
        self.failures = failures
        self.duration = duration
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

    // MARK: Preview

    public func preview(
        folder: FolderReference,
        destination: FolderReference? = nil,
        rules: RuleSet,
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard
    ) async throws -> TidyPlan {
        if let reason = protectedLocations.rejectionReason(forPath: folder.url.path) {
            throw TidyError.folderRefused(reason)
        }

        let destination = destination ?? folder
        return try await access.withAccess(to: folder) { sourceRoot in
            let result = try await scanner.scan(
                ScanRequest(
                    sourceRoot: sourceRoot,
                    destinationRoot: destination.url,
                    options: options,
                    destinationDirectories: Self.destinationDirectories(
                        for: rules,
                        options: options
                    )
                )
            )
            return planner.makePlan(
                candidates: result.candidates,
                rules: rules,
                exclusions: exclusions,
                options: options,
                inventory: result.inventory,
                now: now()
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
        let startedAt = now()
        let plannedOperations = plan.operations()

        let outcome = try await access.withAccess(to: folder) { sourceRoot in
            let operations = await self.operationsAfterMaterializing(
                plannedOperations,
                plan: plan,
                sourceRoot: sourceRoot,
                options: options
            )
            return try await mover.perform(
                MoveRequest(
                    operations: operations,
                    sourceRoot: sourceRoot,
                    destinationRoot: destination.url
                )
            )
        }

        // Folders the tidy emptied are the ones it took files out of; the mover
        // removes only those that are genuinely empty afterwards.
        if options.removesEmptiedFolders {
            let emptiedDirectories = Set(
                outcome.completed
                    .map { RelativePath.parent(of: $0.operation.sourceRelativePath) }
                    .filter { !$0.isEmpty }
            )
            .sorted { RelativePath.components(of: $0).count > RelativePath.components(of: $1).count }

            if !emptiedDirectories.isEmpty {
                // Tidying up after the moves is not worth failing the tidy for:
                // the files are already moved and journalled.
                try? await access.withAccess(to: folder) { sourceRoot in
                    await mover.removeEmptyDirectories(emptiedDirectories, under: sourceRoot)
                }
            }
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
        try await journal.append(record)

        return TidyReceipt(
            recordID: record.id,
            movedCount: outcome.completed.count,
            folderCount: Set(outcome.completed.map {
                RelativePath.parent(of: $0.operation.destinationRelativePath)
            }).count,
            failures: outcome.failures,
            duration: now().timeIntervalSince(startedAt)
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

    /// Downloads cloud placeholders the user asked to be downloaded, and drops
    /// any that did not arrive — moving a placeholder while claiming to have
    /// downloaded it is exactly the kind of quiet dishonesty this app exists to
    /// avoid.
    private func operationsAfterMaterializing(
        _ operations: [FileOperation],
        plan: TidyPlan,
        sourceRoot: URL,
        options: TidyOptions
    ) async -> [FileOperation] {
        guard options.datalessPolicy == .download, let materializer else { return operations }

        let datalessPaths = Set(
            plan.selectedEntries
                .filter { $0.candidate.cloudStatus != .local }
                .map(\.candidate.relativePath)
        )
        guard !datalessPaths.isEmpty else { return operations }

        let downloaded = await materializer.materialize(
            Array(datalessPaths),
            under: sourceRoot,
            timeout: Self.materializationTimeout
        )

        return operations.filter { operation in
            !datalessPaths.contains(operation.sourceRelativePath)
                || downloaded.contains(operation.sourceRelativePath)
        }
    }

    private static let materializationTimeout = Duration.seconds(60)

    // MARK: Undo

    public func history() async throws -> [TidyRecord] {
        try await journal.allRecords().sorted { $0.performedAt > $1.performedAt }
    }

    public func undo(recordID: UUID, folder: FolderReference) async throws -> UndoReceipt {
        guard var record = try await journal.allRecords().first(where: { $0.id == recordID }) else {
            throw TidyError.recordNotFound(recordID)
        }

        let outcome = try await access.withAccess(to: folder) { root in
            try await mover.perform(
                MoveRequest(
                    operations: record.undoOperations(),
                    sourceRoot: root,
                    destinationRoot: root
                )
            )
        }

        // Restored files are matched by where they were moved to, which is the
        // undo operation's *source*.
        record.markUndone(
            destinationRelativePaths: Set(outcome.completed.map(\.operation.sourceRelativePath))
        )
        try await journal.replace(record)

        if record.undoState == .fullyUndone {
            await mover.removeEmptyDirectories(record.directoriesToRemoveOnUndo, under: folder.url)
        }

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
