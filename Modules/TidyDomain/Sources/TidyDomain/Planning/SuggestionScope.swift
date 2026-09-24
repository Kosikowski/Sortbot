/// Which files the app may venture an opinion about.
///
/// A rule the user wrote is a decision, and the app does not argue with it —
/// nor with a rule they changed, or one they gave a folder of their own, like
/// the archive sweep. A kind rule still exactly as it shipped is the app's own
/// default rather than anybody's choice, so proposing something better for a
/// file it caught is fair — and a file no rule caught at all is going nowhere,
/// where any suggestion is a gain.
///
/// Suggestions are only ever offered. Nothing here decides that a file moves.
public enum SuggestionScope {
    public static func candidatesOpenToSuggestion(in plan: TidyPlan, rules: RuleSet) -> [FileCandidate] {
        let folderRuleIDs = Set(rules.folderScoped.map(\.id))
        let listRules = Dictionary(
            rules.custom.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        // Asked of each file's own rule, not its group's: a group holds every
        // rule that files into its folder, so one of the user's rules and a
        // default kind can share it.
        let placedByDefault = plan.allEntries
            .filter { entry in
                guard !folderRuleIDs.contains(entry.ruleID) else { return false }
                guard let rule = listRules[entry.ruleID] else { return true }
                return isUntouchedKind(rule)
            }
            .map(\.candidate)

        // Skipped files are left out on purpose: something already went wrong
        // with them, and a suggestion would be a second thing to read about a
        // file the user cannot move anyway.
        return plan.unsorted + placedByDefault
    }

    /// The sixteen kinds by id, built once rather than searched per file.
    private static let shippedKinds = Dictionary(
        KindRules.defaultRules.map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    /// One of the sixteen kinds, matching what it shipped matching and filing
    /// where it shipped filing. Switching it on or off, or moving it in the
    /// list, is not a change of mind about which files it takes.
    private static func isUntouchedKind(_ rule: TidyRule) -> Bool {
        guard let shipped = shippedKinds[rule.id] else { return false }
        return rule.condition == shipped.condition
            && rule.destinationSubpath == shipped.destinationSubpath
            && rule.renameStyle == shipped.renameStyle
            && rule.destinationStyle == shipped.destinationStyle
    }
}
