import Foundation
import Testing
import TidyPersistence
@testable import Sortbot

private struct Scratch: ~Copyable {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "WorkflowDependencies-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager().createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager().removeItem(at: url)
    }
}

@Suite("The state store, as the StoreKit panel writes to it")
struct FreeTidyStandInTests {
    #if DEBUG
    @Test("Stand-ins for used tidies add to the count; none asked for adds none")
    func standInTidies() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)

        try await store.useFreeTidies(0)
        #expect(await store.freeTidiesUsed().isEmpty)

        try await store.useFreeTidies(2)
        try await store.useFreeTidies(1)
        #expect(await store.freeTidiesUsed().count == 3)

        try await store.forgetFreeTidies()
        #expect(await store.freeTidiesUsed().isEmpty)
    }
    #endif
}
