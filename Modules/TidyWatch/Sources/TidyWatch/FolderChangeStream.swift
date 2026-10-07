public import Foundation
public import TidyApplication
internal import CoreServices
internal import Synchronization

extension Set where Element == FolderWatchDisruption {
    /// Reads one FSEvents event's flags.
    ///
    /// `MustScanSubDirs` counts as a drop: FSEvents sets it when it has
    /// coalesced a subtree's events away, which is the same loss of account as
    /// an overflowed queue.
    init(fsEventFlags flags: FSEventStreamEventFlags) {
        func carries(_ flag: Int) -> Bool {
            flags & FSEventStreamEventFlags(flag) != 0
        }

        self.init()
        if carries(kFSEventStreamEventFlagKernelDropped)
            || carries(kFSEventStreamEventFlagUserDropped)
            || carries(kFSEventStreamEventFlagMustScanSubDirs) {
            insert(.eventsDropped)
        }
        if carries(kFSEventStreamEventFlagRootChanged) {
            insert(.rootChanged)
        }
        if carries(kFSEventStreamEventFlagUnmount) {
            insert(.volumeUnmounted)
        }
    }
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

    /// A number per stream, so a queue label never carries a path.
    private static let streamCount = Mutex(0)

    private static func nextStreamNumber() -> Int {
        streamCount.withLock { count in
            count += 1
            return count
        }
    }

    /// Every change, and the conditions under which the watch has stopped being
    /// able to account for the folder.
    ///
    /// An event carrying any disruption means the folder must be re-read, and —
    /// for anything but `eventsDropped` — the watch itself rebuilt.
    public func events(forPath path: String) -> AsyncStream<FolderWatchEvent> {
        stream(forPath: path, deliver: Self.yieldMergingDisruptions)
    }

    /// Yields one event, folding into it anything the buffer had to drop.
    ///
    /// Coalescing to the newest event is right for "something changed" and
    /// wrong for "the watch is broken": a disruption dropped in favour of a
    /// later ordinary event would be waited on forever, and a folder that was
    /// deleted has no later event coming. So when a yield reports that it
    /// evicted an event carrying something this one does not, the merged event
    /// is yielded in its place — which evicts the plain one, and settles.
    static func yieldMergingDisruptions(
        into continuation: AsyncStream<FolderWatchEvent>.Continuation,
        _ event: FolderWatchEvent
    ) {
        var merged = event
        while case let .dropped(evicted) = continuation.yield(merged),
              !evicted.disruptions.isSubset(of: merged.disruptions) {
            merged = FolderWatchEvent(
                change: merged.change,
                disruptions: merged.disruptions.union(evicted.disruptions)
            )
        }
    }

    /// One FSEvents stream, delivered through `deliver`.
    ///
    /// Buffering the newest single element on purpose: every event says the same
    /// thing — "read the folder again" — so a backlog of them is a backlog of
    /// work the newest event already covers. Unbounded buffering would hold a
    /// queue of stale duplicates for a consumer that is busy re-reading.
    private func stream(
        forPath path: String,
        deliver: @escaping @Sendable (
            AsyncStream<FolderWatchEvent>.Continuation,
            FolderWatchEvent
        ) -> Void
    ) -> AsyncStream<FolderWatchEvent> {
        let latency = latency
        let now = now

        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let box = StreamBox(path: path, now: now) { event in
                deliver(continuation, event)
            }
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

            let callback: FSEventStreamCallback = { _, info, count, _, flags, _ in
                guard let info, count > 0 else { return }
                Unmanaged<StreamBox>.fromOpaque(info).takeUnretainedValue()
                    .report(flags: (0 ..< count).map { flags[$0] })
            }

            guard let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                [path] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                latency,
                // WatchRoot is what makes a renamed or deleted folder arrive as
                // an event rather than as silence: without it the watch stays
                // pointed at a folder that is no longer there and reports
                // nothing for the rest of its life.
                UInt32(
                    kFSEventStreamCreateFlagUseCFTypes
                        | kFSEventStreamCreateFlagFileEvents
                        | kFSEventStreamCreateFlagWatchRoot
                )
            ) else {
                Unmanaged<StreamBox>.fromOpaque(context.info!).release()
                continuation.finish()
                return
            }

            // Numbered, not named. A queue label reaches crash reports,
            // spindumps and Instruments traces, and this app's rule is that
            // none of those carry a path, a file name, or anything read out of
            // a folder — the loggers all keep it, and this was the one place a
            // user's path escaped anyway.
            let queue = DispatchQueue(
                label: "com.mateuszkosikowski.Sortbot.watch.\(Self.nextStreamNumber())"
            )
            FSEventStreamSetDispatchQueue(stream, queue)
            // A stream that will not start — the system's limit on streams
            // reached, say — would otherwise sit open and never yield, which
            // looks exactly like a quiet folder. Finished instead, so the
            // watch hears it ended and can say so or try again.
            guard FSEventStreamStart(stream) else {
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                continuation.finish()
                return
            }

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
/// back a raw pointer, and `@unchecked` because it holds nothing mutable: every
/// stored property is a `let`, and the continuation it ends up talking to is
/// itself safe to use from any thread.
final class StreamBox: @unchecked Sendable {
    private let path: String
    private let now: @Sendable () -> Date
    private let deliver: @Sendable (FolderWatchEvent) -> Void

    init(
        path: String,
        now: @escaping @Sendable () -> Date,
        deliver: @escaping @Sendable (FolderWatchEvent) -> Void
    ) {
        self.path = path
        self.now = now
        self.deliver = deliver
    }

    /// One FSEvents callback: several events, each with its own flags, coalesced
    /// into the single report the app acts on.
    func report(flags: [FSEventStreamEventFlags]) {
        let disruptions = flags.reduce(into: Set<FolderWatchDisruption>()) { found, flags in
            found.formUnion(Set(fsEventFlags: flags))
        }
        deliver(
            FolderWatchEvent(
                change: FolderChange(watchedPath: path, observedAt: now()),
                disruptions: disruptions
            )
        )
    }
}
