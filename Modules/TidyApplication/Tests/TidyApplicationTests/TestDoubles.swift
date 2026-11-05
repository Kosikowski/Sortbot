import Foundation
import TidyApplication
import TidyDomain

/// A shared, ordered account of what the doubles were asked to do.
///
/// Ordering is the whole point of the write-ahead journal: "the intent reached
/// the disk before the first file moved" is not observable from either spy
/// alone.
final class ActionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _entries: [String] = []

    var entries: [String] { lock.withLock { _entries } }

    func record(_ entry: String) {
        lock.withLock { _entries.append(entry) }
    }
}

/// Records what it was asked to scan and replays a scripted result.
final class ScannerStub: FolderScanning, @unchecked Sendable {
    var readOnlyPaths: Set<String> = []
    func isOnReadOnlyDrive(_ folder: URL) -> Bool { readOnlyPaths.contains(folder.path) }
    private let lock = NSLock()
    private var _requests: [ScanRequest] = []
    private let result: ScanResult

    var requests: [ScanRequest] {
        lock.withLock { _requests }
    }

    private let inventoried: DestinationInventory

    init(candidates: [FileCandidate] = [], inventory: DestinationInventory = .empty) {
        self.result = ScanResult(candidates: candidates)
        self.inventoried = inventory
    }

    private(set) var inventoryRequests: [(root: URL, directories: [String])] = []

    func scan(_ request: ScanRequest) async throws -> ScanResult {
        lock.withLock { _requests.append(request) }
        return result
    }

    func inventory(at root: URL, directories: [String]) async -> InventoryResult {
        lock.withLock { inventoryRequests.append((root, directories)) }
        return InventoryResult(inventory: inventoried)
    }
}

/// Moves nothing; reports whatever outcome the test scripts, and remembers the
/// requests so ordering and scoping can be asserted.
final class MoverSpy: FileMoving, @unchecked Sendable {
    struct Script: Sendable {
        var failingSources: Set<String> = []
        /// Sources that fail in a way no retry can change: the file gone, or
        /// another in its place.
        var finalSources: Set<String> = []
        var strategy: MoveStrategy = .move
        /// Holds the move open, so overlapping callers become observable.
        var delay: Duration = .zero
        /// Stands in for the process going away mid-tidy: files move, and
        /// nothing ever comes back to say which.
        var isInterrupted = false
        /// Destinations whose move replaced a file, and where that file went.
        var replacedItems: [String: URL] = [:]
        /// Replaced files that cannot be brought back out of the Trash.
        var unrestorableTrashedPaths: Set<String> = []
        /// Replaced files the Trash no longer holds at all.
        var goneTrashedPaths: Set<String> = []
        /// What each destination's file is recorded as when it lands.
        var filed: [String: FiledFile] = [:]
        /// Holds the move open until the test lets it go, so what overlaps it
        /// is the test's choice rather than a matter of timing.
        var hold: TestHold?
    }

    private let lock = NSLock()
    private var _requests: [MoveRequest] = []
    private var _removedDirectories: [[String]] = []
    private let script: Script
    private let log: ActionLog?

    var requests: [MoveRequest] { lock.withLock { _requests } }
    var removedDirectories: [[String]] { lock.withLock { _removedDirectories } }

    init(script: Script = Script(), log: ActionLog? = nil) {
        self.script = script
        self.log = log
    }

    private var _activePerforms = 0
    private var _maximumConcurrentPerforms = 0

    var maximumConcurrentPerforms: Int { lock.withLock { _maximumConcurrentPerforms } }

    func perform(_ request: MoveRequest) async throws -> MoveOutcome {
        log?.record("move")
        lock.withLock {
            _requests.append(request)
            _activePerforms += 1
            _maximumConcurrentPerforms = max(_maximumConcurrentPerforms, _activePerforms)
        }
        if script.delay > .zero {
            try? await Task.sleep(for: script.delay)
        }
        await script.hold?.pass()
        defer { lock.withLock { _activePerforms -= 1 } }

        if script.isInterrupted {
            // The files really have left where they were; no outcome comes back
            // to say where they went.
            log?.record("interrupted")
            throw MoveInterrupted.processWentAway
        }

        var completed: [CompletedMove] = []
        var failures: [MoveFailure] = []
        for operation in request.operations {
            if script.finalSources.contains(operation.sourceRelativePath) {
                failures.append(MoveFailure(operation: operation, reason: "scripted final failure", isFinal: true))
            } else if script.failingSources.contains(operation.sourceRelativePath) {
                failures.append(MoveFailure(operation: operation, reason: "scripted failure"))
            } else {
                completed.append(
                    CompletedMove(
                        operation: operation,
                        strategy: script.strategy,
                        replacedItem: script.replacedItems[operation.destinationRelativePath],
                        filed: script.filed[operation.destinationRelativePath]
                    )
                )
            }
        }

        return MoveOutcome(
            completed: completed,
            failures: failures,
            createdDirectories: Array(
                Set(completed.map { RelativePath.parent(of: $0.operation.destinationRelativePath) })
            )
            .filter { !$0.isEmpty }
            .sorted()
        )
    }

    private(set) var removalRoots: [URL] = []

    func removeEmptyDirectories(_ relativePaths: [String], under root: URL) async {
        lock.withLock {
            _removedDirectories.append(relativePaths)
            removalRoots.append(root)
        }
    }

    private var _restoredReplaced: [(trashedPath: String, relativePath: String)] = []

    var restoredReplaced: [(trashedPath: String, relativePath: String)] {
        lock.withLock { _restoredReplaced }
    }

    struct CannotRestore: Error {}

    /// What the real mover throws for a file emptied out of the Trash.
    struct GoneFromTheTrash: ReplacedItemRestoreError {
        var isGone: Bool { true }
    }

    func restoreReplaced(
        trashedPath: String,
        to relativePath: String,
        under root: URL
    ) async throws {
        if script.goneTrashedPaths.contains(trashedPath) { throw GoneFromTheTrash() }
        if script.unrestorableTrashedPaths.contains(trashedPath) { throw CannotRestore() }
        lock.withLock { _restoredReplaced.append((trashedPath, relativePath)) }
    }
}

/// Scripts which cloud files come down, so the "download, then move" path can be
/// tested without iCloud.
final class MaterializerStub: FileMaterializing, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [[String]] = []
    /// Paths that download successfully; `nil` means "all of them".
    private let succeeding: Set<String>?

    var requests: [[String]] { lock.withLock { _requests } }

    init(succeeding: Set<String>? = nil) {
        self.succeeding = succeeding
    }

    func materialize(
        _ relativePaths: [String],
        under root: URL,
        timeout: Duration
    ) async -> Set<String> {
        lock.withLock { _requests.append(relativePaths.sorted()) }
        guard let succeeding else { return Set(relativePaths) }
        return Set(relativePaths).intersection(succeeding)
    }
}

enum JournalFailure: Error { case scripted }

/// Stands in for the process being taken away in the middle of a tidy.
enum MoveInterrupted: Error { case processWentAway }

/// In-memory journal with the same contract as the real store.
final class JournalSpy: JournalStoring, @unchecked Sendable {
    /// Set when the double should stand in for a journal that lost its history.
    var lostItsHistory = false

    func hasLostItsHistory() async -> Bool { lock.withLock { lostItsHistory } }

    private let lock = NSLock()
    private var records: [TidyRecord] = []
    private var intents: [TidyIntent] = []
    private let log: ActionLog?

    init(records: [TidyRecord] = [], log: ActionLog? = nil) {
        self.records = records
        self.log = log
    }

    /// Set when reading the journal back should fail.
    var failsReading = false
    private var _readCount = 0

    /// How many times the records have been read.
    var readCount: Int { lock.withLock { _readCount } }

    func allRecords() async throws -> [TidyRecord] {
        if failsReading { throw JournalFailure.scripted }
        return lock.withLock {
            _readCount += 1
            return records
        }
    }

    /// Holds a read of the intents open, so something can happen meanwhile.
    var intentsReadHold: TestHold?

    func unfinalisedIntents() async throws -> [TidyIntent] {
        await intentsReadHold?.pass()
        return lock.withLock { intents }
    }

    var failsBeginIntent = false

    func beginIntent(_ intent: TidyIntent) async throws {
        if failsBeginIntent { throw JournalFailure.scripted }
        log?.record("intent")
        lock.withLock {
            intents.removeAll { $0.id == intent.id }
            intents.append(intent)
        }
    }

    var failsAppend = false
    /// Appends that fail before the journal starts taking them again.
    var appendFailuresLeft = 0
    private var _appendAttempts = 0
    var appendAttempts: Int { lock.withLock { _appendAttempts } }

    func append(_ record: TidyRecord) async throws {
        let failsNow = lock.withLock {
            _appendAttempts += 1
            guard appendFailuresLeft > 0 else { return false }
            appendFailuresLeft -= 1
            return true
        }
        if failsAppend || failsNow { throw JournalFailure.scripted }
        log?.record("record")
        lock.withLock {
            records.append(record)
            intents.removeAll { $0.id == record.id }
        }
    }

    var failsReplace = false
    /// Replacements that fail before the journal starts taking them again.
    var replaceFailuresLeft = 0
    private var _replaceAttempts = 0
    var replaceAttempts: Int { lock.withLock { _replaceAttempts } }

    func replace(_ record: TidyRecord) async throws {
        let failsNow = lock.withLock {
            _replaceAttempts += 1
            guard replaceFailuresLeft > 0 else { return false }
            replaceFailuresLeft -= 1
            return true
        }
        if failsReplace || failsNow { throw JournalFailure.scripted }
        lock.withLock {
            if let index = records.firstIndex(where: { $0.id == record.id }) {
                records[index] = record
            }
        }
    }

    func deleteAll() async throws {
        lock.withLock {
            records.removeAll()
            intents.removeAll()
        }
    }
}

/// Asserts the scope discipline the sandbox requires: one balanced access per
/// operation, never per file.
final class AccessSpy: FolderAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var _openCount = 0
    private var _maximumConcurrent = 0
    private var _totalGrants = 0

    var totalGrants: Int { lock.withLock { _totalGrants } }
    var maximumConcurrent: Int { lock.withLock { _maximumConcurrent } }
    var isBalanced: Bool { lock.withLock { _openCount == 0 } }

    /// Where each folder actually resolves to, standing in for a bookmark that
    /// points somewhere other than the remembered path.
    var resolvedURLs: [FolderID: URL] = [:]

    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        lock.withLock {
            _openCount += 1
            _totalGrants += 1
            _maximumConcurrent = max(_maximumConcurrent, _openCount)
        }
        defer { lock.withLock { _openCount -= 1 } }

        var urls: [FolderID: URL] = [:]
        for folder in folders {
            urls[folder.id] = resolvedURLs[folder.id] ?? folder.url
        }
        return try await perform(urls)
    }
}

enum TestFixture {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func folder(_ path: String = "/Users/tester/Downloads") -> FolderReference {
        FolderReference(id: FolderID(), url: URL(fileURLWithPath: path))
    }

    static func file(_ relativePath: String, type: FileTypeDescriptor? = nil) -> FileCandidate {
        FileCandidate(relativePath: relativePath, type: type, createdAt: now, modifiedAt: now)
    }

    static let png = FileTypeDescriptor(
        identifier: "public.png",
        conformsTo: ["public.image", "public.data"]
    )
    static let pdf = FileTypeDescriptor(
        identifier: "com.adobe.pdf",
        conformsTo: ["public.data"]
    )
}

/// Polls rather than sleeping a fixed time, so the tests stay quick and do not
/// depend on a scheduler being prompt.
func eventually(
    timeout: Duration = .seconds(3),
    _ condition: @Sendable () async -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}
