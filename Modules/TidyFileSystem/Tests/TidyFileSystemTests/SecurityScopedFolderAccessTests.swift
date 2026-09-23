import Bookmarks
import BookmarksTesting
import Foundation
import Synchronization
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

// MARK: Doubles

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

/// A sandboxed Mac in memory: folders, grants and every start and stop counted.
private struct Sandbox {
    static let downloads = "/Users/tester/Downloads"
    static let desktop = "/Users/tester/Desktop"

    static let external = "/Volumes/External/Photos"

    let engine = FakeBookmarkEngine()
    var timeout: Duration? = BookmarkService.defaultTimeout
    var service: BookmarkService { BookmarkService(engine: engine, timeout: timeout) }

    init() {
        engine.addItem(at: Self.downloads)
        engine.addItem(at: Self.desktop)
        engine.mountVolume(at: "/Volumes/External")
        engine.addItem(at: Self.external)
    }

    /// A bookmark minted the way the app mints one from the file importer.
    func bookmark(_ path: String) async throws -> Data {
        try await FolderGrants(service: service).makeBookmark(for: engine.grant(path, origin: .fileImporter))
    }

    func folder(_ path: String) -> FolderReference {
        FolderReference(id: FolderID(), url: URL(filePath: path, directoryHint: .isDirectory))
    }
}

// MARK: Tests

@Suite("SecurityScopedFolderAccess")
struct SecurityScopedFolderAccessTests {
    @Test("Every grant is open while the work runs, and closed again after")
    func opensAndClosesEachGrant() async throws {
        let sandbox = Sandbox()
        let downloads = sandbox.folder(Sandbox.downloads)
        let desktop = sandbox.folder(Sandbox.desktop)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [
                downloads.id: try await sandbox.bookmark(Sandbox.downloads),
                desktop.id: try await sandbox.bookmark(Sandbox.desktop)
            ]),
            service: sandbox.service
        )

        let (paths, openDuringWork) = try await access.withAccess(to: [downloads, desktop]) { urls in
            (
                urls.mapValues { $0.path(percentEncoded: false) },
                sandbox.engine.isAccessing(Sandbox.downloads) && sandbox.engine.isAccessing(Sandbox.desktop)
            )
        }

        #expect(paths[downloads.id]?.hasPrefix(Sandbox.downloads) == true)
        #expect(paths[desktop.id]?.hasPrefix(Sandbox.desktop) == true)
        #expect(openDuringWork)
        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }

    @Test("A folder listed twice is opened once")
    func duplicateFoldersAreOpenedOnce() async throws {
        let sandbox = Sandbox()
        let downloads = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [downloads.id: try await sandbox.bookmark(Sandbox.downloads)]),
            service: sandbox.service
        )
        let resolutionsBefore = sandbox.engine.calls.resolutions

        // A tidy that files in place names the same folder as source and
        // destination; opening its scope twice would be one closer to the cap
        // for nothing.
        _ = try await access.withAccess(to: [downloads, downloads]) { $0 }

        #expect(sandbox.engine.calls.resolutions - resolutionsBefore == 1)
        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }

    @Test("Stored bookmarks are resolved as security-scoped, and may mount their volume")
    func resolvesTheWayBookmarksWereAlwaysResolved() async throws {
        let sandbox = Sandbox()
        let downloads = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [downloads.id: try await sandbox.bookmark(Sandbox.downloads)]),
            service: sandbox.service
        )

        _ = try await access.withAccess(to: [downloads]) { $0 }

        // The bytes in state.json were minted with a security scope; resolving
        // them as anything else would lose every grant on the first launch.
        let options = try #require(sandbox.engine.resolutionRequests.last?.options)
        #expect(options.contains(.withSecurityScope))
        #expect(options.contains(.withoutUI))
        #expect(!options.contains(.withoutMounting))
    }

    @Test("A folder with no bookmark is refused before anything is opened")
    func noBookmarkIsRefused() async {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(store: BookmarkStoreSpy(bookmarks: [:]), service: sandbox.service)

        await #expect(throws: FolderAccessError.notGranted(folder.id)) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
        #expect(sandbox.engine.calls.resolutions == 0)
        #expect(sandbox.engine.calls.starts == 0)
    }

    @Test("A bookmark that no longer resolves is a lost grant")
    func anUnresolvableBookmarkIsLost() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.downloads)]),
            service: sandbox.service
        )
        sandbox.engine.removeItem(at: Sandbox.downloads)

        await #expect(throws: FolderAccessError.accessLost(folder.id)) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
    }

    @Test("A folder whose disk is not connected is out of reach, not lost")
    func anUnmountedVolumeIsUnreachable() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.external)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.external)]),
            service: sandbox.service
        )
        // Unplugged, rather than merely unmounted: resolving may mount a
        // volume, and there is none to mount.
        sandbox.engine.unmountVolume(at: "/Volumes/External")
        sandbox.engine.failResolution(of: Sandbox.external, with: FakeErrors.noSuchFile)

        // Plugging the disk back in is all it takes; a re-grant is not.
        await #expect(throws: FolderAccessError.unreachable(folder.id)) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
    }

    @Test("A volume that does not answer in time is out of reach, not lost")
    func aTimeoutIsUnreachable() async throws {
        var sandbox = Sandbox()
        sandbox.timeout = .milliseconds(50)
        let folder = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.downloads)]),
            service: sandbox.service
        )
        let gate = sandbox.engine.holdResolution(of: Sandbox.downloads)

        await #expect(throws: FolderAccessError.unreachable(folder.id)) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
        gate.open()
    }

    @Test("A blob that is not a bookmark at all is a lost grant")
    func aDamagedBlobIsLost() async {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: Data("not a bookmark".utf8)]),
            service: sandbox.service
        )

        await #expect(throws: FolderAccessError.accessLost(folder.id)) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
    }

    @Test("A scope the system refuses is a lost grant, and what was open is closed")
    func aRefusedScopeIsLost() async throws {
        let sandbox = Sandbox()
        let downloads = sandbox.folder(Sandbox.downloads)
        let desktop = sandbox.folder(Sandbox.desktop)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [
                downloads.id: try await sandbox.bookmark(Sandbox.downloads),
                desktop.id: try await sandbox.bookmark(Sandbox.desktop)
            ]),
            service: sandbox.service
        )
        sandbox.engine.refuseAccess(to: Sandbox.desktop)

        await #expect(throws: FolderAccessError.accessLost(desktop.id)) {
            _ = try await access.withAccess(to: [downloads, desktop]) { $0 }
        }
        // The one that did open is not left open because a later one did not.
        #expect(!sandbox.engine.isAccessing(Sandbox.downloads))
        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }

    @Test("A scope is closed even when the work throws")
    func failingWorkStillClosesTheScope() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.downloads)]),
            service: sandbox.service
        )

        await #expect(throws: TestFailure.self) {
            try await access.withAccess(to: [folder]) { _ in throw TestFailure.scripted }
        }
        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }

    @Test("A stale bookmark is minted again inside the scope, and written back")
    func aStaleBookmarkIsRefreshed() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let blob = try await sandbox.bookmark(Sandbox.downloads)
        let store = BookmarkStoreSpy(bookmarks: [folder.id: blob])
        let access = SecurityScopedFolderAccess(store: store, service: sandbox.service)
        sandbox.engine.reportStale(Sandbox.downloads)
        let creationsBefore = sandbox.engine.calls.creations

        _ = try await access.withAccess(to: [folder]) { $0 }

        // The fake engine refuses to mint outside a scope, as the sandbox does,
        // so a fresh blob on record is proof it was minted inside one.
        #expect(sandbox.engine.calls.creations - creationsBefore == 1)
        #expect(store.stored.count == 1)
        #expect(store.stored.first?.id == folder.id)
        #expect(store.stored.first?.data != blob)
        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }

    @Test("A stale bookmark that cannot be minted again leaves the old one, and still opens")
    func aFailedRefreshDoesNotStopTheFolderOpening() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let store = BookmarkStoreSpy(bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.downloads)])
        let access = SecurityScopedFolderAccess(store: store, service: sandbox.service)
        sandbox.engine.reportStale(Sandbox.downloads)
        sandbox.engine.failCreation(of: Sandbox.downloads, with: FakeErrors.unexpected)

        let urls = try await access.withAccess(to: [folder]) { $0 }

        // The grant is open and the folder readable; the blob stands for
        // another try rather than the operation being refused over it.
        #expect(urls[folder.id] != nil)
        #expect(store.stored.isEmpty)
    }

    @Test("A refreshed bookmark that cannot be written fails the operation")
    func anUnwritableRefreshFailsTheOperation() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(
                bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.downloads)],
                setBookmarkFails: true
            ),
            service: sandbox.service
        )
        sandbox.engine.reportStale(Sandbox.downloads)

        // Going on would leave on record the blob macOS has said to replace.
        await #expect(throws: TestFailure.self) {
            _ = try await access.withAccess(to: [folder]) { $0 }
        }
        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }

    @Test("Every resolve tells the store where the folder is now")
    func everyResolveIsRecorded() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let store = BookmarkStoreSpy(bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.downloads)])
        let access = SecurityScopedFolderAccess(store: store, service: sandbox.service)
        let renamed = "/Users/tester/Inbox"
        sandbox.engine.moveItem(from: Sandbox.downloads, to: renamed)

        _ = try await access.withAccess(to: [folder]) { $0 }

        #expect(store.resolvedAt.count == 1)
        #expect(store.resolvedAt.first?.id == folder.id)
        #expect(store.resolvedAt.first?.path == renamed)
    }

    @Test("Bookkeeping that cannot be written does not cost the user the operation")
    func anUnwritableNoteIsAbsorbed() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(
                bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.downloads)],
                markResolvedFails: true
            ),
            service: sandbox.service
        )

        // The folder is open. Refusing to read it because a flag could not be
        // cleared would be the tail wagging the dog.
        let urls = try await access.withAccess(to: [folder]) { $0 }

        #expect(urls[folder.id] != nil)
    }

    @Test("A resolve nobody waits for any more is cancelled, not a lost grant")
    func cancellationIsNotALostGrant() async throws {
        let sandbox = Sandbox()
        let folder = sandbox.folder(Sandbox.downloads)
        let access = SecurityScopedFolderAccess(
            store: BookmarkStoreSpy(bookmarks: [folder.id: try await sandbox.bookmark(Sandbox.downloads)]),
            service: sandbox.service
        )
        let gate = sandbox.engine.holdResolution(of: Sandbox.downloads)

        let task = Task { try await access.withAccess(to: [folder]) { $0 } }
        await gate.waitUntilReached()
        task.cancel()

        // Flagging the folder as lost here would ask the user to grant again a
        // folder that is fine, because they opened another one meanwhile.
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        gate.open()
    }
}

@Suite("FolderGrants")
struct FolderGrantsTests {
    @Test(
        "Minting balances the grant, whichever way it arrived",
        arguments: [Grant.Origin.fileImporter, .swiftUIDrop, .finderOpen, .openPanel]
    )
    func mintingBalancesTheGrant(origin: Grant.Origin) async throws {
        let sandbox = Sandbox()

        let data = try await FolderGrants(service: sandbox.service)
            .makeBookmark(for: sandbox.engine.grant(Sandbox.downloads, origin: origin))

        #expect(!data.isEmpty)
        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }

    @Test("A folder is minted as a security-scoped, read-write bookmark")
    func mintsTheKindStateJSONHolds() async throws {
        let sandbox = Sandbox()

        _ = try await sandbox.bookmark(Sandbox.downloads)

        #expect(sandbox.engine.creationRequests.last?.options == [.withSecurityScope])
    }

    @Test("A grant whose mint fails is still given back")
    func aFailedMintStillBalances() async {
        let sandbox = Sandbox()
        sandbox.engine.failCreation(of: Sandbox.downloads, with: FakeErrors.unexpected)
        let grant = sandbox.engine.grant(Sandbox.downloads, origin: .finderOpen)

        // The system's own error, not the library's wrapper, reaches the user.
        await #expect(throws: NSError.self) {
            _ = try await FolderGrants(service: sandbox.service).makeBookmark(for: grant)
        }
        #expect(grant.isConsumed)
        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }

    @Test("A mint that does not answer in time says the folder is out of reach")
    func aMintTimeoutIsUnreachable() async {
        var sandbox = Sandbox()
        sandbox.timeout = .milliseconds(50)
        let gate = sandbox.engine.holdCreation(of: Sandbox.downloads)
        let grant = sandbox.engine.grant(Sandbox.downloads, origin: .finderOpen)

        // Not the library's own error type, which FailureMessage cannot word.
        await #expect(throws: FolderGrantError.unreachable) {
            _ = try await FolderGrants(service: sandbox.service).makeBookmark(for: grant)
        }
        gate.open()
    }

    @Test("A mint that fails with no error of the system's own is worded as not kept")
    func aMintWithoutASystemErrorIsNotKept() async throws {
        let sandbox = Sandbox()
        let grants = FolderGrants(service: sandbox.service)
        let grant = sandbox.engine.grant(Sandbox.downloads, origin: .fileImporter)
        _ = try await grants.makeBookmark(for: grant)

        // A grant is used once; a second mint from it has nothing to mint.
        await #expect(throws: FolderGrantError.notKept) {
            _ = try await grants.makeBookmark(for: grant)
        }
    }

    @Test("A grant that is let go gives back what the system started for it")
    func relinquishingBalances() {
        let sandbox = Sandbox()

        FolderGrants(service: sandbox.service)
            .relinquish(sandbox.engine.grant(Sandbox.downloads, origin: .finderOpen))

        #expect(sandbox.engine.isBalanced, "\(sandbox.engine.balanceReport)")
    }
}
