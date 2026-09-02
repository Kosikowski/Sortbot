public import Foundation
public import TidyApplication
public import TidyDomain

/// A folder the app offers as a one-click shortcut.
public struct RecentFolder: Hashable, Sendable, Identifiable {
    public let id: FolderID
    public let displayName: String
    public let path: String
    public let hasLostAccess: Bool

    public init(id: FolderID, displayName: String, path: String, hasLostAccess: Bool) {
        self.id = id
        self.displayName = displayName
        self.path = path
        self.hasLostAccess = hasLostAccess
    }
}

/// Everything the UI needs from the rest of the app.
///
/// Declared here rather than in the lower layers so the view model can be driven
/// entirely by a test double — no file system, no sandbox, no timing.
/// How the app came by a folder URL.
///
/// It matters for more than bookkeeping: a dropped URL arrives with its security
/// scope already started, so it needs one extra stop to stay balanced, while a
/// URL from the open panel does not.
public enum FolderOrigin: Hashable, Sendable {
    case drop
    case openPanel
}

public protocol TidyWorkflowProviding: Sendable {
    /// Grants access to a folder the user picked or dropped, then previews it.
    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview
    /// Previews a folder the app already has a grant for.
    func openRecentFolder(id: FolderID) async throws -> FolderPreview
    func execute(plan: TidyPlan, folder: FolderReference) async throws -> TidyReceipt
    func undo(recordID: UUID, folder: FolderReference) async throws -> UndoReceipt
    /// Undo a tidy from the history, where the caller has a record rather than a
    /// live folder reference.
    func undo(record: TidyRecord) async throws -> UndoReceipt
    func recentFolders() async -> [RecentFolder]
    func history() async throws -> [TidyRecord]
    func clearHistory() async throws
}

public struct FolderPreview: Sendable {
    public let folder: FolderReference
    public let plan: TidyPlan
    /// How many rules apply to this folder alone. The preview says so, because
    /// a folder quietly behaving differently from the rest is exactly the kind
    /// of surprise this app is built to avoid.
    public let folderScopedRuleCount: Int

    public init(folder: FolderReference, plan: TidyPlan, folderScopedRuleCount: Int = 0) {
        self.folder = folder
        self.plan = plan
        self.folderScopedRuleCount = folderScopedRuleCount
    }
}
