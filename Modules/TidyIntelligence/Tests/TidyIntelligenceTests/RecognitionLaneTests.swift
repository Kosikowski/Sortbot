import Foundation
import Testing
@testable import TidyIntelligence

@Suite("Taking turns at reading pictures")
struct RecognitionLaneTests {
    private actor Tally {
        private(set) var inside = 0
        private(set) var most = 0
        private(set) var finished = 0

        func arrive() {
            inside += 1
            most = max(most, inside)
        }

        func depart() {
            inside -= 1
            finished += 1
        }
    }

    @Test("Only one reader holds the lane at a time, and every reader gets a turn")
    func oneAtATime() async {
        let lane = RecognitionLane()
        let tally = Tally()

        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 50 {
                group.addTask {
                    await lane.enter()
                    await tally.arrive()
                    await Task.yield()
                    await tally.depart()
                    await lane.leave()
                }
            }
        }

        #expect(await tally.most == 1)
        #expect(await tally.finished == 50)
        #expect(await lane.queued == 0)
    }

    /// A folder closed while its picture waited cancels the reader; it still
    /// wakes into the lane and hands it on, or every reader after it would
    /// wait for ever.
    @Test("A reader cancelled while it waits still hands the lane on", .timeLimit(.minutes(1)))
    func cancelledWaiterPassesTheLaneOn() async {
        let lane = RecognitionLane()
        await lane.enter()

        let cancelled = Task {
            await lane.enter()
            let wasCancelled = Task.isCancelled
            await lane.leave()
            return wasCancelled
        }
        while await lane.queued < 1 { await Task.yield() }
        cancelled.cancel()
        let next = Task {
            await lane.enter()
            await lane.leave()
        }
        while await lane.queued < 2 { await Task.yield() }

        await lane.leave()

        #expect(await cancelled.value)
        await next.value
        #expect(await lane.queued == 0)
    }

    /// The lane is free again once the last reader leaves: the next to come
    /// does not wait for anyone.
    @Test("The last reader to leave frees the lane")
    func lastLeaverFreesTheLane() async {
        let lane = RecognitionLane()

        await lane.enter()
        await lane.leave()
        await lane.enter()

        #expect(await lane.queued == 0)
        await lane.leave()
    }
}

@Suite("Reading many pictures at once")
struct ConcurrentRecognitionTests {
    private func receipt() throws -> (URL, URL) {
        let directory = URL.temporaryDirectory.appending(path: "burst-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "receipt.png")
        try PageFixture.writePNG(try PageFixture.a4Page(lines: ["INVOICE 2026"], dpi: 100), to: url)
        return (directory, url)
    }

    /// Vision's recogniser swaps a process-wide cache without a lock: a dozen
    /// pictures read at once crashed the test process about one run in ten,
    /// and this burst of sixteen six runs in thirty, before the lane.
    @Test("Pictures read at the same time are all read, and nothing crashes", .touchesOnDeviceAI)
    func readsManyPicturesAtOnce() async throws {
        let (directory, url) = try receipt()
        defer { try? FileManager.default.removeItem(at: directory) }
        let extractor = VisionTextExtractor()

        let texts = await withTaskGroup(of: String?.self) { group in
            for _ in 0 ..< 16 {
                group.addTask { await extractor.extractText(from: url, limit: 1_000) }
            }
            return await group.reduce(into: [String?]()) { $0.append($1) }
        }

        #expect(texts.count == 16)
        #expect(texts.allSatisfy { $0?.contains("INVOICE") == true })
    }

    /// A folder closed while its pictures waited their turn: they are not
    /// read when it comes.
    @Test("A picture whose reading was cancelled before its turn is not read", .touchesOnDeviceAI)
    func cancelledBeforeItsTurn() async throws {
        let (directory, url) = try receipt()
        defer { try? FileManager.default.removeItem(at: directory) }
        let extractor = VisionTextExtractor()

        let text = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await extractor.extractText(from: url, limit: 1_000)
        }.value

        // The shared lane is not checked empty: the other suites reading
        // pictures take turns on it at the same time.
        #expect(text == nil)
    }
}
