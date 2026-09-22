public import Foundation
public import TidyApplication
internal import CoreGraphics
internal import ImageIO
internal import PDFKit
internal import UniformTypeIdentifiers
internal import Vision

/// Reads the words out of a file, cheaply first.
///
/// A PDF usually carries its text already, and taking it costs almost nothing;
/// recognising text in a picture costs a great deal more. So each kind of file
/// is read the cheapest way that works, and only a PDF with no text layer — a
/// scan — is worth photographing back into words.
///
/// Only the first page. What a document is announces itself at the top, and the
/// alternative is making the preview wait on a hundred-page contract.
public struct VisionTextExtractor: DocumentTextExtracting {
    public init() {}

    public func extractText(from url: URL, limit: Int) async -> String? {
        guard let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType else {
            return nil
        }

        if type.conforms(to: .pdf) {
            return await pdfText(at: url, limit: limit)
        }
        if type.conforms(to: .image) {
            return await recognisedText(in: url, limit: limit)
        }
        if type.conforms(to: .plainText) {
            return plainText(at: url, limit: limit)
        }
        return nil
    }

    private func pdfText(at url: URL, limit: Int) async -> String? {
        guard let document = PDFDocument(url: url), let page = document.page(at: 0) else {
            return nil
        }

        if let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return String(text.prefix(limit))
        }

        // No text layer, so this is a scan. Photographing the page back into
        // words is the expensive path, and the only one that reads a receipt
        // someone actually scanned.
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let image = page.thumbnail(of: bounds.size, for: .mediaBox)
        guard let cgImage = image.cgImage(
            forProposedRect: nil,
            context: nil,
            hints: nil
        ) else { return nil }

        return await recognisedText(in: cgImage, limit: limit)
    }

    private func recognisedText(in url: URL, limit: Int) async -> String? {
        guard let image = Self.downsampledImage(at: url) else { return nil }
        return await recognisedText(in: image, limit: limit)
    }

    /// The longest side an image is read at. Enough for the words at the top of
    /// a screenshot or a photographed receipt, which is all the reading is for.
    static let maximumPixelSize = 3_000

    /// The image, decoded no larger than it needs to be.
    ///
    /// The PDF path already reads a page-sized picture; a photo was decoded at
    /// full size, so a 100-megapixel file cost hundreds of megabytes per
    /// preview that looked at it. Decoding to a bounded size lets the decoder
    /// skip most of the work rather than do it and throw it away, and applies
    /// the photo's orientation so text is read the right way up.
    static func downsampledImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func recognisedText(in image: CGImage, limit: Int) async -> String? {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false

        do {
            let text = try await request.perform(on: image)
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            return text.isEmpty ? nil : String(text.prefix(limit))
        } catch {
            // The file is left with no text, which reads to the rest of the app
            // as a file with nothing worth reading in it. Logged because a Mac
            // where recognition always fails would otherwise look like a Mac
            // full of documents nobody has an opinion about.
            let failure = error as NSError
            IntelligenceLog.vision.error(
                "Recognising text failed: \(failure.domain, privacy: .public) \(failure.code)"
            )
            return nil
        }
    }

    private func plainText(at url: URL, limit: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        // Read a bounded number of bytes rather than the file: a stray multi-
        // gigabyte log should not be pulled into memory to be told it is a log.
        guard let data = try? handle.read(upToCount: limit * 4), !data.isEmpty else { return nil }

        // A byte count lands mid-sequence on any non-ASCII text, and
        // `String(decoding:)` never fails — it substitutes, so the tail would
        // carry a replacement character with nothing to say it had. Dropping
        // back to the last whole scalar costs at most three bytes of a limit
        // measured in hundreds.
        let text = String(decoding: Self.wholeScalars(of: data), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return text.isEmpty ? nil : String(text.prefix(limit))
    }

    /// `data` without a UTF-8 sequence the read cut in half.
    ///
    /// Continuation bytes are `10xxxxxx`; a sequence never runs past four, so
    /// walking back over at most three of them reaches either a lead byte or
    /// the start, and there is nothing to trim in the ASCII case.
    static func wholeScalars(of data: Data) -> Data {
        var end = data.endIndex
        var walked = 0
        while end > data.startIndex, walked < 4 {
            let byte = data[data.index(before: end)]
            // A lead byte or a lone ASCII byte ends the walk: either the last
            // sequence is whole, or this byte begins the one that is not.
            if byte & 0b1100_0000 != 0b1000_0000 {
                let expected = Self.sequenceLength(leadByte: byte)
                guard expected == walked + 1 else {
                    return data[data.startIndex ..< data.index(before: end)]
                }
                return data
            }
            end = data.index(before: end)
            walked += 1
        }
        return data
    }

    private static func sequenceLength(leadByte: UInt8) -> Int {
        switch leadByte {
        case 0x00 ... 0x7F: 1
        case 0xC0 ... 0xDF: 2
        case 0xE0 ... 0xEF: 3
        case 0xF0 ... 0xF7: 4
        default: 1
        }
    }
}
