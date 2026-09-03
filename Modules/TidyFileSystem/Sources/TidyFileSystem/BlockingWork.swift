internal import Dispatch
internal import Synchronization

/// Runs blocking file-system work off Swift's cooperative thread pool.
///
/// `FileManager` enumeration and the move loop are synchronous and unbounded.
/// Written straight into an `async` function they never suspend, so each holds
/// one of the cooperative pool's threads — one per core — for as long as the
/// folder takes: a recursive scan of a large tree, or a multi-gigabyte
/// cross-volume copy, occupies it start to finish. The runtime cannot see that
/// stall, and everything else in the process loses a core to it.
///
/// A `DispatchQueue` is a different pool, free to grow and free to block, which
/// is what this work actually needs.
enum BlockingWork {
    private static let queue = DispatchQueue(
        label: "com.mateuszkosikowski.TidyFolder.filesystem",
        qos: .userInitiated,
        attributes: .concurrent
    )

    /// Runs `work` off the pool, with no way to stop it once started.
    ///
    /// For work that must finish what it began: a tidy interrupted between two
    /// moves leaves a folder half rearranged, and the caller has already written
    /// down that it was going to happen.
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }

    /// Runs `work` off the pool, handing it a way to notice cancellation.
    ///
    /// A synchronous call cannot be interrupted mid-flight, so the flag is
    /// checked between items instead — which is enough for the case that
    /// matters: a preview of a hundred-thousand-file folder that nobody is
    /// waiting for any more should stop reading it.
    static func runCancellable<T: Sendable>(
        _ work: @escaping @Sendable (_ isCancelled: @Sendable () -> Bool) throws -> T
    ) async throws -> T {
        let cancelled = Mutex(false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(
                        with: Result { try work { cancelled.withLock { $0 } } }
                    )
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}
