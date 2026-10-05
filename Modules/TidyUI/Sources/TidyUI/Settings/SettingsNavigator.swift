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
        /// A rule to open where it is changed. `folder` is the folder whose
        /// plan it was opened from: the archive sweep, which is a switch on
        /// that folder rather than a rule in the list, is changed in its
        /// settings; every other rule, in the one editor.
        case rule(RuleID, folder: FolderID?)
        /// One folder's own settings.
        case folder(FolderID)
    }

    /// A rule asked for from a plan, and the folder whose plan it was.
    public struct PendingRule: Hashable, Sendable {
        public let id: RuleID
        public let folder: FolderID?
    }

    public var tab: Tab = .general
    /// A rule the Rules tab should find where it is changed, once.
    public private(set) var pendingRule: PendingRule?
    /// A folder the Folders tab should open the settings of, once.
    public private(set) var pendingFolder: FolderID?
    /// A rule those settings should point at when they are shown: the archive
    /// sweep, asked for from the folder's plan.
    public private(set) var pendingFolderRule: RuleID?

    public init() {}

    public func go(to destination: Destination) {
        switch destination {
        case .rules:
            tab = .rules
        case let .rule(id, folder):
            pendingRule = PendingRule(id: id, folder: folder)
            tab = .rules
        case let .folder(id):
            pendingFolder = id
            pendingFolderRule = nil
            tab = .folders
        }
    }

    /// Hands over the rule to open, and forgets it, so a tab that appears
    /// again later does not open it a second time.
    func takePendingRule() -> PendingRule? {
        defer { pendingRule = nil }
        return pendingRule
    }

    func takePendingFolder() -> FolderID? {
        defer { pendingFolder = nil }
        return pendingFolder
    }

    func takePendingFolderRule() -> RuleID? {
        defer { pendingFolderRule = nil }
        return pendingFolderRule
    }

    /// A rule changed in a folder's settings rather than in the editor — the
    /// archive sweep: the Folders tab takes over, with that folder and the
    /// rule to point at.
    func handOver(_ rule: RuleID, to folder: FolderID) {
        pendingFolder = folder
        pendingFolderRule = rule
        tab = .folders
    }
}
