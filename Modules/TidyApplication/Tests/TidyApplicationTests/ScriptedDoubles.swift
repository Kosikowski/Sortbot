import Foundation
import TidyApplication
import TidyDomain

/// Stops the first caller to reach it until the test lets it through; every
/// later caller passes straight on.
///
/// Deaf to cancellation on purpose. A held caller that is cancelled stays held
/// until the test releases it, so the order in which things happen is the
/// test's to choose rather than the scheduler's.
final class TestHold: @unchecked Sendable {
    private let lock = NSLock()
    private var hasHeld = false
    private var isReleased = false
    private var held: CheckedContinuation<Void, Never>?
    private let reached = AsyncStream<Void>.makeStream()

    func pass() async {
        let holds = lock.withLock {
            defer { hasHeld = true }
            return !hasHeld
        }
        guard holds else { return }

        await withCheckedContinuation { continuation in
            let passesNow = lock.withLock {
                if isReleased { return true }
                held = continuation
                return false
            }
            reached.continuation.yield(())
            if passesNow { continuation.resume() }
        }
    }

    /// Returns once a caller is being held.
    func untilReached() async {
        for await _ in reached.stream { return }
    }

    func release() {
        let waiting = lock.withLock {
            isReleased = true
            defer { held = nil }
            return held
        }
        waiting?.resume()
    }
}

/// A scanner whose answer can be changed between reads, made to fail, or held
/// part-way through.
final class ScriptableScanner: FolderScanning, @unchecked Sendable {
    private let lock = NSLock()
    private var _candidates: [FileCandidate]
    private var _failure: (any Error)?
    private var _unreadable: [String] = []
    private var _inventoryUnreadable: [String] = []
    private var _hold: TestHold?
    private var _scanCount = 0
    private var _inventoriedDirectories: [[String]] = []

    init(candidates: [FileCandidate] = []) {
        _candidates = candidates
    }

    var candidates: [FileCandidate] {
        get { lock.withLock { _candidates } }
        set { lock.withLock { _candidates = newValue } }
    }

    var failure: (any Error)? {
        get { lock.withLock { _failure } }
        set { lock.withLock { _failure = newValue } }
    }

    var unreadable: [String] {
        get { lock.withLock { _unreadable } }
        set { lock.withLock { _unreadable = newValue } }
    }

    var inventoryUnreadable: [String] {
        get { lock.withLock { _inventoryUnreadable } }
        set { lock.withLock { _inventoryUnreadable = newValue } }
    }

    var hold: TestHold? {
        get { lock.withLock { _hold } }
        set { lock.withLock { _hold = newValue } }
    }

    var scanCount: Int { lock.withLock { _scanCount } }
    var inventoriedDirectories: [[String]] { lock.withLock { _inventoriedDirectories } }

    /// Answers with the script as it stood when the read began, so a test that
    /// changes it once a read is counted cannot change that read's answer.
    func scan(_ request: ScanRequest) async throws -> ScanResult {
        let (hold, failure, result) = lock.withLock {
            _scanCount += 1
            return (
                _hold,
                _failure,
                ScanResult(candidates: _candidates, unreadableItems: _unreadable)
            )
        }
        await hold?.pass()
        if let failure { throw failure }
        return result
    }

    func inventory(at root: URL, directories: [String]) async -> InventoryResult {
        lock.withLock {
            _inventoriedDirectories.append(directories)
            return InventoryResult(inventory: .empty, unreadableItems: _inventoryUnreadable)
        }
    }
}

/// A folder grant that can be refused, can come back without the folder asked
/// for, or can be held while it resolves.
final class ScriptedAccess: FolderAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var _failure: (any Error)?
    private var _omitsURLs = false
    private var _hold: TestHold?
    private var _resolvedURLs: [FolderID: URL] = [:]
    private var _openCount = 0
    private var _callCount = 0

    init(failure: (any Error)? = nil) {
        _failure = failure
    }

    var failure: (any Error)? {
        get { lock.withLock { _failure } }
        set { lock.withLock { _failure = newValue } }
    }

    /// Opens the grant but hands back no URL for any folder, which is what a
    /// grant that resolved to nothing looks like from the inside.
    var omitsURLs: Bool {
        get { lock.withLock { _omitsURLs } }
        set { lock.withLock { _omitsURLs = newValue } }
    }

    var hold: TestHold? {
        get { lock.withLock { _hold } }
        set { lock.withLock { _hold = newValue } }
    }

    var resolvedURLs: [FolderID: URL] {
        get { lock.withLock { _resolvedURLs } }
        set { lock.withLock { _resolvedURLs = newValue } }
    }

    var callCount: Int { lock.withLock { _callCount } }
    var isBalanced: Bool { lock.withLock { _openCount == 0 } }

    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        let hold = lock.withLock {
            _callCount += 1
            return _hold
        }
        await hold?.pass()

        let urls: [FolderID: URL] = try lock.withLock {
            if let failure = _failure { throw failure }
            guard !_omitsURLs else { return [:] }
            return Dictionary(
                uniqueKeysWithValues: folders.map { ($0.id, _resolvedURLs[$0.id] ?? $0.url) }
            )
        }

        lock.withLock { _openCount += 1 }
        defer { lock.withLock { _openCount -= 1 } }
        return try await perform(urls)
    }
}

/// An observer whose streams the test drives, and which says when a watch has
/// let go of its stream.
///
/// Each call to `events(forPath:)` is numbered from zero; `holdsOpen` decides
/// which of them stay open and which finish at once, as the real observer's
/// does when it cannot watch a path at all.
final class ScriptedObserver: FolderChangeObserving, @unchecked Sendable {
    private let lock = NSLock()
    private let holdsOpen: @Sendable (Int) -> Bool
    private var continuations: [String: AsyncStream<FolderWatchEvent>.Continuation] = [:]
    private var _watchedPaths: [String] = []
    private var _terminations = 0

    init(holdsOpen: @escaping @Sendable (Int) -> Bool = { _ in true }) {
        self.holdsOpen = holdsOpen
    }

    var watchedPaths: [String] { lock.withLock { _watchedPaths } }
    var terminations: Int { lock.withLock { _terminations } }
    var openStreamCount: Int { lock.withLock { continuations.count } }

    func events(forPath path: String) -> AsyncStream<FolderWatchEvent> {
        AsyncStream { continuation in
            let call = lock.withLock {
                _watchedPaths.append(path)
                return _watchedPaths.count - 1
            }
            continuation.onTermination = { [weak self] _ in
                self?.noteTermination()
            }
            if holdsOpen(call) {
                lock.withLock { continuations[path] = continuation }
            } else {
                continuation.finish()
            }
        }
    }

    private func noteTermination() {
        lock.withLock { _terminations += 1 }
    }

    func emitChange(at path: String, disruptions: Set<FolderWatchDisruption> = []) {
        let continuation = lock.withLock { continuations[path] }
        continuation?.yield(
            FolderWatchEvent(
                change: FolderChange(watchedPath: path, observedAt: TestFixture.now),
                disruptions: disruptions
            )
        )
    }

    func finish(path: String) {
        let continuation = lock.withLock { continuations.removeValue(forKey: path) }
        continuation?.finish()
    }

    /// Lets go of a stream without finishing it.
    ///
    /// Holding the continuation keeps the stream alive, and a stream that is
    /// alive never reports that its watch walked away from it. Once nothing
    /// more will be sent, dropping it means the watch returning is what ends
    /// the stream, and `terminations` says when that has happened.
    func forget(path: String) {
        lock.withLock { _ = continuations.removeValue(forKey: path) }
    }
}

/// A true-or-false the test and a task can both touch.
final class TestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() {
        lock.withLock { value = true }
    }
}
