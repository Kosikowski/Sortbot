public import Foundation
public import TidyApplication
public import TidyDomain

/// Stores and returns the bookmark blob for a granted folder.
public protocol BookmarkStoring: Sendable {
    func bookmark(for id: FolderID) async -> Data?
    /// Stores a refreshed bookmark together with where it now resolves to, so a
    /// renamed folder does not keep a stale path on record.
    ///
    /// Throwing rather than absorbing a write failure: a refresh that is not
    /// persisted leaves the old path on record, and the next launch aims every
    /// operation at where the folder used to be.
    func setBookmark(_ data: Data, resolvedPath: String, for id: FolderID) async throws
}

/// Turns a stored bookmark into a usable URL for the duration of one operation.
///
/// Deliberately scope-per-operation, never scope-per-file: macOS caps the number
/// of simultaneously open security scopes, and that cap is reached silently —
/// `startAccessingSecurityScopedResource()` simply returns `false`.
public struct SecurityScopedFolderAccess: FolderAccessing {
    private let store: any BookmarkStoring

    public init(store: any BookmarkStoring) {
        self.store = store
    }

    public func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        var resolved: [FolderID: URL] = [:]
        var started: [URL] = []
        defer {
            for url in started { url.stopAccessingSecurityScopedResource() }
        }

        for folder in folders where resolved[folder.id] == nil {
            guard let data = await store.bookmark(for: folder.id) else {
                throw FolderAccessError.notGranted(folder.id)
            }

            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) else {
                throw FolderAccessError.accessLost(folder.id)
            }

            guard url.startAccessingSecurityScopedResource() else {
                // The grant resolved but will not open — the scope cap, or a
                // grant revoked since. Both mean the folder cannot be read for
                // this operation, and going on regardless would run every file
                // through the sandbox unscoped: a pile of permission errors in
                // place of the one thing that actually went wrong.
                throw FolderAccessError.accessLost(folder.id)
            }
            started.append(url)

            // Stale-but-resolvable is routine after a rename or a move. Refresh
            // the blob *and* the remembered path: leaving the old path behind is
            // how a renamed folder ends up with moves aimed outside its grant.
            if isStale, let refreshed = try? BookmarkFactory.makeBookmark(for: url) {
                try await store.setBookmark(
                    refreshed,
                    resolvedPath: url.standardizedFileURL.path,
                    for: folder.id
                )
            }

            resolved[folder.id] = url
        }

        return try await perform(resolved)
    }
}

public enum BookmarkFactory {
    /// Mint only from URLs the user handed us through an open panel or a drop:
    /// a constructed `URL(fileURLWithPath:)` carries no access to preserve.
    public static func makeBookmark(for url: URL) throws -> Data {
        try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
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
