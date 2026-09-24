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

    /// Every rule, in resolution order and regardless of whether it is enabled.
    ///
    /// The built-in rules are one block, and each of the user's rules sits
    /// either before it or after it. On each side a folder's own rules come
    /// before the global ones, so a folder's differences stay additive.
    private var layered: [TidyRule] {
        let before = { (rule: TidyRule) in rule.placement == .beforeBuiltIns }
        return folderScoped.filter(before)
            + custom.filter(before)
            + builtIn
            + folderScoped.filter { !before($0) }
            + custom.filter { !before($0) }
    }

    /// Every enabled rule in resolution order: the user's rules placed before
    /// the built-in ones, then the built-in ones, then the user's rules placed
    /// after them — a folder's own ahead of the global ones on each side.
    ///
    /// One rule per `RuleID`, the highest-priority occurrence winning. The id
    /// identifies the rule everywhere downstream — a plan groups its entries by
    /// it — so two rules sharing one would file the same file twice, under two
    /// headings, and move it twice when the plan ran. Resolving it here makes
    /// that unrepresentable in a plan; `duplicateRuleIDs` is how a caller learns
    /// it happened.
    public var resolutionOrder: [TidyRule] {
        var seen: Set<RuleID> = []
        return layered.filter { $0.isEnabled && seen.insert($0.id).inserted }
    }

    /// The ids carried by more than one rule, in a stable order.
    ///
    /// Empty for a well-formed set. A rule set is assembled from stored layers
    /// that were written at different times, so this cannot be refused at
    /// construction — but it is a bug wherever it comes from, and a bug that is
    /// only ever silently absorbed is one nobody fixes.
    public var duplicateRuleIDs: [RuleID] {
        var seen: Set<RuleID> = []
        var duplicates: Set<RuleID> = []
        for rule in layered where !seen.insert(rule.id).inserted {
            duplicates.insert(rule.id)
        }
        return duplicates.sorted { $0.rawValue < $1.rawValue }
    }

    /// The first rule that claims the candidate, or `nil` when nothing matches
    /// (the file stays put and is reported as unsorted).
    ///
    /// For asking about *one* file. It rebuilds `resolutionOrder` on every call,
    /// which is exactly the allocation `TidyPlanner` resolves once and reuses —
    /// so a loop over candidates wants that, not this.
    public func firstMatch(for candidate: FileCandidate, now: Date) -> TidyRule? {
        resolutionOrder.first { $0.matches(candidate, now: now) }
    }
}
