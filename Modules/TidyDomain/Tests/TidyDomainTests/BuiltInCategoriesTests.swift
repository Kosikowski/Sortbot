import Testing
@testable import TidyDomain

/// The stock categories are ordered, and the order is the whole point: UTI
/// conformance overlaps between categories, so these tests pin down every case
/// where a naive order would misfile a file.
@Suite("BuiltInCategories")
struct BuiltInCategoriesTests {
    private let rules = RuleSet()

    private func classify(_ candidate: FileCandidate) -> String? {
        rules.firstMatch(for: candidate, now: Fixture.now)?.id.rawValue
    }

    // MARK: Conformance traps

    @Test("A .psd is Design, not Images — Photoshop files conform to public.image")
    func photoshopBeatsImages() {
        let file = Fixture.file("mockup.psd", type: Fixture.UTI.photoshop)
        #expect(classify(file) == "builtin.design")
    }

    @Test("An .ai is Design, not PDFs — Illustrator files conform to com.adobe.pdf")
    func illustratorBeatsPDFs() {
        let file = Fixture.file("logo.ai", type: Fixture.UTI.illustrator)
        #expect(classify(file) == "builtin.design")
    }

    @Test("Source code is Code, not Documents — sources conform to public.plain-text")
    func sourceCodeBeatsDocuments() {
        let file = Fixture.file("Engine.swift", type: Fixture.UTI.swiftSource)
        #expect(classify(file) == "builtin.code")
    }

    @Test("A .csv is Spreadsheets, not Documents — CSV conforms to public.plain-text")
    func csvBeatsDocuments() {
        let file = Fixture.file("export.csv", type: Fixture.UTI.csv)
        #expect(classify(file) == "builtin.spreadsheets")
    }

    @Test("An .epub is Ebooks, not Archives — EPUB containers conform to public.archive")
    func epubBeatsArchives() {
        let file = Fixture.file("novel.epub", type: Fixture.UTI.epub)
        #expect(classify(file) == "builtin.ebooks")
    }

    @Test("A notebook has no registered type and is caught by the extension fallback")
    func notebookViaExtension() {
        let file = Fixture.file("analysis.ipynb", type: Fixture.UTI.unknown)
        #expect(classify(file) == "builtin.code")
    }

    // MARK: Screenshots

    @Test(
        "Screenshots outrank Images by name pattern",
        arguments: [
            "Screenshot 2026-08-30 at 09.12.44.png",
            "screen shot 2026.png",
            "CleanShot 2026-09-01.png",
            "Zrzut ekranu 2026-09-02.png"
        ]
    )
    func screenshotsBeatImages(name: String) {
        let file = Fixture.file(name, type: Fixture.UTI.png)
        #expect(classify(file) == "builtin.screenshots")
    }

    @Test("An ordinary image is not a screenshot")
    func ordinaryImage() {
        let file = Fixture.file("holiday.jpg", type: Fixture.UTI.jpeg)
        #expect(classify(file) == "builtin.images")
    }

    @Test("A non-image named like a screenshot is not a screenshot")
    func screenshotNamePatternNeedsAnImage() {
        let file = Fixture.file("screenshot-notes.txt", type: Fixture.UTI.plainText)
        #expect(classify(file) == "builtin.documents")
    }

    // MARK: Straightforward categories

    @Test(
        "Plain categories classify by type or extension",
        arguments: [
            ("holiday.jpg", Fixture.UTI.jpeg, "builtin.images"),
            ("clip.mp4", Fixture.UTI.movie, "builtin.videos"),
            ("song.mp3", Fixture.UTI.audio, "builtin.audio"),
            ("invoice.pdf", Fixture.UTI.pdf, "builtin.pdfs"),
            ("notes.txt", Fixture.UTI.plainText, "builtin.documents"),
            ("bundle.zip", Fixture.UTI.zip, "builtin.archives"),
            ("Installer.dmg", nil, "builtin.installers"),
            ("chair.usdz", nil, "builtin.models3d"),
            ("Inter.ttf", nil, "builtin.fonts"),
            ("deck.key", nil, "builtin.presentations"),
            ("budget.xlsx", nil, "builtin.spreadsheets")
        ]
    )
    func plainCategories(name: String, type: FileTypeDescriptor?, expected: String) {
        #expect(classify(Fixture.file(name, type: type)) == expected)
    }

    @Test("An .app package is an application, and packages count as files")
    func applicationBundle() {
        let app = Fixture.file(
            "Tool.app",
            type: Fixture.UTI.application,
            isPackage: true,
            isDirectory: true
        )
        #expect(classify(app) == "builtin.applications")
        #expect(app.isMovableAsFile)
    }

    @Test("An unrecognised file matches nothing and stays put")
    func unmatched() {
        #expect(classify(Fixture.file("mystery.xyzzy", type: Fixture.UTI.unknown)) == nil)
    }

    // MARK: Shape of the default set

    @Test("The default set is the documented 16 categories with unique ids")
    func defaultSetShape() {
        let rules = BuiltInCategories.defaultRules
        #expect(rules.count == 16)
        #expect(Set(rules.map(\.id)).count == 16)
        #expect(rules.allSatisfy { $0.isBuiltIn })
        #expect(rules.allSatisfy { $0.isEnabled })
        #expect(rules.allSatisfy { !$0.destinationSubpath.isEmpty })
    }

    @Test("Design, Code, Spreadsheets and Ebooks precede the categories they overlap")
    func orderingInvariants() {
        let order = BuiltInCategories.defaultRules.map(\.id.rawValue)
        func index(_ id: String) -> Int {
            order.firstIndex(of: id) ?? Int.max
        }

        #expect(index("builtin.screenshots") < index("builtin.images"))
        #expect(index("builtin.design") < index("builtin.images"))
        #expect(index("builtin.design") < index("builtin.pdfs"))
        #expect(index("builtin.code") < index("builtin.documents"))
        #expect(index("builtin.spreadsheets") < index("builtin.documents"))
        #expect(index("builtin.presentations") < index("builtin.documents"))
        #expect(index("builtin.ebooks") < index("builtin.archives"))
        #expect(index("builtin.models3d") < index("builtin.archives"))
        #expect(index("builtin.installers") < index("builtin.archives"))
    }
}
