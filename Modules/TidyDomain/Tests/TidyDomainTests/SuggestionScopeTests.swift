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
            rules: RuleSet(builtIn: KindRules.defaultRules)
        )

        #expect(open.map(\.relativePath) == ["mystery.dat"])
    }

    @Test("A file a built-in category caught may still be given a better home")
    func includesBuiltInPlacements() {
        let receipt = candidate("receipt.pdf")
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: KindRules.pdfs.id, candidates: [receipt])]),
            rules: RuleSet(builtIn: KindRules.defaultRules)
        )

        #expect(open.map(\.relativePath) == ["receipt.pdf"])
    }

    @Test("A kind in the list, still as it shipped, may still be given a better home")
    func includesUntouchedKindsInTheList() {
        let receipt = candidate("receipt.pdf")
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: KindRules.pdfs.id, candidates: [receipt])]),
            rules: RuleSet(custom: KindRules.editableRules, builtIn: [])
        )

        #expect(open.map(\.relativePath) == ["receipt.pdf"])
    }

    @Test("A kind the user changed is their decision now")
    func excludesEditedKinds() {
        var pdfs = KindRules.editableRules.first { $0.id == KindRules.pdfs.id }!
        pdfs.destinationSubpath = "Paperwork"
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: pdfs.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(custom: [pdfs], builtIn: [])
        )

        #expect(open.isEmpty)
    }

    @Test("The archive sweep a folder was given is not argued with")
    func excludesTheArchiveSweep() {
        let sweep = KindRules.desktopArchive()
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: sweep.id, candidates: [candidate("notes.txt")])]),
            rules: RuleSet(custom: [sweep], builtIn: [])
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
            rules: RuleSet(custom: [rule], builtIn: KindRules.defaultRules)
        )

        #expect(open.isEmpty)
    }

    @Test("A rule given to particular folders is the user's decision too")
    func excludesFolderRulePlacements() {
        let rule = TidyRule(
            id: RuleID("custom.mine"),
            name: "Mine",
            destinationSubpath: "Mine",
            condition: .pathExtensionIn(["pdf"]),
            scope: .folders([FolderID()])
        )
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: rule.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(custom: [rule], builtIn: KindRules.defaultRules)
        )

        #expect(open.isEmpty)
    }

    @Test(
        "Every one of the sixteen kinds, as the list starts with it, is open to a better idea",
        arguments: KindRules.editableRules.map(\.id)
    )
    func everyUntouchedKindIsOpen(id: RuleID) {
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: id, candidates: [candidate("file.bin")])]),
            rules: RuleSet(custom: KindRules.editableRules, builtIn: [])
        )

        #expect(open.map(\.relativePath) == ["file.bin"])
    }

    @Test("Renaming a kind, switching it off or moving it is not a change of mind about its files")
    func cosmeticChangesKeepAKindOpen() {
        var pdfs = KindRules.editableRules.first { $0.id == KindRules.pdfs.id }!
        pdfs.name = "My PDFs"
        pdfs.isEnabled = false
        let others = KindRules.editableRules.filter { $0.id != pdfs.id }

        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: pdfs.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(custom: others + [pdfs], builtIn: [])
        )

        #expect(open.map(\.relativePath) == ["receipt.pdf"])
    }

    @Test("A kind given to fewer folders still takes the same files, so stays open")
    func narrowingAKindKeepsItOpen() {
        var pdfs = KindRules.editableRules.first { $0.id == KindRules.pdfs.id }!
        pdfs.scope = .folders([FolderID()])

        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: pdfs.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(custom: [pdfs], builtIn: [])
        )

        #expect(open.map(\.relativePath) == ["receipt.pdf"])
    }

    @Test(
        "A kind that now renames or files by date is the user's decision",
        arguments: [
            (RenameStyle.datePrefix(field: .created), DestinationStyle.fixed),
            (.keepOriginal, .dated(field: .modified, granularity: .month))
        ]
    )
    func styleChangesCloseAKind(rename: RenameStyle, destination: DestinationStyle) {
        var pdfs = KindRules.editableRules.first { $0.id == KindRules.pdfs.id }!
        pdfs.renameStyle = rename
        pdfs.destinationStyle = destination

        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: pdfs.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(custom: [pdfs], builtIn: [])
        )

        #expect(open.isEmpty)
    }

    @Test("A kind whose condition the user changed is closed too")
    func conditionChangeClosesAKind() {
        var pdfs = KindRules.editableRules.first { $0.id == KindRules.pdfs.id }!
        pdfs.condition = .pathExtensionIn(["pdf"])

        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: pdfs.id, candidates: [candidate("receipt.pdf")])]),
            rules: RuleSet(custom: [pdfs], builtIn: [])
        )

        #expect(open.isEmpty)
    }

    /// The same rule the planner applies: when an id appears twice, the first
    /// one is the rule that ran.
    @Test("When the list carries a kind twice, the first copy decides")
    func firstCopyOfADuplicatedKindDecides() {
        let untouched = KindRules.editableRules.first { $0.id == KindRules.pdfs.id }!
        var edited = untouched
        edited.destinationSubpath = "Paperwork"
        let placed = plan(groups: [group(ruleID: untouched.id, candidates: [candidate("receipt.pdf")])])

        let openWhenUntouchedLeads = SuggestionScope.candidatesOpenToSuggestion(
            in: placed,
            rules: RuleSet(custom: [untouched, edited], builtIn: [])
        )
        let openWhenEditedLeads = SuggestionScope.candidatesOpenToSuggestion(
            in: placed,
            rules: RuleSet(custom: [edited, untouched], builtIn: [])
        )

        #expect(openWhenUntouchedLeads.count == 1)
        #expect(openWhenEditedLeads.isEmpty)
    }

    @Test("The archive sweep in the user's list is not a kind to second-guess")
    func sweepInTheListIsClosed() {
        let sweep = KindRules.desktopArchive()

        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(groups: [group(ruleID: sweep.id, candidates: [candidate("notes.txt")])]),
            rules: RuleSet(custom: [sweep], builtIn: [])
        )

        #expect(open.isEmpty)
    }

    @Test("Strays come first, then files a default placed, each in plan order")
    func unsortedLeadThePlaced() {
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(
                groups: [
                    group(ruleID: KindRules.images.id, candidates: [candidate("b.png"), candidate("a.png")]),
                    group(ruleID: KindRules.pdfs.id, candidates: [candidate("c.pdf")])
                ],
                unsorted: [candidate("z.dat"), candidate("y.dat")]
            ),
            rules: RuleSet(builtIn: KindRules.defaultRules)
        )

        #expect(open.map(\.relativePath) == ["z.dat", "y.dat", "b.png", "a.png", "c.pdf"])
    }

    @Test("A skipped file is left alone rather than commented on")
    func excludesSkipped() {
        let open = SuggestionScope.candidatesOpenToSuggestion(
            in: plan(skipped: [SkippedEntry(candidate: candidate("locked.pdf"), reason: .excluded)]),
            rules: RuleSet(builtIn: KindRules.defaultRules)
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

    private var rules: RuleSet { RuleSet(builtIn: KindRules.defaultRules) }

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
