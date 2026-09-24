import Bookmarks
import BookmarksTesting
import Foundation
import Testing
@testable import TidyFileSystem

@Suite("FolderGrants — a mint nobody waits for")
struct FolderGrantsCancellationTests {
    @Test("A mint cancelled part-way is a cancellation, not a folder that could not be kept")
    func cancelledMintIsCancellation() async throws {
        let engine = FakeBookmarkEngine()
        engine.addItem(at: "/Users/tester/Downloads")
        let service = BookmarkService(engine: engine, timeout: BookmarkService.defaultTimeout)
        let gate = engine.holdCreation(of: "/Users/tester/Downloads")
        let grant = engine.grant("/Users/tester/Downloads", origin: .finderOpen)

        let task = Task { try await FolderGrants(service: service).makeBookmark(for: grant) }
        await gate.waitUntilReached()
        task.cancel()

        // Not "not kept" or "unreachable": the person moved on, and there is
        // nothing to tell them.
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        gate.open()
    }
}
