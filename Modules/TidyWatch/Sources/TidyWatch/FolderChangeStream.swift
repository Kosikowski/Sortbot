public import Foundation
internal import CoreServices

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

/// FSEvents-backed watching.
///
/// FSEvents rather than a dispatch source per file: a dispatch source needs one
/// descriptor per node, cannot watch a subtree, and hits the descriptor limit on
/// exactly the large folders this app exists for. Event delivery is filtered by
/// POSIX permissions rather than the sandbox, so a granted folder streams
/// normally.
public struct FSEventsFolderObserver: FolderChangeObserving {
    private let latency: TimeInterval
    private let now: @Sendable () -> Date

    /// The latency is FSEvents' own coalescing window: bursts of writes (a
    /// download finishing, an archive expanding) arrive as one event rather than
    /// hundreds.
    public init(
        latency: TimeInterval = 2.0,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.latency = latency
        self.now = now
    }

    public func changes(forPath path: String) -> AsyncStream<FolderChange> {
        let latency = latency
        let now = now

        return AsyncStream { continuation in
            let box = StreamBox(path: path, continuation: continuation, now: now)
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passRetained(box).toOpaque(),
                retain: nil,
                release: { pointer in
                    guard let pointer else { return }
                    Unmanaged<StreamBox>.fromOpaque(pointer).release()
                },
                copyDescription: nil
            )

            let callback: FSEventStreamCallback = { _, info, count, _, _, _ in
                guard let info, count > 0 else { return }
                Unmanaged<StreamBox>.fromOpaque(info).takeUnretainedValue().report()
            }

            guard let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                [path] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                latency,
                UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
            ) else {
                Unmanaged<StreamBox>.fromOpaque(context.info!).release()
                continuation.finish()
                return
            }

            let queue = DispatchQueue(label: "com.mateuszkosikowski.TidyFolder.watch.\(path)")
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)

            // FSEventStreamRef is an opaque pointer with no Sendable annotation,
            // though tearing a stream down from another thread is exactly what
            // the API expects.
            let handle = StreamHandle(stream: stream)
            continuation.onTermination = { _ in
                handle.stop()
            }
        }
    }
}

private struct StreamHandle: @unchecked Sendable {
    let stream: FSEventStreamRef

    func stop() {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

/// Bridges the C callback back to the stream. A class because FSEvents hands
/// back a raw pointer, and `@unchecked` because its only mutable state is the
/// continuation, which is itself safe to use from any thread.
private final class StreamBox: @unchecked Sendable {
    private let path: String
    private let continuation: AsyncStream<FolderChange>.Continuation
    private let now: @Sendable () -> Date

    init(
        path: String,
        continuation: AsyncStream<FolderChange>.Continuation,
        now: @escaping @Sendable () -> Date
    ) {
        self.path = path
        self.continuation = continuation
        self.now = now
    }

    func report() {
        continuation.yield(FolderChange(watchedPath: path, observedAt: now()))
    }
}
