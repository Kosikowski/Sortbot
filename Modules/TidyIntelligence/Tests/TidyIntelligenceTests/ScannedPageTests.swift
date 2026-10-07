import AppKit
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import TidyIntelligence

/// Pages as they really arrive: body text at the size it is printed, on a
/// sheet of paper scanned or photographed at an ordinary resolution.
///
/// The words in the other suites are 48 pt on a strip of 600 pixels, which
/// anything can read. A receipt is 10 pt on A4, and the recogniser this
/// replaced read none of it.
@Suite("Reading a page of ordinary text")
struct ScannedPageTests {
    /// Twenty lines a receipt might carry, each one worth finding.
    static let receipt = [
        "VAT RECEIPT", "Corner Shop Ltd", "12 High Street, Leeds",
        "Date 2026-09-14 10:41", "Coffee beans 500 g 8.40", "Oat milk 1 l 1.95",
        "Sourdough loaf 3.20", "Apples 1 kg 2.10", "Washing up liquid 1.65",
        "Notebook A5 4.99", "Pencils x4 2.50", "Batteries AA x8 6.75",
        "Subtotal 31.54", "VAT 20% 5.26", "Total 31.54", "Paid by card",
        "Card ending 4417", "Thank you for shopping", "Returns within 30 days",
        "Keep this receipt"
    ]

    private func makeDirectory() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "pages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Drawing the page, which needs no recogniser

    @Test("A page is drawn with its long side at the size it is read at, however big its box")
    func pageIsDrawnAtTheReadingSize() throws {
        for (width, height) in [(595.0, 842.0), (842.0, 595.0), (200.0, 100.0), (50_000.0, 30_000.0)] {
            let page = try #require(try PageFixture.blankPage(width: width, height: height))

            let image = try #require(VisionTextExtractor.renderedImage(of: page))

            #expect(max(image.width, image.height) == VisionTextExtractor.renderedPageLongestSide)
            #expect((image.width > image.height) == (width > height), "\(width)×\(height) came out the wrong way round")
        }
    }

    /// A media box several metres across was drawn at one pixel a point: a
    /// bitmap of more than a gigabyte for one page of one file in a preview.
    @Test("A page with an enormous media box is drawn no larger than the cap")
    func enormousPageIsCapped() throws {
        let page = try #require(try PageFixture.blankPage(width: 50_000, height: 30_000))

        let image = try #require(VisionTextExtractor.renderedImage(of: page))

        #expect(image.width == VisionTextExtractor.renderedPageLongestSide)
        #expect(image.height == 1_500)
        #expect(VisionTextExtractor.renderedPageLongestSide <= VisionTextExtractor.maximumPixelSize)
    }

    @Test("A page turned a quarter is drawn turned")
    func rotatedPageIsDrawnTurned() throws {
        let page = try #require(try PageFixture.halfBlackPage(width: 400, height: 800))
        page.rotation = 90

        let image = try #require(VisionTextExtractor.renderedImage(of: page))

        // Upright, the page is tall with its left half black. Turned a quarter
        // clockwise it is wide, and the black half is on top.
        #expect(image.width > image.height)
        #expect(PageFixture.grey(in: image, atX: image.width / 2, y: image.height / 4) < 32)
        #expect(PageFixture.grey(in: image, atX: image.width / 2, y: image.height * 3 / 4) > 224)
    }

    @Test("A page whose box does not start at the origin is drawn whole, not shifted off the edge")
    func offsetMediaBoxIsDrawnWhole() throws {
        let page = try #require(try PageFixture.halfBlackPage(width: 400, height: 800, origin: CGPoint(x: 300, y: 500)))

        let image = try #require(VisionTextExtractor.renderedImage(of: page))

        #expect(PageFixture.grey(in: image, atX: image.width / 4, y: image.height / 2) < 32)
        #expect(PageFixture.grey(in: image, atX: image.width * 3 / 4, y: image.height / 2) > 224)
    }

    /// PDFKit will not make a page like this, but a damaged file can claim one.
    @Test(
        "A page with no area, or no end to it, is not drawn at all",
        arguments: [
            CGSize(width: 0, height: 842), CGSize(width: 595, height: 0), CGSize(width: -595, height: 842),
            CGSize(width: CGFloat.infinity, height: 842), CGSize(width: CGFloat.nan, height: 842)
        ]
    )
    func emptyPageIsNotDrawn(size: CGSize) {
        #expect(VisionTextExtractor.renderedCanvas(forPageSized: size, rotation: 0) == nil)
    }

    @Test(
        "A page's canvas is turned with it, a quarter at a time in either direction",
        arguments: [(0, false), (90, true), (180, false), (270, true), (-90, true), (360, false), (450, true)]
    )
    func canvasFollowsTheRotation(rotation: Int, isTurned: Bool) throws {
        let canvas = try #require(
            VisionTextExtractor.renderedCanvas(forPageSized: CGSize(width: 595, height: 842), rotation: rotation)
        )

        #expect((canvas.width > canvas.height) == isTurned)
        #expect(max(canvas.width, canvas.height) == VisionTextExtractor.renderedPageLongestSide)
    }

    @Test("A long thin page keeps at least a pixel on its short side")
    func slenderPageKeepsAPixel() throws {
        let canvas = try #require(
            VisionTextExtractor.renderedCanvas(forPageSized: CGSize(width: 0.01, height: 14_400), rotation: 0)
        )

        #expect(canvas.width == 1)
        #expect(canvas.height == VisionTextExtractor.renderedPageLongestSide)
    }

    // MARK: Reading it

    /// Fails with the fast recogniser and Vision's default smallest text,
    /// which is a thirty-second of the picture's height: nothing on this page
    /// is that tall.
    @Test("A photographed page of 10 pt text is read line by line", .touchesOnDeviceAI)
    func readsBodyTextOnAPicture() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "receipt.png")
        try PageFixture.writePNG(PageFixture.a4Page(lines: Self.receipt, dpi: 150), to: url)

        let text = try #require(await VisionTextExtractor().extractText(from: url, limit: 10_000))

        let lines = text.split(separator: "\n")
        #expect(lines.count >= 15, "read \(lines.count) of \(Self.receipt.count) lines")
        #expect(text.contains("VAT RECEIPT"))
        #expect(text.contains("Total"))
    }

    /// A scanner's PDF is a picture of the page in an A4 box. Drawn at its own
    /// size it put the same 10 pt lines ten pixels tall.
    @Test("A scanned page of 10 pt text is read line by line", .touchesOnDeviceAI)
    func readsBodyTextOnAScan() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "scan.pdf")
        try PageFixture.writeScannedPDF(PageFixture.a4Page(lines: Self.receipt, dpi: 150), to: url)

        let text = try #require(await VisionTextExtractor().extractText(from: url, limit: 10_000))

        let lines = text.split(separator: "\n")
        #expect(lines.count >= 15, "read \(lines.count) of \(Self.receipt.count) lines")
        #expect(text.contains("VAT RECEIPT"))
        #expect(text.contains("Total"))
    }

    /// Fast recognition knows six languages and reads English unless told
    /// otherwise, and this came back "Platnosc gotowkq" and "GroBe StraBe".
    @Test(
        "Polish and German letters are read as written, whichever language leads",
        .touchesOnDeviceAI,
        arguments: [["pl-PL", "de-DE"], ["de-DE"], ["en-GB"]]
    )
    func readsAccentedLetters(preferredLanguages: [String]) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let lines = ["PARAGON FISKALNY", "Płatność gotówką 12,50 zł", "Größe Straße 5, München", "Kwota: żółta łódź, źdźbło"]
        let picture = directory.appending(path: "paragon.png")
        try PageFixture.writePNG(PageFixture.a4Page(lines: lines, dpi: 150), to: picture)
        let scan = directory.appending(path: "paragon.pdf")
        try PageFixture.writeScannedPDF(PageFixture.a4Page(lines: lines, dpi: 150), to: scan)
        let extractor = VisionTextExtractor(preferredLanguages: preferredLanguages)

        for url in [picture, scan] {
            let text = try #require(await extractor.extractText(from: url, limit: 10_000))
            #expect(text.contains("Płatność gotówką"), "\(url.lastPathComponent): \(text)")
            #expect(text.contains("Größe Straße"), "\(url.lastPathComponent): \(text)")
            #expect(text.contains("żółta łódź, źdźbło"), "\(url.lastPathComponent): \(text)")
        }
    }

    @Test("A page with an enormous media box is still read", .touchesOnDeviceAI)
    func readsAnEnormousPage() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "poster.pdf")
        try PageFixture.writePosterPDF(text: "EXHIBITION 2026", width: 50_000, height: 30_000, to: url)

        let text = try #require(await VisionTextExtractor().extractText(from: url, limit: 1_000))

        #expect(text.contains("EXHIBITION"))
    }
}

/// Which languages a page is read in, worked out without a recogniser.
@Suite("Choosing the languages text is read in")
struct RecognitionLanguageTests {
    /// What Vision's accurate recogniser offered on macOS 26.6.
    static let supported = [
        "en-Latn-US", "fr-Latn-FR", "it-Latn-IT", "de-Latn-DE", "es-Latn-ES", "pt-Latn-BR",
        "zh-Hans-CN", "zh-Hant-TW", "yue-Hans-CN", "yue-Hant-HK", "ko-Kore-KR", "ja-Jpan-JP",
        "ru-Cyrl-RU", "uk-Cyrl-UA", "th-Thai-TH", "vi-Latn-VT", "ar-Arab-SA", "ars-Arab-SA",
        "tr-Latn-TR", "id-Latn-ID", "cs-Latn-CZ", "da-Latn-DK", "nl-Latn-NL", "no-Latn-NO",
        "nn-Latn-NO", "nb-Latn-NO", "ms-Latn-MY", "pl-Latn-PL", "ro-Latn-RO", "sv-Latn-SE"
    ].map(Locale.Language.init(identifier:))

    private func chosen(_ preferred: [String]) -> [String] {
        VisionTextExtractor
            .recognitionLanguages(preferring: preferred, supported: Self.supported)
            .map(\.maximalIdentifier)
    }

    @Test("The person's languages are read in, in the order they put them")
    func keepsThePersonsOrder() {
        #expect(chosen(["pl-PL", "en-GB", "de-AT"]) == ["pl-Latn-PL", "en-Latn-US", "de-Latn-DE"])
        #expect(chosen(["de-DE", "pl-PL"]) == ["de-Latn-DE", "pl-Latn-PL"])
    }

    @Test("A language is matched whatever region it is written for, and listed once")
    func ignoresTheRegion() {
        #expect(chosen(["en-GB", "en-US", "en-AU"]) == ["en-Latn-US"])
        #expect(chosen(["pt-PT"]) == ["pt-Latn-BR"])
    }

    @Test("A language recognition does not know is passed over, not guessed at")
    func skipsUnknownLanguages() {
        #expect(chosen(["hu-HU", "pl-PL", "cy-GB"]) == ["pl-Latn-PL"])
    }

    @Test("With none of the person's languages known, English is read", arguments: [[], ["hu-HU"], ["cy", "eu-ES"], [""]])
    func fallsBackToEnglish(preferred: [String]) {
        #expect(chosen(preferred) == ["en-Latn-US"])
    }

    /// Simplified characters read as traditional, or the reverse, are a
    /// different text.
    @Test("Chinese is read in the script the person writes it in")
    func keepsTheScript() {
        #expect(chosen(["zh-Hant-TW"]) == ["zh-Hant-TW"])
        #expect(chosen(["zh-TW"]) == ["zh-Hant-TW"])
        #expect(chosen(["zh-Hans"]) == ["zh-Hans-CN"])
        #expect(chosen(["zh"]) == ["zh-Hans-CN"])
        #expect(chosen(["yue-Hant"]) == ["yue-Hant-HK"])
    }

    @Test("Norwegian is read as whichever Norwegian the person chose")
    func keepsNorwegianApart() {
        #expect(chosen(["nb-NO"]) == ["nb-Latn-NO"])
        #expect(chosen(["nn"]) == ["nn-Latn-NO"])
    }
}

/// Pages and pictures to read, drawn here rather than kept as files so what
/// is on them is written down beside the test that reads it.
enum PageFixture {
    /// An A4 sheet with 10 pt Helvetica lines down it, as a scanner or a
    /// phone would capture it at `dpi`.
    static func a4Page(lines: [String], dpi: CGFloat) throws -> CGImage {
        let scale = dpi / 72
        let width = Int((595 * scale).rounded())
        let height = Int((842 * scale).rounded())
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = try #require(NSFont(name: "Helvetica", size: 10 * scale))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        var baseline = CGFloat(height) - 72 * scale
        for line in lines {
            NSAttributedString(string: line, attributes: [.font: font, .foregroundColor: NSColor.black])
                .draw(at: CGPoint(x: 72 * scale, y: baseline))
            baseline -= 14 * scale
        }
        NSGraphicsContext.current = nil
        return try #require(context.makeImage())
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// The picture as the only thing on an A4 page, which is what a scanner
    /// writes: no text layer to read instead.
    static func writeScannedPDF(_ image: CGImage, to url: URL) throws {
        try writePDF(width: 595, height: 842, to: url) { context in
            context.draw(image, in: CGRect(x: 0, y: 0, width: 595, height: 842))
        }
    }

    /// Words drawn as a picture across a page far bigger than paper.
    static func writePosterPDF(text: String, width: CGFloat, height: CGFloat, to url: URL) throws {
        let pixelWidth = 2_000
        let pixelHeight = Int(CGFloat(pixelWidth) * height / width)
        let context = try #require(CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(
            string: text,
            attributes: [.font: NSFont.boldSystemFont(ofSize: 120), .foregroundColor: NSColor.black]
        )
        .draw(at: CGPoint(x: 100, y: CGFloat(pixelHeight) / 2))
        NSGraphicsContext.current = nil
        let picture = try #require(context.makeImage())

        try writePDF(width: width, height: height, to: url) { context in
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// A page with nothing on it, of the size given, read back as PDFKit
    /// would open it.
    static func blankPage(width: CGFloat, height: CGFloat) throws -> PDFPage? {
        let data = try pdfData(box: CGRect(x: 0, y: 0, width: width, height: height)) { _ in }
        return PDFDocument(data: data)?.page(at: 0)
    }

    /// A page whose left half is black, so which way up it was drawn can be
    /// read off the picture.
    static func halfBlackPage(width: CGFloat, height: CGFloat, origin: CGPoint = .zero) throws -> PDFPage? {
        let box = CGRect(origin: origin, size: CGSize(width: width, height: height))
        let data = try pdfData(box: box) { context in
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: box.minX, y: box.minY, width: width / 2, height: height))
        }
        return PDFDocument(data: data)?.page(at: 0)
    }

    /// The brightness of one pixel, 0 for black and 255 for white, counted
    /// from the top-left as a picture is looked at.
    static func grey(in image: CGImage, atX x: Int, y: Int) -> Int {
        var pixel: UInt8 = 0
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return -1 }
        // Shifted so the one pixel wanted lands on the one pixel there is.
        context.draw(
            image,
            in: CGRect(
                x: -CGFloat(x),
                y: -CGFloat(image.height - 1 - y),
                width: CGFloat(image.width),
                height: CGFloat(image.height)
            )
        )
        return Int(pixel)
    }

    private static func writePDF(
        width: CGFloat,
        height: CGFloat,
        to url: URL,
        drawing draw: (CGContext) -> Void
    ) throws {
        try pdfData(box: CGRect(x: 0, y: 0, width: width, height: height), drawing: draw).write(to: url)
    }

    private static func pdfData(box: CGRect, drawing draw: (CGContext) -> Void) throws -> Data {
        let data = NSMutableData()
        var mediaBox = box
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        context.beginPDFPage(nil)
        draw(context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
