import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Testing
import TidyApplication
import TidyDomain
import UniformTypeIdentifiers
@testable import TidyFileSystem

/// Real files of each kind the comparison has something to say about, written
/// for the test, so what is pinned is what the system reads off them.
private enum SampleFile {
    static func png(_ name: String, in directory: TempDirectory, width: Int, height: Int) throws -> URL {
        let url = directory.url.appending(path: name)
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    static func pdf(_ name: String, in directory: TempDirectory, pages: Int) throws -> URL {
        let url = directory.url.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0 ..< pages {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    /// A silent, 16-bit mono WAV of `seconds`, header written by hand.
    static func wav(_ name: String, in directory: TempDirectory, seconds: Double) throws -> URL {
        let sampleRate = 8000
        let dataSize = Int(Double(sampleRate) * seconds) * 2
        var data = Data()
        func text(_ string: String) { data.append(contentsOf: Array(string.utf8)) }
        func uint32(_ value: Int) { withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) } }
        func uint16(_ value: Int) { withUnsafeBytes(of: UInt16(value).littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); uint32(36 + dataSize); text("WAVE")
        text("fmt "); uint32(16); uint16(1); uint16(1); uint32(sampleRate); uint32(sampleRate * 2); uint16(2); uint16(16)
        text("data"); uint32(dataSize)
        data.append(Data(count: dataSize))
        let url = directory.url.appending(path: name)
        try data.write(to: url)
        return url
    }

    static func bytes(_ name: String, in directory: TempDirectory, _ data: Data) throws -> URL {
        let url = directory.url.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }
}

@Suite("Reading a file for the comparison of a clash")
struct FileSystemInspectorTests {
    private let inspector = FileSystemInspector()
    /// Stands in for a cloud placeholder, which a test cannot make.
    private let everythingInTheCloud = FileSystemInspector(isPlaceholder: { _, _ in true })

    private func size(of url: URL) throws -> Int64 {
        Int64(try #require(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize))
    }

    @Test("An image: its kind, size, date and pixels, and a thumbnail no bigger than asked")
    func image() async throws {
        let directory = try TempDirectory()
        let url = try SampleFile.png("photo.png", in: directory, width: 40, height: 30)

        let details = try #require(await inspector.details(of: url, thumbnailSide: 64))

        #expect(details.name == "photo.png")
        #expect(details.kind?.isEmpty == false)
        #expect(details.byteSize == (try size(of: url)))
        #expect(details.modifiedAt != nil)
        #expect(details.pixelSize == PixelSize(width: 40, height: 30))
        #expect(details.pageCount == nil)
        #expect(details.duration == nil)
        #expect(!details.isFolder)
        #expect(!details.isInCloud)
        let thumbnail = try #require(details.thumbnail)
        #expect(max(thumbnail.width, thumbnail.height) <= 64)
    }

    @Test("A PDF: how many pages, and no pixels")
    func pdf() async throws {
        let directory = try TempDirectory()
        let url = try SampleFile.pdf("report.pdf", in: directory, pages: 2)

        let details = try #require(await inspector.details(of: url, thumbnailSide: 64))

        #expect(details.pageCount == 2)
        #expect(details.pixelSize == nil)
        #expect(details.duration == nil)
    }

    @Test("A recording: how long it plays")
    func recording() async throws {
        let directory = try TempDirectory()
        let url = try SampleFile.wav("memo.wav", in: directory, seconds: 1.5)

        let details = try #require(await inspector.details(of: url, thumbnailSide: 64))

        let duration = try #require(details.duration)
        #expect(abs(duration - 1.5) < 0.05)
        #expect(details.pixelSize == nil)
        #expect(details.pageCount == nil)
    }

    /// A damaged file is still a file: it has a name, a size and a date, and
    /// nothing is made up for what could not be read.
    @Test("A damaged image, PDF or recording is described without what it cannot say")
    func damaged() async throws {
        let directory = try TempDirectory()
        for name in ["broken.png", "broken.pdf", "broken.wav"] {
            let url = try directory.makeFile(name, contents: "not what the name says")

            let details = try #require(await inspector.details(of: url, thumbnailSide: 64), "\(name)")

            #expect(details.name == name)
            #expect(details.byteSize == 22, "\(name)")
            #expect(details.pixelSize == nil, "\(name)")
            #expect(details.pageCount == nil, "\(name)")
            #expect(details.duration == nil, "\(name)")
        }
    }

    @Test("An empty file has no size to speak of, and no pages or pixels")
    func empty() async throws {
        let directory = try TempDirectory()
        let url = try SampleFile.bytes("empty.pdf", in: directory, Data())

        let details = try #require(await inspector.details(of: url, thumbnailSide: 64))

        #expect(details.byteSize == 0)
        #expect(details.pageCount == nil)
    }

    /// The name can be taken by a folder, which the inventory lists as well.
    @Test("A folder is said to be one, with no size and nothing read inside it")
    func folder() async throws {
        let directory = try TempDirectory()
        let url = try directory.makeDirectory("photo.png")
        try directory.makeFile("photo.png/inside.txt")

        let details = try #require(await inspector.details(of: url, thumbnailSide: 64))

        #expect(details.isFolder)
        #expect(details.byteSize == nil)
        #expect(details.pixelSize == nil)
    }

    @Test("A package is one file to the person, not a folder")
    func package() async throws {
        let directory = try TempDirectory()
        let url = try directory.makeDirectory("Notes.rtfd")
        try directory.makeFile("Notes.rtfd/TXT.rtf", contents: "{\\rtf1 hello}")

        let details = try #require(await inspector.details(of: url, thumbnailSide: 64))

        #expect(!details.isFolder)
    }

    @Test("Nothing there is nothing to describe")
    func missing() async throws {
        let directory = try TempDirectory()

        #expect(await inspector.details(of: directory.url.appending(path: "gone.png"), thumbnailSide: 64) == nil)
    }

    /// A placeholder's contents are not on this Mac, and opening one to
    /// measure or draw it would fetch them: the preview would be downloading.
    @Test("A cloud placeholder is described from its metadata alone, and never opened")
    func placeholder() async throws {
        let directory = try TempDirectory()
        let image = try SampleFile.png("photo.png", in: directory, width: 40, height: 30)
        let pdf = try SampleFile.pdf("report.pdf", in: directory, pages: 2)
        let recording = try SampleFile.wav("memo.wav", in: directory, seconds: 1)

        for url in [image, pdf, recording] {
            let details = try #require(await everythingInTheCloud.details(of: url, thumbnailSide: 64))

            #expect(details.isInCloud)
            #expect(details.byteSize == (try size(of: url)), "\(url.lastPathComponent)")
            #expect(details.thumbnail == nil, "\(url.lastPathComponent)")
            #expect(details.pixelSize == nil, "\(url.lastPathComponent)")
            #expect(details.pageCount == nil, "\(url.lastPathComponent)")
            #expect(details.duration == nil, "\(url.lastPathComponent)")
        }
    }

    @Test("Either cloud signal makes a placeholder: the cloud keys, or the dataless flag alone")
    func placeholderSignals() {
        let dataless = UInt32(SF_DATALESS)
        #expect(!FileSystemInspector.isPlaceholder(status: .local, flags: nil))
        #expect(!FileSystemInspector.isPlaceholder(status: .local, flags: 0))
        #expect(!FileSystemInspector.isPlaceholder(status: .local, flags: UInt32(UF_HIDDEN)))
        #expect(FileSystemInspector.isPlaceholder(status: .dataless, flags: nil))
        #expect(FileSystemInspector.isPlaceholder(status: .downloading, flags: 0))
        #expect(FileSystemInspector.isPlaceholder(status: .local, flags: dataless))
    }

    @Test("A real file on disk is not taken for a placeholder")
    func ordinaryFileIsHere() throws {
        let directory = try TempDirectory()
        let url = try directory.makeFile("here.txt")
        let values = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])

        #expect(!FileSystemInspector.isPlaceholder(url, values))
    }

    // MARK: Closing the comparison

    /// Runs `work` in a task that is cancelled before it does anything, as
    /// one is when the popover closes before the read begins.
    private func cancelledFirst<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T {
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await work()
        }.value
    }

    @Test("A comparison closed before the read begins reads nothing about the file")
    func cancelledBeforeReading() async throws {
        let directory = try TempDirectory()
        let image = try SampleFile.png("photo.png", in: directory, width: 40, height: 30)
        let recording = try SampleFile.wav("memo.wav", in: directory, seconds: 1)
        let inspector = inspector

        #expect(await cancelledFirst { await inspector.details(of: image, thumbnailSide: 64) } == nil)
        #expect(await cancelledFirst { await inspector.details(of: recording, thumbnailSide: 64) } == nil)
        #expect(await cancelledFirst { await FileSystemInspector.thumbnail(of: image, side: 64) } == nil)
        #expect(await cancelledFirst { await FileSystemInspector.duration(of: recording) } == nil)
        #expect(await cancelledFirst { await inspector.hasSameContents(image, image) } == nil)
    }

    /// Every step of the read off the disk asks first: cancelled at any of
    /// them, it stops there rather than going on to the next.
    @Test("Cancelled at any step of the read off the disk, the read stops there")
    func cancelledAtEachStep() throws {
        let directory = try TempDirectory()
        let image = try SampleFile.png("photo.png", in: directory, width: 40, height: 30)

        var steps = 0
        let whole = try FileSystemInspector.facts(of: image, isCancelled: { steps += 1; return false })
        #expect(whole?.pixelSize == PixelSize(width: 40, height: 30))
        #expect(steps >= 4)

        for stop in 0 ..< steps {
            var asked = 0
            #expect(throws: CancellationError.self, "stopped at step \(stop)") {
                try FileSystemInspector.facts(of: image, isCancelled: {
                    defer { asked += 1 }
                    return asked >= stop
                })
            }
            #expect(asked == stop + 1, "went on past step \(stop)")
        }
    }

    @Test("Looking for a name spelled otherwise stops before listing a folder, once cancelled")
    func cancelledWhileLocating() throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/Photo.PNG")

        #expect(throws: CancellationError.self) {
            try FileSystemInspector.locate(
                directory.url.appending(path: "images/photo.png"),
                exists: caseSensitive,
                isCancelled: { true }
            )
        }
    }

    // MARK: Names the volume spells otherwise

    @Test("The file is named as the volume spells it, not as it was asked for")
    func nameAsOnDisk() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/Photo.PNG")

        let details = try #require(
            await inspector.details(of: directory.url.appending(path: "Images/photo.png"), thumbnailSide: 64)
        )

        #expect(details.name == "Photo.PNG")
    }

    /// Whether a file is at a URL exactly as spelled, as a case-sensitive
    /// volume would answer — which the volume the tests run on does not.
    private let caseSensitive: (URL) -> Bool = { url in
        let names = (try? FileManager.default.contentsOfDirectory(
            atPath: url.deletingLastPathComponent().path(percentEncoded: false)
        )) ?? []
        // Swift's equality already holds two normalisations of one name
        // equal, as the volume does; only case is told apart.
        return names.contains(url.lastPathComponent)
    }

    @Test("On a case-sensitive volume a file and a folder spelled otherwise are still found")
    func locateIgnoringCase() throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/Photo.PNG")

        let found = try FileSystemInspector.locate(
            directory.url.appending(path: "images/photo.png"),
            exists: caseSensitive
        )

        #expect(found?.lastPathComponent == "Photo.PNG")
        #expect(found?.deletingLastPathComponent().lastPathComponent == "Images")
    }

    @Test("A composed and a decomposed spelling of one name find each other")
    func locateAcrossNormalisation() throws {
        let directory = try TempDirectory()
        try directory.makeFile("Cafe\u{301}.png")

        let found = try FileSystemInspector.locate(
            directory.url.appending(path: "CAF\u{C9}.png"),
            exists: caseSensitive
        )

        #expect(found != nil)
    }

    @Test("A file spelled exactly is found as asked, and nothing like it is nil")
    func locateExactAndNothing() throws {
        let directory = try TempDirectory()
        let url = try directory.makeFile("photo.png")

        #expect(try FileSystemInspector.locate(url, exists: caseSensitive) == url)
        #expect(try FileSystemInspector.locate(directory.url.appending(path: "photo.jpg"), exists: caseSensitive) == nil)
        #expect(try FileSystemInspector.locate(directory.url.appending(path: "gone/photo.png"), exists: caseSensitive) == nil)
    }

    // MARK: The same bytes

    private func compare(_ first: URL, _ second: URL) throws -> Bool? {
        try FileSystemInspector.compare(first, second, isCancelled: { false })
    }

    @Test("Two copies are the same, across the read's chunks")
    func identicalAcrossChunks() throws {
        let directory = try TempDirectory()
        let contents = Data((0 ..< FileSystemInspector.chunkSize + 10).map { UInt8($0 % 251) })
        let first = try SampleFile.bytes("a/photo.png", in: directory, contents)
        let second = try SampleFile.bytes("b/photo.png", in: directory, contents)

        #expect(try compare(first, second) == true)
    }

    @Test("One byte different, past the first chunk or in it, and they are not the same")
    func differByOneByte() throws {
        let directory = try TempDirectory()
        let contents = Data((0 ..< FileSystemInspector.chunkSize + 10).map { UInt8($0 % 251) })
        var late = contents
        late[late.count - 1] ^= 0xFF
        var early = contents
        early[0] ^= 0xFF
        let original = try SampleFile.bytes("a/photo.png", in: directory, contents)
        let lateChange = try SampleFile.bytes("b/photo.png", in: directory, late)
        let earlyChange = try SampleFile.bytes("c/photo.png", in: directory, early)

        #expect(try compare(original, lateChange) == false)
        #expect(try compare(original, earlyChange) == false)
    }

    @Test("Two sizes are two files, told without reading either")
    func differentSizes() throws {
        let directory = try TempDirectory()
        let first = try directory.makeFile("a/photo.png", contents: "short")
        let second = try directory.makeFile("b/photo.png", contents: "much longer")

        #expect(try compare(first, second) == false)
    }

    @Test("Two empty files are the same, and so is a file with itself")
    func emptyAndSelf() throws {
        let directory = try TempDirectory()
        let first = try SampleFile.bytes("a/empty", in: directory, Data())
        let second = try SampleFile.bytes("b/empty", in: directory, Data())
        let file = try directory.makeFile("photo.png", contents: "pixels")

        #expect(try compare(first, second) == true)
        #expect(try compare(file, file) == true)
    }

    @Test("A file gone, or a folder, cannot be compared")
    func notComparable() throws {
        let directory = try TempDirectory()
        let file = try directory.makeFile("photo.png", contents: "pixels")
        let folder = try directory.makeDirectory("Images/photo.png")

        #expect(try compare(file, directory.url.appending(path: "gone.png")) == nil)
        #expect(try compare(file, folder) == nil)
        #expect(try compare(folder, folder) == nil)
    }

    @Test("A placeholder is never read to compare it")
    func placeholderIsNotCompared() throws {
        let directory = try TempDirectory()
        let first = try directory.makeFile("a/photo.png", contents: "pixels")
        let second = try directory.makeFile("b/photo.png", contents: "pixels")

        let result = try FileSystemInspector.compare(
            first,
            second,
            isPlaceholder: { url, _ in url == second },
            isCancelled: { false }
        )

        #expect(result == nil)
    }

    @Test("A name spelled otherwise is the same file to compare")
    func compareFindsTheSpelling() throws {
        let directory = try TempDirectory()
        let first = try directory.makeFile("a/photo.png", contents: "pixels")
        try directory.makeFile("Images/PHOTO.png", contents: "pixels")

        #expect(try compare(first, directory.url.appending(path: "Images/photo.png")) == true)
    }

    /// Closing the popover stops reading two large videos to the end.
    @Test("A comparison no one is waiting for stops")
    func cancelled() throws {
        let directory = try TempDirectory()
        let first = try directory.makeFile("a/photo.png", contents: "pixels")
        let second = try directory.makeFile("b/photo.png", contents: "pixels")

        #expect(throws: CancellationError.self) {
            try FileSystemInspector.compare(first, second, isCancelled: { true })
        }
    }

    @Test("Asked through the port: same, different, or not known")
    func throughThePort() async throws {
        let directory = try TempDirectory()
        let first = try directory.makeFile("a/photo.png", contents: "pixels")
        let same = try directory.makeFile("b/photo.png", contents: "pixels")
        let different = try directory.makeFile("c/photo.png", contents: "PIXELS")

        #expect(await inspector.hasSameContents(first, same) == true)
        #expect(await inspector.hasSameContents(first, different) == false)
        #expect(await inspector.hasSameContents(first, directory.url.appending(path: "gone.png")) == nil)
        #expect(await everythingInTheCloud.hasSameContents(first, same) == nil)
    }
}
