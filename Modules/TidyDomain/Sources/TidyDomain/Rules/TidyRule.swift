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

    public init(
        id: RuleID,
        name: String,
        destinationSubpath: String,
        condition: FileCondition,
        isEnabled: Bool = true,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.destinationSubpath = destinationSubpath
        self.condition = condition
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
    }

    public func matches(_ candidate: FileCandidate, now: Date) -> Bool {
        condition.evaluate(candidate, now: now)
    }
}
