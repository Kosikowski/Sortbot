import AppKit
import Foundation
import TidyApplication
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import TidyIntelligence

@Suite("Reading the words out of a file")
struct VisionTextExtractorTests {
    private let extractor = VisionTextExtractor()

    private func makeDirectory() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "extract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("A plain text file is read directly")
    func readsPlainText() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "notes.txt")
        try "VAT RECEIPT\nTotal 2.15".write(to: url, atomically: true, encoding: .utf8)

        let text = await extractor.extractText(from: url, limit: 1000)
        #expect(text == "VAT RECEIPT\nTotal 2.15")
    }

    @Test("A long text file is cut to the limit rather than read whole")
    func boundsPlainText() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "big.txt")
        try String(repeating: "a", count: 50_000).write(to: url, atomically: true, encoding: .utf8)

        let text = await extractor.extractText(from: url, limit: 100)
        #expect(text?.count == 100)
    }

    @Test("An empty file has nothing to say")
    func emptyFileYieldsNothing() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "empty.txt")
        try "".write(to: url, atomically: true, encoding: .utf8)

        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    @Test("A PDF's own text layer is taken without recognising anything")
    func readsPDFTextLayer() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "invoice.pdf")
        try makePDF(text: "INVOICE 2026-0091\nAmount due 1,240.00", at: url)

        let text = await extractor.extractText(from: url, limit: 1000)
        #expect(text?.contains("INVOICE") == true)
    }

    @Test("A file kind with no words in it is not read at all")
    func ignoresUnreadableKinds() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "archive.zip")
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: url)

        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    @Test("A large image is read at a bounded size, not decoded whole")
    func largeImageIsDownsampled() throws {
        let url = try makeDirectory().appending(path: "wide.png", directoryHint: .notDirectory)
        let width = 12_000
        let height = 60
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))

        let decoded = try #require(VisionTextExtractor.downsampledImage(at: url))

        #expect(max(decoded.width, decoded.height) == VisionTextExtractor.maximumPixelSize)
    }

    @Test("A file that is not there is reported as nothing, not a crash")
    func missingFileYieldsNothing() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "gone.txt")
        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    @Test("Words in a picture are recognised", .touchesOnDeviceAI)
    func readsWordsInAPicture() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "receipt.png")
        try writePNG(textImage("INVOICE 2026"), to: url)

        let text = try #require(await extractor.extractText(from: url, limit: 1000))
        #expect(text.contains("INVOICE"))
    }

    @Test("Words recognised in a picture are cut to the limit", .touchesOnDeviceAI)
    func boundsRecognisedText() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "receipt.png")
        try writePNG(textImage("INVOICE 2026"), to: url)

        let text = try #require(await extractor.extractText(from: url, limit: 3))
        #expect(text.count == 3)
        #expect("INVOICE".hasPrefix(text))
    }

    @Test("A picture with no words in it has nothing to say", .touchesOnDeviceAI)
    func blankPictureYieldsNothing() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "white.png")
        try writePNG(textImage(""), to: url)

        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    /// A camera stores the pixels as the sensor saw them and a tag saying which
    /// way up they go. Read without the tag, the words lie on their side and
    /// nothing is recognised at all.
    @Test("A photo is decoded the right way up, whichever way the camera was held")
    func appliesTheOrientationTag() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "sideways.png")
        try writePNG(textImage("INVOICE 2026", onItsSide: true), to: url, orientation: .right)

        let decoded = try #require(VisionTextExtractor.downsampledImage(at: url))
        #expect(decoded.width > decoded.height)
    }

    @Test("A photo taken on its side is read the right way up", .touchesOnDeviceAI)
    func readsAPhotoTakenOnItsSide() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "sideways.png")
        try writePNG(textImage("INVOICE 2026", onItsSide: true), to: url, orientation: .right)

        let text = try #require(await extractor.extractText(from: url, limit: 1000))
        #expect(text.contains("INVOICE"))
    }

    @Test("A small picture is read at its own size, not blown up")
    func smallImageIsNotEnlarged() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "small.png")
        try writePNG(textImage("", width: 200, height: 100), to: url)

        let decoded = try #require(VisionTextExtractor.downsampledImage(at: url))
        #expect(decoded.width == 200)
        #expect(decoded.height == 100)
    }

    @Test("A picture too small for any word to fit is nothing, not a failure", .touchesOnDeviceAI)
    func tinyPictureYieldsNothing() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        // Vision refuses anything two pixels or less on a side with an error,
        // which has to come back as silence like any other unreadable file.
        let url = directory.appending(path: "dot.png")
        try writePNG(textImage("", width: 2, height: 2), to: url)

        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    @Test(
        "A file named as a picture or a PDF that is not one is nothing, not a crash",
        arguments: ["photo.png", "photo.jpg", "photo.heic", "scan.pdf"]
    )
    func mislabelledFileYieldsNothing(name: String) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let garbage = directory.appending(path: name)
        try Data("not what the name says".utf8).write(to: garbage)
        let empty = directory.appending(path: "empty-\(name)")
        try Data().write(to: empty)

        #expect(await extractor.extractText(from: garbage, limit: 1000) == nil)
        #expect(await extractor.extractText(from: empty, limit: 1000) == nil)
    }

    @Test(
        "A file that cannot be opened is nothing, not a crash",
        arguments: ["notes.txt", "photo.png", "invoice.pdf"]
    )
    func unreadableFileYieldsNothing(name: String) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: name)
        switch url.pathExtension {
        case "png": try writePNG(textImage("INVOICE 2026"), to: url)
        case "pdf": try makePDF(text: "INVOICE 2026", at: url)
        default: try "INVOICE 2026".write(to: url, atomically: true, encoding: .utf8)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)

        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    @Test("A scanned PDF, with no text layer, is read by recognising the page", .touchesOnDeviceAI)
    func readsAScannedPDF() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "scan.pdf")
        try makeScannedPDF(pages: [textImage("RECEIPT 42")], at: url)

        #expect(PDFDocument(url: url)?.page(at: 0)?.string?.isEmpty ?? true)
        let text = try #require(await extractor.extractText(from: url, limit: 1000))
        #expect(text.contains("RECEIPT"))
    }

    @Test("A scanned page with nothing on it has nothing to say", .touchesOnDeviceAI)
    func blankScannedPageYieldsNothing() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "blank.pdf")
        try makeScannedPDF(pages: [textImage("")], at: url)

        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    @Test("Only the first page of a PDF is read")
    func readsOnlyTheFirstPage() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "contract.pdf")
        try makePDF(pages: ["CONTRACT FRONT", "SIGNATURES LAST"], at: url)

        let text = try #require(await extractor.extractText(from: url, limit: 1000))
        #expect(text.contains("CONTRACT"))
        #expect(!text.contains("SIGNATURES"))
    }

    @Test("A PDF's text layer is cut to the limit")
    func boundsPDFText() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "invoice.pdf")
        try makePDF(text: "INVOICE 2026-0091\nAmount due 1,240.00", at: url)

        #expect(await extractor.extractText(from: url, limit: 7) == "INVOICE")
    }

    @Test("A folder is not a file with words in it")
    func folderYieldsNothing() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(await extractor.extractText(from: directory, limit: 1000) == nil)
    }

    @Test(
        "Every kind of plain text is read directly, whatever the extension's case",
        arguments: ["notes.TXT", "readme.md", "export.csv", "server.log", "main.swift"]
    )
    func readsPlainTextKinds(name: String) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: name)
        try "VAT RECEIPT".write(to: url, atomically: true, encoding: .utf8)

        #expect(await extractor.extractText(from: url, limit: 1000) == "VAT RECEIPT")
    }

    @Test("Rich text is not read as its raw markup")
    func richTextIsNotRead() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "letter.rtf")
        try #"{\rtf1\ansi{\fonttbl\f0 Helvetica;}\f0 Dear Sir}"#
            .write(to: url, atomically: true, encoding: .utf8)

        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    @Test("Blank lines around the words are trimmed before the limit is counted")
    func trimsBeforeCutting() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "padded.txt")
        try "\n\n   \tRECEIPT total  \n\n".write(to: url, atomically: true, encoding: .utf8)

        #expect(await extractor.extractText(from: url, limit: 7) == "RECEIPT")
    }

    /// The limit counts characters but the read counts bytes, four to a
    /// character. One character can be far longer than four bytes — a family
    /// emoji is twenty-five — so the read can stop inside a scalar that still
    /// lands within the limit.
    @Test("A character longer than the read is cut back to whole scalars, not substituted")
    func longGraphemeIsNotSubstituted() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let family = "👨‍👩‍👧‍👦 photos"
        let url = directory.appending(path: "family.txt")
        try family.write(to: url, atomically: true, encoding: .utf8)

        let text = try #require(await extractor.extractText(from: url, limit: 2))
        #expect(!text.contains("\u{FFFD}"))
        #expect(family.unicodeScalars.starts(with: text.unicodeScalars))
    }

    @Test("Polish text cut to the limit keeps whole letters")
    func polishTextIsCutByCharacter() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "faktura.txt")
        try "żółć gęślą jaźń".write(to: url, atomically: true, encoding: .utf8)

        #expect(await extractor.extractText(from: url, limit: 4) == "żółć")
    }

    private func makePDF(text: String, at url: URL) throws {
        try makePDF(pages: [text], at: url)
    }

    private func makePDF(pages: [String], at url: URL) throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 400)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw CocoaError(.fileWriteUnknown) }

        for text in pages {
            let attributed = NSAttributedString(
                string: text,
                attributes: [.font: NSFont.systemFont(ofSize: 14)]
            )
            context.beginPDFPage(nil)
            let graphics = NSGraphicsContext(cgContext: context, flipped: false)
            NSGraphicsContext.current = graphics
            attributed.draw(in: CGRect(x: 20, y: 300, width: 360, height: 80))
            NSGraphicsContext.current = nil
            context.endPDFPage()
        }
        context.closePDF()

        try (data as Data).write(to: url)
    }

    /// Pages that are only pictures, as a scanner makes them: no text layer.
    private func makeScannedPDF(pages: [CGImage], at url: URL) throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 400)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw CocoaError(.fileWriteUnknown) }

        for page in pages {
            context.beginPDFPage(nil)
            context.draw(page, in: CGRect(x: 0, y: 200, width: page.width, height: page.height))
            context.endPDFPage()
        }
        context.closePDF()

        try (data as Data).write(to: url)
    }

    /// Black words on white, big enough for any recogniser to be sure of.
    /// On its side, the pixels are stored a quarter turn anticlockwise, which a
    /// `.right` orientation tag says to turn back.
    private func textImage(
        _ text: String,
        width: Int = 600,
        height: Int = 120,
        onItsSide: Bool = false
    ) throws -> CGImage {
        let (pixelWidth, pixelHeight) = onItsSide ? (height, width) : (width, height)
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
        if onItsSide {
            context.translateBy(x: CGFloat(pixelWidth), y: 0)
            context.rotate(by: .pi / 2)
        }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(
            string: text,
            attributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black]
        )
        .draw(at: CGPoint(x: 20, y: CGFloat(height) / 2 - 24))
        NSGraphicsContext.current = nil
        return try #require(context.makeImage())
    }

    private func writePNG(
        _ image: CGImage,
        to url: URL,
        orientation: CGImagePropertyOrientation? = nil
    ) throws {
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        var properties: [CFString: Any] = [:]
        if let orientation {
            properties[kCGImagePropertyOrientation] = orientation.rawValue
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }
}


/// A bounded read lands wherever the byte count falls, which on any non-ASCII
/// text is mid-sequence. `String(decoding:)` never fails — it substitutes — so
/// the damage arrives as a replacement character with nothing to say it had.
@Suite("Reading a bounded number of bytes")
struct WholeScalarsTests {
    @Test("ASCII is never trimmed, since nothing can be cut in half")
    func asciiIsUntouched() {
        let data = Data("hello".utf8)
        #expect(VisionTextExtractor.wholeScalars(of: data) == data)
    }

    @Test("A sequence cut in half is dropped rather than decoded as a substitute")
    func halfASequenceIsDropped() {
        // "zażółć" — the accented letters are two bytes each.
        let whole = Data("zażółć".utf8)
        let cut = whole.dropLast(1)

        let trimmed = VisionTextExtractor.wholeScalars(of: Data(cut))
        let text = String(decoding: trimmed, as: UTF8.self)

        #expect(!text.contains("\u{FFFD}"))
        #expect("zażółć".hasPrefix(text))
    }

    @Test("A sequence that happens to end whole is kept whole")
    func wholeSequenceIsKept() {
        let data = Data("zażółć".utf8)
        #expect(VisionTextExtractor.wholeScalars(of: data) == data)
    }

    @Test("Every cut of a multi-byte string decodes without a substitute")
    func everyCutIsClean() {
        let whole = Data("zażółć — ünïcödé 🌍".utf8)
        for length in 0 ... whole.count {
            let text = String(
                decoding: VisionTextExtractor.wholeScalars(of: whole.prefix(length)),
                as: UTF8.self
            )
            #expect(!text.contains("\u{FFFD}"), "cut at \(length) left a replacement character")
        }
    }

    /// A four-byte scalar walks back the furthest, which is the case the
    /// three-continuation-byte bound has to cover.
    @Test("An emoji cut at any point leaves the text before it intact")
    func emojiCutsAreClean() {
        let whole = Data("ab🌍".utf8)
        for length in 0 ... whole.count {
            let text = String(
                decoding: VisionTextExtractor.wholeScalars(of: whole.prefix(length)),
                as: UTF8.self
            )
            #expect("ab🌍".hasPrefix(text))
        }
    }
}
