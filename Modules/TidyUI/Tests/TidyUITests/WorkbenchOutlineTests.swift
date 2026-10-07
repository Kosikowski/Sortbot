import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

@Suite("Workbench — what the sidebar lists and what it opens on")
struct WorkbenchOutlineTests {
    private func entry(
        _ name: String,
        in directory: String = "Images",
        rule: String = "builtin.images",
        conflict: ConflictKind? = nil,
        cloud: CloudStatus = .local,
        selected: Bool = true
    ) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name, cloudStatus: cloud),
            ruleID: RuleID(rule),
            destinationDirectory: directory,
            intendedName: name,
            numberedName: conflict == nil ? nil : "2 \(name)",
            conflict: conflict,
            isSelected: selected
        )
    }

    private func images(_ entries: [PlanEntry]) -> PlanGroup {
        PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: entries)
    }

    private func makeOutline(
        _ groups: [PlanGroup],
        unsorted: [String] = [],
        skipped: [String] = []
    ) -> WorkbenchOutline {
        WorkbenchOutline(digest: PlanDigest(plan: TidyPlan(
            groups: groups,
            unsorted: unsorted.map { FileCandidate(relativePath: $0) },
            skipped: skipped.map {
                SkippedEntry(candidate: FileCandidate(relativePath: $0), reason: .excluded)
            }
        )))
    }

    @Test("A plan with something to check opens on the queue")
    func opensOnTheQueue() {
        let outline = makeOutline([
            images([entry("a.png"), entry("b.png", conflict: .existingFile)])
        ])

        #expect(outline.needsALookCount == 1)
        #expect(outline.defaultSelection == .needsALook)
    }

    @Test("A plan with nothing to check opens on its first folder")
    func opensOnTheFirstFolder() {
        let outline = makeOutline([images([entry("a.png")])])

        #expect(outline.defaultSelection == .group(RuleID("builtin.images")))
    }

    @Test("A plan that moves nothing opens on what stays")
    func opensOnWhatStays() {
        #expect(makeOutline([], unsorted: ["mystery"]).defaultSelection == .unsorted)
        #expect(makeOutline([], skipped: ["ignored"]).defaultSelection == .skipped)
    }

    /// Accepting a suggestion for the only file in a folder takes the folder
    /// away. The detail must not be left pointing at it.
    @Test("A selection that no longer names anything falls back to the default")
    func vanishedSelectionFallsBack() {
        let outline = makeOutline([images([entry("a.png")])])

        #expect(outline.resolve(.group(RuleID("gone"))) == .group(RuleID("builtin.images")))
        #expect(outline.resolve(.unsorted) == .group(RuleID("builtin.images")))
        #expect(outline.resolve(nil) == .group(RuleID("builtin.images")))
        #expect(outline.resolve(.needsALook) == .needsALook)
    }

    @Test("A folder counts what will move, and says so when that is not all of it")
    func partialFolderCounts() throws {
        let outline = makeOutline([images([
            entry("a.png"),
            entry("b.png", selected: false),
            entry("c.png")
        ])])
        let images = try #require(outline.destinations.first)

        #expect(images.moving == 2)
        #expect(images.total == 3)
        #expect(images.countText == "2 of 3")
        #expect(WorkbenchOutline.countText(moving: 3, total: 3) == "3")
    }

    @Test("A folder is drawn as its category, or as what most of its files are")
    func symbols() {
        #expect(GroupSymbol.symbol(for: images([entry("a.png")])) == "photo")

        let custom = PlanGroup(ruleID: RuleID("custom.stuff"), title: "Stuff", entries: [
            entry("a", rule: "custom.stuff"),
            entry("b", rule: "custom.stuff")
        ])
        #expect(GroupSymbol.symbol(for: custom) == "doc")
        #expect(
            GroupSymbol.symbol(
                for: PlanGroup(ruleID: RuleID("custom.empty"), title: "Empty", entries: [])
            ) == "folder"
        )
    }

    @Test("The queue lists each file once, under its most pressing reason")
    func queueSections() {
        let digest = PlanDigest(plan: TidyPlan(groups: [images([
            entry("clash.png", conflict: .existingFile, cloud: .dataless),
            entry("cloud.png", cloud: .dataless),
            entry("plain.png")
        ])]))

        let sections = WorkbenchQueueSection.sections(of: digest)

        #expect(sections.map(\.attention) == [.nameClash, .download])
        #expect(sections.map { $0.entries.map(\.id) } == [["clash.png"], ["cloud.png"]])
    }

    /// Unticking a 2,000-file folder put a badge of 2,000 on the queue and
    /// 2,000 rows in it, every one saying what the folder's own box said.
    @Test("A folder switched off as a whole adds nothing to the queue")
    func switchedOffFolderIsNotQueued() {
        let off = (1 ... 2_000).map { entry("IMG_\($0).HEIC", selected: false) }
        let outline = makeOutline([
            images(off),
            PlanGroup(ruleID: RuleID("builtin.pdfs"), title: "PDFs", entries: [
                entry("a.pdf", in: "PDFs", rule: "builtin.pdfs"),
                entry("b.pdf", in: "PDFs", rule: "builtin.pdfs", selected: false)
            ])
        ])

        #expect(outline.needsALookCount == 1)
        #expect(outline.destinations.first?.moving == 0)
    }

    /// The queue's own checkbox is how an unticked file is ticked from it.
    /// Ticked, the file needs no look, and its row vanished from under the
    /// click with no box left to untick it again by.
    @Test("A file ticked from the queue stays in it, under Unticked")
    func tickedFromTheQueueStays() {
        var plan = TidyPlan(groups: [images([entry("a.png"), entry("b.png", selected: false)])])
        plan.setSelected(true, entryID: "b.png")
        let digest = PlanDigest(plan: plan)

        #expect(WorkbenchQueueSection.sections(of: digest).isEmpty)
        let kept = WorkbenchQueueSection.sections(of: digest, keeping: ["b.png": .unticked])
        #expect(kept.map(\.attention) == [.unticked])
        #expect(kept.first?.entries.map(\.id) == ["b.png"])
    }
}

@Suite("Workbench — where the tables say files land")
struct WorkbenchMoveTests {
    private func entry(
        _ name: String,
        to directory: String,
        intendedName: String? = nil
    ) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name),
            ruleID: RuleID("rule"),
            destinationDirectory: directory,
            intendedName: intendedName ?? name
        )
    }

    private func failure(_ name: String) -> MoveFailure {
        MoveFailure(
            operation: FileOperation(
                sourceRelativePath: name,
                destinationRelativePath: "Images/\(name)",
                resolution: .keepBoth
            ),
            reason: "failed"
        )
    }

    @Test("A file that keeps its name is shown by its folder; a renamed one by its new path")
    func folderOrFullPath() {
        let plan = TidyPlan(groups: [PlanGroup(ruleID: RuleID("rule"), title: "Shots", entries: [
            entry("a.png", to: "Images"),
            entry("Screenshot 1.png", to: "Shots/2026-09", intendedName: "2026-09-22 Shot.png")
        ])])

        let moves = WorkbenchMove.moves(in: plan)

        #expect(moves.map(\.nowIn) == ["Images", "Shots/2026-09/2026-09-22 Shot.png"])
    }

    @Test("Paths read from the folder filed into, when it was not the tidied one")
    func prefixedWithTheDestination() {
        let plan = TidyPlan(groups: [PlanGroup(ruleID: RuleID("rule"), title: "Images", entries: [
            entry("a.png", to: "Images")
        ])])

        let moves = WorkbenchMove.moves(in: plan, destination: "Sorted")

        #expect(moves.map(\.nowIn) == ["Sorted/Images"])
    }

    @Test("Files that failed, were unticked or were skipped are not listed as moved")
    func onlyWhatMoved() {
        var plan = TidyPlan(groups: [PlanGroup(ruleID: RuleID("rule"), title: "Images", entries: [
            entry("a.png", to: "Images"),
            entry("b.png", to: "Images"),
            entry("c.png", to: "Images")
        ])])
        plan.setSelected(false, entryID: "c.png")

        let moves = WorkbenchMove.moves(in: plan, failures: [failure("b.png")])

        #expect(moves.map(\.id) == ["a.png"])
    }

    @Test("A clash says where it lands under the resolution chosen, and nothing when skipped")
    func clashLanding() {
        var clash = PlanEntry(
            candidate: FileCandidate(relativePath: "report.pdf"),
            ruleID: RuleID("rule"),
            destinationDirectory: "PDFs",
            intendedName: "report.pdf",
            numberedName: "report 2.pdf",
            conflict: .existingFile
        )

        #expect(
            WorkbenchNote.clashLanding(for: clash, destination: "Sorted")
                == "Sorted/PDFs/report 2.pdf"
        )

        clash.setResolution(.replace)
        #expect(WorkbenchNote.clashLanding(for: clash, destination: nil) == "PDFs/report.pdf")

        clash.setResolution(.skip)
        #expect(WorkbenchNote.clashLanding(for: clash, destination: nil) == nil)
    }

    /// The heading names the folder a dated rule's period folders share, so
    /// the column starts from there instead of cutting the whole path in half.
    @Test("A dated file's landing starts from the folder its heading names")
    func datedLandingStartsFromTheSharedParent() {
        let first = entry(
            "Screenshot 1.png",
            to: "Shots/2026-09",
            intendedName: "2026-09-22 Shot.png"
        )
        let second = entry("Screenshot 2.png", to: "Shots/2026-08")
        let group = PlanGroup(ruleID: RuleID("rule"), title: "Shots", entries: [first, second])

        #expect(WorkbenchNote.sharedParent(of: group) == "Shots")
        #expect(WorkbenchNote.landing(for: first, in: group) == "2026-09/2026-09-22 Shot.png")
        #expect(WorkbenchNote.landing(for: second, in: group) == "2026-08/Screenshot 2.png")
    }

    @Test("An ordinary folder's file says only a new name, and nothing when it keeps its own")
    func ordinaryLanding() {
        let renamed = entry("a.png", to: "Images", intendedName: "b.png")
        let plain = entry("c.png", to: "Images")
        let group = PlanGroup(ruleID: RuleID("rule"), title: "Images", entries: [renamed, plain])

        #expect(WorkbenchNote.sharedParent(of: group) == nil)
        #expect(WorkbenchNote.landing(for: renamed, in: group) == "b.png")
        #expect(WorkbenchNote.landing(for: plain, in: group) == nil)
    }
}

/// The Workbench's own counted sentences. Polish puts a count after "do" and
/// after a gerund in the genitive — "do 2 folderów", "Przenoszenie 2 plików" —
/// which the ordinary "%lld files" forms would get wrong.
@Suite("Workbench — counted sentences read correctly in both languages")
struct WorkbenchWordingTests {
    private func format(_ key: String, _ language: String, _ arguments: any CVarArg...) throws
        -> String {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: template, locale: Locale(identifier: language), arguments: arguments)
    }

    @Test("A dated folder's heading binds each count to its word")
    func datedHeading() throws {
        let key = "Move %lld of %lld into %lld folders in %@"
        #expect(
            try format(key, "en", 16, 16, 2, "Sorted/Shots")
                == "Move 16 of 16 into 2 folders in Sorted/Shots"
        )
        #expect(
            try format(key, "pl", 16, 16, 2, "Sorted/Shots")
                == "Przenieś 16 z 16 do 2 folderów w Sorted/Shots"
        )
        #expect(try format(key, "pl", 1, 1, 1, "A") == "Przenieś 1 z 1 do 1 folderu w A")
    }

    @Test("What a tidy is moving is said in the genitive in Polish")
    func tidyingSentence() throws {
        let key = "Moving %lld files into %lld folders"
        #expect(try format(key, "en", 1, 1) == "Moving 1 file into 1 folder")
        #expect(try format(key, "pl", 1, 1) == "Przenoszenie 1 pliku do 1 folderu")
        #expect(try format(key, "pl", 22, 3) == "Przenoszenie 22 plików do 3 folderów")
        #expect(try format("Moving %lld files", "pl", 2) == "Przenoszenie 2 plików")
    }
}
