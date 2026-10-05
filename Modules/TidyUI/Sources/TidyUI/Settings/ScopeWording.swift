internal import Foundation
public import TidyDomain

/// How a rule's reach reads on screen, in one place, so the Rules tab, the
/// editor and a folder's settings name the same folders the same way.
public enum ScopeWording {
    /// The names of the folders a scope gives the rule to, in the order the
    /// app lists its folders. Empty for a rule for every folder, which names
    /// none, and for one given to none. A folder the scope names that the app
    /// no longer remembers has no name to give and is left out.
    public static func folderNames(
        in scope: RuleScope,
        among folders: [FolderSummary],
        fallback: FolderSummary? = nil
    ) -> [String] {
        guard case let .folders(chosen) = scope else { return [] }
        return (folders + [fallback].compactMap { $0 })
            .filter { chosen.contains($0.id) }
            .map(\.displayName)
    }

    /// The short form a row in the rule list carries: "Every folder",
    /// "Downloads and Desktop", or "No folder".
    public static func short(_ scope: RuleScope, among folders: [FolderSummary]) -> String {
        guard scope != .allFolders else { return localised("Every folder") }
        let names = folderNames(in: scope, among: folders)
        guard !names.isEmpty else { return localised("No folder") }
        return list(names)
    }

    /// Names joined as the reader's language joins them — "A, B and C".
    static func list(_ names: [String]) -> String {
        names.formatted(.list(type: .and))
    }
}
