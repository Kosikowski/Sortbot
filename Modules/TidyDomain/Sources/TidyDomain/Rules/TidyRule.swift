public import Foundation

public struct RuleID: Hashable, Sendable, Codable, RawRepresentable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

/// A classification rule: a condition tree plus where matching files go.
///
/// Every rule in the user's list is one of these, whether it shipped with the
/// app or was written by the user, and every one of them can be edited,
/// reordered and deleted. `isBuiltIn` marks the few that are the app's own
/// machinery rather than list entries — the archive sweep, the stand-in for an
/// accepted suggestion, and the fixed defaults tests and previews plan with —
/// and locks their conditions.
public struct TidyRule: Hashable, Sendable, Codable, Identifiable {
    public let id: RuleID
    public var name: String
    /// Where matching files go, relative to the folder being tidied.
    ///
    /// Empty means "leave them where they are", which earns its keep with a
    /// renaming style: the rule then renames in place. Paired with
    /// `.keepOriginal` there is nothing left for the rule to do, and every match
    /// is reported as already in place.
    public var destinationSubpath: String
    public var condition: FileCondition
    public var isEnabled: Bool
    public let isBuiltIn: Bool
    public var renameStyle: RenameStyle
    public var destinationStyle: DestinationStyle
    /// Which folders the rule applies to. Every folder unless it was narrowed.
    public var scope: RuleScope

    public init(
        id: RuleID,
        name: String,
        destinationSubpath: String,
        condition: FileCondition,
        isEnabled: Bool = true,
        isBuiltIn: Bool = false,
        renameStyle: RenameStyle = .keepOriginal,
        destinationStyle: DestinationStyle = .fixed,
        scope: RuleScope = .allFolders
    ) {
        self.id = id
        self.name = name
        self.destinationSubpath = destinationSubpath
        self.condition = condition
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
        self.renameStyle = renameStyle
        self.destinationStyle = destinationStyle
        self.scope = scope
    }

    /// Decoded by hand so rules saved before renaming — or scopes — existed
    /// still load, rather than the whole rule set failing on one missing key.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(RuleID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        destinationSubpath = try container.decode(String.self, forKey: .destinationSubpath)
        condition = try container.decode(FileCondition.self, forKey: .condition)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        isBuiltIn = try container.decode(Bool.self, forKey: .isBuiltIn)
        renameStyle = try container.decodeIfPresent(RenameStyle.self, forKey: .renameStyle)
            ?? .keepOriginal
        destinationStyle = try container
            .decodeIfPresent(DestinationStyle.self, forKey: .destinationStyle) ?? .fixed
        scope = try container.decodeIfPresent(RuleScope.self, forKey: .scope) ?? .allFolders
    }

    /// Where this rule sends one file, which for a dated rule depends on the
    /// file itself.
    ///
    /// The parts are taken component by component, with traversal dropped: a
    /// rule is stored data, and stored data must not be able to name a folder
    /// outside the one being tidied.
    public func destinationDirectory(
        for candidate: FileCandidate,
        prefix: String = "",
        calendar: Calendar = .current
    ) -> String {
        let dated = destinationStyle.subfolder(for: candidate, calendar: calendar)
        return RelativePath.joining(
            [prefix, destinationSubpath, dated]
                .compactMap { $0 }
                .flatMap(RelativePath.sanitisedComponents)
        )
    }

    public func matches(_ candidate: FileCandidate, now: Date) -> Bool {
        condition.evaluate(candidate, now: now)
    }
}
