internal import Foundation
internal import Synchronization

/// Hands out streams that each hear about every change.
///
/// One listener per stream, any number of streams. A stream holds at most one
/// unread signal: a listener that was busy when three changes landed only
/// needs to know that it should read again, not how many times.
final class ChangeAnnouncer: Sendable {
    private let listeners = Mutex<[UUID: AsyncStream<Void>.Continuation]>([:])

    func stream() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        listeners.withLock { $0[id] = continuation }
        continuation.onTermination = { [weak self] _ in
            self?.listeners.withLock { _ = $0.removeValue(forKey: id) }
        }
        return stream
    }

    func announce() {
        for continuation in listeners.withLock({ Array($0.values) }) {
            continuation.yield()
        }
    }
}
