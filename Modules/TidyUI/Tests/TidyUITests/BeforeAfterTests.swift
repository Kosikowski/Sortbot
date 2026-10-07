import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

@Suite("Before & After — the tiles in the Now pane")
struct BeforeAfterTileTests {
    private var digest: PlanDigest {
        PlanDigest(plan: PreviewSamples.plan, suggestions: PreviewSamples.suggestions)
    }

    @Test("Every tile is styled by the file's fate, read once rather than per tile")
    func tilesFollowFates() {
        let digest = digest
        let field = BeforeAfterTileField.preview(digest)
        let entries = Dictionary(
            uniqueKeysWithValues: digest.plan.allEntries.map { ($0.id, $0) }
        )

        for tile in field.tiles {
            let fate = digest.fate(of: entries[tile.id])
            #expect(tile.isFlagged == (fate == .needsALook), "\(tile.id)")
            if fate == .moves { #expect(tile.look == .filled, "\(tile.id)") }
            if fate == .stays { #expect(tile.look == .outlined, "\(tile.id)") }
        }
    }

    @Test("The tiles are the folder as the Finder lists it, and the key adds up")
    func orderAndCounts() {
        let digest = digest
        let field = BeforeAfterTileField.preview(digest)

        #expect(field.tiles.map(\.id) == digest.candidatesByName.map(\.id))
        #expect(field.filledCount == digest.movingCount)
        #expect(field.outlinedCount == digest.stayingCount)
        #expect(field.flaggedCount == digest.needsALookCount)
    }

    @Test("The file a caution names is ringed, and only that one")
    func cautionSubject() {
        let field = BeforeAfterTileField.preview(digest)

        #expect(field.tiles.filter(\.isCautionSubject).map(\.id) == ["Sortbot.xcodeproj"])
    }

    @Test("After the tidy, moved files leave their places empty and failures stay flagged")
    func doneField() {
        let plan = PreviewSamples.plan
        let failures = PreviewSamples.receipt.failures
        let field = BeforeAfterTileField.done(plan: plan, failures: failures)

        #expect(field.ghostCount == plan.movingCount - failures.count)
        #expect(field.flaggedCount == failures.count)
        #expect(field.outlinedCount == plan.candidateCount - field.ghostCount)
        for failure in failures {
            let tile = field.tiles.first { $0.id == failure.operation.sourceRelativePath }
            #expect(tile?.look == .outlined)
            #expect(tile?.isFlagged == true)
        }
    }

    @Test("After a full undo every file is back and none is singled out")
    func undoneField() {
        let receipt = UndoReceipt(recordID: UUID(), restoredCount: 126, failures: [], state: .fullyUndone)
        let field = BeforeAfterTileField.undone(plan: PreviewSamples.plan, receipt: receipt)

        #expect(field.filledCount == PreviewSamples.plan.candidateCount)
        #expect(field.flaggedCount == 0)
        #expect(field.tiles.allSatisfy { !$0.isCautionSubject })
    }

    /// Every tile was drawn back whatever the undo managed, so an undo that
    /// left files where the tidy put them showed them home.
    @Test("After a partial undo, a file that stayed leaves its place empty and flagged")
    func partlyUndoneField() throws {
        let staying = ["IMG_4401.HEIC", "logo.png"]
        let failures = staying.map { name in
            // Run backwards: from where the tidy put it, to where it was.
            MoveFailure(
                operation: FileOperation(
                    sourceRelativePath: "Images/\(name)",
                    destinationRelativePath: name,
                    resolution: .keepBoth
                ),
                reason: "It is in use by another app"
            )
        }
        // A replaced file that could not come out of the Trash goes nowhere,
        // and is none of this folder's files, whatever its path.
        let trashed = MoveFailure(
            operation: FileOperation(
                sourceRelativePath: "IMG_4402.HEIC",
                destinationRelativePath: "IMG_4402.HEIC",
                resolution: .keepBoth
            ),
            reason: "It is no longer in the Trash"
        )
        let receipt = UndoReceipt(
            recordID: UUID(),
            restoredCount: 120,
            failures: failures + [trashed],
            state: .partiallyUndone
        )

        let field = BeforeAfterTileField.undone(plan: PreviewSamples.plan, receipt: receipt)

        #expect(field.flaggedCount == 2)
        #expect(field.tiles.first { $0.id == "IMG_4402.HEIC" }?.look == .filled)
        #expect(field.ghostCount == 2)
        #expect(field.filledCount == PreviewSamples.plan.candidateCount - 2)
        for name in staying {
            let tile = try #require(field.tiles.first { $0.id == name })
            #expect(tile.look == .ghost, "\(name)")
            #expect(tile.isFlagged, "\(name)")
        }
    }

    @Test("A folder an undo left files in is drawn as still there, with them")
    func foldersLeftBehind() {
        let plan = TidyPlan(groups: [
            PlanGroup(ruleID: RuleID("images"), title: "Images", entries: [
                entry("a.png", to: "Images"), entry("b.png", to: "Images")
            ]),
            PlanGroup(ruleID: RuleID("shots"), title: "Shots", entries: [
                entry("s1.png", to: "Shots/2026-09"), entry("s2.png", to: "Shots/2026-08")
            ]),
            PlanGroup(ruleID: RuleID("pdfs"), title: "PDFs", entries: [entry("c.pdf", to: "PDFs")])
        ])
        let failures = [
            backwards("Images/b.png", to: "b.png"),
            backwards("Shots/2026-08/s2.png", to: "s2.png"),
            // A replaced file that could not come out of the Trash: it is in
            // no folder of this tidy's.
            backwards("PDFs/report.pdf", to: "PDFs/report.pdf")
        ]

        let folders = BeforeAfterGhostTree.folders(filedBy: plan, leftBehind: failures)

        #expect(folders.map(\.name) == ["Images", "Shots", "2026-09", "2026-08", "PDFs"])
        #expect(folders.map(\.stayed) == [["b.png"], ["s2.png"], [], ["s2.png"], []])
        #expect(Set(folders.map(\.id)).count == folders.count)
    }

    @Test("What became of the folders is said only as far as the undo went")
    @MainActor
    func ghostNote() {
        let note = { (state: UndoState) in
            BeforeAfterUndoneView.note(for: UndoReceipt(recordID: UUID(), restoredCount: 1, failures: [], state: state))
        }

        #expect(note(.fullyUndone) == "The folders this sort made were removed, unless something else is in them.")
        #expect(note(.partiallyUndone).hasPrefix("Folders still holding a file"))
        #expect(note(.notUndone) == "Nothing came back, so the folders this sort made are still there.")
    }

    private func entry(_ name: String, to directory: String) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name),
            ruleID: RuleID("rule"),
            destinationDirectory: directory,
            intendedName: name
        )
    }

    private func backwards(_ source: String, to destination: String) -> MoveFailure {
        MoveFailure(
            operation: FileOperation(sourceRelativePath: source, destinationRelativePath: destination, resolution: .keepBoth),
            reason: "It is in use by another app"
        )
    }

    @Test("While the tidy runs nothing is flagged, and nothing is shown as gone")
    func tidyingField() {
        let field = BeforeAfterTileField.tidying(PreviewSamples.plan)

        #expect(field.flaggedCount == 0)
        #expect(field.ghostCount == 0)
        #expect(field.filledCount == PreviewSamples.plan.movingCount)
    }

    @Test("A folder lights up its own files, a dated folder only its period's")
    func highlightCovers() {
        let tile = BeforeAfterTile(
            id: "a.png",
            symbol: "photo",
            look: .filled,
            isFlagged: false,
            isCautionSubject: false,
            groupID: RuleID("shots"),
            directory: "Screenshots/2026-09"
        )

        #expect(BeforeAfterHighlight(groupID: RuleID("shots")).covers(tile))
        #expect(BeforeAfterHighlight(groupID: RuleID("shots"), directory: "Screenshots/2026-09")
            .covers(tile))
        #expect(!BeforeAfterHighlight(groupID: RuleID("shots"), directory: "Screenshots/2026-08")
            .covers(tile))
        #expect(!BeforeAfterHighlight(groupID: RuleID("images")).covers(tile))
    }

    @Test("Tiles shrink as the folder grows, so a big one stays an overview")
    func metricsShrink() {
        let small = BeforeAfterTileMetrics(count: 144)
        let medium = BeforeAfterTileMetrics(count: 600)
        let large = BeforeAfterTileMetrics(count: 3_000)

        #expect(small.showsGlyph && !medium.showsGlyph && !large.showsGlyph)
        #expect(small.size > medium.size && medium.size > large.size)
        #expect(small.columns(in: 306) == 14)
        let height = small.contentHeight(for: 144, in: 306)
        #expect(height == CGFloat(11 * 18 + 10 * 4))
        #expect(small.contentHeight(for: 0, in: 306) == 0)
    }

    @Test("The Now pane takes a share of the window, so a bigger one shows more of the folder")
    func paneFollowsWindow() {
        // What the panes split: the window less its margins and the arrow.
        func pane(inWindow width: CGFloat) -> CGFloat {
            BeforeAfterTileMetrics.paneWidth(splitting: width - 2 * 16 - 36)
        }

        #expect(abs(pane(inWindow: MainWindowLayout.beforeAfter.idealSize.width) - 330) <= 2)
        #expect(pane(inWindow: 1_280) > pane(inWindow: 840))
        #expect(BeforeAfterTileMetrics.paneWidth(splitting: 400) == BeforeAfterTileMetrics.minimumPaneWidth)
    }
}

@Suite("Before & After — the After tree")
struct BeforeAfterTreeTests {
    private func entry(
        _ name: String,
        in directory: String = "Images",
        intended: String? = nil,
        numbered: String? = nil,
        conflict: ConflictKind? = nil,
        resolution: ConflictResolution = .keepBoth,
        selected: Bool = true
    ) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name),
            ruleID: RuleID("rule"),
            destinationDirectory: directory,
            intendedName: intended ?? name,
            numberedName: numbered,
            conflict: conflict,
            resolution: resolution,
            isSelected: selected
        )
    }

    private var sampleDigest: PlanDigest {
        PlanDigest(plan: PreviewSamples.plan, suggestions: PreviewSamples.suggestions)
    }

    // MARK: Folding the ordinary

    @Test("Everything notable is shown, then enough of the rest to show a few")
    func foldKeepsNotable() {
        let items = Array(1 ... 20)
        let folded = BeforeAfterTree.fold(items, showsAll: false) { $0 == 7 || $0 == 15 }

        #expect(folded.shown == [1, 7, 15])
        #expect(folded.hidden == 17)
    }

    @Test("A run hardly longer than what is shown is shown whole")
    func foldTolerance() {
        #expect(BeforeAfterTree.fold(Array(1 ... 5), showsAll: false) { _ in false }.hidden == 0)
        #expect(BeforeAfterTree.fold(Array(1 ... 6), showsAll: false) { _ in false }.hidden == 3)
    }

    @Test("Show All shows all")
    func foldShowsAll() {
        let folded = BeforeAfterTree.fold(Array(1 ... 50), showsAll: true) { _ in false }
        #expect(folded.shown.count == 50)
        #expect(folded.hidden == 0)
    }

    // MARK: Rows

    @Test("A folded group is one row; an open one counts what it hides")
    func groupRows() throws {
        let digest = sampleDigest
        let images = try #require(digest.plan.groups.first { $0.title == "Images" })

        let folded = BeforeAfterTree.rows(
            digest: digest,
            isExpanded: { $0 != images.id },
            folding: BeforeAfterFolding()
        )
        #expect(!folded.contains { row in
            if case let .file(file) = row { return file.entry.ruleID == images.id }
            return false
        })

        let open = BeforeAfterTree.rows(
            digest: digest,
            isExpanded: { _ in true },
            folding: BeforeAfterFolding()
        )
        let shown = open.filter { row in
            if case let .file(file) = row { return file.entry.ruleID == images.id }
            return false
        }
        let hidden = open.compactMap { row -> Int? in
            if case let .more(.group(id), hidden, _, _) = row, id == images.id { return hidden }
            return nil
        }
        #expect(shown.count + hidden.reduce(0, +) == images.entries.count)
        #expect(shown.count == digest.entriesNeedingALook(in: images).count)
    }

    @Test("The group's folder checkbox knows when only some of it moves")
    func mixedSelection() throws {
        let rows = BeforeAfterTree.rows(
            digest: sampleDigest,
            isExpanded: { _ in false },
            folding: BeforeAfterFolding()
        )
        let images = try #require(rows.compactMap { row -> BeforeAfterTreeRow.Folder? in
            if case let .folder(folder) = row, folder.name == "Images" { return folder }
            return nil
        }.first)

        #expect(!images.allSelected)
        #expect(images.anySelected)
        #expect(images.moving == images.total - 1)
    }

    @Test("A dated rule is drawn as a folder per period, named as Finder names them")
    func datedGroup() throws {
        let group = PlanGroup(ruleID: RuleID("shots"), title: "Screenshots by month", entries: [
            entry("a.png", in: "Screenshots/2026-09"),
            entry("b.png", in: "Screenshots/2026-08"),
            entry("c.png", in: "Screenshots/2026-09")
        ])
        let layout = BeforeAfterTree.folderLayout(of: group)

        #expect(layout.name == "Screenshots")
        #expect(layout.periods.map(\.name) == ["2026-09", "2026-08"])
        #expect(layout.periods.map { $0.entries.map(\.id) } == [["a.png", "c.png"], ["b.png"]])

        let rows = BeforeAfterTree.rows(
            digest: PlanDigest(plan: TidyPlan(groups: [group])),
            isExpanded: { _ in true },
            folding: BeforeAfterFolding(periods: ["Screenshots/2026-08": true])
        )
        #expect(rows.map(\.id) == [
            "folder:shots",
            "period:shots/Screenshots/2026-09",
            "period:shots/Screenshots/2026-08",
            "file:b.png"
        ])
    }

    @Test("A period with something worth a look opens by itself")
    func notablePeriodOpens() {
        let group = PlanGroup(ruleID: RuleID("shots"), title: "Screenshots", entries: [
            entry("a.png", in: "Screenshots/2026-09", selected: false),
            entry("b.png", in: "Screenshots/2026-08")
        ])
        let rows = BeforeAfterTree.rows(
            digest: PlanDigest(plan: TidyPlan(groups: [group])),
            isExpanded: { _ in true },
            folding: BeforeAfterFolding()
        )

        #expect(rows.map(\.id).contains("file:a.png"))
        #expect(!rows.map(\.id).contains("file:b.png"))
    }

    /// Unticking a whole folder is one decision. Before, every one of its
    /// files counted as needing a look, and the tree unfolded all of them.
    @Test("A folder switched off as a whole folds like any other, with nothing worth a look")
    func switchedOffFolderFolds() throws {
        let group = PlanGroup(
            ruleID: RuleID("images"),
            title: "Images",
            entries: (1 ... 50).map { entry("\($0).png", selected: false) }
        )
        let rows = BeforeAfterTree.rows(
            digest: PlanDigest(plan: TidyPlan(groups: [group])),
            isExpanded: { _ in true },
            folding: BeforeAfterFolding()
        )
        let folder = try #require(rows.compactMap { row -> BeforeAfterTreeRow.Folder? in
            if case let .folder(folder) = row { return folder }
            return nil
        }.first)
        let files = rows.filter { if case .file = $0 { true } else { false } }

        #expect(folder.needsALookCount == 0)
        #expect(files.count == BeforeAfterTree.minimumShown)
        #expect(rows.map(\.id).contains("more:group:images"))
    }

    /// A dated folder opens by itself while something in it wants a look.
    /// Ticking the one file that did folded the whole folder away with it.
    @Test("A dated folder stays open once the file that opened it is ticked")
    func touchedPeriodStaysOpen() {
        let unticked = PlanGroup(ruleID: RuleID("shots"), title: "Screenshots", entries: [
            entry("a.png", in: "Screenshots/2026-09", selected: false),
            entry("b.png", in: "Screenshots/2026-09"),
            entry("c.png", in: "Screenshots/2026-08")
        ])
        var ticked = TidyPlan(groups: [unticked])
        ticked.setSelected(true, entryID: "a.png")
        let rows = { (plan: TidyPlan, folding: BeforeAfterFolding) in
            BeforeAfterTree.rows(digest: PlanDigest(plan: plan), isExpanded: { _ in true }, folding: folding).map(\.id)
        }

        #expect(rows(TidyPlan(groups: [unticked]), BeforeAfterFolding()).contains("file:a.png"))
        #expect(!rows(ticked, BeforeAfterFolding()).contains("file:a.png"))
        #expect(rows(ticked, BeforeAfterFolding(touched: ["a.png"])).contains("file:a.png"))
    }

    /// Ticking an unticked file makes it ordinary, and an ordinary file past
    /// the first few folds away — out from under the click that ticked it.
    @Test("A file the user ticked stays in view, though it no longer needs a look")
    func touchedFileStaysInView() {
        let entries = (1 ... 20).map { entry("\($0).png") }
        let group = PlanGroup(ruleID: RuleID("images"), title: "Images", entries: entries)
        let digest = PlanDigest(plan: TidyPlan(groups: [group]))

        let untouched = BeforeAfterTree.rows(
            digest: digest,
            isExpanded: { _ in true },
            folding: BeforeAfterFolding()
        )
        let touched = BeforeAfterTree.rows(
            digest: digest,
            isExpanded: { _ in true },
            folding: BeforeAfterFolding(touched: ["15.png"])
        )

        #expect(!untouched.map(\.id).contains("file:15.png"))
        #expect(touched.map(\.id).contains("file:15.png"))
        // Kept in view, but not counted as wanting a look.
        let badge = touched.compactMap { row -> Int? in
            if case let .folder(folder) = row { return folder.needsALookCount }
            return nil
        }
        #expect(badge == [0])
    }

    @Test("A file is shown where it lands and under the name it lands with")
    func filesLandWhereThePlanSays() {
        let digest = sampleDigest
        let rows = BeforeAfterTree.rows(
            digest: digest,
            isExpanded: { _ in true },
            folding: BeforeAfterFolding(
                showsAll: Set(digest.plan.groups.map { BeforeAfterFold.group($0.id) })
                    .union(digest.plan.allEntries.map { .period($0.destinationDirectory) }),
                periods: Dictionary(
                    digest.plan.allEntries.map { ($0.destinationDirectory, true) },
                    uniquingKeysWith: { first, _ in first }
                )
            )
        )
        let files = rows.compactMap { row -> BeforeAfterTreeRow.File? in
            if case let .file(file) = row { return file }
            return nil
        }
        #expect(files.count == digest.plan.allEntries.count)

        for file in files where file.moves {
            #expect(file.displayName == RelativePath.lastComponent(
                of: file.entry.destinationRelativePath
            ))
        }
        // The classic window's destination line and this tree agree on every
        // file the line would be shown for.
        for group in digest.plan.groups {
            for entry in group.entries {
                guard let shown = PreviewView.destinationToShow(for: entry, in: group) else {
                    continue
                }
                let file = BeforeAfterTreeRow.File(entry: entry, depth: 1)
                #expect(RelativePath.lastComponent(of: shown) == file.displayName)
            }
        }
    }

    @Test("What stays is named: unsorted, unticked and skipped")
    func staysSection() {
        let ids = BeforeAfterTree.rows(
            digest: sampleDigest,
            isExpanded: { _ in false },
            folding: BeforeAfterFolding()
        ).map(\.id)

        #expect(ids.contains("stays"))
        #expect(ids.contains("unsorted"))
        #expect(ids.contains("unticked"))
        #expect(ids.contains("skipped"))
        #expect(ids.contains("skipped:Family video.mov"))
    }

    @Test("An unsorted file with a suggestion is never folded away")
    func suggestedUnsortedStays() {
        let loose = (1 ... 10).map { FileCandidate(relativePath: "loose \($0)") }
        let rows = BeforeAfterTree.rows(
            digest: PlanDigest(plan: TidyPlan(unsorted: loose)),
            isExpanded: { _ in true },
            folding: BeforeAfterFolding(),
            suggestedPaths: ["loose 9"]
        )

        #expect(rows.map(\.id).contains("unsorted:loose 9"))
        #expect(rows.map(\.id).contains("more:unsorted"))
    }

    @Test("Show Fewer is offered only where folding would hide something")
    func showFewer() {
        let group = PlanGroup(
            ruleID: RuleID("images"),
            title: "Images",
            entries: (1 ... 10).map { entry("\($0).png") }
        )
        let digest = PlanDigest(plan: TidyPlan(groups: [group]))
        let unfolded = BeforeAfterTree.rows(
            digest: digest,
            isExpanded: { _ in true },
            folding: BeforeAfterFolding(showsAll: [.group(group.id)])
        )
        #expect(unfolded.map(\.id).last == "fewer:group:images")

        let short = PlanGroup(ruleID: RuleID("pdfs"), title: "PDFs", entries: [entry("a.pdf")])
        let shortRows = BeforeAfterTree.rows(
            digest: PlanDigest(plan: TidyPlan(groups: [short])),
            isExpanded: { _ in true },
            folding: BeforeAfterFolding(showsAll: [.group(short.id)])
        )
        #expect(!shortRows.contains { $0.id.hasPrefix("fewer") })
    }

    // MARK: A file's second line

    @Test("A clash kept both is filed numbered, and says which name was taken")
    func keepBothNote() {
        let clash = entry(
            "report.pdf", in: "PDFs", numbered: "report 2.pdf", conflict: .existingFile
        )
        let file = BeforeAfterTreeRow.File(entry: clash, depth: 1)

        #expect(file.displayName == "report 2.pdf")
        #expect(file.note == .nameTaken(original: "report.pdf", folder: "PDFs"))
    }

    @Test("Replace says what it replaces; Skip stays put under its own name")
    func replaceAndSkip() {
        let replacing = BeforeAfterTreeRow.File(
            entry: entry("logo.png", conflict: .existingFile, resolution: .replace),
            depth: 1
        )
        #expect(replacing.note == .replaces)

        let skipped = BeforeAfterTreeRow.File(
            entry: entry(
                "a.png", numbered: "a 2.png", conflict: .existingFile, resolution: .skip
            ),
            depth: 1
        )
        #expect(skipped.displayName == "a.png")
        #expect(skipped.note == nil)
        #expect(!skipped.moves)
    }

    @Test("A renamed file shows its new name and what it was called")
    func renamedNote() {
        let renamed = BeforeAfterTreeRow.File(
            entry: entry("Screenshot 1.png", intended: "2026-09-22 Screenshot.png"),
            depth: 2
        )
        #expect(renamed.displayName == "2026-09-22 Screenshot.png")
        #expect(renamed.note == .was("Screenshot 1.png"))

        let unticked = BeforeAfterTreeRow.File(
            entry: entry(
                "Screenshot 1.png", intended: "2026-09-22 Screenshot.png", selected: false
            ),
            depth: 2
        )
        #expect(unticked.displayName == "Screenshot 1.png")
        #expect(unticked.note == nil)
    }

    @Test("A tidied folder goes by its name on disk")
    func tidiedFolderName() {
        #expect(BeforeAfterTree.folderName(
            of: TidiedFolder(groupID: RuleID("builtin.images"), title: "Obrazy", directory: "Images", count: 3)
        ) == "Images")
        #expect(BeforeAfterTree.folderName(
            of: TidiedFolder(groupID: RuleID("builtin.desktoparchive"), title: "Sweep", directory: "", count: 3)
        ) == "Sweep")
    }

    // MARK: Finding a tile's file

    /// The rows drawn once whatever a reveal names is open.
    private func rows(revealing path: String, in plan: TidyPlan) -> (BeforeAfterReveal?, [String]) {
        let reveal = BeforeAfterTree.reveal(path, in: plan)
        var folding = BeforeAfterFolding(revealed: path)
        if let period = reveal?.period { folding.periods[period] = true }
        let ids = BeforeAfterTree.rows(
            digest: PlanDigest(plan: plan),
            isExpanded: { $0 == reveal?.groupID },
            folding: folding
        ).map(\.id)
        return (reveal, ids)
    }

    /// The tiles show every file; the tree hides most of a big group behind
    /// a fold, a closed group and a closed dated folder. A click on a tile
    /// has to get past all three to the one row.
    @Test("A tile's file deep in a closed group, a closed dated folder and a fold is drawn once revealed")
    func revealsThroughEveryFold() throws {
        let group = PlanGroup(
            ruleID: RuleID("shots"),
            title: "Screenshots",
            entries: [entry("new.png", in: "Screenshots/2026-09")]
                + (1 ... 20).map { entry("\($0).png", in: "Screenshots/2026-08") }
        )
        let plan = TidyPlan(groups: [group])
        let hidden = BeforeAfterTree.rows(
            digest: PlanDigest(plan: plan),
            isExpanded: { _ in true },
            folding: BeforeAfterFolding(periods: ["Screenshots/2026-08": true])
        ).map(\.id)
        #expect(!hidden.contains("file:15.png"))

        let (reveal, ids) = rows(revealing: "15.png", in: plan)

        let found = try #require(reveal)
        #expect(found == BeforeAfterReveal(
            rowID: "file:15.png",
            groupID: RuleID("shots"),
            period: "Screenshots/2026-08",
            isPickable: true
        ))
        #expect(ids.contains("file:15.png"))
        // Kept in view on its own: the rest of the fold stays folded.
        #expect(ids.contains("more:period:Screenshots/2026-08"))
    }

    @Test("A file in a group with one folder needs no dated folder opened")
    func revealsInAPlainGroup() {
        let group = PlanGroup(
            ruleID: RuleID("images"),
            title: "Images",
            entries: (1 ... 20).map { entry("\($0).png") }
        )

        let (reveal, ids) = rows(revealing: "15.png", in: TidyPlan(groups: [group]))

        #expect(reveal?.period == nil)
        #expect(reveal?.groupID == RuleID("images"))
        #expect(ids.contains("file:15.png"))
    }

    @Test("Unsorted and skipped files folded away are drawn once revealed")
    func revealsWhatStays() {
        let plan = TidyPlan(
            unsorted: (1 ... 10).map { FileCandidate(relativePath: "loose \($0)") },
            skipped: (1 ... 10).map {
                SkippedEntry(candidate: FileCandidate(relativePath: "left \($0)"), reason: .excluded)
            }
        )

        let (unsorted, unsortedRows) = rows(revealing: "loose 9", in: plan)
        let (skipped, skippedRows) = rows(revealing: "left 9", in: plan)

        #expect(unsorted == BeforeAfterReveal(rowID: "unsorted:loose 9", groupID: nil, period: nil, isPickable: true))
        #expect(unsortedRows.contains("unsorted:loose 9"))
        // A skipped file cannot be picked for a rule.
        #expect(skipped == BeforeAfterReveal(rowID: "skipped:left 9", groupID: nil, period: nil, isPickable: false))
        #expect(skippedRows.contains("skipped:left 9"))
    }

    @Test("A path the plan does not hold reveals nothing")
    func revealsNothingUnknown() {
        #expect(BeforeAfterTree.reveal("nowhere.png", in: PreviewSamples.plan) == nil)
        #expect(BeforeAfterTree.reveal("placeholder-3", in: PreviewSamples.plan) == nil)
    }

    @Test("Revealing another file lets the last one fold away again")
    func revealMovesOn() {
        let group = PlanGroup(
            ruleID: RuleID("images"),
            title: "Images",
            entries: (1 ... 20).map { entry("\($0).png") }
        )
        let plan = TidyPlan(groups: [group])

        let (_, ids) = rows(revealing: "16.png", in: plan)

        #expect(ids.contains("file:16.png"))
        #expect(!ids.contains("file:15.png"))
    }
}

@Suite("Before & After — a click on a tile")
@MainActor
struct BeforeAfterRevealTests {
    @Test("opens the file's group, picks it, and asks the tree to scroll to it")
    func revealOpensPicksAndScrolls() throws {
        let viewModel = MainViewModel(workflow: PreviewWorkflow())
        let memory = BeforeAfterMemory()
        let plan = PreviewSamples.plan
        let entry = try #require(plan.groups.first?.entries.last)
        let groupID = try #require(plan.groups.first?.id)
        viewModel.setExpanded(false, groupID: groupID)

        memory.reveal(entry.id, in: plan, viewModel: viewModel)

        #expect(viewModel.isExpanded(groupID: groupID))
        #expect(viewModel.pickedForRule == [entry.id])
        #expect(memory.folding.revealed == entry.id)
        #expect(memory.scrollRequest?.rowID == "file:\(entry.id)")
    }

    /// Clicking the tile again after scrolling away from its row has to
    /// scroll back, so the second request is not the first.
    @Test("asks again when the same tile is clicked again")
    func secondClickAsksAgain() throws {
        let viewModel = MainViewModel(workflow: PreviewWorkflow())
        let memory = BeforeAfterMemory()
        let plan = PreviewSamples.plan
        let path = try #require(plan.allEntries.first?.id)

        memory.reveal(path, in: plan, viewModel: viewModel)
        let first = memory.scrollRequest
        memory.reveal(path, in: plan, viewModel: viewModel)

        #expect(memory.scrollRequest != first)
        #expect(memory.scrollRequest?.rowID == first?.rowID)
    }

    /// Picking a path no rule can be made from would leave the picks holding
    /// nothing usable; and a pick left standing beside the washed skipped
    /// row would show two rows selected.
    @Test("to a skipped file lets the picks go, as a click on any other file does")
    func skippedFileLetsPicksGo() throws {
        let viewModel = MainViewModel(workflow: PreviewWorkflow())
        let memory = BeforeAfterMemory()
        let plan = PreviewSamples.plan
        let skipped = try #require(plan.skipped.first)
        viewModel.pick("a.png", .alone)
        viewModel.pick("b.png", .toggle)

        memory.reveal(skipped.id, in: plan, viewModel: viewModel)

        #expect(viewModel.pickedForRule.isEmpty)
        #expect(memory.folding.revealed == skipped.id)
        #expect(memory.scrollRequest?.rowID == "skipped:\(skipped.id)")
    }

    @Test("leaves everything as it was for a path the plan does not hold")
    func unknownPathChangesNothing() {
        let viewModel = MainViewModel(workflow: PreviewWorkflow())
        let memory = BeforeAfterMemory()

        memory.reveal("nowhere.png", in: PreviewSamples.plan, viewModel: viewModel)

        #expect(viewModel.pickedForRule.isEmpty)
        #expect(memory.scrollRequest == nil)
        #expect(memory.folding == BeforeAfterFolding())
    }

    @Test("is forgotten with the plan")
    func forgetLetsGo() throws {
        let viewModel = MainViewModel(workflow: PreviewWorkflow())
        let memory = BeforeAfterMemory()
        let path = try #require(PreviewSamples.plan.allEntries.first?.id)
        memory.reveal(path, in: PreviewSamples.plan, viewModel: viewModel)

        memory.forget()

        #expect(memory.scrollRequest == nil)
        #expect(memory.folding.revealed == nil)
    }
}

@Suite("Before & After — counted words in both languages")
struct BeforeAfterPluralTests {
    private func format(_ key: String, _ language: String, _ counts: Int...) throws -> String {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(
            format: template,
            locale: Locale(identifier: language),
            arguments: counts.map { $0 as any CVarArg }
        )
    }

    @Test("What stays agrees with its number in Polish")
    func stay() throws {
        #expect(try format("%lld stay", "en", 1) == "1 stays")
        #expect(try format("%lld stay", "en", 16) == "16 stay")
        #expect(try format("%lld stay", "pl", 1) == "1 zostaje")
        #expect(try format("%lld stay", "pl", 3) == "3 zostają")
        #expect(try format("%lld stay", "pl", 16) == "16 zostaje")
    }

    @Test("What is left says how many, with the verb agreeing")
    func itemsLeft() throws {
        #expect(try format("%lld items left", "pl", 1) == "Został 1 element")
        #expect(try format("%lld items left", "pl", 2) == "Zostały 2 elementy")
        #expect(try format("%lld items left", "pl", 18) == "Zostało 18 elementów")
    }

    @Test("Two counts in one sentence bind to the right numbers", arguments: ["en", "pl"])
    func twoCounts(language: String) throws {
        let moving = try format("Moving %lld files into %lld folders", language, 1, 7)
        let filed = try format("%lld files in %lld folders", language, 126, 1)

        if language == "en" {
            #expect(moving == "Moving 1 file into 7 folders")
            #expect(filed == "126 files in 1 folder")
        } else {
            #expect(moving == "Przenoszenie 1 pliku do 7 folderów")
            #expect(filed == "126 plików w 1 folderze")
        }
    }

    @Test("The fold's count inflects too")
    func andMore() throws {
        #expect(try format("and %lld more", "en", 45) == "and 45 more")
        #expect(try format("and %lld more", "pl", 3) == "i 3 inne")
        #expect(try format("and %lld more", "pl", 45) == "i 45 innych")
    }
}
