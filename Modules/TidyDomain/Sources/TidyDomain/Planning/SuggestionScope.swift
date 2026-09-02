/// Which files the app may venture an opinion about.
///
/// A rule the user wrote is a decision, and the app does not argue with it. The
/// built-in categories are the app's own defaults rather than anybody's choice,
/// so proposing something better for a file one of them caught is fair — and a
/// file no rule caught at all is going nowhere, where any suggestion is a gain.
///
/// Suggestions are only ever offered. Nothing here decides that a file moves.
public enum SuggestionScope {
    public static func candidatesOpenToSuggestion(in plan: TidyPlan, rules: RuleSet) -> [FileCandidate] {
        let userRuleIDs = Set((rules.folderScoped + rules.custom).map(\.id))

        let placedByDefault = plan.groups
            .filter { !userRuleIDs.contains($0.ruleID) }
            .flatMap(\.entries)
            .map(\.candidate)

        // Skipped files are left out on purpose: something already went wrong
        // with them, and a suggestion would be a second thing to read about a
        // file the user cannot move anyway.
        return plan.unsorted + placedByDefault
    }
}
