import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// A ⇧-click picks a run of files for a rule. Taken over the plan's own order,
/// it swept in files in closed groups and behind "more", which the new rule
/// was then drafted from without the person ever seeing them.
@MainActor
@Suite("A ⇧-click run takes in only the files on screen")
struct PickRunTests {
    private let images = RuleID("builtin.images")
    private let pdfs = RuleID("builtin.pdfs")

    private func entry(_ name: String, rule: RuleID, conflict: ConflictKind? = nil) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name),
            ruleID: rule,
            destinationDirectory: "Folder",
            intendedName: name,
            numberedName: conflict == nil ? nil : "2 \(name)",
            conflict: conflict
        )
    }

    /// Images with a clash and five ordinary files, then PDFs, then two files
    /// no rule took.
    private var plan: TidyPlan {
        let ordinary = (1 ... 5).map { entry("IMG_\($0).HEIC", rule: images) }
        return TidyPlan(
            groups: [
                PlanGroup(
                    ruleID: images,
                    title: "Images",
                    entries: [entry("logo.png", rule: images, conflict: .existingFile)] + ordinary
                ),
                PlanGroup(ruleID: pdfs, title: "PDFs", entries: [entry("a.pdf", rule: pdfs), entry("b.pdf", rule: pdfs)])
            ],
            unsorted: [FileCandidate(relativePath: "x.xyz"), FileCandidate(relativePath: "y.xyz")]
        )
    }

    @Test("The run is over the order given, and nothing outside it")
    func runIsOverTheShownOrder() {
        let viewModel = MainViewModel(workflow: PreviewWorkflow())

        viewModel.pick("logo.png", .alone)
        viewModel.pick("b.pdf", .extend(over: ["logo.png", "a.pdf", "b.pdf"]))

        #expect(viewModel.pickedForRule == ["logo.png", "a.pdf", "b.pdf"])
    }

    @Test("A run from a file no longer on screen picks just the one clicked")
    func runFromAHiddenAnchor() {
        let viewModel = MainViewModel(workflow: PreviewWorkflow())

        viewModel.pick("IMG_3.HEIC", .alone)
        viewModel.pick("b.pdf", .extend(over: ["logo.png", "a.pdf", "b.pdf"]))

        #expect(viewModel.pickedForRule == ["b.pdf"])
    }

    @Test("Classic: a closed group's files are not on screen")
    func classicLeavesOutClosedGroups() {
        let shown = PreviewView.pickableFiles(in: plan) { $0 != images }

        #expect(shown == ["a.pdf", "b.pdf", "x.xyz", "y.xyz"])
    }

    @Test("Ledger: files folded behind “more” are not on screen until shown")
    func ledgerLeavesOutFoldedFiles() {
        let digest = PlanDigest(plan: plan)
        func shown(showingAll: Set<PlanGroup.ID>, isExpanded: @escaping (PlanGroup.ID) -> Bool = { _ in true }) -> [String] {
            LedgerPreviewView.pickableFiles(in: LedgerPreviewView.rows(
                digest,
                notice: nil,
                isExpanded: isExpanded,
                hasSuggestion: { _ in false },
                showingAll: showingAll,
                touched: [],
                showsAllUnsorted: false
            ))
        }

        #expect(shown(showingAll: []) == ["logo.png", "a.pdf", "b.pdf", "x.xyz", "y.xyz"])
        #expect(shown(showingAll: [images]).count == 10)
        #expect(shown(showingAll: [], isExpanded: { $0 != pdfs }) == ["logo.png", "x.xyz", "y.xyz"])
    }

    @Test("Before & After: the run is over exactly the file rows the tree draws")
    func beforeAfterIsTheDrawnFiles() {
        let digest = PlanDigest(plan: plan)
        let rows = BeforeAfterTree.rows(digest: digest, isExpanded: { $0 != pdfs }, folding: BeforeAfterFolding())
        let drawn = rows.compactMap { row -> String? in
            switch row {
            case let .file(file): file.entry.id
            case let .unsortedFile(candidate): candidate.relativePath
            default: nil
            }
        }

        #expect(BeforeAfterTree.pickableFiles(in: rows) == drawn)
        #expect(!drawn.contains("a.pdf"))
        #expect(!drawn.contains("IMG_4.HEIC"))
    }
}
