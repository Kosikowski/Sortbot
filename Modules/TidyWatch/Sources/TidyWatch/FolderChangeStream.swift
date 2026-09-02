public import Foundation
public import TidyApplication
internal import CoreServices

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

    /// True when the watch can no longer account for the folder. A re-read
    /// answers `eventsDropped`; the other two need the watch rebuilding.
    public var isWatchCompromised: Bool { !disruptions.isEmpty }

    public init(change: FolderChange, disruptions: Set<FolderWatchDisruption> = []) {
        self.change = change
        self.disruptions = disruptions
    }
}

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

    public func changes(forPath path: String) -> AsyncStream<FolderChange> {
        stream(forPath: path) { continuation, event in
            // A `FolderChange` says only "read the folder again", so a coalesced
            // one takes nothing with it that the newest does not already say.
            _ = continuation.yield(event.change)
        }
    }

    /// The same watch, reporting the conditions under which it has stopped being
    /// able to account for the folder.
    ///
    /// Ordinary changes arrive exactly as they do from `changes(forPath:)`; an
    /// event whose `isWatchCompromised` is true additionally means the folder
    /// must be re-read, and — for anything but `eventsDropped` — the watch
    /// itself rebuilt.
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
    private func stream<Element>(
        forPath path: String,
        deliver: @escaping @Sendable (AsyncStream<Element>.Continuation, FolderWatchEvent) -> Void
    ) -> AsyncStream<Element> {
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
