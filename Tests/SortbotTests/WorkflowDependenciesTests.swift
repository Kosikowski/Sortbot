import Foundation
import Testing
import TidyDomain
import TidyPersistence
import TidyUI
@testable import Sortbot

/// A directory of its own, removed afterwards.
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

@Suite("The state store, as the workflow writes to it")
struct StateStoreWorkflowSeamTests {
    @Test("A file never to be moved is on the ignore list after a relaunch, once however often it is added")
    func ignoredPathPersists() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)

        try await store.addIgnoredPath("Taxes/2025 return.pdf")
        try await store.addIgnoredPath("Taxes/2025 return.pdf")

        let reopened = try AppStateStore(directory: scratch.url)
        #expect(await reopened.currentState().exclusions.ignoredRelativePaths == ["Taxes/2025 return.pdf"])
    }

    @Test("Opening a folder stamps it as used, which puts it first")
    func markUsedReorders() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let older = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Downloads"), bookmark: Data(), now: Date(timeIntervalSince1970: 1)
        )
        _ = try await store.remember(
            url: URL(fileURLWithPath: "/Users/tester/Desktop"), bookmark: Data(), now: Date(timeIntervalSince1970: 2)
        )

        try await store.markUsed(id: older.id, now: Date(timeIntervalSince1970: 3))

        let recent = try await AppStateStore(directory: scratch.url).currentState().recentFolders
        #expect(recent.map(\.id).first == older.id)
        #expect(recent.first?.lastUsedAt == Date(timeIntervalSince1970: 3))
    }

    @Test("Stamping a folder the app has forgotten changes nothing")
    func markUsedOnAForgottenFolder() async throws {
        let scratch = try Scratch()
        let store = try AppStateStore(directory: scratch.url)
        let before = await store.currentState().folders

        try await store.markUsed(id: FolderID(), now: Date(timeIntervalSince1970: 3))

        #expect(await store.currentState().folders == before)
    }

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

@Suite("SecurityScopedBookmarks — a folder handed over becomes a grant")
struct SecurityScopedBookmarksTests {
    @Test("A folder keeps its identity when renamed, and two folders never share one", arguments: [
        FolderOrigin.drop, .fileImporter, .finder,
    ])
    func identitySurvivesARename(origin: FolderOrigin) throws {
        let scratch = try Scratch()
        let manager = FileManager()
        let first = scratch.url.appending(path: "Projects", directoryHint: .isDirectory)
        let second = scratch.url.appending(path: "Receipts", directoryHint: .isDirectory)
        try manager.createDirectory(at: first, withIntermediateDirectories: false)
        try manager.createDirectory(at: second, withIntermediateDirectories: false)
        let bookmarks = SecurityScopedBookmarks()

        let before = try #require(bookmarks.identity(of: first, origin: origin))
        let renamed = scratch.url.appending(path: "Old Projects", directoryHint: .isDirectory)
        try manager.moveItem(at: first, to: renamed)

        #expect(bookmarks.identity(of: renamed, origin: origin) == before)
        #expect(bookmarks.identity(of: second, origin: origin) != before)
    }

    @Test("A folder is a folder, and so is a link to one; a file, a link to one and a package are not")
    func whatCountsAsAFolder() throws {
        let scratch = try Scratch()
        let manager = FileManager()
        let folder = scratch.url.appending(path: "Dropbox", directoryHint: .isDirectory)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = scratch.url.appending(path: "notes.txt", directoryHint: .notDirectory)
        try Data("x".utf8).write(to: file)
        let package = scratch.url.appending(path: "Thing.app", directoryHint: .isDirectory)
        try manager.createDirectory(at: package, withIntermediateDirectories: false)
        let folderLink = scratch.url.appending(path: "Dropbox link", directoryHint: .notDirectory)
        try manager.createSymbolicLink(at: folderLink, withDestinationURL: folder)
        let fileLink = scratch.url.appending(path: "notes link", directoryHint: .notDirectory)
        try manager.createSymbolicLink(at: fileLink, withDestinationURL: file)
        let bookmarks = SecurityScopedBookmarks()

        #expect(bookmarks.isFolder(folder, origin: .drop))
        #expect(bookmarks.isFolder(folderLink, origin: .drop))
        #expect(!bookmarks.isFolder(file, origin: .drop))
        #expect(!bookmarks.isFolder(fileLink, origin: .drop))
        #expect(!bookmarks.isFolder(package, origin: .finder))
        // Nothing could be read: the scan says what is wrong, not this.
        #expect(bookmarks.isFolder(scratch.url.appending(path: "Gone"), origin: .fileImporter))
    }

    @Test("A folder that is not there has no identity")
    func missingFolderHasNoIdentity() throws {
        let scratch = try Scratch()
        let missing = scratch.url.appending(path: "Gone", directoryHint: .isDirectory)

        #expect(SecurityScopedBookmarks().identity(of: missing, origin: .fileImporter) == nil)
    }

    @Test("A folder the app can reach is kept as a bookmark that finds it again after a rename")
    func bookmarkFollowsTheFolder() async throws {
        let scratch = try Scratch()
        let folder = scratch.url.appending(path: "Invoices", directoryHint: .isDirectory)
        try FileManager().createDirectory(at: folder, withIntermediateDirectories: false)

        let bookmark = try await SecurityScopedBookmarks().makeBookmark(for: folder, origin: .fileImporter)
        let renamed = scratch.url.appending(path: "Paid Invoices", directoryHint: .isDirectory)
        try FileManager().moveItem(at: folder, to: renamed)

        var isStale = false
        let resolved = try URL(
            resolvingBookmarkData: bookmark,
            options: .withSecurityScope,
            bookmarkDataIsStale: &isStale
        )
        #expect(resolved.resolvingSymlinksInPath().path == renamed.resolvingSymlinksInPath().path)
    }

    @Test("A folder that is not there cannot be kept")
    func missingFolderIsRefused() async throws {
        let scratch = try Scratch()
        let missing = scratch.url.appending(path: "Gone", directoryHint: .isDirectory)

        await #expect(throws: (any Error).self) {
            try await SecurityScopedBookmarks().makeBookmark(for: missing, origin: .fileImporter)
        }
    }
}
