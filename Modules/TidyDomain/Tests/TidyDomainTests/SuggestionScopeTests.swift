import Foundation
import Testing
@testable import TidyDomain

@Suite("Which files the app may suggest a home for")
struct SuggestionScopeTests {
    private func candidate(_ name: String) -> FileCandidate {
        FileCandidate(relativePath: name, byteSize: 100)
    }

    private func plan(
        groups: [PlanGroup] = [],
        unsorted: [FileCandidate] = [],
        skipped: [SkippedEntry] = []
    ) -> TidyPlan {
        TidyPlan(groups: groups, unsorted: unsorted, skipped: skipped)
    }

    private func group(ruleID: RuleID, candidates: [FileCandidate]) -> PlanGroup {
        PlanGroup(
            ruleID: ruleID,
            title: ruleID.rawValue,
            destinationDirectory: "Somewhere",
            entries: candidates.map {
                PlanEntry(
                    candidate: $0,
                    ruleID: ruleID,
                    destinationDirectory: "Somewhere",
                    resolvedName: $0.name
                )
            }
        )
    }

    @Test("A file no rule caught is open to a suggestion")
    func includesUnsorted() {
        let stray = candidate("mystery.dat")
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(unsorted: [stray]),
            rules: RuleSet(builtIn: BuiltInCategories.defaultRules)
        )

        #expect(open.map(\.relativePath) == ["mystery.dat"])
    }

    @Test("A file a built-in category caught may still be given a better home")
    func includesBuiltInPlacements() {
        let receipt = candidate("receipt.pdf")
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: BuiltInCategories.pdfs.id, candidates: [receipt])]),
            rules: RuleSet(builtIn: BuiltInCategories.defaultRules)
        )

        #expect(open.map(\.relativePath) == ["receipt.pdf"])
    }

    @Test("A rule the user wrote is not second-guessed")
    func excludesCustomRulePlacements() {
        let rule = TidyRule(
            id: RuleID("custom.mine"),
            name: "Mine",
            destinationSubpath: "Mine",
            condition: .pathExtensionIn(["pdf"])
        )
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: rule.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(custom: [rule], builtIn: BuiltInCategories.defaultRules)
        )

        #expect(open.isEmpty)
    }

    @Test("A rule scoped to this folder is the user's decision too")
    func excludesFolderRulePlacements() {
        let rule = TidyRule(
            id: RuleID("folder.mine"),
            name: "Mine",
            destinationSubpath: "Mine",
            condition: .pathExtensionIn(["pdf"])
        )
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: rule.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(folderScoped: [rule], builtIn: BuiltInCategories.defaultRules)
        )

        #expect(open.isEmpty)
    }

    @Test("A skipped file is left alone rather than commented on")
    func excludesSkipped() {
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(skipped: [SkippedEntry(candidate: candidate("locked.pdf"), reason: .excluded)]),
            rules: RuleSet(builtIn: BuiltInCategories.defaultRules)
        )

        #expect(open.isEmpty)
    }
}
