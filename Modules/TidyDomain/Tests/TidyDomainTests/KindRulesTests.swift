import Testing
@testable import TidyDomain

/// The stock categories are ordered, and the order is the whole point: UTI
/// conformance overlaps between categories, so these tests pin down every case
/// where a naive order would misfile a file.
@Suite("KindRules")
struct KindRulesTests {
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

    /// macOS 26 reports `.ts` as an MPEG-2 transport stream, which is a movie.
    @Test("A .ts is Code, not Videos — TypeScript shares its extension with a movie format")
    func typeScriptBeatsVideos() {
        let transportStream = FileTypeDescriptor(
            identifier: "public.mpeg-2-transport-stream",
            conformsTo: ["public.movie", "public.audiovisual-content", "public.data", "public.item"]
        )

        #expect(classify(Fixture.file("index.ts", type: transportStream)) == "builtin.code")
        #expect(classify(Fixture.file("Component.TS", type: transportStream)) == "builtin.code")
        #expect(classify(Fixture.file("index.ts", type: nil)) == "builtin.code")
    }

    @Test("A camera's .mts and an ordinary film are still Videos")
    func otherTransportStreamsStayVideos() {
        let avchd = FileTypeDescriptor(
            identifier: "public.avchd-mpeg-2-transport-stream",
            conformsTo: ["public.mpeg-2-transport-stream", "public.movie", "public.data", "public.item"]
        )

        #expect(classify(Fixture.file("00012.MTS", type: avchd)) == "builtin.videos")
        #expect(classify(Fixture.file("clip.mp4", type: Fixture.UTI.movie)) == "builtin.videos")
    }

    @Test("An .epub is Ebooks, not Archives — EPUB containers conform to public.archive")
    func epubBeatsArchives() {
        let file = Fixture.file("novel.epub", type: Fixture.UTI.epub)
        #expect(classify(file) == "builtin.ebooks")
    }

    /// The chains below are the ones macOS 26 reports for these extensions.
    @Test(
        "Disk images and installer packages are Installers — both conform to public.archive",
        arguments: [
            ("Installer.dmg", "com.apple.disk-image-udif"),
            ("Setup.pkg", "com.apple.installer-package-archive"),
            ("Ubuntu.iso", "public.iso-image")
        ]
    )
    func installersBeatArchives(name: String, identifier: String) {
        let type = FileTypeDescriptor(
            identifier: identifier,
            conformsTo: ["public.disk-image", "public.archive", "public.data", "public.item"]
        )

        #expect(classify(Fixture.file(name, type: type)) == "builtin.installers")
    }

    @Test("A Sketch file is Design, not Images — it conforms to public.image")
    func sketchBeatsImages() {
        let sketch = FileTypeDescriptor(
            identifier: "com.bohemiancoding.sketch.drawing.single",
            conformsTo: ["public.image", "public.content", "public.data", "public.item"]
        )

        #expect(classify(Fixture.file("Wireframe.sketch", type: sketch)) == "builtin.design")
    }

    @Test(
        "Extensions are matched however they are cased, and only the last one counts",
        arguments: [
            ("Budget.XLSX", "builtin.spreadsheets"),
            ("backup.tar.gz", "builtin.archives"),
            ("README.md", "builtin.documents"),
            ("config.JSON", "builtin.code"),
            ("Font.WOFF2", "builtin.fonts")
        ]
    )
    func extensionFallbacks(name: String, expected: String) {
        #expect(classify(Fixture.file(name, type: nil)) == expected)
    }

    @Test("A rich-text package is a document, and moves as one file")
    func rtfdIsADocument() {
        let notes = Fixture.file("Notes.rtfd", isPackage: true, isDirectory: true)

        #expect(classify(notes) == "builtin.documents")
        #expect(notes.isMovableAsFile)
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
        let rules = KindRules.defaultRules
        #expect(rules.count == 16)
        #expect(Set(rules.map(\.id)).count == 16)
        #expect(rules.allSatisfy { $0.isBuiltIn })
        #expect(rules.allSatisfy { $0.isEnabled })
        #expect(rules.allSatisfy { !$0.destinationSubpath.isEmpty })
    }

    @Test("Design, Code, Spreadsheets and Ebooks precede the categories they overlap")
    func orderingInvariants() {
        let order = KindRules.defaultRules.map(\.id.rawValue)
        func index(_ id: String) -> Int {
            order.firstIndex(of: id) ?? Int.max
        }

        #expect(index("builtin.screenshots") < index("builtin.images"))
        #expect(index("builtin.design") < index("builtin.images"))
        #expect(index("builtin.design") < index("builtin.pdfs"))
        #expect(index("builtin.code") < index("builtin.documents"))
        // The `.ts` case: see `typeScriptBeatsVideos`.
        #expect(index("builtin.code") < index("builtin.videos"))
        #expect(index("builtin.spreadsheets") < index("builtin.documents"))
        #expect(index("builtin.presentations") < index("builtin.documents"))
        #expect(index("builtin.ebooks") < index("builtin.archives"))
        #expect(index("builtin.models3d") < index("builtin.archives"))
        #expect(index("builtin.installers") < index("builtin.archives"))
    }

    @Test("Every kind carries the prefix that tells a kind from a user's rule")
    func idsCarryThePrefix() {
        #expect(KindRules.defaultRules.allSatisfy { $0.id.rawValue.hasPrefix(KindRules.idPrefix) })
    }

    @Test("The editable kinds are the fixed ones in every respect but being editable")
    func editableRulesMirrorTheDefaults() {
        let editable = KindRules.editableRules
        let fixed = KindRules.defaultRules

        #expect(editable.map(\.id) == fixed.map(\.id))
        #expect(editable.map(\.name) == fixed.map(\.name))
        #expect(editable.map(\.destinationSubpath) == fixed.map(\.destinationSubpath))
        #expect(editable.map(\.renameStyle) == fixed.map(\.renameStyle))
        #expect(editable.map(\.destinationStyle) == fixed.map(\.destinationStyle))
        #expect(editable.map(\.isEnabled) == fixed.map(\.isEnabled))
    }

    @Test("The archive sweep takes the folder and period it is given")
    func archiveSweepIsConfigurable() {
        let sweep = KindRules.desktopArchive(destination: "Old Stuff", granularity: .year)

        #expect(sweep.id == KindRules.desktopArchive().id)
        #expect(sweep.destinationSubpath == "Old Stuff")
        #expect(sweep.destinationStyle == .dated(field: .modified, granularity: .year))
        #expect(sweep.isBuiltIn)
        #expect(sweep.isEnabled)
    }
}

/// The shipped list puts the specific examples ahead of the kinds they narrow,
/// and Large files after every kind. What that buys is only visible when a rule
/// is switched on, so these switch one on and plan with the list as shipped.
@Suite("The shipped list, with an example switched on")
struct ShippedRulesOrderTests {
    private func classify(_ candidate: FileCandidate, enabling id: RuleID) -> String? {
        let list = ShippedRules.all.map { rule -> TidyRule in
            var rule = rule
            if rule.id == id { rule.isEnabled = true }
            return rule
        }
        return RuleSet(custom: list, builtIn: [])
            .firstMatch(for: candidate, now: Fixture.now)?
            .destinationSubpath
    }

    private let gigabytes2: Int64 = 2 * 1_073_741_824

    @Test("A long film still goes to Videos with Large files switched on")
    func largeFilmStaysAVideo() {
        let film = Fixture.file("Holiday.mp4", type: Fixture.UTI.movie, byteSize: gigabytes2)

        #expect(classify(film, enabling: ExampleRules.largeFiles.id) == "Videos")
    }

    @Test("Large files takes the big files no kind claimed")
    func largeFilesTakesTheRest() {
        let blob = Fixture.file("dump.bin", type: Fixture.UTI.unknown, byteSize: gigabytes2)

        #expect(classify(blob, enabling: ExampleRules.largeFiles.id) == "Large Files")
    }

    @Test("A switched-on example narrows the kind below it")
    func exampleOutranksItsKind() {
        let invoice = Fixture.file("Invoice-2026.pdf", type: Fixture.UTI.pdf)
        let photo = Fixture.file("IMG_0421.jpg", type: Fixture.UTI.jpeg)

        #expect(classify(invoice, enabling: ExampleRules.invoices.id) == "Finance/Invoices")
        #expect(classify(photo, enabling: ExampleRules.cameraImports.id) == "Photos/Camera")
    }

    @Test("Switched off, an example takes nothing from its kind")
    func switchedOffExampleTakesNothing() {
        let invoice = Fixture.file("Invoice-2026.pdf", type: Fixture.UTI.pdf)

        #expect(classify(invoice, enabling: RuleID("none")) == "PDFs")
    }
}
