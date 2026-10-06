import Foundation
import TidyApplication
import TidyDomain
import TidyPersistence

/// The state store as the access layer sees it, telling the app when resolving
/// a grant changed what the app remembers about the folder.
///
/// Every operation resolves a folder's grant, and resolving is what notices a
/// folder renamed or moved, or one flagged unreachable that opens again. The
/// store writes that down — but nothing told the places that show it: the menu
/// bar went on listing the old name, a reminder kept announcing it, and a
/// folder that had come back still read "can no longer open this folder" until
/// something else happened to refresh them.
struct ReportingGrantStore: BookmarkStoring {
    let store: AppStateStore
    /// Called after a resolve changed where a folder is, or cleared its
    /// unreachable flag. Not awaited by the operation that noticed it.
    let onFolderChanged: @Sendable () -> Void

    func bookmark(for id: FolderID) async -> Data? {
        await store.bookmark(for: id)
    }

    func setBookmark(_ data: Data, for id: FolderID) async throws {
        try await store.setBookmark(data, for: id)
    }

    func markResolved(id: FolderID, at path: String) async throws {
        let before = await store.currentState().grantedFolder(id: id)
        try await store.markResolved(id: id, at: path)
        let after = await store.currentState().grantedFolder(id: id)
        guard let before, let after else { return }
        if before.lastKnownPath != after.lastKnownPath || before.hasLostAccess != after.hasLostAccess {
            onFolderChanged()
        }
    }
}
