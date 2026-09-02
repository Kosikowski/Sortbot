public import Foundation
public import TidyDomain

/// A folder the user has granted access to, paired with the stable identity its
/// profile and journal entries are keyed by.
public struct FolderReference: Hashable, Sendable {
    public let id: FolderID
    public let url: URL

    public var displayName: String {
        url.lastPathComponent
    }

    public init(id: FolderID, url: URL) {
        self.id = id
        self.url = url
    }
}

public struct ScanRequest: Sendable {
    public let sourceRoot: URL
    public let destinationRoot: URL
    public let options: TidyOptions
    /// The directories the active rules can send files to, relative to the
    /// destination root. Passed in because only the caller knows the rules, and
    /// a category may target a nested path like "Media/Images" that a shallow
    /// listing would never see.
    public let destinationDirectories: [String]

    public init(
        sourceRoot: URL,
        destinationRoot: URL,
        options: TidyOptions,
        destinationDirectories: [String] = []
    ) {
        self.sourceRoot = sourceRoot
        self.destinationRoot = destinationRoot
        self.options = options
        self.destinationDirectories = destinationDirectories
    }
}

public struct ScanResult: Sendable {
    public let candidates: [FileCandidate]
    /// Names already present in the destination's category folders, so the
    /// planner can resolve conflicts before anything moves.
    public let inventory: DestinationInventory

    public init(candidates: [FileCandidate], inventory: DestinationInventory) {
        self.candidates = candidates
        self.inventory = inventory
    }
}

/// Reads a folder's contents. Implementations must never materialise dataless
/// files while scanning.
public protocol FolderScanning: Sendable {
    func scan(_ request: ScanRequest) async throws -> ScanResult
    /// The names already present in specific directories.
    ///
    /// Separate from `scan` because which directories matter is only known once
    /// the files have been classified: a dated rule's folder depends on the
    /// files themselves.
    func inventory(at root: URL, directories: [String]) async -> DestinationInventory
}

public struct CompletedMove: Hashable, Sendable {
    public let operation: FileOperation
    public let strategy: MoveStrategy

    public init(operation: FileOperation, strategy: MoveStrategy) {
        self.operation = operation
        self.strategy = strategy
    }
}

public struct MoveFailure: Hashable, Sendable {
    public let operation: FileOperation
    public let reason: String

    public init(operation: FileOperation, reason: String) {
        self.operation = operation
        self.reason = reason
    }
}

public struct MoveOutcome: Sendable {
    public let completed: [CompletedMove]
    public let failures: [MoveFailure]
    public let createdDirectories: [String]

    public init(
        completed: [CompletedMove],
        failures: [MoveFailure],
        createdDirectories: [String]
    ) {
        self.completed = completed
        self.failures = failures
        self.createdDirectories = createdDirectories
    }
}

public struct MoveRequest: Sendable {
    public let operations: [FileOperation]
    public let sourceRoot: URL
    public let destinationRoot: URL

    public init(operations: [FileOperation], sourceRoot: URL, destinationRoot: URL) {
        self.operations = operations
        self.sourceRoot = sourceRoot
        self.destinationRoot = destinationRoot
    }
}

/// Performs the plan. A failure on one file must never abort the rest: the file
/// stays put and is reported.
public protocol FileMoving: Sendable {
    func perform(_ request: MoveRequest) async throws -> MoveOutcome
    /// Removes directories that this app created, and only while they are empty.
    func removeEmptyDirectories(_ relativePaths: [String], under root: URL) async
}

/// Brings cloud placeholders down before they are moved.
///
/// Without this, "Download, then move" would merely relocate a placeholder —
/// technically a successful move, but not what the user asked for.
public protocol FileMaterializing: Sendable {
    /// Downloads the given files, returning the paths that are now local.
    /// Anything missing from the result could not be downloaded and must not be
    /// treated as if it had been.
    func materialize(
        _ relativePaths: [String],
        under root: URL,
        timeout: Duration
    ) async -> Set<String>
}

/// Reports that a watched folder changed. Deliberately says nothing about *what*
/// changed: the app re-reads the folder, which is the only account that cannot
/// drift from what is actually on disk.
public struct FolderChange: Hashable, Sendable {
    public let watchedPath: String
    public let observedAt: Date

    public init(watchedPath: String, observedAt: Date) {
        self.watchedPath = watchedPath
        self.observedAt = observedAt
    }
}

public protocol FolderChangeObserving: Sendable {
    /// Watches a folder until the returned stream is cancelled.
    func changes(forPath path: String) -> AsyncStream<FolderChange>
}

public protocol JournalStoring: Sendable {
    func allRecords() async throws -> [TidyRecord]
    func append(_ record: TidyRecord) async throws
    func replace(_ record: TidyRecord) async throws
    func deleteAll() async throws
}

/// How access to a folder can fail.
///
/// Defined beside the port rather than in whatever implements it: these are
/// conditions the *user* is told about, so the layers that speak to the user
/// have to be able to name them without depending on the file system.
public enum FolderAccessError: Error, Equatable, Sendable {
    /// No bookmark on file: the folder was never granted, or the grant was deleted.
    case notGranted(FolderID)
    /// The bookmark no longer resolves — folder deleted, volume gone, or the
    /// grant revoked. The folder must be re-opened by the user.
    case accessLost(FolderID)
}

/// Grants security-scoped access to a folder for the duration of one operation.
///
/// Scoped by design: macOS caps the number of simultaneously open scopes, and
/// per-file bracketing is the documented way to hit that cap.
public protocol FolderAccessing: Sendable {
    /// Opens every grant needed for one operation and hands back the resolved
    /// URLs, keyed by folder.
    ///
    /// Takes them together rather than one nested call per folder: a `sending`
    /// closure can only be transferred once, and nesting would also open a
    /// second scope inside the first for no reason.
    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T
}
