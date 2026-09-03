import Foundation
import Testing
@testable import TidyFileSystem

/// The scan and the move are synchronous, unbounded file-system work. Run
/// straight inside an `async` function they hold one of the cooperative pool's
/// threads — one per core — for as long as the folder takes.
@Suite("Blocking work stays off the cooperative pool")
struct BlockingWorkTests {
    @Test("A result comes back from the queue")
    func returnsItsResult() async throws {
        let answer = try await BlockingWork.run { 42 }

        #expect(answer == 42)
    }

    @Test("A failure comes back as a failure, not as a hang")
    func failuresComeBack() async {
        struct Refused: Error {}

        await #expect(throws: Refused.self) {
            try await BlockingWork.run { throw Refused() }
        }
    }

    @Test("It really runs somewhere else, so the caller's thread is free")
    func runsOffTheCallingThread() async throws {
        let label = try await BlockingWork.run {
            String(cString: __dispatch_queue_get_label(nil))
        }

        // The whole point: whatever thread the caller was using is free again
        // for the duration, rather than parked inside a `FileManager` call.
        #expect(label.contains("TidyFolder.filesystem"))
    }

    @Test("Cancellable work is told when nobody is waiting for it any more")
    func cancellableWorkSeesCancellation() async throws {
        let started = AsyncStream<Void>.makeStream()
        let observed = Reported()

        let task = Task {
            try await BlockingWork.runCancellable { isCancelled in
                started.continuation.yield()
                started.continuation.finish()
                // A synchronous call cannot be interrupted inside itself, so
                // the flag is what a long loop checks between items.
                while !isCancelled() {
                    usleep(1_000)
                }
                observed.record(true)
                return true
            }
        }

        for await _ in started.stream { break }
        task.cancel()

        #expect(try await task.value)
        #expect(observed.value == true)
    }

    @Test("Work nobody cancels is never told it was")
    func uncancelledWorkIsNotDisturbed() async throws {
        let sawCancellation = try await BlockingWork.runCancellable { isCancelled in
            isCancelled()
        }

        #expect(sawCancellation == false)
    }

    @Test("A task already cancelled before the work starts is told at once")
    func cancellationBeforeStartIsSeen() async throws {
        // Gated on a stream rather than a sleep, which would throw on
        // cancellation before the work under test was ever reached.
        let gate = AsyncStream<Void>.makeStream()
        let task = Task { () -> Bool in
            for await _ in gate.stream { break }
            // Cancelled before this line runs, which is the case a naive
            // implementation misses: the handler has to fire on entry, not only
            // on a `cancel()` that arrives later.
            return try await BlockingWork.runCancellable { isCancelled in isCancelled() }
        }

        task.cancel()
        gate.continuation.finish()

        #expect(try await task.value == true)
    }
}

/// A tiny box for a value written on the queue and read by the test.
private final class Reported: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool?

    func record(_ value: Bool) { lock.withLock { stored = value } }
    var value: Bool? { lock.withLock { stored } }
}
