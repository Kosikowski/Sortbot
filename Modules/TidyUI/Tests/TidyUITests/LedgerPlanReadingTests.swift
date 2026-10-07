import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

/// The Ledger folds each group down to the files that need a decision. What is
/// worth pinning is which files that leaves on screen: a fold that hid a clash,
/// or dropped a row from under the click that changed it, would be worse than
/// no fold at all.
@Suite("Ledger — folding a group to what needs a look")
struct LedgerGroupFoldTests {
    private let images = RuleID("builtin.images")

    private func entry(
        _ name: String,
        in directory: String = "Images",
        conflict: ConflictKind? = nil,
        cloud: CloudStatus = .local,
        selected: Bool = true
    ) -> PlanEntry {
        PlanEntry(
            candidate: FileCandidate(relativePath: name, cloudStatus: cloud),
            ruleID: images,
            destinationDirectory: directory,
            intendedName: name,
            numberedName: conflict == nil ? nil : "2 \(name)",
            conflict: conflict,
            isSelected: selected
        )
    }

    private func fold(
        _ entries: [PlanEntry],
        keeping kept: Set<PlanEntry.ID> = [],
        showingAll: Bool = false
    ) -> LedgerGroupFold {
        let group = PlanGroup(ruleID: images, title: "Images", entries: entries)
        let digest = PlanDigest(plan: TidyPlan(groups: [group]))
        return LedgerGroupFold(
            group: group,
            digest: digest,
            keepingInView: kept,
            isShowingAll: showingAll
        )
    }

    private func ordinary(_ count: Int) -> [PlanEntry] {
        (1 ... count).map { entry("IMG_\($0).HEIC") }
    }

    @Test("Folded, a group shows only the files that need a look")
    func foldedShowsExceptions() {
        let clash = entry("logo.png", conflict: .existingFile)
        let download = entry("cloud.heic", cloud: .dataless)
        let result = fold([clash] + ordinary(5) + [download])

        #expect(result.isFoldable)
        #expect(result.shown.map(\.id) == ["logo.png", "cloud.heic"])
        #expect(result.hidden.count == 5)
    }

    @Test("Shown in full, a group is every file in plan order")
    func showingAllKeepsPlanOrder() {
        let clash = entry("logo.png", conflict: .existingFile)
        let entries = ordinary(4) + [clash]
        let result = fold(entries, showingAll: true)

        #expect(result.shown.map(\.id) == entries.map(\.id))
        #expect(result.hidden.isEmpty)
        #expect(result.isFoldable)
    }

    @Test("A group that would hide too little is not folded at all")
    func smallGroupsStayOpen() {
        let clash = entry("logo.png", conflict: .existingFile)
        let result = fold([clash] + ordinary(LedgerGroupFold.minimumHidden - 1))

        #expect(!result.isFoldable)
        #expect(result.shown.count == LedgerGroupFold.minimumHidden)
        #expect(result.hidden.isEmpty)
    }

    /// Ticking an unticked file makes it ordinary again. Folding it away there
    /// and then would take the row out from under the pointer.
    @Test("A file the user has touched stays in view")
    func touchedFilesStay() {
        let result = fold(ordinary(6), keeping: ["IMG_3.HEIC"])

        #expect(result.shown.map(\.id) == ["IMG_3.HEIC"])
        #expect(result.hidden.count == 5)
    }

    @Test("With nothing to decide, a dated group still shows one real example")
    func datedGroupShowsAnExample() {
        let dated = [
            entry("a.png", in: "Screenshots/2026-09"),
            entry("b.png", in: "Screenshots/2026-08"),
            entry("c.png", in: "Screenshots/2026-08"),
            entry("d.png", in: "Screenshots/2026-08")
        ]
        let result = fold(dated)

        #expect(result.shown.map(\.id) == ["a.png"])
        #expect(result.hidden.count == 3)
    }

    @Test("An ordinary group with nothing to decide folds down to its line")
    func ordinaryGroupFoldsCompletely() {
        let result = fold(ordinary(8))

        #expect(result.shown.isEmpty)
        #expect(result.hidden.count == 8)
    }

    /// Switching a whole group off is one decision. Its files do not each need
    /// a row to say they were switched off with it.
    @Test("A group switched off as a whole still folds")
    func groupSwitchedOffFolds() {
        let off = (1 ... 6).map { entry("doc\($0).pdf", selected: false) }
        let clash = entry("report.pdf", conflict: .existingFile, selected: false)
        let result = fold([clash] + off)

        #expect(result.shown.map(\.id) == ["report.pdf"])
        #expect(result.hidden.count == 6)
    }

    @Test("A file unticked inside a ticked group needs a look")
    func untickedInsideTickedGroupShows() {
        let unticked = entry("wallpaper.png", selected: false)
        let result = fold(ordinary(5) + [unticked])

        #expect(result.shown.map(\.id) == ["wallpaper.png"])
    }

    @Test("The folded line names a few files, then counts the rest")
    func sampleNamesThenCounts() {
        #expect(LedgerGroupFold.sample(of: []) == "")
        #expect(LedgerGroupFold.sample(of: ["a.png"]) == "a.png")
        #expect(LedgerGroupFold.sample(of: ["a.png", "b.png", "c.png"]) == "a.png, b.png and c.png")
        #expect(
            LedgerGroupFold.sample(of: ["a", "b", "c", "d", "e"]) == "a, b, c and 2 more"
        )
    }
}

@Suite("Ledger — what the plan's headings and receipt say")
struct LedgerPlanWordingTests {
    private func group(_ id: String, _ entries: [(String, String)]) -> PlanGroup {
        PlanGroup(
            ruleID: RuleID(id),
            title: id,
            entries: entries.map { name, directory in
                PlanEntry(
                    candidate: FileCandidate(relativePath: name),
                    ruleID: RuleID(id),
                    destinationDirectory: directory,
                    intendedName: name
                )
            }
        )
    }

    @Test("A built-in category is drawn with its own glyph")
    func categoryGlyphs() {
        let pdfs = PlanGroup(ruleID: KindRules.pdfs.id, title: "PDFs", entries: [])
        let screenshots = PlanGroup(
            ruleID: KindRules.screenshots.id,
            title: "Screenshots",
            entries: []
        )

        #expect(GroupSymbol.symbol(for: pdfs) == "doc.richtext")
        #expect(GroupSymbol.symbol(for: screenshots) == "camera.viewfinder")
    }

    @Test("A rule of the user's is drawn as the kind its files share, or as a folder")
    func customRuleGlyphs() {
        let plain = group("custom.notes", [("a", "Notes"), ("b", "Notes")])
        #expect(GroupSymbol.symbol(for: plain) == "doc")

        let mixed = PlanGroup(
            ruleID: RuleID("custom.mixed"),
            title: "Mixed",
            entries: [
                PlanEntry(
                    candidate: FileCandidate(relativePath: "folder", isDirectory: true),
                    ruleID: RuleID("custom.mixed"),
                    destinationDirectory: "Mixed",
                    intendedName: "folder"
                ),
                PlanEntry(
                    candidate: FileCandidate(relativePath: "file"),
                    ruleID: RuleID("custom.mixed"),
                    destinationDirectory: "Mixed",
                    intendedName: "file"
                )
            ]
        )
        #expect(GroupSymbol.symbol(for: mixed) == "folder")
    }

    @Test("A heading names the one folder, or the dated folders' parent and how many")
    func headingDestination() {
        let single = group("images", [("a.png", "Images"), ("b.png", "Images")])
        #expect(LedgerGroupDestination.describe(single) == "Images")

        let dated = group("shots", [
            ("a.png", "Screenshots/2026-09"),
            ("b.png", "Screenshots/2026-08")
        ])
        #expect(LedgerGroupDestination.describe(dated) == "Screenshots/ · 2 folders")

        let scattered = group("sweep", [("a", "2026-09"), ("b", "2026-08"), ("c", "2026-07")])
        #expect(LedgerGroupDestination.describe(scattered) == "3 folders")
    }

    @Test("The receipt lists a dated rule's folders one by one, under their own paths")
    func receiptFlattensDatedFolders() {
        let shots = group("builtin.screenshots", [
            ("a.png", "Screenshots/2026-09"),
            ("b.png", "Screenshots/2026-08"),
            ("c.png", "Screenshots/2026-08")
        ])
        let pdfs = group("builtin.pdfs", [("a.pdf", "PDFs"), ("b.pdf", "PDFs")])
        let plan = TidyPlan(groups: [shots, pdfs])
        let failed = MoveFailure(
            operation: FileOperation(
                sourceRelativePath: "b.pdf",
                destinationRelativePath: "PDFs/b.pdf",
                resolution: .keepBoth
            ),
            reason: "In use"
        )

        let lines = LedgerReceiptLine.lines(
            for: TidiedFolder.list(plan: plan, failures: [failed]),
            plan: plan
        )

        #expect(lines.map(\.folder) == ["Screenshots/2026-09", "Screenshots/2026-08", "PDFs"])
        #expect(lines.map(\.count) == [1, 2, 1])
        #expect(lines.map(\.symbol) == ["camera.viewfinder", "camera.viewfinder", "doc.richtext"])
        #expect(Set(lines.map(\.id)).count == lines.count)
    }

    @Test("Every reason for leaving a file alone has words, a glyph and an explanation")
    func skipReasonsAreComplete() {
        for reason in SkipReason.allCases {
            #expect(!SkipWording.title(reason).isEmpty)
            #expect(!LedgerSkipReason.symbol(reason).isEmpty)
            let title = SkipWording.title(reason)
            let skipped = SkippedEntry(
                candidate: FileCandidate(relativePath: "a.png"),
                reason: reason,
                settlesAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
            #expect(SkipWording.explanation(for: skipped).count > title.count)
        }
    }

    @Test("A sentence's numbers are found wherever the language puts them")
    func countSentenceSegments() {
        let english = LedgerCountSentence.segments(of: "128 files will move into 7 folders")
        #expect(english == [
            .init(text: "128", isNumber: true),
            .init(text: " files will move into ", isNumber: false),
            .init(text: "7", isNumber: true),
            .init(text: " folders", isNumber: false)
        ])

        let polish = LedgerCountSentence.segments(of: "Przenoszenie 2 plików do 1 folderu")
        #expect(polish.filter(\.isNumber).map(\.text) == ["2", "1"])
        #expect(polish.map(\.text).joined() == "Przenoszenie 2 plików do 1 folderu")
    }
}

/// The Ledger's own counted sentences, read back from the catalogs. Polish
/// agrees the verb with the count and puts the folders in the genitive after
/// "do", which a two-way English plural cannot express.
@Suite("Ledger — counted sentences read correctly in both languages")
struct LedgerPluralTests {
    private func format(
        _ key: String,
        _ language: String,
        _ arguments: any CVarArg...
    ) throws -> String {
        let bundle = try #require(
            Bundle.module.url(forResource: language, withExtension: "lproj")
                .flatMap(Bundle.init(url:))
        )
        let template = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(format: template, locale: Locale(identifier: language), arguments: arguments)
    }

    @Test("The summary agrees in English")
    func summaryEnglish() throws {
        let key = "%lld files will move into %lld folders"
        #expect(try format(key, "en", 1, 1) == "1 file will move into 1 folder")
        #expect(try format(key, "en", 128, 7) == "128 files will move into 7 folders")
    }

    @Test("The summary agrees in Polish, verb and all")
    func summaryPolish() throws {
        let key = "%lld files will move into %lld folders"
        #expect(try format(key, "pl", 1, 1) == "1 plik trafi do 1 folderu")
        #expect(try format(key, "pl", 2, 3) == "2 pliki trafią do 3 folderów")
        #expect(try format(key, "pl", 128, 7) == "128 plików trafi do 7 folderów")
    }

    @Test("What stays is counted in both languages")
    func staying() throws {
        let key = "%lld files stay where they are"
        #expect(try format(key, "en", 1) == "1 file stays where it is")
        #expect(try format(key, "pl", 3) == "3 pliki zostają na miejscu")
        #expect(try format(key, "pl", 16) == "16 plików zostaje na miejscu")
    }

    @Test("Moving takes the genitive in Polish")
    func moving() throws {
        let key = "Moving %lld files into %lld folders"
        #expect(try format(key, "en", 129, 7) == "Moving 129 files into 7 folders")
        #expect(try format(key, "pl", 1, 1) == "Przenoszenie 1 pliku do 1 folderu")
        #expect(try format(key, "pl", 3, 2) == "Przenoszenie 3 plików do 2 folderów")
    }

    @Test(
        "The receipt binds its two counts and the time to the right places",
        arguments: ["en", "pl"]
    )
    func receiptBinds(language: String) throws {
        let sentence = try format(
            "%lld files sorted into %lld folders in %@ s",
            language,
            126, 3, "0.8" as NSString
        )
        if language == "en" {
            #expect(sentence == "126 files sorted into 3 folders in 0.8 s")
        } else {
            #expect(sentence == "Posortowano 126 plików do 3 folderów w 0.8 s")
        }
    }

    @Test("A folder is named as a folder in Polish, whatever its gender or number")
    func folderNamedAsFolder() throws {
        #expect(
            try format("“%@” is tidy", "pl", "Pobrane" as NSString)
                == "Folder „Pobrane” jest uporządkowany"
        )
        #expect(
            try format("“%@” is back to how it was.", "pl", "Biurko" as NSString)
                == "Folder „Biurko” wrócił do poprzedniego stanu."
        )
    }
}

@Suite("Ledger — every row of the plan is known apart")
struct LedgerRowIdentityTests {
    /// Built as strings, an unsorted file named "more" was "unsorted.more",
    /// which is also what the line folding the unsorted files was.
    @Test("A file named like a row of the plan's own is still a row of its own", arguments: [false, true])
    func namesCannotCollide(showingAll: Bool) {
        let names = ["more", "unsorted", "skipped", "staying", "group.builtin.images", "a", "b", "c"]
        let plan = TidyPlan(
            groups: [PlanGroup(ruleID: RuleID("builtin.images"), title: "Images", entries: [
                PlanEntry(
                    candidate: FileCandidate(relativePath: "more"),
                    ruleID: RuleID("builtin.images"),
                    destinationDirectory: "Images",
                    intendedName: "more"
                )
            ])],
            unsorted: names.map { FileCandidate(relativePath: "loose/\($0)") } + [FileCandidate(relativePath: "more")],
            skipped: names.map { SkippedEntry(candidate: FileCandidate(relativePath: "skipped/\($0)"), reason: .excluded) },
            cautions: [.couldNotReadEverything(names: ["more"])]
        )

        let rows = LedgerPreviewView.rows(
            PlanDigest(plan: plan),
            isExpanded: { _ in true },
            hasSuggestion: { $0.relativePath == "more" },
            showingAll: [],
            touched: [],
            showsAllUnsorted: showingAll
        )

        #expect(rows.contains { if case .unsortedMore = $0 { true } else { false } })
        #expect(rows.contains { if case let .unsorted(file) = $0 { file.relativePath == "more" } else { false } })
        #expect(Set(rows.map(\.id)).count == rows.count)
    }
}
