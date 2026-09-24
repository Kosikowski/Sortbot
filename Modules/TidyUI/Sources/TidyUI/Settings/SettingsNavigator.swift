public import Observation
public import TidyDomain

/// Where the Settings window should go when something outside it asks — the
/// plan's rule-sources line, or "Edit Rule…" on one of its groups.
///
/// One of these is shared by the main window and Settings. The main window says
/// where to go and opens Settings; Settings follows: it switches tab, and the
/// tab that is asked for picks up what it should open once its list is loaded.
@MainActor
@Observable
public final class SettingsNavigator {
    public enum Tab: Hashable, Sendable {
        case general, rules, folders, exclusions, pro, testing
    }

    public enum Destination: Hashable, Sendable {
        /// The main rule list.
        case rules
        /// A rule to open in the editor. `folder` is the folder whose plan it
        /// was opened from: a rule that is not in the main list is that
        /// folder's own, and its settings are where it lives.
        case rule(RuleID, folder: FolderID?)
        /// One folder's own settings.
        case folder(FolderID)
    }

    public var tab: Tab = .general
    /// A rule the Rules tab should open in the editor, once.
    public private(set) var pendingRule: RuleID?
    /// A folder the Folders tab should open the settings of, once.
    public private(set) var pendingFolder: FolderID?

    public init() {}

    public func go(to destination: Destination) {
        switch destination {
        case .rules:
            tab = .rules
        case let .rule(id, folder):
            pendingRule = id
            pendingFolder = folder
            tab = .rules
        case let .folder(id):
            pendingFolder = id
            tab = .folders
        }
    }

    /// Hands over the rule to open, and forgets it, so a tab that appears
    /// again later does not open it a second time.
    func takePendingRule() -> RuleID? {
        defer { pendingRule = nil }
        return pendingRule
    }

    func takePendingFolder() -> FolderID? {
        defer { pendingFolder = nil }
        return pendingFolder
    }

    /// A rule the main list does not hold belongs to the folder it was opened
    /// from: the Folders tab takes over, with that folder's settings.
    func handOverToFolder() {
        guard pendingFolder != nil else { return }
        tab = .folders
    }
}
