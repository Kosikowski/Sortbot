import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

@Suite("PlanDigest — what every layout reads from a plan")
struct PlanDigestTests {
    private func entry(
        _ name: String,
        in directory: String = "Images",
        conflict: ConflictKind? = nil,
        cloud: CloudStatus = .local,
        selected: Bool = true
    ) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name, cloudStatus: cloud),
            ruleID: RuleID("builtin.images"),
            destinationDirectory: directory,
            intendedName: name,
            numberedName: conflict == nil ? nil : "2 \(name)",
            conflict: conflict,
            isSelected: selected
        )
    }

    private func plan(_ entries: [PlanEntry], unsorted: [String] = []) -> TidyPlan {
        TidyPlan(
            groups: [
                PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: entries)
            ],
            unsorted: unsorted.map { FileCandidate(relativePath: $0) }
        )
    }

    @Test("A file needs a look for each reason it has, most pressing first")
    func attentionReasons() throws {
        let clash = entry("a.png", conflict: .existingFile, cloud: .dataless, selected: false)
        // A ticked file beside it, so the group is not switched off whole.
        let digest = PlanDigest(plan: plan([clash, entry("b.png")]))

        #expect(digest.attention(for: clash) == [.nameClash, .download, .unticked])
    }

    /// Unticking a group is one decision, shown by its own checkbox. Counted
    /// file by file it put a 2,000-file group into the Workbench's queue and
    /// unfolded every one of its files in Before & After.
    @Test("A group switched off as a whole is one decision, not a file per row")
    func switchedOffGroupIsOneDecision() {
        let off = (1 ... 2_000).map { entry("IMG_\($0).HEIC", selected: false) }
        let digest = PlanDigest(plan: plan(off))

        #expect(PlanDigest.isSwitchedOff(digest.plan.groups[0]))
        #expect(digest.needsALookCount == 0)
        #expect(digest.entriesNeedingALook.isEmpty)
        #expect(digest.entriesNeedingALook(in: digest.plan.groups[0]).isEmpty)
        #expect(digest.attention(for: off[0]).isEmpty)
        #expect(digest.fate(of: off[0]) == .stays)
    }

    @Test("A clash or a download in a switched-off group still needs a look")
    func switchedOffGroupKeepsItsOtherReasons() {
        let clash = entry("logo.png", conflict: .existingFile, selected: false)
        let cloud = entry("cloud.heic", cloud: .dataless, selected: false)
        let digest = PlanDigest(plan: plan([clash, cloud, entry("plain.png", selected: false)]))

        #expect(digest.attention(for: clash) == [.nameClash])
        #expect(digest.attention(for: cloud) == [.download])
        #expect(digest.needsALookCount == 2)
    }

    @Test("Ticking one file of a switched-off group makes the rest unticked files again")
    func oneTickedFileTurnsTheGroupBackOn() {
        var plan = plan((1 ... 5).map { entry("doc\($0).pdf", selected: false) })
        plan.setSelected(true, entryID: "doc3.pdf")
        let digest = PlanDigest(plan: plan)

        #expect(!PlanDigest.isSwitchedOff(digest.plan.groups[0]))
        #expect(digest.needsALookCount == 4)
        #expect(digest.entriesNeedingALook.map(\.attention) == [.unticked])
    }

    @Test("An empty group is not switched off: there is nothing in it to switch")
    func emptyGroupIsNotSwitchedOff() {
        #expect(!PlanDigest.isSwitchedOff(PlanGroup(ruleID: RuleID("x"), title: "X", entries: [])))
    }

    @Test("A file changed from the queue stays under the reason it was listed for")
    func keptFilesStayUnderTheirReason() {
        let ticked = entry("was-unticked.png")
        let digest = PlanDigest(plan: plan([ticked, entry("clash.png", conflict: .existingFile)]))

        let sections = digest.entriesNeedingALook(keeping: [ticked.id: .unticked])

        #expect(sections.map(\.attention) == [.nameClash, .unticked])
        #expect(sections.last?.entries.map(\.id) == ["was-unticked.png"])
        #expect(digest.needsALookCount == 1)
    }

    @Test("A plain file does not need a look, and folds away")
    func plainFileFolds() {
        let plain = entry("plain.png")
        let clash = entry("clash.png", conflict: .existingFile)
        let digest = PlanDigest(plan: plan([plain, clash]))

        #expect(digest.entriesNeedingALook(in: digest.plan.groups[0]).map(\.id) == ["clash.png"])
        #expect(digest.needsALookCount == 1)
    }

    @Test("A suggestion makes a file worth a look")
    func suggestionNeedsALook() throws {
        let receipt = entry("receipt.pdf", in: "PDFs")
        let suggestion = try #require(
            CategorySuggestion(relativePath: "receipt.pdf", category: .receipt)
        )
        let digest = PlanDigest(plan: plan([receipt]), suggestions: [suggestion])

        #expect(digest.attention(for: receipt) == [.suggestion])
        #expect(digest.suggestion(for: receipt) == suggestion)
    }

    @Test("Each file needing a look is listed once, under its first reason")
    func needsALookGroupsDoNotDoubleCount() {
        let digest = PlanDigest(plan: plan([
            entry("a.png", conflict: .existingFile, cloud: .dataless),
            entry("b.png", cloud: .dataless),
            entry("c.png", selected: false)
        ]))

        let groups = digest.entriesNeedingALook
        #expect(groups.map(\.attention) == [.nameClash, .download, .unticked])
        #expect(groups.map { $0.entries.map(\.id) } == [["a.png"], ["b.png"], ["c.png"]])
    }

    @Test("Every file has a fate, and the counts add up to the folder")
    func fatesAndCounts() {
        let moving = entry("moving.png")
        let unticked = entry("unticked.png", selected: false)
        let digest = PlanDigest(plan: plan([moving, unticked], unsorted: ["mystery.xyz"]))

        #expect(digest.fate(of: moving) == .moves)
        #expect(digest.fate(of: unticked) == .needsALook)
        #expect(digest.fate(of: nil) == .stays)
        #expect(digest.movingCount + digest.stayingCount == 3)
        #expect(
            digest.candidatesByName.map(\.name) == ["moving.png", "mystery.xyz", "unticked.png"]
        )
    }

    @Test("Files are listed the way the Finder sorts them")
    func finderOrder() {
        let digest = PlanDigest(
            plan: plan([entry("IMG 10.png"), entry("IMG 9.png"), entry("a.png")])
        )
        #expect(digest.candidatesByName.map(\.name) == ["a.png", "IMG 9.png", "IMG 10.png"])
    }
}

@Suite("TidiedFolder — where a tidy put the files")
struct TidiedFolderTests {
    private func movingEntry(_ name: String, to directory: String) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name),
            ruleID: RuleID("rule"),
            destinationDirectory: directory,
            intendedName: name
        )
    }

    private func failure(_ name: String) -> MoveFailure {
        MoveFailure(
            operation: FileOperation(
                sourceRelativePath: name,
                destinationRelativePath: "x/\(name)",
                resolution: .keepBoth
            ),
            reason: "failed"
        )
    }

    @Test("Each folder counts what arrived, less what failed")
    func countsLessFailures() {
        let plan = TidyPlan(groups: [
            PlanGroup(ruleID: RuleID("images"), title: "Images", entries: [
                movingEntry("a.png", to: "Images"), movingEntry("b.png", to: "Images")
            ]),
            PlanGroup(
                ruleID: RuleID("pdfs"),
                title: "PDFs",
                entries: [movingEntry("c.pdf", to: "PDFs")]
            )
        ])

        let folders = TidiedFolder.list(plan: plan, failures: [failure("b.png"), failure("c.pdf")])

        #expect(folders == [TidiedFolder(groupID: RuleID("images"), title: "Images", directory: "Images", count: 1)])
    }

    @Test("A dated rule's files are listed under their parent, a folder per period")
    func datedGroupsNest() {
        let plan = TidyPlan(groups: [
            PlanGroup(ruleID: RuleID("screens"), title: "Screenshots by month", entries: [
                movingEntry("a.png", to: "Screenshots/2026-09"),
                movingEntry("b.png", to: "Screenshots/2026-09"),
                movingEntry("c.png", to: "Screenshots/2026-08")
            ])
        ])

        let folder = TidiedFolder.list(plan: plan, failures: []).first

        #expect(folder?.directory == "Screenshots")
        #expect(folder?.count == 3)
        #expect(folder?.subfolders.map(\.title) == ["2026-09", "2026-08"])
        #expect(folder?.subfolders.map(\.count) == [2, 1])
    }

    @Test("A skipped or unticked file never counts as having arrived")
    func onlyMovingEntriesCount() {
        var plan = TidyPlan(groups: [
            PlanGroup(ruleID: RuleID("images"), title: "Images", entries: [
                movingEntry("a.png", to: "Images"), movingEntry("b.png", to: "Images")
            ])
        ])
        plan.setSelected(false, entryID: "b.png")

        #expect(TidiedFolder.list(plan: plan, failures: []).first?.count == 1)
    }
}
