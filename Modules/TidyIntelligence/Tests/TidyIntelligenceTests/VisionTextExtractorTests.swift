import AppKit
import Foundation
import TidyApplication
import PDFKit
import Testing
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

    @Test("A file that is not there is reported as nothing, not a crash")
    func missingFileYieldsNothing() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appending(path: "gone.txt")
        #expect(await extractor.extractText(from: url, limit: 1000) == nil)
    }

    private func makePDF(text: String, at url: URL) throws {
        let attributed = NSAttributedString(
            string: text,
            attributes: [.font: NSFont.systemFont(ofSize: 14)]
        )
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 400)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw CocoaError(.fileWriteUnknown) }

        context.beginPDFPage(nil)
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.current = graphics
        attributed.draw(in: CGRect(x: 20, y: 300, width: 360, height: 80))
        NSGraphicsContext.current = nil
        context.endPDFPage()
        context.closePDF()

        try (data as Data).write(to: url)
    }
}
