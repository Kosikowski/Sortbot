public import Bookmarks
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
    private let service: BookmarkService

    /// Takes the bookmark service as a seam, so everything around the system
    /// calls can be tested over a fake engine: which grants are opened, which
    /// are refreshed, what is stopped on the way out, and what the store is told.
    public init(store: any BookmarkStoring, service: BookmarkService = BookmarkService()) {
        self.store = store
        self.service = service
    }

    public func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        var resolved: [FolderID: URL] = [:]
        var leases: [AccessLease] = []
        defer {
            for lease in leases { lease.end() }
        }

        for folder in folders where resolved[folder.id] == nil {
            guard let data = await store.bookmark(for: folder.id) else {
                throw FolderAccessError.notGranted(folder.id)
            }

            let bookmark = try await resolve(data, for: folder.id)
            let lease = bookmark.beginAccess()
            guard lease.didStartScope else {
                // Resolved and would not open — the scope cap, or a grant
                // revoked since. Going on regardless would run every file
                // through the sandbox unscoped: a pile of permission errors in
                // place of the one thing that went wrong.
                lease.end()
                throw FolderAccessError.accessLost(folder.id)
            }
            leases.append(lease)

            // Stale-but-resolvable is routine after a rename or a move, and the
            // fresh blob is worth having even though the path below is kept in
            // step separately: the stale one is what macOS has already said to
            // replace. A refresh that failed leaves the old blob for another try.
            if bookmark.needsPersisting {
                try await store.setBookmark(bookmark.data.rawValue, for: folder.id)
            }

            // Said after every resolve, not only a stale one: a folder that
            // opens again stops being flagged unreachable, and a renamed folder
            // has its remembered path follow it whether or not macOS called the
            // bookmark stale. Not thrown on — the folder is open, and this is
            // bookkeeping that must not cost the user the operation.
            try? await store.markResolved(id: folder.id, at: lease.url.standardizedFileURL.path)

            resolved[folder.id] = lease.url
        }

        return try await perform(resolved)
    }

    /// Resolves the blob, refreshing it inside the item's scope when stale.
    ///
    /// Mounting is allowed, so a folder on a network volume still resolves; a
    /// volume that does not answer fails after the service's timeout rather
    /// than holding the operation for ever.
    private func resolve(_ data: Data, for id: FolderID) async throws -> ResolvedBookmark {
        do {
            return try await service.resolve(
                BookmarkData(data),
                kind: FolderGrants.kind,
                policy: .allowingMount
            )
        } catch where error.failure == .cancelled {
            // Nobody is waiting for this folder any more, which says nothing
            // about whether its grant still works.
            throw CancellationError()
        } catch {
            throw FolderAccessError.accessLost(id)
        }
    }
}
