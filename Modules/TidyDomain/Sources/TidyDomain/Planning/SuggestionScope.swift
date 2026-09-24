/// Which files the app may venture an opinion about.
///
/// A rule the user wrote is a decision, and the app does not argue with it. The
/// sixteen kinds the list starts with are the app's own defaults rather than
/// anybody's choice, so proposing something better for a file one of them
/// caught is fair — and a file no rule caught at all is going nowhere, where any
/// suggestion is a gain.
///
/// Suggestions are only ever offered. Nothing here decides that a file moves.
public enum SuggestionScope {
    public static func candidatesOpenToSuggestion(in plan: TidyPlan, rules: RuleSet) -> [FileCandidate] {
        let userRuleIDs = Set((rules.folderScoped + rules.custom).map(\.id))

        // Asked of each file's own rule, not its group's: a group holds every
        // rule that files into its folder, so one of the user's rules and a
        // default kind can share it.
        let placedByDefault = plan.allEntries
            .filter { entry in
                !userRuleIDs.contains(entry.ruleID)
                    || entry.ruleID.rawValue.hasPrefix(BuiltInCategories.idPrefix)
            }
            .map(\.candidate)

        // Skipped files are left out on purpose: something already went wrong
        // with them, and a suggestion would be a second thing to read about a
        // file the user cannot move anyway.
        return plan.unsorted + placedByDefault
    }
}
