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
            entries: candidates.map {
                PlanEntry(
                    candidate: $0,
                    ruleID: ruleID,
                    destinationDirectory: "Somewhere",
                    intendedName: $0.name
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

    @Test("A kind in the list, still as it shipped, may still be given a better home")
    func includesUntouchedKindsInTheList() {
        let receipt = candidate("receipt.pdf")
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: BuiltInCategories.pdfs.id, candidates: [receipt])]),
            rules: RuleSet(custom: BuiltInCategories.editableRules, builtIn: [])
        )

        #expect(open.map(\.relativePath) == ["receipt.pdf"])
    }

    @Test("A kind the user changed is their decision now")
    func excludesEditedKinds() {
        var pdfs = BuiltInCategories.editableRules.first { $0.id == BuiltInCategories.pdfs.id }!
        pdfs.destinationSubpath = "Paperwork"
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: pdfs.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(custom: [pdfs], builtIn: [])
        )

        #expect(open.isEmpty)
    }

    @Test("The archive sweep a folder was given is not argued with")
    func excludesTheArchiveSweep() {
        let sweep = BuiltInCategories.desktopArchive()
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: sweep.id, candidates: [candidate("notes.txt")])]),
            rules: RuleSet(folderScoped: [sweep], builtIn: [])
        )

        #expect(open.isEmpty)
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

@Suite("Accepting a suggestion")
struct AcceptedSuggestionPlanningTests {
    private let now = Date(timeIntervalSince1970: 1_788_000_000)

    private func candidate(_ name: String) -> FileCandidate {
        FileCandidate(
            relativePath: name,
            type: FileTypeDescriptor(identifier: "com.adobe.pdf", conformsTo: ["com.adobe.pdf"]),
            byteSize: 100,
            createdAt: now,
            modifiedAt: now
        )
    }

    private var rules: RuleSet { RuleSet(builtIn: BuiltInCategories.defaultRules) }

    @Test("The accepted destination is used instead of the rule's")
    func overridesTheRule() {
        let plan = TidyPlanner().makePlan(
            candidates: [candidate("receipt.pdf")],
            rules: rules,
            acceptedSuggestions: ["receipt.pdf": "Finance/Receipts"],
            now: now
        )

        #expect(plan.allEntries.count == 1)
        #expect(plan.allEntries[0].destinationDirectory == "Finance/Receipts")
    }

    @Test("Files without an accepted suggestion still follow their rule")
    func leavesOthersAlone() {
        let plan = TidyPlanner().makePlan(
            candidates: [candidate("receipt.pdf"), candidate("other.pdf")],
            rules: rules,
            acceptedSuggestions: ["receipt.pdf": "Finance/Receipts"],
            now: now
        )

        let byPath = Dictionary(
            uniqueKeysWithValues: plan.allEntries.map { ($0.candidate.relativePath, $0) }
        )
        #expect(byPath["receipt.pdf"]?.destinationDirectory == "Finance/Receipts")
        #expect(byPath["other.pdf"]?.destinationDirectory == "PDFs")
    }

    @Test("A destination climbing out of the folder is refused, and the rule stands")
    func refusesEscapingDestination() {
        let plan = TidyPlanner().makePlan(
            candidates: [candidate("receipt.pdf")],
            rules: rules,
            acceptedSuggestions: ["receipt.pdf": "../Elsewhere"],
            now: now
        )

        #expect(plan.allEntries[0].destinationDirectory == "PDFs")
    }

    @Test("A name already taken at the suggested destination is a conflict, not a surprise")
    func detectsConflictsAtSuggestedDestination() {
        let plan = TidyPlanner().makePlan(
            candidates: [candidate("receipt.pdf")],
            rules: rules,
            inventory: DestinationInventory(namesByDirectory: ["Finance/Receipts": ["receipt.pdf"]]),
            acceptedSuggestions: ["receipt.pdf": "Finance/Receipts"],
            now: now
        )

        #expect(plan.allEntries[0].conflict != nil)
    }

    @Test("The suggested destination is inventoried, so the conflict can be seen at all")
    func inventoriesSuggestedDestinations() {
        let directories = TidyPlanner().destinationDirectories(
            candidates: [candidate("receipt.pdf")],
            rules: rules,
            acceptedSuggestions: ["receipt.pdf": "Finance/Receipts"],
            now: now
        )

        #expect(directories == ["Finance/Receipts"])
    }

    @Test("A file no rule caught can still be given a home by a suggestion")
    func placesAnUnsortedFile() {
        let stray = FileCandidate(relativePath: "mystery.dat", byteSize: 10)
        let plan = TidyPlanner().makePlan(
            candidates: [stray],
            rules: rules,
            acceptedSuggestions: ["mystery.dat": "Documents/Letters"],
            now: now
        )

        #expect(plan.unsorted.isEmpty)
        #expect(plan.allEntries[0].destinationDirectory == "Documents/Letters")
    }
}
