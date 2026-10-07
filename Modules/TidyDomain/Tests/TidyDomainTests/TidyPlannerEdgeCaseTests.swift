import Foundation
import Testing
@testable import TidyDomain

@Suite("TidyPlanner — names that clash the way the volume sees them")
struct TidyPlannerNameClashTests {
    private let planner = TidyPlanner()

    private func plan(
        _ candidates: [FileCandidate],
        inventory: DestinationInventory = .empty
    ) -> TidyPlan {
        planner.makePlan(
            candidates: candidates,
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true),
            inventory: inventory,
            now: Fixture.now
        )
    }

    @Test("Two files whose names differ only in case clash inside one plan")
    func caseOnlyDifferenceIsAPlanCollision() throws {
        let result = plan([
            Fixture.file("a/Photo.png", type: Fixture.UTI.png),
            Fixture.file("b/photo.PNG", type: Fixture.UTI.png)
        ])

        let second = try #require(result.allEntries.last)
        #expect(second.conflict == .planCollision)
        // Numbered after its own spelling: the clash changes nothing else about
        // what the file is called.
        #expect(second.resolvedName == "photo 2.PNG")
    }

    @Test("A name taken in another case at the destination is a clash")
    func caseOnlyDifferenceWithAnExistingFile() throws {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            inventory: DestinationInventory(namesByDirectory: ["images": ["PHOTO.PNG"]])
        )

        let entry = try #require(result.allEntries.first)
        #expect(entry.conflict == .existingFile)
        #expect(entry.resolvedName == "photo 2.png")
    }

    @Test("A composed and a decomposed spelling of one name clash, as they do on disk")
    func unicodeNormalisationIsOneName() {
        let result = plan([
            Fixture.file("a/Caf\u{E9}.pdf", type: Fixture.UTI.pdf),
            Fixture.file("b/Cafe\u{301}.pdf", type: Fixture.UTI.pdf)
        ])

        let destinations = result.operations().map(\.destinationRelativePath)
        #expect(result.allEntries.last?.conflict == .planCollision)
        #expect(destinations.count == 2)
        #expect(Set(destinations).count == 2)
    }

    @Test("Numbering carries on through the plan when the name is already taken")
    func numberingRunsAcrossThePlan() {
        let result = plan(
            [
                Fixture.file("photo.png", type: Fixture.UTI.png),
                Fixture.file("a/photo.png", type: Fixture.UTI.png),
                Fixture.file("b/photo.png", type: Fixture.UTI.png)
            ],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        #expect(result.allEntries.map(\.resolvedName) == ["photo 2.png", "photo 3.png", "photo 4.png"])
        #expect(result.allEntries.map(\.conflict) == [.existingFile, .planCollision, .planCollision])
    }

    /// A file already named like another's Keep Both number must not take the
    /// number the preview promised the other — and the clash is with this plan,
    /// not with anything that was at the destination.
    @Test("A later file wanting a name the plan reserved is numbered past it")
    func reservedNumberIsNotReused() {
        let result = plan(
            [
                Fixture.file("photo.png", type: Fixture.UTI.png),
                Fixture.file("sub/photo 2.png", type: Fixture.UTI.png)
            ],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        #expect(result.allEntries.map(\.resolvedName) == ["photo 2.png", "photo 2 2.png"])
        #expect(result.allEntries.last?.conflict == .planCollision)
    }

    @Test("A file renamed where it stands clashes with a neighbour already carrying the new name")
    func renameInPlaceClashesWithItsNeighbour() throws {
        let rule = TidyRule(
            id: RuleID("custom.stamp"),
            name: "Stamp",
            destinationSubpath: "",
            condition: .pathExtensionIn(["pdf"]),
            renameStyle: .datePrefix(field: .created)
        )

        let result = planner.makePlan(
            candidates: [Fixture.file("Report.pdf", created: Fixture.instant("2026-08-29T10:40:00Z"))],
            rules: RuleSet(custom: [rule], builtIn: []),
            inventory: DestinationInventory(namesByDirectory: ["": ["2026-08-29 report.pdf"]]),
            now: Fixture.now,
            calendar: Fixture.utc
        )

        let entry = try #require(result.allEntries.first)
        #expect(entry.conflict == .existingFile)
        #expect(entry.destinationRelativePath == "2026-08-29 Report 2.pdf")
    }
}

@Suite("TidyPlanner — what never reaches a group")
struct TidyPlannerSkippingTests {
    private let planner = TidyPlanner()

    private func plan(
        _ candidates: [FileCandidate],
        exclusions: ExclusionPolicy = .standard,
        options: TidyOptions = .standard,
        acceptedSuggestions: [String: String] = [:],
        destinationIsSourceFolder: Bool = true
    ) -> TidyPlan {
        planner.makePlan(
            candidates: candidates,
            rules: RuleSet(),
            exclusions: exclusions,
            options: options,
            acceptedSuggestions: acceptedSuggestions,
            destinationIsSourceFolder: destinationIsSourceFolder,
            now: Fixture.now
        )
    }

    @Test("Hidden files and links are reported as excluded, not silently dropped")
    func hiddenAndLinkedFilesAreExcluded() {
        let result = plan([
            Fixture.file(".secret.png", type: Fixture.UTI.png, isHidden: true),
            Fixture.file("alias.png", type: Fixture.UTI.png, isSymbolicLink: true)
        ])

        #expect(result.skipped.map(\.id) == [".secret.png", "alias.png"])
        #expect(result.skipped.allSatisfy { $0.reason == .excluded })
        #expect(result.groups.isEmpty)
    }

    @Test("A folder where every file is excluded plans nothing and says why")
    func everythingExcluded() {
        let result = plan(
            [
                Fixture.file("a.png", type: Fixture.UTI.png),
                Fixture.file("b.pdf", type: Fixture.UTI.pdf)
            ],
            exclusions: ExclusionPolicy(ignoredNameGlobs: ["*"])
        )

        #expect(result.groups.isEmpty)
        #expect(result.unsorted.isEmpty)
        #expect(result.skipped.count == 2)
        #expect(result.candidateCount == 2)
        #expect(result.operations().isEmpty)
    }

    @Test("An excluded placeholder is reported as excluded, the stronger reason")
    func exclusionOutranksDataless() {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png, cloudStatus: .dataless)],
            exclusions: ExclusionPolicy(ignoredRelativePaths: ["photo.png"])
        )

        #expect(result.skipped.map(\.reason) == [.excluded])
    }

    @Test("An accepted suggestion does not reach past an exclusion")
    func suggestionDoesNotOverrideExclusion() {
        let result = plan(
            [Fixture.file("receipt.pdf", type: Fixture.UTI.pdf)],
            exclusions: ExclusionPolicy(ignoredRelativePaths: ["receipt.pdf"]),
            acceptedSuggestions: ["receipt.pdf": "Finance"]
        )

        #expect(result.groups.isEmpty)
        #expect(result.skipped.map(\.reason) == [.excluded])
    }

    @Test("An accepted suggestion does not move a file that is not on disk")
    func suggestionDoesNotOverrideDataless() {
        let result = plan(
            [Fixture.file("receipt.pdf", type: Fixture.UTI.pdf, cloudStatus: .dataless)],
            acceptedSuggestions: ["receipt.pdf": "Finance"]
        )

        #expect(result.skipped.map(\.reason) == [.dataless])
    }

    @Test("A plain folder the user moves along is unsorted when no rule claims it")
    func movedFolderWithNoRuleIsUnsorted() {
        let result = plan([Fixture.folder("Projects")], options: TidyOptions(movesFolders: true))

        #expect(result.unsorted.map(\.relativePath) == ["Projects"])
    }

    /// Filing into another folder, "Images/" at the destination is not the
    /// "Images/" the file sits in, and leaving it behind would split a category.
    @Test("A file in a folder named like its category still moves when filing elsewhere")
    func notInPlaceWhenFilingIntoAnotherFolder() {
        let photo = Fixture.file("Images/photo.png", type: Fixture.UTI.png)
        let options = TidyOptions(includesSubfolders: true)

        let inPlace = plan([photo], options: options)
        let elsewhere = plan([photo], options: options, destinationIsSourceFolder: false)

        #expect(inPlace.skipped.map(\.reason) == [.alreadyInPlace])
        #expect(elsewhere.skipped.isEmpty)
        #expect(elsewhere.operations().map(\.destinationRelativePath) == ["Images/photo.png"])
    }

    @Test("Under a dated wrapper, only a file already inside the wrapped folder is in place")
    func alreadyInPlaceUnderAPrefix() {
        let result = plan(
            [
                Fixture.file("Tidied 2026-09-03/Images/photo.png", type: Fixture.UTI.png),
                Fixture.file("Images/other.png", type: Fixture.UTI.png)
            ],
            options: TidyOptions(includesSubfolders: true, destinationPrefix: "Tidied 2026-09-03")
        )

        #expect(result.skipped.map(\.id) == ["Tidied 2026-09-03/Images/photo.png"])
        #expect(
            result.operations().map(\.destinationRelativePath)
                == ["Tidied 2026-09-03/Images/other.png"]
        )
    }
}

@Suite("TidyPlanner — the order the preview shows")
struct TidyPlannerOrderingTests {
    private let planner = TidyPlanner()

    private func plan(
        _ candidates: [FileCandidate],
        acceptedSuggestions: [String: String] = [:]
    ) -> TidyPlan {
        planner.makePlan(
            candidates: candidates,
            rules: RuleSet(),
            acceptedSuggestions: acceptedSuggestions,
            now: Fixture.now
        )
    }

    @Test("Within a group, files keep the order the scan found them in")
    func entriesKeepScanOrder() {
        let result = plan([
            Fixture.file("c.png", type: Fixture.UTI.png),
            Fixture.file("a.png", type: Fixture.UTI.png),
            Fixture.file("b.png", type: Fixture.UTI.png)
        ])

        #expect(result.allEntries.map(\.candidate.name) == ["c.png", "a.png", "b.png"])
    }

    @Test("Accepted suggestions lead the preview, in the order of their folders")
    func suggestionsLeadInFolderOrder() {
        let result = plan(
            [
                Fixture.file("photo.png", type: Fixture.UTI.png),
                Fixture.file("zeta.pdf", type: Fixture.UTI.pdf),
                Fixture.file("alpha.pdf", type: Fixture.UTI.pdf)
            ],
            acceptedSuggestions: ["zeta.pdf": "Zeta", "alpha.pdf": "Alpha"]
        )

        #expect(
            result.groups.map(\.ruleID)
                == [RuleID("suggestion.Alpha"), RuleID("suggestion.Zeta"), KindRules.images.id]
        )
    }

    @Test("A suggestion keeps its own heading even when a rule files into the same folder")
    func suggestionIsNotMergedWithARule() {
        let result = plan(
            [
                Fixture.file("report.pdf", type: Fixture.UTI.pdf),
                Fixture.file("letter.txt", type: Fixture.UTI.plainText)
            ],
            acceptedSuggestions: ["letter.txt": "PDFs"]
        )

        #expect(result.groups.map(\.ruleID) == [RuleID("suggestion.PDFs"), KindRules.pdfs.id])
        #expect(result.groups.allSatisfy { $0.entries.count == 1 })
    }

    @Test("A suggested folder is tidied up before it is used")
    func suggestedFolderIsSanitised() {
        let result = plan(
            [Fixture.file("receipt.pdf", type: Fixture.UTI.pdf)],
            acceptedSuggestions: ["receipt.pdf": " Finance / Receipts "]
        )

        #expect(result.operations().map(\.destinationRelativePath) == ["Finance/Receipts/receipt.pdf"])
        #expect(result.groups.first?.title == "Finance/Receipts")
    }

    @Test("A blank suggestion is no suggestion, and the rule stands")
    func blankSuggestionIsIgnored() {
        let result = plan(
            [Fixture.file("receipt.pdf", type: Fixture.UTI.pdf)],
            acceptedSuggestions: ["receipt.pdf": "  "]
        )

        #expect(result.groups.map(\.ruleID) == [KindRules.pdfs.id])
    }

    @Test(
        "Rules are grouped by the folder they really name",
        arguments: [
            ("PDFs", "pdfs"),
            (" PDFs / ", "pdfs"),
            ("../PDFs", "pdfs"),
            ("Finance//Invoices", "finance/invoices")
        ]
    )
    func groupingFolderIsSanitised(destination: String, expected: String) {
        let rule = TidyRule(
            id: RuleID("custom.rule"),
            name: "Rule",
            destinationSubpath: destination,
            condition: .all([])
        )

        #expect(TidyPlanner.groupingFolder(of: rule) == expected)
    }
}

@Suite("TidyPlanner — the directories to inventory")
struct TidyPlannerInventoryDirectoryTests {
    private let planner = TidyPlanner()

    @Test("Only folders a file is really headed for are listed, once each and sorted")
    func listsOnlyRealDestinations() {
        let directories = planner.destinationDirectories(
            candidates: [
                Fixture.file("photo.png", type: Fixture.UTI.png),
                Fixture.file("clip.mp4", type: Fixture.UTI.movie),
                Fixture.file("other.png", type: Fixture.UTI.png),
                Fixture.file("mystery.xyzzy", type: Fixture.UTI.unknown),
                Fixture.file(".hidden.pdf", type: Fixture.UTI.pdf, isHidden: true),
                Fixture.file("nested/report.pdf", type: Fixture.UTI.pdf)
            ],
            rules: RuleSet(),
            now: Fixture.now
        )

        #expect(directories == ["Images", "Videos"])
    }

    @Test("An empty folder has nothing to inventory")
    func emptyFolder() {
        #expect(planner.destinationDirectories(candidates: [], rules: RuleSet(), now: Fixture.now).isEmpty)
    }

    @Test("A dated wrapper is part of every directory listed")
    func prefixIsIncluded() {
        let directories = planner.destinationDirectories(
            candidates: [Fixture.file("photo.png", type: Fixture.UTI.png)],
            rules: RuleSet(),
            options: TidyOptions(destinationPrefix: "Tidied 2026-09-03"),
            now: Fixture.now
        )

        #expect(directories == ["Tidied 2026-09-03/Images"])
    }

    @Test("Every directory the plan writes into was listed beforehand")
    func planStaysWithinTheListedDirectories() {
        let candidates = [
            Fixture.file("photo.png", type: Fixture.UTI.png),
            Fixture.file("Screenshot 2026-09-01 at 10.00.00.png", type: Fixture.UTI.png),
            Fixture.file("notes.txt", type: Fixture.UTI.plainText),
            Fixture.file("receipt.pdf", type: Fixture.UTI.pdf)
        ]
        let suggestions = ["receipt.pdf": "Finance"]

        let listed = planner.destinationDirectories(
            candidates: candidates,
            rules: RuleSet(),
            acceptedSuggestions: suggestions,
            now: Fixture.now
        )
        let planned = planner.makePlan(
            candidates: candidates,
            rules: RuleSet(),
            acceptedSuggestions: suggestions,
            now: Fixture.now
        )

        #expect(planned.allEntries.count == 4)
        #expect(Set(planned.allEntries.map(\.destinationDirectory)).isSubset(of: Set(listed)))
    }
}

@Suite("TidyPlan — the other file in a clash between two moving")
struct ClashPartnerTests {
    private func plan(
        _ candidates: [FileCandidate],
        inventory: DestinationInventory = .empty
    ) -> TidyPlan {
        TidyPlanner().makePlan(
            candidates: candidates,
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true),
            inventory: inventory,
            now: Fixture.now
        )
    }

    @Test("Two files after one name: each later one is matched to the one holding it")
    func partnerHoldsTheName() throws {
        let result = plan([
            Fixture.file("a/photo.png", type: Fixture.UTI.png),
            Fixture.file("b/photo.png", type: Fixture.UTI.png),
            Fixture.file("c/photo.png", type: Fixture.UTI.png)
        ])
        let entries = result.allEntries

        #expect(result.clashPartner(of: entries[0]) == nil)
        #expect(result.clashPartner(of: entries[1])?.id == "a/photo.png")
        #expect(result.clashPartner(of: entries[2])?.id == "a/photo.png")
    }

    @Test("Names that differ only in case are one name, as on the volume")
    func partnerIgnoresCase() throws {
        let result = plan([
            Fixture.file("a/Photo.png", type: Fixture.UTI.png),
            Fixture.file("b/photo.PNG", type: Fixture.UTI.png)
        ])

        let second = try #require(result.allEntries.last)
        #expect(result.clashPartner(of: second)?.id == "a/Photo.png")
    }

    /// The name a later file wants can be one the plan reserved as another's
    /// Keep Both number: that other file is the one in the way.
    @Test("A file wanting another's reserved number is matched to that file")
    func partnerHoldsTheNumber() throws {
        let result = plan(
            [
                Fixture.file("photo.png", type: Fixture.UTI.png),
                Fixture.file("sub/photo 2.png", type: Fixture.UTI.png)
            ],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        let second = try #require(result.allEntries.last)
        #expect(second.conflict == .planCollision)
        #expect(result.clashPartner(of: second)?.id == "photo.png")
    }

    /// The plan lists its files group by group, rule by rule — not in the
    /// order they were planned. Two rules filing into one folder put the
    /// second rule's files first in the merged group when that rule comes
    /// first in the list, so the first file of a name in the plan's list is
    /// not always the one that took the name.
    @Test("Two rules sharing a folder, listed out of planning order: the partner is still the file that took the name")
    func partnerFollowsPlanningOrder() throws {
        let big = TidyRule(
            id: RuleID("custom.big"),
            name: "Big",
            destinationSubpath: "Images",
            condition: .largerThan(bytes: 1_000_000)
        )
        let any = TidyRule(
            id: RuleID("custom.any"),
            name: "Any",
            destinationSubpath: "Images",
            condition: .pathExtensionIn(["png"])
        )
        let result = TidyPlanner().makePlan(
            candidates: [
                Fixture.file("a/photo.png"),
                Fixture.file("b/photo.png", byteSize: 2_000_000),
                Fixture.file("c/photo.png")
            ],
            rules: RuleSet(custom: [big, any], builtIn: []),
            options: TidyOptions(includesSubfolders: true),
            inventory: .empty,
            now: Fixture.now
        )

        // Big's file leads the merged group, though it was planned second.
        #expect(result.allEntries.map(\.id) == ["b/photo.png", "a/photo.png", "c/photo.png"])
        let third = try #require(result.allEntries.last)
        #expect(third.conflict == .planCollision)
        #expect(result.clashPartner(of: third)?.id == "a/photo.png")
        let second = try #require(result.allEntries.first)
        #expect(result.clashPartner(of: second)?.id == "a/photo.png")
    }

    @Test("A partner the plan no longer holds is none, and only a collision records one")
    func partnerOnlyForCollisions() {
        let orphan = PlanEntry(
            candidate: Fixture.file("b/photo.png"),
            ruleID: RuleID("rule"),
            destinationDirectory: "Images",
            intendedName: "photo.png",
            conflict: .planCollision,
            clashesWith: "gone/photo.png"
        )
        let existing = PlanEntry(
            candidate: Fixture.file("c/photo.png"),
            ruleID: RuleID("rule"),
            destinationDirectory: "Images",
            intendedName: "photo.png",
            conflict: .existingFile,
            clashesWith: "b/photo.png"
        )
        let plan = TidyPlan(groups: [PlanGroup(ruleID: RuleID("rule"), title: "Images", entries: [orphan, existing])])

        #expect(plan.clashPartner(of: orphan) == nil)
        #expect(existing.clashesWith == nil)
        #expect(plan.clashPartner(of: existing) == nil)
    }

    @Test("A plan stored before partners were noted still reads back, with none")
    func olderPlanDecodes() throws {
        let entry = PlanEntry(
            candidate: Fixture.file("b/photo.png"),
            ruleID: RuleID("rule"),
            destinationDirectory: "Images",
            intendedName: "photo.png",
            conflict: .planCollision,
            clashesWith: "a/photo.png"
        )
        var stored = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry)) as? [String: Any]
        )
        stored["clashesWith"] = nil

        let decoded = try JSONDecoder().decode(
            PlanEntry.self,
            from: JSONSerialization.data(withJSONObject: stored)
        )

        #expect(decoded.clashesWith == nil)
        #expect(decoded.conflict == .planCollision)
    }

    @Test("A clash with a file already there has no partner in the plan")
    func existingFileHasNoPartner() throws {
        let result = plan(
            [Fixture.file("photo.png", type: Fixture.UTI.png)],
            inventory: DestinationInventory(namesByDirectory: ["Images": ["photo.png"]])
        )

        let entry = try #require(result.allEntries.first)
        #expect(entry.conflict == .existingFile)
        #expect(result.clashPartner(of: entry) == nil)
    }
}
