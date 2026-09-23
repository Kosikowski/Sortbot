import Foundation
import Synchronization
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

// MARK: Doubles

/// The system calls, scripted and recorded. A real security-scoped bookmark can
/// be neither minted nor resolved outside the sandbox, which is what this seam
/// exists for.
private final class BookmarkBackendSpy: BookmarkBackend {
    enum Call: Equatable {
        case resolve(Data)
        case start(URL)
        case stop(URL)
        case mint(URL)
    }

    private struct State {
        var calls: [Call] = []
    }

    private let state = Mutex(State())
    /// What each blob resolves to, and whether macOS calls it stale. A blob
    /// with no answer here does not resolve at all.
    private let answers: [Data: ResolvedBookmark]
    /// URLs the system refuses to open a scope for.
    private let refuses: Set<URL>
    private let mintFails: Bool

    init(
        answers: [Data: ResolvedBookmark],
        refuses: Set<URL> = [],
        mintFails: Bool = false
    ) {
        self.answers = answers
        self.refuses = refuses
        self.mintFails = mintFails
    }

    var calls: [Call] { state.withLock { $0.calls } }

    func resolve(_ data: Data) throws -> ResolvedBookmark {
        state.withLock { $0.calls.append(.resolve(data)) }
        guard let answer = answers[data] else { throw TestFailure.scripted }
        return answer
    }

    func startAccess(to url: URL) -> Bool {
        state.withLock { $0.calls.append(.start(url)) }
        return !refuses.contains(url)
    }

    func stopAccess(to url: URL) {
        state.withLock { $0.calls.append(.stop(url)) }
    }

    func makeBookmark(for url: URL) throws -> Data {
        state.withLock { $0.calls.append(.mint(url)) }
        if mintFails { throw TestFailure.scripted }
        return Data("fresh:\(url.path)".utf8)
    }
}

private final class BookmarkStoreSpy: BookmarkStoring {
    private struct State {
        var bookmarks: [FolderID: Data]
        var stored: [(data: Data, id: FolderID)] = []
        var resolvedAt: [(id: FolderID, path: String)] = []
    }

    private let state: Mutex<State>
    private let setBookmarkFails: Bool
    private let markResolvedFails: Bool

    init(
        bookmarks: [FolderID: Data],
        setBookmarkFails: Bool = false,
        markResolvedFails: Bool = false
    ) {
        state = Mutex(State(bookmarks: bookmarks))
        self.setBookmarkFails = setBookmarkFails
        self.markResolvedFails = markResolvedFails
    }

    var stored: [(data: Data, id: FolderID)] { state.withLock { $0.stored } }
    var resolvedAt: [(id: FolderID, path: String)] { state.withLock { $0.resolvedAt } }

    func bookmark(for id: FolderID) async -> Data? {
        state.withLock { $0.bookmarks[id] }
    }

    func setBookmark(_ data: Data, for id: FolderID) async throws {
        state.withLock { $0.stored.append((data, id)) }
        if setBookmarkFails { throw TestFailure.scripted }
    }

    func markResolved(id: FolderID, at path: String) async throws {
        state.withLock { $0.resolvedAt.append((id, path)) }
        if markResolvedFails { throw TestFailure.scripted }
    }
}

private enum TestFailure: Error {
    case scripted
}

private enum Sample {
    static let downloadsBlob = Data("downloads".utf8)
    static let desktopBlob = Data("desktop".utf8)
    static let downloadsURL = URL(filePath: "/Users/tester/Downloads", directoryHint: .isDirectory)
    static let desktopURL = URL(filePath: "/Users/tester/Desktop", directoryHint: .isDirectory)

    static func folder(_ url: URL, id: FolderID = FolderID()) -> FolderReference {
        FolderReference(id: id, url: url)
    }
}

// MARK: Tests

@Suite("SecurityScopedFolderAccess")
struct SecurityScopedFolderAccessTests {
    @Test("Every grant is opened once and closed again")
    func opensAndClosesEachGrant() async throws {
        let downloads = Sample.folder(Sample.downloadsURL)
        let desktop = Sample.folder(Sample.desktopURL)
        let bookmarks = BookmarkBackendSpy(answers: [
            Sample.downloadsBlob: ResolvedBookmark(url: Sample.downloadsURL, isStale: false),
            Sample.desktopBlob: ResolvedBookmark(url: Sample.desktopURL, isStale: false)
        ])
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [
                downloads.id: Sample.downloadsBlob,
                desktop.id: Sample.desktopBlob
            ]),
            bookmarks: bookmarks
        )

        let urls = try await access.withAccess(to: [downloads, desktop]) { $0 }

        #expect(urls == [downloads.id: Sample.downloadsURL, desktop.id: Sample.desktopURL])
        // Both scopes were open while the work ran, and neither outlived it.
        #expect(bookmarks.calls.suffix(2) == [.stop(Sample.downloadsURL), .stop(Sample.desktopURL)])
    }

    @Test("A folder listed twice is opened once")
    func duplicateFoldersAreOpenedOnce() async throws {
        let downloads = Sample.folder(Sample.downloadsURL)
        let bookmarks = BookmarkBackendSpy(
            answers: [Sample.downloadsBlob: ResolvedBookmark(url: Sample.downloadsURL, isStale: false)]
        )
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [downloads.id: Sample.downloadsBlob]),
            bookmarks: bookmarks
        )

        // A tidy that files in place names the same folder as source and
        // destination; opening its scope twice would be one closer to the cap
        // for nothing.
        _ = try await access.withAccess(to: [downloads, downloads]) { $0 }

        #expect(bookmarks.calls.filter { $0 == .start(Sample.downloadsURL) }.count == 1)
    }

    @Test("A folder with no bookmark is refused before anything is opened")
    func noBookmarkIsRefused() async {
        let folder = Sample.folder(Sample.downloadsURL)
        let bookmarks = BookmarkBackendSpy(answers: [:])
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [:]),
            bookmarks: bookmarks
        )

        await #expect(throws: FolderAccessError.notGranted(folder.id)) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
        #expect(bookmarks.calls.isEmpty)
    }

    @Test("A bookmark that no longer resolves is a lost grant")
    func anUnresolvableBookmarkIsLost() async {
        let folder = Sample.folder(Sample.downloadsURL)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: Sample.downloadsBlob]),
            bookmarks: BookmarkBackendSpy(answers: [:])
        )

        await #expect(throws: FolderAccessError.accessLost(folder.id)) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
    }

    @Test("A scope the system refuses is a lost grant, and what was open is closed")
    func aRefusedScopeIsLost() async {
        let downloads = Sample.folder(Sample.downloadsURL)
        let desktop = Sample.folder(Sample.desktopURL)
        let bookmarks = BookmarkBackendSpy(
            answers: [
                Sample.downloadsBlob: ResolvedBookmark(url: Sample.downloadsURL, isStale: false),
                Sample.desktopBlob: ResolvedBookmark(url: Sample.desktopURL, isStale: false)
            ],
            refuses: [Sample.desktopURL]
        )
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [
                downloads.id: Sample.downloadsBlob,
                desktop.id: Sample.desktopBlob
            ]),
            bookmarks: bookmarks
        )

        await #expect(throws: FolderAccessError.accessLost(desktop.id)) {
            _ = try await access.withAccess(to: [downloads, desktop]) { $0 }
        }
        // The one that did open is not left open because a later one did not.
        #expect(bookmarks.calls.last == .stop(Sample.downloadsURL))
    }

    @Test("A scope is closed even when the work throws")
    func failingWorkStillClosesTheScope() async {
        let folder = Sample.folder(Sample.downloadsURL)
        let bookmarks = BookmarkBackendSpy(
            answers: [Sample.downloadsBlob: ResolvedBookmark(url: Sample.downloadsURL, isStale: false)]
        )
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: Sample.downloadsBlob]),
            bookmarks: bookmarks
        )

        await #expect(throws: TestFailure.self) {
            try await access.withAccess(to: [folder]) { _ in throw TestFailure.scripted }
        }
        #expect(bookmarks.calls.last == .stop(Sample.downloadsURL))
    }

    @Test("A stale bookmark is minted again inside the open scope, and written back")
    func aStaleBookmarkIsRefreshed() async throws {
        let folder = Sample.folder(Sample.downloadsURL)
        let bookmarks = BookmarkBackendSpy(
            answers: [Sample.downloadsBlob: ResolvedBookmark(url: Sample.downloadsURL, isStale: true)]
        )
        let store = BookmarkStoreSpy(bookmarks: [folder.id: Sample.downloadsBlob])
        let access = SecurityScopedFolderAccess(store: store, bookmarks: bookmarks)

        _ = try await access.withAccess(to: [folder]) { $0 }

        // Minting outside the scope is the one way it cannot work.
        #expect(bookmarks.calls == [
            .resolve(Sample.downloadsBlob),
            .start(Sample.downloadsURL),
            .mint(Sample.downloadsURL),
            .stop(Sample.downloadsURL)
        ])
        #expect(store.stored.map(\.data) == [Data("fresh:\(Sample.downloadsURL.path)".utf8)])
    }

    @Test("A stale bookmark that cannot be minted again leaves the old one, and still opens")
    func aFailedRefreshDoesNotStopTheFolderOpening() async throws {
        let folder = Sample.folder(Sample.downloadsURL)
        let store = BookmarkStoreSpy(bookmarks: [folder.id: Sample.downloadsBlob])
        let access = SecurityScopedFolderAccess(
            store: store,
            bookmarks: BookmarkBackendSpy(
                answers: [Sample.downloadsBlob: ResolvedBookmark(url: Sample.downloadsURL, isStale: true)],
                mintFails: true
            )
        )

        let urls = try await access.withAccess(to: [folder]) { $0 }

        // The grant is open and the folder readable; the blob stands for
        // another try rather than the operation being refused over it.
        #expect(urls[folder.id] == Sample.downloadsURL)
        #expect(store.stored.isEmpty)
    }

    @Test("A refreshed bookmark that cannot be written fails the operation")
    func anUnwritableRefreshFailsTheOperation() async {
        let folder = Sample.folder(Sample.downloadsURL)
        let bookmarks = BookmarkBackendSpy(
            answers: [Sample.downloadsBlob: ResolvedBookmark(url: Sample.downloadsURL, isStale: true)]
        )
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: Sample.downloadsBlob], setBookmarkFails: true),
            bookmarks: bookmarks
        )

        // Going on would leave on record the blob macOS has said to replace.
        await #expect(throws: TestFailure.self) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
        #expect(bookmarks.calls.last == .stop(Sample.downloadsURL))
    }

    @Test("Every resolve tells the store where the folder is now")
    func everyResolveIsRecorded() async throws {
        let folder = Sample.folder(URL(filePath: "/Users/tester/Downloads", directoryHint: .isDirectory))
        let renamed = URL(filePath: "/Users/tester/Inbox", directoryHint: .isDirectory)
        let store = BookmarkStoreSpy(bookmarks: [folder.id: Sample.downloadsBlob])
        let access = SecurityScopedFolderAccess(
            store: store,
            // Not stale: macOS does not promise to say so for a rename, which
            // is why where it resolved is said every time.
            bookmarks: BookmarkBackendSpy(
                answers: [Sample.downloadsBlob: ResolvedBookmark(url: renamed, isStale: false)]
            )
        )

        _ = try await access.withAccess(to: [folder]) { $0 }

        #expect(store.resolvedAt.count == 1)
        #expect(store.resolvedAt.first?.id == folder.id)
        #expect(store.resolvedAt.first?.path == renamed.standardizedFileURL.path)
        #expect(store.stored.isEmpty)
    }

    @Test("Bookkeeping that cannot be written does not cost the user the operation")
    func anUnwritableNoteIsAbsorbed() async throws {
        let folder = Sample.folder(Sample.downloadsURL)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: Sample.downloadsBlob], markResolvedFails: true),
            bookmarks: BookmarkBackendSpy(
                answers: [Sample.downloadsBlob: ResolvedBookmark(url: Sample.downloadsURL, isStale: false)]
            )
        )

        // The folder is open. Refusing to read it because a flag could not be
        // cleared would be the tail wagging the dog.
        let urls = try await access.withAccess(to: [folder]) { $0 }

        #expect(urls[folder.id] == Sample.downloadsURL)
    }
}

@Suite("BookmarkFactory")
struct BookmarkFactoryTests {
    @Test("A mint opens the scope it needs, and closes it again")
    func closesAScopeItOpened() {
        let opened = Mutex(0)
        let closed = Mutex(0)

        let data = BookmarkFactory.mintingInsideScope(
            start: { opened.withLock { $0 += 1 }; return true },
            stop: { closed.withLock { $0 += 1 } },
            mint: { Data("minted".utf8) }
        )

        #expect(data == Data("minted".utf8))
        #expect(opened.withLock { $0 } == 1)
        #expect(closed.withLock { $0 } == 1)
    }

    @Test("A scope that was already open is left exactly as it was found")
    func leavesAnOpenScopeAlone() {
        let closed = Mutex(0)

        // A dropped URL arrives open, answers false, and is balanced by
        // whoever took the drop. Closing it here would take that scope away
        // from the caller mid-operation.
        _ = BookmarkFactory.mintingInsideScope(
            start: { false },
            stop: { closed.withLock { $0 += 1 } },
            mint: { Data() }
        )

        #expect(closed.withLock { $0 } == 0)
    }

    @Test("A mint that fails still closes the scope it opened")
    func closesTheScopeOnFailure() {
        let closed = Mutex(0)

        #expect(throws: TestFailure.self) {
            _ = try BookmarkFactory.mintingInsideScope(
                start: { true },
                stop: { closed.withLock { $0 += 1 } },
                mint: { throw TestFailure.scripted }
            )
        }

        #expect(closed.withLock { $0 } == 1)
    }
}
