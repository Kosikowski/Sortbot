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
/// Built-in categories and user rules are the same type — built-ins simply
/// arrive with `isBuiltIn` set, which locks their conditions while still
/// allowing the user to disable them, rename the destination, and reorder.
public struct TidyRule: Hashable, Sendable, Codable, Identifiable {
    public let id: RuleID
    public var name: String
    public var destinationSubpath: String
    public var condition: FileCondition
    public var isEnabled: Bool
    public let isBuiltIn: Bool
    public var renameStyle: RenameStyle
    public var destinationStyle: DestinationStyle

    public init(
        id: RuleID,
        name: String,
        destinationSubpath: String,
        condition: FileCondition,
        isEnabled: Bool = true,
        isBuiltIn: Bool = false,
        renameStyle: RenameStyle = .keepOriginal,
        destinationStyle: DestinationStyle = .fixed
    ) {
        self.id = id
        self.name = name
        self.destinationSubpath = destinationSubpath
        self.condition = condition
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
        self.renameStyle = renameStyle
        self.destinationStyle = destinationStyle
    }

    /// Decoded by hand so rules saved before renaming existed still load, rather
    /// than the whole rule set failing on one missing key.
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
    }

    /// Where this rule sends one file, which for a dated rule depends on the
    /// file itself.
    public func destinationDirectory(
        for candidate: FileCandidate,
        prefix: String = "",
        calendar: Calendar = .current
    ) -> String {
        let dated = destinationStyle.subfolder(for: candidate, calendar: calendar)
        return RelativePath.joining([prefix, destinationSubpath, dated].compactMap { $0 })
    }

    public func matches(_ candidate: FileCandidate, now: Date) -> Bool {
        condition.evaluate(candidate, now: now)
    }
}
