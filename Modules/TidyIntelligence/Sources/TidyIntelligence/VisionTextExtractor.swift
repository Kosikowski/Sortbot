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
    /// The person's languages, most preferred first, as
    /// `Locale.preferredLanguages` gives them.
    private let preferredLanguages: [String]

    /// - Parameter preferredLanguages: the languages to read text in, most
    ///   preferred first. Taken rather than read here so a test can say which
    ///   languages a page is in without changing the Mac's.
    public init(preferredLanguages: [String] = Locale.preferredLanguages) {
        self.preferredLanguages = preferredLanguages
    }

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
        guard let image = Self.renderedImage(of: page) else { return nil }
        return await recognisedText(in: image, from: .scannedPage, limit: limit)
    }

    private func recognisedText(in url: URL, limit: Int) async -> String? {
        guard let image = Self.downsampledImage(at: url) else { return nil }
        return await recognisedText(in: image, from: .picture, limit: limit)
    }

    /// The longest side an image is read at. Enough for the words at the top of
    /// a screenshot or a photographed receipt, which is all the reading is for.
    static let maximumPixelSize = 3_000

    /// The longest side a scanned page is drawn at before it is read.
    ///
    /// Drawn at its own size in points, an A4 page is 842 pixels high and its
    /// 10 pt body text about ten pixels tall, which is too small to read
    /// reliably: at 72 dpi a probe misread "Płatność", where at 150 dpi and
    /// above it read every line exactly. 2,500 pixels is about 210 dpi on A4.
    /// The same figure caps a page whose media box is enormous — a poster, or
    /// a malformed file claiming to be one — which drawn at its own size could
    /// be a bitmap of gigabytes.
    static let renderedPageLongestSide = 2_500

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

    /// A page drawn as a picture whose longest side is
    /// `renderedPageLongestSide`, on white as the paper was.
    ///
    /// Scaled up as readily as down: a page is drawn, not decoded, so a small
    /// one costs nothing to draw larger, and its words become big enough to
    /// read. Grey rather than colour, since recognition reads shapes and a
    /// quarter of the memory holds them as well.
    static func renderedImage(of page: PDFPage) -> CGImage? {
        guard let canvas = renderedCanvas(
            forPageSized: page.bounds(for: .mediaBox).size,
            rotation: page.rotation
        ) else { return nil }

        guard let context = CGContext(
            data: nil,
            width: canvas.width,
            height: canvas.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        context.scaleBy(x: canvas.scale, y: canvas.scale)
        // Draws the box from its own origin and turns the page as it is meant
        // to be read, so neither needs undoing here.
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }

    /// The pixels a page of this size in points is drawn into, and the scale
    /// that gets it there; `nil` for a page with no area to draw.
    static func renderedCanvas(
        forPageSized box: CGSize,
        rotation: Int
    ) -> (width: Int, height: Int, scale: CGFloat)? {
        // A page turned a quarter is drawn turned, so it comes out as wide as
        // its box is tall.
        let isQuarterTurned = (rotation % 180 + 180) % 180 == 90
        let size = isQuarterTurned ? CGSize(width: box.height, height: box.width) : box
        let longest = max(size.width, size.height)
        guard longest.isFinite, min(size.width, size.height) > 0 else { return nil }

        let scale = CGFloat(renderedPageLongestSide) / longest
        return (
            width: max(1, Int((size.width * scale).rounded())),
            height: max(1, Int((size.height * scale).rounded())),
            scale: scale
        )
    }

    /// The smallest text recognised, as a share of the picture's height.
    ///
    /// Vision's own default is a thirty-second, which is a headline: on an A4
    /// page it is 26 pt, and fast recognition read none of a receipt's 10 pt
    /// lines at any resolution. A two-hundred-and-fiftieth keeps footnote-sized
    /// text on a page drawn at `renderedPageLongestSide`, and the menu text of
    /// a Retina screenshot.
    static let minimumTextHeightFraction: Float = 0.004

    /// Where a picture being read came from, for the log.
    private enum Source: String {
        case picture
        case scannedPage = "scanned page"
    }

    /// The words in `image`, read once no other picture is being read: see
    /// `RecognitionLane` for why two must never be read at once. One whose
    /// reading was cancelled while it waited — its folder closed — is not
    /// read when its turn comes.
    private func recognisedText(in image: CGImage, from source: Source, limit: Int) async -> String? {
        let lane = RecognitionLane.shared
        await lane.enter()
        let text = Task.isCancelled ? nil : await recognisedTextAlone(in: image, from: source, limit: limit)
        await lane.leave()
        return text
    }

    private func recognisedTextAlone(in image: CGImage, from source: Source, limit: Int) async -> String? {
        // Accurate rather than fast. Fast knows six Western European languages
        // and reads English unless told otherwise, so "Płatność gotówką" came
        // back "Platnosc gotowkq"; accurate read every line exactly. It costs
        // about half a second a page, and a preview reads one page of each of
        // at most twenty files.
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.minimumTextHeightFraction = Self.minimumTextHeightFraction
        // The words go to a model asking what kind of document this is, which
        // is helped by "receipt" spelt right and not harmed by a corrected
        // reference number.
        request.usesLanguageCorrection = true
        request.recognitionLanguages = Self.recognitionLanguages(
            preferring: preferredLanguages,
            supported: request.supportedRecognitionLanguages
        )

        do {
            let observations = try await request.perform(on: image)
            let text = observations
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard !text.isEmpty else {
                // Nothing to read is the right answer for a photo of a beach,
                // but a Mac where every scan reads as empty would look just
                // like one full of beaches. The count tells them apart: lines
                // found and none read is not a blank page.
                IntelligenceLog.vision.info(
                    "Recognising text found nothing in a \(source.rawValue, privacy: .public): \(observations.count) lines"
                )
                return nil
            }
            return String(text.prefix(limit))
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

    /// The languages to read in: the person's own, in their order, as far as
    /// recognition knows them, and English when it knows none of them.
    ///
    /// The order matters more than the list. Recognition reads with the model
    /// of the first language: with English or Polish first "Płatność gotówką"
    /// came back exactly, and with Japanese first it came back "Ptatnost
    /// gotowka". The person's first language leads, since their own papers are
    /// the likeliest to be in it.
    ///
    /// Matched on language and script, never region: "en-GB" is read with the
    /// only English there is, "en-US", while "zh-Hant" must not be read as
    /// simplified Chinese.
    static func recognitionLanguages(
        preferring preferred: [String],
        supported: [Locale.Language]
    ) -> [Locale.Language] {
        var chosen: [Locale.Language] = []
        for identifier in preferred {
            let wanted = Locale.Language(identifier: identifier)
            guard let match = supported.first(where: { reads($0, as: wanted) }),
                  !chosen.contains(match)
            else { continue }
            chosen.append(match)
        }
        // Vision's own default, and a model that reads Latin letters with
        // their accents whichever language they belong to.
        return chosen.isEmpty ? [Locale.Language(identifier: "en-US")] : chosen
    }

    private static func reads(_ supported: Locale.Language, as wanted: Locale.Language) -> Bool {
        guard let code = wanted.languageCode, supported.languageCode == code else { return false }
        // Each compared at its likeliest script, since "zh" on its own names
        // no script and "zh-TW" names it only by region.
        let script = { (language: Locale.Language) in
            Locale.Language(identifier: language.maximalIdentifier).script
        }
        return script(supported) == script(wanted)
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
