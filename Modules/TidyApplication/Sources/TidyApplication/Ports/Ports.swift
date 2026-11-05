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
    public let options: TidyOptions
    /// Whether to read each image's size. Asked for only when a rule needs it:
    /// it is a read of every image's header, which a folder whose rules never
    /// ask about size should not pay for. No default, so a new way into the
    /// scanner has to decide rather than quietly plan size rules without sizes.
    public let readsPixelSizes: Bool
    /// What the plan will leave out whatever its size, so the scan does not
    /// open those files to measure them. No default either: a default here
    /// would quietly leave unmeasured the hidden files a person chose to tidy.
    public let exclusions: ExclusionPolicy
    /// Folders, relative to the root, that are not part of what is being
    /// tidied and are not to be listed at all — neither they nor anything in
    /// them. The folder a tidy files into, when it sits inside the one being
    /// tidied, is the one there is: read as part of the source, its own filed
    /// files were planned again on every tidy, numbered against themselves.
    public let skippedSubtrees: Set<String>

    public init(
        sourceRoot: URL,
        options: TidyOptions,
        readsPixelSizes: Bool,
        exclusions: ExclusionPolicy,
        skippedSubtrees: Set<String> = []
    ) {
        self.sourceRoot = sourceRoot
        self.options = options
        self.readsPixelSizes = readsPixelSizes
        self.exclusions = exclusions
        self.skippedSubtrees = skippedSubtrees
    }
}

public struct ScanResult: Sendable {
    public let candidates: [FileCandidate]
    /// What the scan could not read, by name.
    ///
    /// Carried rather than thrown. A plan built from a folder only partly seen
    /// must not present itself as the whole account of that folder — but
    /// refusing the preview outright left a user with one unreadable file
    /// unable to tidy the folder at all, and nothing they could do about it.
    /// The preview shows this above the plan.
    public let unreadableItems: [String]

    public init(candidates: [FileCandidate], unreadableItems: [String] = []) {
        self.candidates = candidates
        self.unreadableItems = unreadableItems
    }
}

/// The names already present where files are about to land, and anything that
/// could not be read on the way to finding them.
///
/// The two travel together because they come from the same listing. They used
/// to be split across two calls — the scan built an inventory nobody read, and
/// reported what it could not read on the way; the real inventory was built by
/// a second call that reported nothing. So every preview listed the destination
/// root and each of its subfolders twice.
public struct InventoryResult: Sendable {
    public let inventory: DestinationInventory
    /// Directories that exist and could not be listed, by name.
    ///
    /// An inventory that under-reports is how a file gets planned on top of one
    /// that was already there, so a directory it could not read is said rather
    /// than left to surface as a failed move.
    public let unreadableItems: [String]

    public init(inventory: DestinationInventory, unreadableItems: [String] = []) {
        self.inventory = inventory
        self.unreadableItems = unreadableItems
    }
}

/// Reads a folder's contents. Implementations must never materialise dataless
/// files while scanning.
public protocol FolderScanning: Sendable {
    func scan(_ request: ScanRequest) async throws -> ScanResult
    /// The names already present in specific directories, and what could not be
    /// read while finding them.
    ///
    /// Separate from `scan` because which directories matter is only known once
    /// the files have been classified: a dated rule's folder depends on the
    /// files themselves. That is also why the scan does not inventory anything —
    /// it cannot know where the files are going.
    func inventory(at root: URL, directories: [String]) async -> InventoryResult
    /// Whether the drive a folder is on cannot be written, in which case
    /// nothing can be moved out of it or into it.
    func isOnReadOnlyDrive(_ folder: URL) -> Bool
}

public extension FolderScanning {
    func isOnReadOnlyDrive(_ folder: URL) -> Bool { false }
}

public struct CompletedMove: Hashable, Sendable {
    public let operation: FileOperation
    public let strategy: MoveStrategy
    /// Where the file this move replaced was sent, when it replaced one.
    public let replacedItem: URL?
    /// The file as it landed, for the journal: an undo checks it is still the
    /// one there before moving it back.
    public let filed: FiledFile?

    public init(
        operation: FileOperation,
        strategy: MoveStrategy,
        replacedItem: URL? = nil,
        filed: FiledFile? = nil
    ) {
        self.operation = operation
        self.strategy = strategy
        self.replacedItem = replacedItem
        self.filed = filed
    }
}

public struct MoveFailure: Hashable, Sendable {
    public let operation: FileOperation
    public let reason: String
    /// True when trying again cannot help: the file is not where the request
    /// said, or is not the file it named. An undo stops offering to move it.
    public let isFinal: Bool

    public init(operation: FileOperation, reason: String, isFinal: Bool = false) {
        self.operation = operation
        self.reason = reason
        self.isFinal = isFinal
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
    /// True when the moves put a tidy's files back, which is what a failure
    /// is said in terms of: a file is gone from where the tidy put it, not
    /// from where the preview found it.
    public let isUndo: Bool

    public init(operations: [FileOperation], sourceRoot: URL, destinationRoot: URL, isUndo: Bool = false) {
        self.operations = operations
        self.sourceRoot = sourceRoot
        self.destinationRoot = destinationRoot
        self.isUndo = isUndo
    }
}

/// Performs the plan. A failure on one file must never abort the rest: the file
/// stays put and is reported.
public protocol FileMoving: Sendable {
    /// Moves what the request names and reports each file's outcome.
    ///
    /// Throws only before the first file has moved — the request itself
    /// refused, the work never started. Once anything has moved, every outcome
    /// comes back in the `MoveOutcome`, because the caller writes down what
    /// moved, and a throw part-way would leave moved files with no record of
    /// where they went.
    func perform(_ request: MoveRequest) async throws -> MoveOutcome
    /// Removes directories that this app created, and only while they are empty.
    func removeEmptyDirectories(_ relativePaths: [String], under root: URL) async
    /// Puts a file that a tidy's *Replace* sent to the Trash back where it was.
    ///
    /// Throws when it cannot — the file has left the Trash, or the place it
    /// came from is taken — with a `localizedDescription` the user can act on.
    /// A `ReplacedItemRestoreError` says which of the two it was.
    func restoreReplaced(trashedPath: String, to relativePath: String, under root: URL) async throws
}

/// Why a replaced file could not be put back: gone from the Trash for good,
/// or still there and blocked this time.
///
/// Told apart because only one of them is worth trying again. A file the Trash
/// no longer holds kept its tidy "partly undone" and offering Undo for ever.
public protocol ReplacedItemRestoreError: Error {
    /// True when the file is no longer in the Trash, so nothing will ever bring
    /// it back from there.
    var isGone: Bool { get }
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

/// A way in which a watch stops being a reliable account of a folder.
///
/// Watching is a promise that the app will notice what arrives. These are the
/// conditions under which that promise quietly stops being kept, which is worse
/// than not watching at all: the folder looks calm because nobody is looking.
public enum FolderWatchDisruption: String, Hashable, Sendable, CaseIterable {
    /// Events were dropped or coalesced away, so what happened in the folder is
    /// no longer described by what arrived. A full re-read recovers.
    case eventsDropped
    /// The watched folder itself was renamed, moved or deleted. The watch keeps
    /// running and keeps reporting nothing; only a fresh watch recovers.
    case rootChanged
    /// The volume holding the folder went away.
    case volumeUnmounted

    /// Whether recovering needs the watch rebuilding rather than merely a
    /// re-read: the stream is still alive but pointed at a folder that is no
    /// longer where it was.
    public var needsFreshWatch: Bool { self != .eventsDropped }
}

/// One report from a watched folder.
///
/// Deliberately says nothing about *what* changed — the app re-reads the folder,
/// which is the only account that cannot drift from what is on disk — but it
/// does say when the watch itself can no longer be trusted.
public struct FolderWatchEvent: Hashable, Sendable {
    public let change: FolderChange
    /// Empty for an ordinary change.
    public let disruptions: Set<FolderWatchDisruption>

    /// True when re-reading the folder is not enough and the watch itself has
    /// to be torn down and re-established.
    public var needsFreshWatch: Bool { disruptions.contains { $0.needsFreshWatch } }

    public init(change: FolderChange, disruptions: Set<FolderWatchDisruption> = []) {
        self.change = change
        self.disruptions = disruptions
    }
}

/// Watches a folder and says when it has stopped being able to account for it.
///
/// The disruptions are part of the contract rather than an extra an
/// implementation may offer: a watcher that goes quiet because the folder was
/// renamed, and cannot say so, is indistinguishable from a folder where nothing
/// happens — which is the one failure watching exists to prevent.
public protocol FolderChangeObserving: Sendable {
    /// Watches a folder until the returned stream is cancelled.
    func events(forPath path: String) -> AsyncStream<FolderWatchEvent>
}

/// One move a tidy is about to attempt, in paths relative to the two roots.
///
/// Deliberately smaller than `TidyRecordEntry`: an intent is written before
/// anything moves, so the strategy the mover ends up using is not yet known and
/// claiming one would be a guess written down as fact.
public struct PlannedMove: Hashable, Sendable, Codable {
    public let sourceRelativePath: String
    public let destinationRelativePath: String

    public init(sourceRelativePath: String, destinationRelativePath: String) {
        self.sourceRelativePath = sourceRelativePath
        self.destinationRelativePath = destinationRelativePath
    }
}

/// A tidy that is about to happen, written down before a single file moves.
///
/// The journal is what makes a tidy undoable, and it used to be written only
/// afterwards: a crash, a force quit or a power cut between the first move and
/// that write left files somewhere new with nothing on record saying so. An
/// intent closes that window — worst case the next launch finds an intent that
/// was never finalised, which is a tidy that may have half happened, and saying
/// so is the honest answer.
///
/// Its `id` is the id of the `TidyRecord` that finalises it, so the two are the
/// same tidy seen before and after.
public struct TidyIntent: Hashable, Sendable, Codable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    public let sourceFolderID: FolderID
    public let destinationFolderID: FolderID
    public let sourceFolderName: String
    /// Everything the tidy set out to move. Some, all or none of it may have
    /// happened by the time an unfinalised intent is read back.
    public let plannedMoves: [PlannedMove]
    public let appVersion: String

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        sourceFolderID: FolderID,
        destinationFolderID: FolderID,
        sourceFolderName: String,
        plannedMoves: [PlannedMove],
        appVersion: String
    ) {
        self.id = id
        self.startedAt = startedAt
        self.sourceFolderID = sourceFolderID
        self.destinationFolderID = destinationFolderID
        self.sourceFolderName = sourceFolderName
        self.plannedMoves = plannedMoves
        self.appVersion = appVersion
    }
    private enum CodingKeys: String, CodingKey {
        case id, startedAt, sourceFolderID, destinationFolderID, sourceFolderName
        case plannedMoves, appVersion
    }

    /// Written by hand, like `TidyRecord`'s, so a field added later defaults
    /// rather than setting the whole journal aside as damaged.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        sourceFolderID = try container.decode(FolderID.self, forKey: .sourceFolderID)
        destinationFolderID =
            try container.decodeIfPresent(FolderID.self, forKey: .destinationFolderID) ?? sourceFolderID
        sourceFolderName =
            try container.decodeIfPresent(String.self, forKey: .sourceFolderName) ?? ""
        plannedMoves =
            try container.decodeIfPresent([PlannedMove].self, forKey: .plannedMoves) ?? []
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion) ?? ""
    }
}

public protocol JournalStoring: Sendable {
    /// True when the journal on disk could not be read and a fresh one was
    /// started in its place.
    ///
    /// Part of the port because it is the difference between "you have never
    /// tidied anything" and "everything you tidied is no longer undoable", and
    /// only one of those is worth showing a person an empty list for.
    func hasLostItsHistory() async -> Bool
    func allRecords() async throws -> [TidyRecord]
    /// Intents whose tidy never wrote its record: the app stopped between the
    /// first move and the last. Read at launch so the history can admit a tidy
    /// that may have half happened rather than showing nothing at all.
    func unfinalisedIntents() async throws -> [TidyIntent]
    /// Writes down what a tidy is about to attempt. Must reach the disk before
    /// the caller moves anything, or the window this exists to close stays open.
    func beginIntent(_ intent: TidyIntent) async throws
    /// Records what a tidy actually did, retiring the intent that carries the
    /// same id. A record with no matching intent is still stored: the intent may
    /// have been cleared with the history while the tidy was in flight.
    func append(_ record: TidyRecord) async throws
    func replace(_ record: TidyRecord) async throws
    /// Clears the history, unfinalised intents included.
    func deleteAll() async throws
}

/// How Sortbot's own records — the journal and the saved settings — can fail
/// to be readable.
///
/// One type for both stores, and defined here rather than in whichever store
/// raises it, for the same reason `FolderAccessError` is: these are conditions
/// the *user* is told about, so the layers that speak to the user have to be
/// able to name them without depending on the data layer. Three near-identical
/// error types said these two things before, and the two that could reach a
/// person reached them as "(Module.SomeError error 0.)".
public enum RecordStoreError: Error, Equatable, Sendable {
    /// Written by a newer build, whose fields this version has no way to keep.
    /// Refused rather than read approximately — an undo built from fields we
    /// silently dropped would put files somewhere they never were.
    case unsupportedSchema(found: Int, supported: Int)
    /// A file that could not be read could not be moved aside either, so it was
    /// left exactly where it is. Starting fresh over the top of it would destroy
    /// the only copy of whatever it still holds.
    case damagedFileNotPreserved(URL)
    /// The file is there and could not be read just now — the disk did not
    /// answer, or the read timed out. That says nothing about what it holds,
    /// so it is left exactly as it is rather than set aside as damaged and
    /// replaced.
    case unreadable(URL)
}

/// How access to a folder can fail.
///
/// Defined beside the port rather than in whatever implements it: these are
/// conditions the *user* is told about, so the layers that speak to the user
/// have to be able to name them without depending on the file system.
public enum FolderAccessError: Error, Equatable, Sendable {
    /// No bookmark on file: the folder was never granted, or the grant was deleted.
    case notGranted(FolderID)
    /// The bookmark no longer resolves — folder deleted, or the grant revoked.
    /// The folder must be re-opened by the user.
    case accessLost(FolderID)
    /// The grant is fine, but the folder cannot be reached right now: its disk
    /// is not connected, or its volume did not answer in time. Asking the user
    /// to grant it again would send them after the wrong problem.
    case unreachable(FolderID)

    /// The folder the error is about. An operation that opens two folders —
    /// one tidied, one filed into — fails on either, and a caller that blamed
    /// the folder it was asked about flagged a healthy Downloads as lost when
    /// its archive was the one that had gone.
    public var folderID: FolderID {
        switch self {
        case let .notGranted(id), let .accessLost(id), let .unreachable(id): id
        }
    }
}

/// Why a folder the user just handed over could not be kept.
///
/// Only for failures the system gave no error of its own for; one it did give
/// says what went wrong better than anything worded here.
public enum FolderGrantError: Error, Equatable, Sendable {
    /// The folder did not answer in time: a disk asleep, or across a network.
    case unreachable
    /// macOS would not make a lasting grant of the folder.
    case notKept
}

/// Stores and returns the bookmark blob for a granted folder.
///
/// A port, not a service: it is what `FolderAccessing`'s implementation needs
/// from whoever keeps the app's records, so it belongs here beside that port
/// rather than in the module that happens to consume it. Declared in the
/// infrastructure module before, it made the data layer depend on infrastructure
/// to conform to it — an arrow the layering forbids.
public protocol BookmarkStoring: Sendable {
    func bookmark(for id: FolderID) async -> Data?
    /// Stores a bookmark minted afresh because macOS called the stored one stale.
    ///
    /// Throwing rather than absorbing a write failure: a refresh that is not
    /// persisted leaves on record the very blob the system has said to replace.
    func setBookmark(_ data: Data, for id: FolderID) async throws
    /// Records that a grant resolved, and where to.
    ///
    /// Both halves matter. A folder flagged unreachable that opens again has to
    /// stop being flagged, or a disk unplugged for an afternoon goes on asking
    /// to be granted again for ever. And a folder that has been renamed or
    /// moved has to have its remembered path follow it, or its name in the
    /// chips, in the settings and in every record written afterwards is the one
    /// it used to have — macOS does not promise to call a bookmark stale for a
    /// rename, so refreshing cannot be relied on to notice.
    ///
    /// Said after every resolve, so an implementation writes nothing when
    /// nothing has changed.
    func markResolved(id: FolderID, at path: String) async throws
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
    /// The same, except that a folder on a volume that is not mounted is not
    /// mounted to reach it: it fails as unreachable instead.
    ///
    /// For the watch that has just seen its folder's volume go. Allowed to
    /// mount, finding the folder again brought a network share the user had
    /// just ejected straight back.
    func withAccessIfMounted<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T
}

extension FolderAccessing {
    /// For an implementation that never mounts anything anyway.
    public func withAccessIfMounted<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        try await withAccess(to: folders, perform: perform)
    }
}

/// Reports work that must not be interrupted, so the app can hold off quitting
/// until what is on disk matches what has been written down.
///
/// A port rather than the coordinator itself: the app delegate's only business
/// with a tidy is whether one is happening, and it has no reason to be able to
/// start another.
public protocol UninterruptibleWorkReporting: Sendable {
    /// True while a tidy or undo is somewhere between being asked for and
    /// having its outcome recorded.
    var isWorkInFlight: Bool { get async }
    /// Returns once nothing is in that window.
    ///
    /// Only waits on work that had already been asked for: a caller that has
    /// stopped the app taking new work will not be kept waiting by any.
    func waitUntilWorkCompletes() async
}
