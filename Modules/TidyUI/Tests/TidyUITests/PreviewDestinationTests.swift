import Foundation
import Testing
import TidyDomain
@testable import TidyUI

/// Spec 03 §4.2 asks a file row for its destination. The heading above already
/// answers for most rows, so the question is when it stops answering — and both
/// cases where it does were silent before this.
@Suite("The preview says where each file is going")
struct PreviewDestinationTests {
    private func entry(
        _ name: String,
        directory: String = "Images",
        intendedName: String? = nil,
        numberedName: String? = nil,
        resolution: ConflictResolution = .keepBoth
    ) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name),
            ruleID: RuleID("custom.images"),
            destinationDirectory: directory,
            intendedName: intendedName ?? name,
            numberedName: numberedName,
            conflict: numberedName == nil ? nil : .existingFile,
            resolution: resolution
        )
    }

    private func group(_ entries: [PlanEntry]) -> PlanGroup {
        PlanGroup(ruleID: RuleID("custom.images"), title: "Images", entries: entries)
    }

    @Test("A file keeping its name in the group's one folder needs no second line")
    func unchangedFileSaysNothing() {
        let only = entry("a.png")
        #expect(PreviewView.destinationToShow(for: only, in: group([only])) == nil)
    }

    /// The Critical this closes: `resolvedName` is what lands on disk and what
    /// undo restores from, and no screen read it. A renaming rule renamed
    /// files the user had approved by their old names.
    @Test("A file the rule renames says the name it will get")
    func renamedFileSaysItsNewName() {
        let renamed = entry("Screenshot 2026-08-30.png", intendedName: "2026-08-30 Screenshot.png")
        #expect(
            PreviewView.destinationToShow(for: renamed, in: group([renamed]))
                == "2026-08-30 Screenshot.png"
        )
    }

    /// Keep-both is the default resolution and works by numbering, so this is
    /// the common path rather than an edge of one.
    @Test("A file numbered to keep both says the number it will get")
    func numberedFileSaysItsNewName() {
        let numbered = entry("report.pdf", numberedName: "report 2.pdf")
        #expect(
            PreviewView.destinationToShow(for: numbered, in: group([numbered]))
                == "report 2.pdf"
        )
    }

    @Test("A file in a group with no single folder says its whole path")
    func fileInDatedGroupSaysItsFolder() {
        let august = entry("a.png", directory: "Screenshots/2026-08")
        let september = entry("b.png", directory: "Screenshots/2026-09")
        let dated = group([august, september])

        // Both, not only the one the heading would have named.
        #expect(
            PreviewView.destinationToShow(for: august, in: dated) == "Screenshots/2026-08/a.png"
        )
        #expect(
            PreviewView.destinationToShow(for: september, in: dated) == "Screenshots/2026-09/b.png"
        )
    }

    @Test("A file switched to Replace says it keeps its own name")
    func replacingFileSaysItsOwnName() {
        let replacing = entry("report.pdf", numberedName: "report 2.pdf", resolution: .replace)
        #expect(PreviewView.destinationToShow(for: replacing, in: group([replacing])) == nil)
    }

    @Test("A file that is going nowhere is given no destination to read")
    func skippedFileSaysNothing() {
        let skipped = entry("report.pdf", numberedName: "report 2.pdf", resolution: .skip)
        #expect(PreviewView.destinationToShow(for: skipped, in: group([skipped])) == nil)
    }

    @Test("A skipped file in a dated group is still going nowhere")
    func skippedFileInDatedGroupSaysNothing() {
        let skipped = entry("a.png", directory: "Screenshots/2026-08", resolution: .skip)
        let other = entry("b.png", directory: "Screenshots/2026-09")
        #expect(PreviewView.destinationToShow(for: skipped, in: group([skipped, other])) == nil)
    }
}
