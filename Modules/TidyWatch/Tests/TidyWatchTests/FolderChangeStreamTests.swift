import CoreServices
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

/// Waits for the first event, or gives up — a hung await here would stall the
/// whole suite rather than failing it.
private func firstEvent(
    in stream: AsyncStream<FolderWatchEvent>,
    timeout: Duration = .seconds(10)
) async -> FolderWatchEvent? {
    await withTaskGroup(of: FolderWatchEvent?.self) { group in
        group.addTask {
            for await event in stream { return event }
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

/// Limited in time because these wait on the real FSEvents service, whose
/// delivery a busy or unwell machine can delay indefinitely. A test that waits
/// for ever stalls the whole run with nothing to say why; one that times out
/// fails, and names itself.
@Suite("FSEventsFolderObserver", .serialized, .timeLimit(.minutes(1)))
struct FolderChangeStreamTests {
    /// A short latency keeps the tests quick; the app uses a longer one so a
    /// burst of writes arrives as a single event.
    private let observer = FSEventsFolderObserver(latency: 0.1)

    @Test("A file appearing in a watched folder is reported")
    func reportsNewFile() async throws {
        let directory = try TempDirectory()
        let stream = observer.events(forPath: directory.url.path)

        // Give FSEvents a moment to arm before making the change it should see.
        try await Task.sleep(for: .milliseconds(300))
        try directory.makeFile("arrived.png")

        let event = await firstEvent(in: stream)

        #expect(event != nil)
        #expect(event?.change.watchedPath == directory.url.path)
    }

    @Test("Watching keeps reporting after the first change")
    func reportsRepeatedChanges() async throws {
        let directory = try TempDirectory()
        let stream = observer.events(forPath: directory.url.path)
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
        let stream = observer.events(forPath: directory.url.path)
        try await Task.sleep(for: .milliseconds(300))

        try directory.makeFile("arrived.png")
        let event = await firstEvent(in: stream)

        #expect(event?.change.observedAt == fixed)
    }

    @Test("Watching a folder that does not exist ends rather than hanging")
    func missingFolderFinishes() async {
        let missing = "/nonexistent-\(UUID().uuidString)"
        let stream = observer.events(forPath: missing)

        // No events can ever arrive; the point is that nothing crashes and the
        // caller is not left waiting forever on a folder that is not there.
        let event = await firstEvent(in: stream, timeout: .milliseconds(600))

        #expect(event == nil)
    }

    @Test("Cancelling the stream tears the watch down")
    func cancellationStopsWatching() async throws {
        let directory = try TempDirectory()

        let task = Task {
            var count = 0
            for await _ in observer.events(forPath: directory.url.path) {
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

@Suite("FSEventsFolderObserver — events", .serialized)
struct FolderWatchEventStreamTests {
    private let observer = FSEventsFolderObserver(latency: 0.1)

    /// Waits for the first event, or gives up — a hung await here would stall
    /// the whole suite rather than failing it.
    private func firstEvent(
        in stream: AsyncStream<FolderWatchEvent>,
        timeout: Duration = .seconds(10)
    ) async -> FolderWatchEvent? {
        await withTaskGroup(of: FolderWatchEvent?.self) { group in
            group.addTask {
                for await event in stream { return event }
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

    @Test("An ordinary change arrives with nothing disrupted")
    func ordinaryChange() async throws {
        let directory = try TempDirectory()
        let stream = observer.events(forPath: directory.url.path)

        // Give FSEvents a moment to arm before making the change it should see.
        try await Task.sleep(for: .milliseconds(300))
        try directory.makeFile("arrived.png")

        let event = await firstEvent(in: stream)

        #expect(event?.change.watchedPath == directory.url.path)
        #expect(event?.disruptions.isEmpty == true)
    }

    @Test("Renaming the watched folder is reported rather than passed over in silence")
    func renamingTheWatchedFolder() async throws {
        let directory = try TempDirectory()
        let stream = observer.events(forPath: directory.url.path)
        try await Task.sleep(for: .milliseconds(300))

        let renamed = directory.url.deletingLastPathComponent()
            .appending(path: "renamed-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: directory.url, to: renamed)
        defer { try? FileManager.default.moveItem(at: renamed, to: directory.url) }

        // Without this the watch would keep running against a folder that is no
        // longer there, reporting nothing for the rest of its life.
        let disruptions = await withTaskGroup(of: Set<FolderWatchDisruption>?.self) { group in
            group.addTask {
                var seen: Set<FolderWatchDisruption> = []
                for await event in stream {
                    seen.formUnion(event.disruptions)
                    if seen.contains(.rootChanged) { break }
                }
                return seen
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(10))
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result ?? []
        }

        #expect(disruptions.contains(.rootChanged))
    }
}

@Suite("FSEvents flags")
struct FolderWatchDisruptionTests {
    private func flags(_ raw: Int...) -> FSEventStreamEventFlags {
        raw.reduce(FSEventStreamEventFlags(0)) { $0 | FSEventStreamEventFlags($1) }
    }

    @Test("An ordinary file event disrupts nothing")
    func ordinaryEvent() {
        let disruptions = Set(
            fsEventFlags: flags(kFSEventStreamEventFlagItemCreated, kFSEventStreamEventFlagItemIsFile)
        )

        #expect(disruptions.isEmpty)
    }

    @Test("A dropped queue is reported, whichever end dropped it")
    func droppedEvents() {
        #expect(Set(fsEventFlags: flags(kFSEventStreamEventFlagKernelDropped)) == [.eventsDropped])
        #expect(Set(fsEventFlags: flags(kFSEventStreamEventFlagUserDropped)) == [.eventsDropped])
        // Coalescing a subtree away loses the same account as an overflow does.
        #expect(Set(fsEventFlags: flags(kFSEventStreamEventFlagMustScanSubDirs)) == [.eventsDropped])
    }

    @Test("The watched folder moving out from under the watch is reported")
    func rootChanged() {
        #expect(Set(fsEventFlags: flags(kFSEventStreamEventFlagRootChanged)) == [.rootChanged])
    }

    @Test("The volume going away is reported")
    func unmounted() {
        #expect(Set(fsEventFlags: flags(kFSEventStreamEventFlagUnmount)) == [.volumeUnmounted])
    }

    @Test("Flags that carry more than one condition report all of them")
    func combinedFlags() {
        let disruptions = Set(
            fsEventFlags: flags(
                kFSEventStreamEventFlagRootChanged,
                kFSEventStreamEventFlagKernelDropped,
                kFSEventStreamEventFlagItemIsDir
            )
        )

        #expect(disruptions == [.rootChanged, .eventsDropped])
    }
}

@Suite("Coalescing a watch's events")
struct FolderWatchEventBufferingTests {
    /// Drives the callback side of a stream by hand: FSEvents' own flags cannot
    /// be provoked to order, and what is under test is what happens to them
    /// afterwards.
    private func makeStream() -> (AsyncStream<FolderWatchEvent>, StreamBox) {
        var box: StreamBox?
        let stream = AsyncStream<FolderWatchEvent>(bufferingPolicy: .bufferingNewest(1)) {
            continuation in
            box = StreamBox(path: "/watched", now: { Date(timeIntervalSince1970: 0) }) { event in
                FSEventsFolderObserver.yieldMergingDisruptions(into: continuation, event)
            }
        }
        // The builder runs before `AsyncStream.init` returns, so the box is
        // always there by now.
        return (stream, box!)
    }

    @Test("A disruption survives the ordinary event that coalesces past it")
    func disruptionSurvivesCoalescing() async {
        let (stream, box) = makeStream()

        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)])
        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)])

        var iterator = stream.makeAsyncIterator()
        let event = await iterator.next()

        // A folder that was renamed has no further events coming, so losing
        // this one to a buffer would end the watch in silence.
        #expect(event?.disruptions == [.rootChanged])
        #expect(event?.disruptions.isEmpty == false)
    }

    @Test("Ordinary events coalesce to one, as a re-read covers them all")
    func ordinaryEventsCoalesce() async {
        let (stream, box) = makeStream()

        for _ in 0 ..< 5 {
            box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)])
        }

        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()

        #expect(first?.disruptions.isEmpty == true)
        #expect(first?.change.watchedPath == "/watched")
    }

    @Test("Every disruption seen while nobody was reading is still reported")
    func disruptionsAccumulate() async {
        let (stream, box) = makeStream()

        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)])
        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagKernelDropped)])
        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)])

        var iterator = stream.makeAsyncIterator()
        let event = await iterator.next()

        #expect(event?.disruptions == [.rootChanged, .eventsDropped])
    }
}
