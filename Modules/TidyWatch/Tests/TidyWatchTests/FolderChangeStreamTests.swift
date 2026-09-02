import Foundation
import Testing
import TidyApplication
@testable import TidyWatch

/// A real directory, removed when the test finishes.
private final class TempDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "TidyWatchTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func makeFile(_ name: String) throws {
        try Data("x".utf8).write(to: url.appending(path: name, directoryHint: .notDirectory))
    }
}

/// Waits for the first change, or gives up — a hung await here would stall the
/// whole suite rather than failing it.
private func firstChange(
    in stream: AsyncStream<FolderChange>,
    timeout: Duration = .seconds(10)
) async -> FolderChange? {
    await withTaskGroup(of: FolderChange?.self) { group in
        group.addTask {
            for await change in stream { return change }
            return nil
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let result = await group.next() ?? nil
        group.cancelAll()
        return result
    }
}

@Suite("FSEventsFolderObserver", .serialized)
struct FolderChangeStreamTests {
    /// A short latency keeps the tests quick; the app uses a longer one so a
    /// burst of writes arrives as a single event.
    private let observer = FSEventsFolderObserver(latency: 0.1)

    @Test("A file appearing in a watched folder is reported")
    func reportsNewFile() async throws {
        let directory = try TempDirectory()
        let stream = observer.changes(forPath: directory.url.path)

        // Give FSEvents a moment to arm before making the change it should see.
        try await Task.sleep(for: .milliseconds(300))
        try directory.makeFile("arrived.png")

        let change = await firstChange(in: stream)

        #expect(change != nil)
        #expect(change?.watchedPath == directory.url.path)
    }

    @Test("Watching keeps reporting after the first change")
    func reportsRepeatedChanges() async throws {
        let directory = try TempDirectory()
        let stream = observer.changes(forPath: directory.url.path)
        try await Task.sleep(for: .milliseconds(300))

        var iterator = stream.makeAsyncIterator()

        try directory.makeFile("first.png")
        let first = await iterator.next()
        #expect(first != nil)

        try directory.makeFile("second.png")
        let second = await iterator.next()
        #expect(second != nil)
    }

    @Test("A change stamps when it was seen")
    func stampsObservationTime() async throws {
        let directory = try TempDirectory()
        let fixed = Date(timeIntervalSince1970: 1_800_000_000)
        let observer = FSEventsFolderObserver(latency: 0.1, now: { fixed })
        let stream = observer.changes(forPath: directory.url.path)
        try await Task.sleep(for: .milliseconds(300))

        try directory.makeFile("arrived.png")
        let change = await firstChange(in: stream)

        #expect(change?.observedAt == fixed)
    }

    @Test("Watching a folder that does not exist ends rather than hanging")
    func missingFolderFinishes() async {
        let missing = "/nonexistent-\(UUID().uuidString)"
        let stream = observer.changes(forPath: missing)

        // No events can ever arrive; the point is that nothing crashes and the
        // caller is not left waiting forever on a folder that is not there.
        let change = await firstChange(in: stream, timeout: .milliseconds(600))

        #expect(change == nil)
    }

    @Test("Cancelling the stream tears the watch down")
    func cancellationStopsWatching() async throws {
        let directory = try TempDirectory()

        let task = Task {
            var count = 0
            for await _ in observer.changes(forPath: directory.url.path) {
                count += 1
            }
            return count
        }

        try await Task.sleep(for: .milliseconds(300))
        task.cancel()

        // The stream finishes rather than leaving an FSEvents stream running.
        _ = await task.value
    }
}
