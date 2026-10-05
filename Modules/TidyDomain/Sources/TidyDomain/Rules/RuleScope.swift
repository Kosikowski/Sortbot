/// Which folders a rule applies to.
///
/// A rule is written once, in one list, and assigned to folders rather than
/// copied into them. Two copies of one rule are two rules that drift apart the
/// first time one is edited, and nothing on screen says they were meant to be
/// the same; one rule with a set of folders cannot drift from itself.
public enum RuleScope: Hashable, Sendable, Codable {
    /// Every folder tidied, including folders the app has not seen yet.
    case allFolders
    /// These folders and no others — none at all when the set is empty, which
    /// is a rule kept but put to no use, not a rule that applies everywhere.
    case folders(Set<FolderID>)

    /// Whether a tidy of this folder uses the rule.
    ///
    /// `nil` is a folder the app does not remember, which only a rule for every
    /// folder can reach: a rule assigned to particular folders was assigned to
    /// ones the app knew.
    public func includes(_ folder: FolderID?) -> Bool {
        switch self {
        case .allFolders:
            return true
        case let .folders(chosen):
            guard let folder else { return false }
            return chosen.contains(folder)
        }
    }

    /// The scope with one folder added.
    public func adding(_ folder: FolderID) -> RuleScope {
        switch self {
        case .allFolders:
            return .allFolders
        case let .folders(chosen):
            return .folders(chosen.union([folder]))
        }
    }

    /// The scope with one folder taken out.
    ///
    /// A rule for every folder becomes one for every *other* folder the app
    /// knows: `known` is needed because "all of them but this one" has to be
    /// spelled out. A folder remembered later is not among them — taking one
    /// folder out was a decision about particular folders, and the rule stops
    /// meaning "every folder" from then on.
    public func removing(_ folder: FolderID, known: Set<FolderID>) -> RuleScope {
        switch self {
        case .allFolders:
            return .folders(known.subtracting([folder]))
        case let .folders(chosen):
            return .folders(chosen.subtracting([folder]))
        }
    }

    /// The scope with a folder the app no longer remembers taken out.
    ///
    /// Unlike `removing(_:known:)`, a rule for every folder stays one: it never
    /// named the folder, so forgetting the folder changes nothing about it.
    public func forgetting(_ folder: FolderID) -> RuleScope {
        switch self {
        case .allFolders:
            return .allFolders
        case let .folders(chosen):
            return .folders(chosen.subtracting([folder]))
        }
    }

    /// True for a rule assigned to no folder at all.
    public var appliesNowhere: Bool {
        if case let .folders(chosen) = self { return chosen.isEmpty }
        return false
    }
}
