import Foundation
import Synchronization
import Testing
import TidyDomain
import TidyPersistence
@testable import Sortbot

/// Resolving a grant is what notices a folder renamed or reachable again; the
/// store says so, so the menu bar, the reminders and the watch catch up.
@Suite("ReportingGrantStore")
struct ReportingGrantStoreTests {
    private final class Reports: Sendable {
        private let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
        func add() { count.withLock { $0 += 1 } }
    }

    private func store() throws -> (AppStateStore, URL) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "ReportingGrantStore-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (try AppStateStore(directory: directory), directory)
    }

    @Test("A folder found under a new name is reported, and remembered there")
    func renameIsReported() async throws {
        let (state, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = try await state.remember(url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: Date())
        let reports = Reports()
        let grants = ReportingGrantStore(store: state) { reports.add() }

        try await grants.markResolved(id: folder.id, at: "/Users/tester/Inbox")

        #expect(reports.value == 1)
        #expect(await state.currentState().folders.first?.displayName == "Inbox")
    }

    @Test("A folder that opens again after being unreachable is reported")
    func reachableAgainIsReported() async throws {
        let (state, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = try await state.remember(url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: Date())
        try await state.markAccessLost(id: folder.id)
        let reports = Reports()
        let grants = ReportingGrantStore(store: state) { reports.add() }

        try await grants.markResolved(id: folder.id, at: "/Users/tester/Downloads")

        #expect(reports.value == 1)
        #expect(await state.currentState().folders.first?.hasLostAccess == false)
    }

    @Test("A resolve that changes nothing says nothing, so every preview is not a catch-up")
    func unchangedIsSilent() async throws {
        let (state, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = try await state.remember(url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: Date())
        let reports = Reports()
        let grants = ReportingGrantStore(store: state) { reports.add() }

        try await grants.markResolved(id: folder.id, at: "/Users/tester/Downloads")
        try await grants.markResolved(id: FolderID(), at: "/Users/tester/Elsewhere")

        #expect(reports.value == 0)
    }

    @Test("Grants are read and written through to the store")
    func passesThrough() async throws {
        let (state, directory) = try store()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = try await state.remember(url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data("old".utf8), now: Date())
        let grants = ReportingGrantStore(store: state) {}

        try await grants.setBookmark(Data("new".utf8), for: folder.id)

        #expect(await grants.bookmark(for: folder.id) == Data("new".utf8))
        #expect(await state.bookmark(for: folder.id) == Data("new".utf8))
    }
}
