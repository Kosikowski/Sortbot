import Foundation
import TidyApplication
import TidyDomain

/// Records what it was asked to scan and replays a scripted result.
final class ScannerStub: FolderScanning, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [ScanRequest] = []
    private let result: ScanResult

    var requests: [ScanRequest] {
        lock.withLock { _requests }
    }

    init(candidates: [FileCandidate] = [], inventory: DestinationInventory = .empty) {
        self.result = ScanResult(candidates: candidates, inventory: inventory)
    }

    func scan(_ request: ScanRequest) async throws -> ScanResult {
        lock.withLock { _requests.append(request) }
        return result
    }
}

/// Moves nothing; reports whatever outcome the test scripts, and remembers the
/// requests so ordering and scoping can be asserted.
final class MoverSpy: FileMoving, @unchecked Sendable {
    struct Script: Sendable {
        var failingSources: Set<String> = []
        var strategy: MoveStrategy = .move
    }

    private let lock = NSLock()
    private var _requests: [MoveRequest] = []
    private var _removedDirectories: [[String]] = []
    private let script: Script

    var requests: [MoveRequest] { lock.withLock { _requests } }
    var removedDirectories: [[String]] { lock.withLock { _removedDirectories } }

    init(script: Script = Script()) {
        self.script = script
    }

    func perform(_ request: MoveRequest) async throws -> MoveOutcome {
        lock.withLock { _requests.append(request) }

        var completed: [CompletedMove] = []
        var failures: [MoveFailure] = []
        for operation in request.operations {
            if script.failingSources.contains(operation.sourceRelativePath) {
                failures.append(MoveFailure(operation: operation, reason: "scripted failure"))
            } else {
                completed.append(CompletedMove(operation: operation, strategy: script.strategy))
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

    func removeEmptyDirectories(_ relativePaths: [String], under root: URL) async {
        lock.withLock { _removedDirectories.append(relativePaths) }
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

/// In-memory journal with the same contract as the real store.
final class JournalSpy: JournalStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [TidyRecord] = []

    init(records: [TidyRecord] = []) {
        self.records = records
    }

    func allRecords() async throws -> [TidyRecord] {
        lock.withLock { records }
    }

    func append(_ record: TidyRecord) async throws {
        lock.withLock { records.append(record) }
    }

    func replace(_ record: TidyRecord) async throws {
        lock.withLock {
            if let index = records.firstIndex(where: { $0.id == record.id }) {
                records[index] = record
            }
        }
    }

    func deleteAll() async throws {
        lock.withLock { records.removeAll() }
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

    func withAccess<T: Sendable>(
        to folder: FolderReference,
        perform: sending (URL) async throws -> T
    ) async throws -> T {
        lock.withLock {
            _openCount += 1
            _totalGrants += 1
            _maximumConcurrent = max(_maximumConcurrent, _openCount)
        }
        defer { lock.withLock { _openCount -= 1 } }
        return try await perform(folder.url)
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
