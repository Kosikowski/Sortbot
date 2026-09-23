public import Foundation
public import TidyApplication
public import TidyDomain

/// Turns a stored bookmark into a usable URL for the duration of one operation.
///
/// Deliberately scope-per-operation, never scope-per-file: macOS caps the number
/// of simultaneously open security scopes, and that cap is reached silently —
/// `startAccessingSecurityScopedResource()` simply returns `false`.
public struct SecurityScopedFolderAccess: FolderAccessing {
    private let store: any BookmarkStoring
    private let bookmarks: any BookmarkBackend

    public init(store: any BookmarkStoring) {
        self.init(store: store, bookmarks: SystemBookmarkBackend())
    }

    /// Takes the system calls as a seam, so everything around them can be
    /// tested: which grants are opened, which are refreshed, what is stopped on
    /// the way out, and what the store is told.
    init(store: any BookmarkStoring, bookmarks: any BookmarkBackend) {
        self.store = store
        self.bookmarks = bookmarks
    }

    public func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        var resolved: [FolderID: URL] = [:]
        var started: [URL] = []
        let bookmarks = self.bookmarks
        defer {
            for url in started { bookmarks.stopAccess(to: url) }
        }

        for folder in folders where resolved[folder.id] == nil {
            guard let data = await store.bookmark(for: folder.id) else {
                throw FolderAccessError.notGranted(folder.id)
            }

            guard let opened = try await Self.open(data, using: bookmarks) else {
                // The grant did not resolve, or resolved and would not open —
                // the scope cap, or a grant revoked since. Both mean the folder
                // cannot be read for this operation, and going on regardless
                // would run every file through the sandbox unscoped: a pile of
                // permission errors in place of the one thing that went wrong.
                throw FolderAccessError.accessLost(folder.id)
            }
            started.append(opened.url)

            // Stale-but-resolvable is routine after a rename or a move, and the
            // fresh blob is worth having even though the path below is kept in
            // step separately: the stale one is what macOS has already said to
            // replace.
            if let refreshed = opened.refreshed {
                try await store.setBookmark(refreshed, for: folder.id)
            }

            // Said after every resolve, not only a stale one: a folder that
            // opens again stops being flagged unreachable, and a renamed folder
            // has its remembered path follow it whether or not macOS called the
            // bookmark stale. Not thrown on — the folder is open, and this is
            // bookkeeping that must not cost the user the operation.
            try? await store.markResolved(id: folder.id, at: opened.url.standardizedFileURL.path)

            resolved[folder.id] = opened.url
        }

        return try await perform(resolved)
    }

    /// One grant, resolved and open, with a fresh blob when the old one is stale.
    private struct OpenGrant: Sendable {
        let url: URL
        /// Minted while the scope is open, which is the only place minting
        /// works; nil when the stored bookmark is current, or when the mint
        /// failed and the old blob stands for another try.
        let refreshed: Data?
    }

    /// Resolves the blob and opens its scope, or answers nil for a grant that
    /// does neither.
    ///
    /// Off the cooperative pool: resolving a bookmark and opening a scope are
    /// synchronous file-system calls that take as long as the volume does —
    /// seconds for one that is asleep or across a network — and written into an
    /// `async` function they hold one of the pool's threads, one per core, for
    /// all of it.
    private static func open(
        _ data: Data,
        using bookmarks: any BookmarkBackend
    ) async throws -> OpenGrant? {
        try await BlockingWork.run {
            guard let resolved = try? bookmarks.resolve(data),
                  bookmarks.startAccess(to: resolved.url) else { return nil }

            return OpenGrant(
                url: resolved.url,
                refreshed: resolved.isStale ? try? bookmarks.makeBookmark(for: resolved.url) : nil
            )
        }
    }
}

/// A bookmark as macOS resolved it.
struct ResolvedBookmark: Sendable {
    let url: URL
    /// True when macOS says the blob should be minted again. It does not
    /// promise this for a rename, so it is a reason to refresh and never a
    /// test of whether the folder has moved.
    let isStale: Bool
}

/// The system calls a grant is opened with.
///
/// A seam, because a security-scoped bookmark can be neither minted nor
/// resolved outside the sandbox: a package test can exercise none of these, and
/// everything built on them would go untested with them.
protocol BookmarkBackend: Sendable {
    func resolve(_ data: Data) throws -> ResolvedBookmark
    /// False when the system refuses the scope — the cap, or a grant revoked
    /// since — and false, too, for a URL whose scope is already open.
    func startAccess(to url: URL) -> Bool
    func stopAccess(to url: URL)
    func makeBookmark(for url: URL) throws -> Data
}

struct SystemBookmarkBackend: BookmarkBackend {
    func resolve(_ data: Data) throws -> ResolvedBookmark {
        var isStale = false
        // No UI: the only panel macOS has for this asks the user to find a
        // file, which is not a question to put to someone who is watching a
        // folder rather than opening one. Mounting is left alone, so a folder
        // on a network volume still resolves.
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return ResolvedBookmark(url: url, isStale: isStale)
    }

    func startAccess(to url: URL) -> Bool {
        url.startAccessingSecurityScopedResource()
    }

    func stopAccess(to url: URL) {
        url.stopAccessingSecurityScopedResource()
    }

    func makeBookmark(for url: URL) throws -> Data {
        try BookmarkFactory.makeBookmark(for: url)
    }
}

public enum BookmarkFactory {
    /// Mint only from URLs the user handed us through an open panel or a drop:
    /// a constructed `URL(fileURLWithPath:)` carries no access to preserve.
    public static func makeBookmark(for url: URL) throws -> Data {
        try mintingInsideScope(
            start: { url.startAccessingSecurityScopedResource() },
            stop: { url.stopAccessingSecurityScopedResource() }
        ) {
            try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
    }

    /// Mints inside a scope, and closes only a scope this call opened.
    ///
    /// The URLs reaching here arrive in two states. One from the file importer
    /// is security-scoped and closed, and Apple's own guidance is to open it
    /// before touching it; one from a drop arrives already open, and its extra
    /// stop is the caller's to make. Opening tells the two apart: a URL that is
    /// already open answers false, and is left exactly as it was found.
    static func mintingInsideScope(
        start: () -> Bool,
        stop: () -> Void,
        mint: () throws -> Data
    ) rethrows -> Data {
        let opened = start()
        defer { if opened { stop() } }
        return try mint()
    }

    /// Balances the implicit scope that a dropped URL arrives with.
    ///
    /// On macOS a dropped URL is already access-started, so
    /// `startAccessingSecurityScopedResource()` returns `false` even though the
    /// URL is usable — "already open", not "denied". Without this extra stop,
    /// every drop leaks one scope toward the system cap.
    public static func balanceDroppedURL(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }
}
