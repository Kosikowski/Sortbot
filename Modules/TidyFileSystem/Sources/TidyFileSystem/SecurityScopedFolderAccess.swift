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
        try await withAccess(to: folders, policy: .allowingMount, perform: perform)
    }

    public func withAccessIfMounted<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        try await withAccess(to: folders, policy: ResolutionPolicy(mounting: .never), perform: perform)
    }

    private func withAccess<T: Sendable>(
        to folders: [FolderReference],
        policy: ResolutionPolicy,
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        var leases: [AccessLease] = []
        do {
            let result = try await open(folders, policy: policy, into: &leases, then: perform)
            await Self.close(leases)
            return result
        } catch {
            await Self.close(leases)
            throw error
        }
    }

    /// Opens each folder once, appending its lease as it goes so the caller
    /// can close whatever was opened however this ends, then runs the work.
    private func open<T: Sendable>(
        _ folders: [FolderReference],
        policy: ResolutionPolicy,
        into leases: inout [AccessLease],
        then perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        var resolved: [FolderID: URL] = [:]

        for folder in folders where resolved[folder.id] == nil {
            guard let data = await store.bookmark(for: folder.id) else {
                throw FolderAccessError.notGranted(folder.id)
            }

            let bookmark = try await resolve(data, for: folder.id, policy: policy)
            guard let lease = try await Self.beginAccess(to: bookmark) else {
                // Resolved and would not open — the scope cap, or a grant
                // revoked since. Going on regardless would run every file
                // through the sandbox unscoped: a pile of permission errors in
                // place of the one thing that went wrong.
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
    /// Mounting is allowed for ordinary work, so a folder on a network volume
    /// still resolves; a volume that does not answer fails after the service's
    /// timeout rather than holding the operation for ever.
    private func resolve(_ data: Data, for id: FolderID, policy: ResolutionPolicy) async throws -> ResolvedBookmark {
        do {
            return try await service.resolve(
                BookmarkData(data),
                kind: FolderGrants.kind,
                policy: policy
            )
        } catch {
            switch error.failure {
            case .cancelled:
                // Nobody is waiting for this folder any more, which says
                // nothing about whether its grant still works.
                throw CancellationError()
            case .volumeUnavailable, .timedOut:
                // The grant stands; its disk is what is missing. Called lost,
                // the folder would be flagged for a re-grant it does not need.
                throw FolderAccessError.unreachable(id)
            default:
                throw FolderAccessError.accessLost(id)
            }
        }
    }

    /// Opens the resolved folder's scope, or answers nil when the system
    /// refuses it.
    ///
    /// Off the cooperative pool, as resolving is: opening and closing a scope
    /// are synchronous system calls, and nothing promises they return quickly.
    private static func beginAccess(to bookmark: ResolvedBookmark) async throws -> AccessLease? {
        try await BlockingWork.run {
            let lease = bookmark.beginAccess()
            guard lease.didStartScope else {
                lease.end()
                return nil
            }
            return lease
        }
    }

    private static func close(_ leases: [AccessLease]) async {
        guard !leases.isEmpty else { return }
        // Cannot fail: BlockingWork only rethrows what the work throws.
        _ = try? await BlockingWork.run {
            for lease in leases { lease.end() }
        }
    }
}
