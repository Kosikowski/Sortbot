public import Foundation

/// The rule layers, resolved in priority order.
///
/// The layering exists from day one so per-folder profiles (Phase 2) are purely
/// additive: `folderScoped` is simply empty until then.
public struct RuleSet: Hashable, Sendable, Codable {
    public var folderScoped: [TidyRule]
    public var custom: [TidyRule]
    public var builtIn: [TidyRule]

    public init(
        folderScoped: [TidyRule] = [],
        custom: [TidyRule] = [],
        builtIn: [TidyRule] = BuiltInCategories.defaultRules
    ) {
        self.folderScoped = folderScoped
        self.custom = custom
        self.builtIn = builtIn
    }

    /// Every enabled rule in resolution order: folder-scoped, then the user's
    /// global rules, then the built-in categories.
    public var resolutionOrder: [TidyRule] {
        (folderScoped + custom + builtIn).filter(\.isEnabled)
    }

    /// The first rule that claims the candidate, or `nil` when nothing matches
    /// (the file stays put and is reported as unsorted).
    public func firstMatch(for candidate: FileCandidate, now: Date) -> TidyRule? {
        resolutionOrder.first { $0.matches(candidate, now: now) }
    }
}
