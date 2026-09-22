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
        let candidates = Dictionary(
            uniqueKeysWithValues: digest.plan.allCandidates.map { ($0.id, $0) }
        )

        for tile in field.tiles {
            let fate = digest.fate(of: candidates[tile.id]!)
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

        #expect(field.tiles.filter(\.isCautionSubject).map(\.id) == ["TidyFolder.xcodeproj"])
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

    @Test("After an undo every file is back and none is singled out")
    func undoneField() {
        let field = BeforeAfterTileField.undone(plan: PreviewSamples.plan)

        #expect(field.filledCount == PreviewSamples.plan.candidateCount)
        #expect(field.flaggedCount == 0)
        #expect(field.tiles.allSatisfy { !$0.isCautionSubject })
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
            of: TidiedFolder(title: "Obrazy", directory: "Images", count: 3)
        ) == "Images")
        #expect(BeforeAfterTree.folderName(
            of: TidiedFolder(title: "Sweep", directory: "", count: 3)
        ) == "Sweep")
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
