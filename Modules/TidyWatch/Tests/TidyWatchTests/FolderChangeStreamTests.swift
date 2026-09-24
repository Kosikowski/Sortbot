import CoreServices
import Foundation
import Synchronization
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

/// Reads until an event carries `disruption`, or gives up.
private func disruption(
    _ disruption: FolderWatchDisruption,
    arrivesIn stream: AsyncStream<FolderWatchEvent>,
    timeout: Duration = .seconds(10)
) async -> Bool {
    await withTaskGroup(of: Bool.self) { group in
        group.addTask {
            for await event in stream where event.disruptions.contains(disruption) {
                return true
            }
            return false
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return false
        }
        let result = await group.next() ?? false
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

    @Test("Watching a folder that does not exist reports nothing, and crashes nothing")
    func missingFolderFinishes() async {
        let missing = "/nonexistent-\(UUID().uuidString)"
        let stream = observer.events(forPath: missing)

        // The stream stays open rather than ending — the folder turning up
        // later is reported — so only the timeout ends this wait.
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

    @Test("Cancelling a watch twice ends it once, without harm")
    func cancellingTwice() async throws {
        let directory = try TempDirectory()

        let task = Task {
            var count = 0
            for await _ in observer.events(forPath: directory.url.path) {
                count += 1
            }
            return count
        }
        task.cancel()
        task.cancel()

        #expect(await task.value == 0)
    }

    @Test("A watch dropped before it was ever read leaves the folder free to watch again")
    func droppedUnreadWatch() async throws {
        let directory = try TempDirectory()
        // Dropping the stream is what ends it, and so what tears down its
        // FSEvents stream; a teardown that went wrong would take the next
        // watch of the same folder, or the process, with it.
        _ = observer.events(forPath: directory.url.path)

        let stream = observer.events(forPath: directory.url.path)
        try await Task.sleep(for: .milliseconds(300))
        try directory.makeFile("arrived.png")

        #expect(await firstEvent(in: stream) != nil)
    }

    @Test("Two watches of one folder each hear about the same change")
    func twoWatchesOfOneFolder() async throws {
        let directory = try TempDirectory()
        let first = observer.events(forPath: directory.url.path)
        let second = observer.events(forPath: directory.url.path)
        try await Task.sleep(for: .milliseconds(300))

        try directory.makeFile("arrived.png")

        async let heardFirst = firstEvent(in: first)
        async let heardSecond = firstEvent(in: second)
        #expect(await heardFirst != nil)
        #expect(await heardSecond != nil)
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

    @Test("Deleting the watched folder is reported rather than passed over in silence")
    func deletingTheWatchedFolder() async throws {
        let directory = try TempDirectory()
        let stream = observer.events(forPath: directory.url.path)
        try await Task.sleep(for: .milliseconds(300))

        try FileManager.default.removeItem(at: directory.url)

        // A deleted folder has no later event coming, so this one is the
        // only chance the app gets to stop watching nothing.
        #expect(await disruption(.rootChanged, arrivesIn: stream))
    }

    /// Watching a path that is not there does not end the watch: FSEvents
    /// holds it open, and the folder turning up is reported as the root
    /// changing, which is what makes the app read it and rebuild the watch.
    @Test("A folder that turns up after watching began is reported")
    func folderThatTurnsUpLater() async throws {
        let later = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "TidyWatchTests-later-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: later) }
        let stream = observer.events(forPath: later.path)
        try await Task.sleep(for: .milliseconds(300))

        try FileManager.default.createDirectory(at: later, withIntermediateDirectories: true)

        #expect(await disruption(.rootChanged, arrivesIn: stream))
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

    @Test(
        "Changes to what is inside the folder disrupt nothing",
        arguments: [
            kFSEventStreamEventFlagNone,
            kFSEventStreamEventFlagItemCreated,
            kFSEventStreamEventFlagItemRemoved,
            kFSEventStreamEventFlagItemRenamed,
            kFSEventStreamEventFlagItemModified,
            kFSEventStreamEventFlagItemInodeMetaMod,
            kFSEventStreamEventFlagItemFinderInfoMod,
            kFSEventStreamEventFlagItemChangeOwner,
            kFSEventStreamEventFlagItemXattrMod,
            kFSEventStreamEventFlagItemIsDir,
            kFSEventStreamEventFlagItemIsSymlink,
            kFSEventStreamEventFlagItemIsHardlink,
            kFSEventStreamEventFlagItemCloned,
            kFSEventStreamEventFlagOwnEvent
        ]
    )
    func contentChangesDisruptNothing(flag: Int) {
        #expect(Set(fsEventFlags: flags(flag)).isEmpty)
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

    /// As `makeStream`, but with the continuation, so a test can end the
    /// stream and then read everything it was left holding.
    private func makeEndableStream(
        now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 0) }
    ) -> (AsyncStream<FolderWatchEvent>, StreamBox, AsyncStream<FolderWatchEvent>.Continuation) {
        let (stream, continuation) = AsyncStream<FolderWatchEvent>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        let box = StreamBox(path: "/watched", now: now) { event in
            FSEventsFolderObserver.yieldMergingDisruptions(into: continuation, event)
        }
        return (stream, box, continuation)
    }

    private func everything(in stream: AsyncStream<FolderWatchEvent>) async -> [FolderWatchEvent] {
        var events: [FolderWatchEvent] = []
        for await event in stream {
            events.append(event)
        }
        return events
    }

    @Test("A thousand changes while nobody is reading leave exactly one event to read")
    func burstLeavesOneEvent() async {
        let (stream, box, continuation) = makeEndableStream()

        for _ in 0 ..< 1_000 {
            box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)])
        }
        continuation.finish()

        let events = await everything(in: stream)
        #expect(events.count == 1)
        #expect(events.first?.disruptions.isEmpty == true)
    }

    @Test("A disruption in the middle of a burst is in the one event left at the end")
    func disruptionInsideABurst() async {
        let (stream, box, continuation) = makeEndableStream()
        let ordinary = [FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)]

        for _ in 0 ..< 500 { box.report(flags: ordinary) }
        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagUnmount)])
        for _ in 0 ..< 500 { box.report(flags: ordinary) }
        continuation.finish()

        let events = await everything(in: stream)
        #expect(events.count == 1)
        #expect(events.first?.disruptions == [.volumeUnmounted])
    }

    @Test("The event left after a burst is stamped with the latest change, not the first")
    func burstCarriesTheLatestTime() async {
        let tick = Mutex(0)
        let (stream, box, continuation) = makeEndableStream(now: {
            Date(timeIntervalSince1970: TimeInterval(tick.withLock { count in
                count += 1
                return count
            }))
        })

        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)])
        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)])
        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated)])
        continuation.finish()

        let event = await everything(in: stream).first
        #expect(event?.change.observedAt == Date(timeIntervalSince1970: 3))
        #expect(event?.disruptions == [.rootChanged])
    }

    @Test("One callback carrying several events is one report, with every disruption among them")
    func oneCallbackManyEvents() async {
        let (stream, box, continuation) = makeEndableStream()

        box.report(flags: [
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated),
            FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs),
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved),
            FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)
        ])
        continuation.finish()

        let events = await everything(in: stream)
        #expect(events.count == 1)
        #expect(events.first?.disruptions == [.eventsDropped, .rootChanged])
    }

    /// FSEvents can call back after the consumer has gone. A yield into a
    /// finished stream reports that it was not taken, and the merging loop
    /// must read that as the end rather than as a reason to try again.
    @Test("A change reported after the watch has ended goes nowhere, and does not spin")
    func reportAfterTheEnd() async {
        let (stream, box, continuation) = makeEndableStream()
        continuation.finish()

        box.report(flags: [FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)])

        #expect(await everything(in: stream).isEmpty)
    }
}
