import CoreGraphics
import Foundation
import ImageIO
import Testing
import TidyApplication
import TidyDomain
import UniformTypeIdentifiers
@testable import TidyFileSystem

/// Real images, written for the test, so what is pinned is what ImageIO reads
/// off a file — not what a stub says it would.
private enum SampleImage {
    static func write(
        _ name: String,
        in directory: TempDirectory,
        width: Int,
        height: Int,
        type: UTType,
        orientation: Int? = nil
    ) throws -> URL {
        let url = directory.url.appending(path: name)
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        )
        let properties = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, image, properties)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }
}

@Suite("Reading an image's size")
struct ImageSizeReaderTests {
    @Test("A PNG and a JPEG are measured from their headers", arguments: [UTType.png, .jpeg, .tiff])
    func measuresByType(type: UTType) throws {
        let directory = try TempDirectory()
        let url = try SampleImage.write("image", in: directory, width: 320, height: 240, type: type)

        #expect(ImageSizeReader.size(of: url) == PixelSize(width: 320, height: 240))
    }

    /// A phone stores a portrait photo's pixels landscape and says "turn me".
    /// Measured as displayed, it is taller than it is wide.
    @Test("A photo tagged to be turned a quarter is measured on its side", arguments: [5, 6, 7, 8])
    func quarterTurnsSwapSides(orientation: Int) throws {
        let directory = try TempDirectory()
        let url = try SampleImage.write(
            "portrait.jpg", in: directory, width: 400, height: 300, type: .jpeg, orientation: orientation
        )

        #expect(ImageSizeReader.size(of: url) == PixelSize(width: 300, height: 400))
    }

    @Test("Upright, mirrored or upside down, a photo keeps its sides", arguments: [1, 2, 3, 4])
    func otherOrientationsKeepSides(orientation: Int) throws {
        let directory = try TempDirectory()
        let url = try SampleImage.write(
            "landscape.jpg", in: directory, width: 400, height: 300, type: .jpeg, orientation: orientation
        )

        #expect(ImageSizeReader.size(of: url) == PixelSize(width: 400, height: 300))
    }

    @Test("Only orientations five to eight are on their side")
    func orientationTable() {
        #expect((1 ... 4).allSatisfy { !ImageSizeReader.isOnItsSide($0) })
        #expect((5 ... 8).allSatisfy { ImageSizeReader.isOnItsSide($0) })
        #expect(!ImageSizeReader.isOnItsSide(0))
        #expect(!ImageSizeReader.isOnItsSide(9))
    }

    @Test("A damaged image, a text file and a missing file have no size, and do not throw")
    func unreadableHasNoSize() throws {
        let directory = try TempDirectory()
        let damaged = try directory.makeFile("broken.png", contents: "\u{89}PNG not really")
        let text = try directory.makeFile("notes.txt", contents: "800x600")
        let empty = try directory.makeFile("empty.jpg", contents: "")

        #expect(ImageSizeReader.size(of: damaged) == nil)
        #expect(ImageSizeReader.size(of: text) == nil)
        #expect(ImageSizeReader.size(of: empty) == nil)
        #expect(ImageSizeReader.size(of: directory.url.appending(path: "gone.png")) == nil)
    }

    @Test("A header with a side of no pixels describes no picture")
    func zeroSidesAreNoSize() {
        #expect(ImageSizeReader.displayedSize(width: 0, height: 0, orientation: 1) == nil)
        #expect(ImageSizeReader.displayedSize(width: 0, height: 600, orientation: 1) == nil)
        #expect(ImageSizeReader.displayedSize(width: 800, height: 0, orientation: 6) == nil)
        #expect(ImageSizeReader.displayedSize(width: -1, height: 5, orientation: 1) == nil)
        #expect(ImageSizeReader.displayedSize(width: 800, height: 600, orientation: 6) == PixelSize(width: 600, height: 800))
    }

    @Test("An animated GIF is measured by the frame it shows first")
    func animatedGIF() throws {
        let directory = try TempDirectory()
        let url = directory.url.appending(path: "anim.gif")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 3, nil))
        for _ in 0 ..< 3 {
            let context = try #require(CGContext(
                data: nil, width: 120, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        }
        #expect(CGImageDestinationFinalize(destination))

        #expect(ImageSizeReader.size(of: url) == PixelSize(width: 120, height: 90))
    }

    @Test("A HEIC tagged to be turned is measured on its side, as a phone's portrait is")
    func heicPortrait() throws {
        let directory = try TempDirectory()
        let url = try SampleImage.write("portrait.heic", in: directory, width: 400, height: 300, type: .heic, orientation: 6)

        #expect(ImageSizeReader.size(of: url) == PixelSize(width: 300, height: 400))
    }

    @Test("A one-pixel image is measured, not taken for no size")
    func onePixel() throws {
        let directory = try TempDirectory()
        let url = try SampleImage.write("dot.png", in: directory, width: 1, height: 1, type: .png)

        #expect(ImageSizeReader.size(of: url) == PixelSize(width: 1, height: 1))
    }
}

@Suite("The scanner and image sizes")
struct ScannerPixelSizeTests {
    private func scan(_ directory: TempDirectory, readsPixelSizes: Bool) async throws -> [String: FileCandidate] {
        let result = try await FileSystemScanner().scan(
            ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: readsPixelSizes, exclusions: .standard)
        )
        return Dictionary(uniqueKeysWithValues: result.candidates.map { ($0.relativePath, $0) })
    }

    @Test("Asked to, the scan gives every image its displayed size, and nothing else one")
    func readsWhenAsked() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("thumb.png", in: directory, width: 320, height: 240, type: .png)
        _ = try SampleImage.write("portrait.jpg", in: directory, width: 400, height: 300, type: .jpeg, orientation: 6)
        try directory.makeFile("notes.txt")

        let files = try await scan(directory, readsPixelSizes: true)

        #expect(files["thumb.png"]?.pixelSize == PixelSize(width: 320, height: 240))
        #expect(files["portrait.jpg"]?.pixelSize == PixelSize(width: 300, height: 400))
        #expect(files["notes.txt"]?.pixelSize == nil)
    }

    @Test("Not asked to, the scan reads no image's size")
    func readsNothingUnasked() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("thumb.png", in: directory, width: 320, height: 240, type: .png)

        let files = try await scan(directory, readsPixelSizes: false)

        #expect(files["thumb.png"]?.pixelSize == nil)
    }

    @Test("A damaged image is still listed, with no size, and nothing is reported unreadable")
    func damagedImageIsListed() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("broken.png", contents: "not an image")

        let result = try await FileSystemScanner().scan(
            ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: true, exclusions: .standard)
        )

        #expect(result.candidates.map(\.relativePath) == ["broken.png"])
        #expect(result.candidates.first?.pixelSize == nil)
        #expect(result.unreadableItems.isEmpty)
    }

    @Test("Images inside subfolders are measured when subfolders are read")
    func nestedImages() async throws {
        let directory = try TempDirectory()
        try FileManager.default.createDirectory(
            at: directory.url.appending(path: "Album"), withIntermediateDirectories: true
        )
        _ = try SampleImage.write("Album/inner.png", in: directory, width: 64, height: 48, type: .png)
        var options = TidyOptions.standard
        options.includesSubfolders = true

        let result = try await FileSystemScanner().scan(
            ScanRequest(sourceRoot: directory.url, options: options, readsPixelSizes: true, exclusions: .standard)
        )

        #expect(result.candidates.first { $0.relativePath == "Album/inner.png" }?.pixelSize == PixelSize(width: 64, height: 48))
    }

    private var png: FileTypeDescriptor {
        FileTypeDescriptor(identifier: UTType.png.identifier, conformsTo: Set(UTType.png.supertypes.map(\.identifier)))
    }

    @Test("A file the cloud keys call not downloaded is never worth opening")
    func datalessIsNotMeasured() {
        for status in [CloudStatus.dataless, .downloading] {
            let candidate = FileCandidate(relativePath: "cloud.png", type: png, cloudStatus: status)
            #expect(!FileSystemScanner.isWorthMeasuring(candidate, excluding: .standard), "\(status)")
        }
        #expect(FileSystemScanner.isWorthMeasuring(FileCandidate(relativePath: "cloud.png", type: png), excluding: .standard))
    }

    @Test("Something that is not typed as an image is not opened, whatever its name")
    func onlyImagesAreOpened() {
        let text = FileTypeDescriptor(identifier: UTType.plainText.identifier, conformsTo: ["public.text", "public.data"])

        #expect(!FileSystemScanner.isWorthMeasuring(FileCandidate(relativePath: "real.png", type: text), excluding: .standard))
        #expect(!FileSystemScanner.isWorthMeasuring(FileCandidate(relativePath: "real.png", type: nil), excluding: .standard))
    }

    @Test("A folder is never measured, even one typed as an image")
    func folderIsNotMeasured() {
        #expect(!FileSystemScanner.isWorthMeasuring(
            FileCandidate(relativePath: "x.png", type: png, isDirectory: true), excluding: .standard
        ))
    }

    @Test("A file the plan will leave out is not opened to be measured")
    func excludedIsNotMeasured() {
        var ignoring = ExclusionPolicy.standard
        ignoring.ignoredRelativePaths = ["real.png"]

        #expect(!FileSystemScanner.isWorthMeasuring(FileCandidate(relativePath: "real.png", type: png), excluding: ignoring))
        #expect(!FileSystemScanner.isWorthMeasuring(
            FileCandidate(relativePath: ".real.png", type: png, isHidden: true), excluding: .standard
        ))
        var showingHidden = ExclusionPolicy.standard
        showingHidden.skipsHiddenFiles = false
        #expect(FileSystemScanner.isWorthMeasuring(
            FileCandidate(relativePath: ".real.png", type: png, isHidden: true), excluding: showingHidden
        ), "a hidden file the plan will consider is measured like any other")
    }
}

@Suite("What the file system says about a file")
struct FileStatusTests {
    @Test("Only the dataless flag means dataless")
    func datalessFlagTable() {
        #expect(FileStatus.isDataless(flags: UInt32(SF_DATALESS)))
        #expect(FileStatus.isDataless(flags: UInt32(SF_DATALESS) | UInt32(UF_HIDDEN)))
        #expect(!FileStatus.isDataless(flags: 0))
        #expect(!FileStatus.isDataless(flags: UInt32(UF_HIDDEN) | UInt32(UF_NODUMP)))
    }

    @Test("An ordinary file has a status: not dataless, its length, its own identity")
    func ordinaryFile() throws {
        let directory = try TempDirectory()
        let url = try directory.makeFile("ordinary.txt", contents: "12345")
        let other = try directory.makeFile("other.txt", contents: "12345")

        let status = try #require(FileStatus.of(url))
        #expect(!status.isDataless)
        #expect(status.byteSize == 5)
        #expect(status.identity != FileStatus.of(other)?.identity)
        #expect(FileStatus.of(directory.url.appending(path: "gone.png")) == nil)
    }

    @Test("A file renamed in place is still the same file")
    func renameKeepsIdentity() throws {
        let directory = try TempDirectory()
        let url = try directory.makeFile("before.png")
        let before = try #require(FileStatus.of(url))
        let renamed = directory.url.appending(path: "after.png")
        try FileManager.default.moveItem(at: url, to: renamed)

        #expect(FileStatus.of(renamed)?.identity == before.identity)
    }

    @Test("A name with accents and other scripts is found")
    func unicodeName() throws {
        let directory = try TempDirectory()
        let url = try SampleImage.write("Zdjęcie – łąka 写真.png", in: directory, width: 4, height: 3, type: .png)

        #expect(FileStatus.of(url) != nil)
    }

    @Test("A symbolic link is asked about what it points to, as ImageIO opens it")
    func symlinkFollowed() throws {
        let directory = try TempDirectory()
        let target = try SampleImage.write("target.png", in: directory, width: 4, height: 3, type: .png)
        let link = directory.url.appending(path: "link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(FileStatus.of(link)?.identity == FileStatus.of(target)?.identity)
        try FileManager.default.removeItem(at: target)
        #expect(FileStatus.of(link) == nil, "a link to nothing has nothing to measure")
    }
}

@Suite("What reading a header comes to")
struct ImageMeasurementTests {
    @Test("A picture is a size, a damaged one is no size, a missing one failed to read")
    func outcomes() throws {
        let directory = try TempDirectory()
        let picture = try SampleImage.write("p.png", in: directory, width: 8, height: 6, type: .png)
        let damaged = try directory.makeFile("broken.png", contents: "not an image at all")
        let text = try directory.makeFile("notes.txt", contents: "hello")

        #expect(ImageSizeReader.measure(picture) == .size(PixelSize(width: 8, height: 6)))
        #expect(ImageSizeReader.measure(damaged) == .noSize)
        #expect(ImageSizeReader.measure(text) == .noSize)
        #expect(ImageSizeReader.measure(directory.url.appending(path: "gone.png")) == .failed)
    }

    @Test("A header cut short has no size")
    func truncatedHeader() throws {
        let directory = try TempDirectory()
        let picture = try SampleImage.write("whole.jpg", in: directory, width: 64, height: 48, type: .jpeg)
        let data = try Data(contentsOf: picture)
        let cut = directory.url.appending(path: "cut.jpg")
        try data.prefix(20).write(to: cut)

        #expect(ImageSizeReader.measure(cut) == .noSize)
    }

    /// Remembered as having no size, it is still read again once it is
    /// whole: its length changed, so it is not the file that was remembered.
    @Test("A file still being written is measured once it is whole")
    func growingFileIsMeasuredWhenWhole() async throws {
        let directory = try TempDirectory()
        let source = try TempDirectory()
        let picture = try SampleImage.write("whole.jpg", in: source, width: 64, height: 48, type: .jpeg)
        let data = try Data(contentsOf: picture)
        let growing = directory.url.appending(path: "growing.jpg")
        try data.prefix(20).write(to: growing)
        let scanner = FileSystemScanner()
        let request = ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: true, exclusions: .standard)

        let partial = try await scanner.scan(request)
        try data.write(to: growing)
        let whole = try await scanner.scan(request)

        #expect(partial.candidates.first?.pixelSize == nil)
        #expect(whole.candidates.first?.pixelSize == PixelSize(width: 64, height: 48))
    }
}

/// Counts the reads a scanner makes, and can be told to fail them.
private final class MeasureCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _paths: [String] = []
    private var _failing = false
    var paths: [String] { lock.withLock { _paths } }
    var failing: Bool {
        get { lock.withLock { _failing } }
        set { lock.withLock { _failing = newValue } }
    }

    func measure(_ url: URL) -> ImageSizeReader.Measurement {
        lock.withLock { _paths.append(url.lastPathComponent) }
        return failing ? .failed : ImageSizeReader.measure(url)
    }
}

@Suite("Sizes remembered between scans")
struct PixelSizeMemoryTests {
    private func scan(_ scanner: FileSystemScanner, _ directory: TempDirectory) async throws -> [String: PixelSize?] {
        let result = try await scanner.scan(
            ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: true, exclusions: .standard)
        )
        return Dictionary(uniqueKeysWithValues: result.candidates.map { ($0.relativePath, $0.pixelSize) })
    }

    @Test("A folder scanned again is not measured again")
    func secondScanReadsNothing() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("a.png", in: directory, width: 20, height: 10, type: .png)
        _ = try SampleImage.write("b.png", in: directory, width: 30, height: 40, type: .png)
        let counter = MeasureCounter()
        let scanner = FileSystemScanner(measure: counter.measure)

        let first = try await scan(scanner, directory)
        let second = try await scan(scanner, directory)

        #expect(counter.paths.sorted() == ["a.png", "b.png"])
        #expect(first == second)
        #expect(second["b.png"] == PixelSize(width: 30, height: 40))
    }

    @Test("A picture changed since is measured again, and the new size is used")
    func changedFileIsMeasuredAgain() async throws {
        let directory = try TempDirectory()
        let url = try SampleImage.write("a.png", in: directory, width: 20, height: 10, type: .png)
        let counter = MeasureCounter()
        let scanner = FileSystemScanner(measure: counter.measure)
        _ = try await scan(scanner, directory)

        _ = try SampleImage.write("a.png", in: directory, width: 640, height: 480, type: .png)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path)
        let after = try await scan(scanner, directory)

        #expect(counter.paths == ["a.png", "a.png"])
        #expect(after["a.png"] == PixelSize(width: 640, height: 480))
    }

    @Test("A damaged image is remembered as having no size, and not opened on every refresh")
    func unreadableIsRemembered() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("broken.png", contents: "not an image")
        let counter = MeasureCounter()
        let scanner = FileSystemScanner(measure: counter.measure)

        _ = try await scan(scanner, directory)
        let second = try await scan(scanner, directory)

        #expect(counter.paths == ["broken.png"])
        #expect(second["broken.png"] == .some(nil))
    }

    /// A volume gone for a moment, or access lost mid-scan: the file is not
    /// broken, and must not stay "no size" until someone happens to touch it.
    @Test("A read that failed is tried again next time, and its size then used")
    func failedReadIsNotRemembered() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("a.png", in: directory, width: 20, height: 10, type: .png)
        let counter = MeasureCounter()
        let scanner = FileSystemScanner(measure: counter.measure)

        counter.failing = true
        let first = try await scan(scanner, directory)
        counter.failing = false
        let second = try await scan(scanner, directory)

        #expect(first["a.png"] == .some(nil))
        #expect(second["a.png"] == PixelSize(width: 20, height: 10))
        #expect(counter.paths == ["a.png", "a.png"])
    }

    @Test("A file the file system marks dataless is neither opened nor remembered")
    func datalessByFlagIsSkipped() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("a.png", in: directory, width: 20, height: 10, type: .png)
        let counter = MeasureCounter()
        let memory = PixelSizeMemory()
        let scanner = FileSystemScanner(measure: counter.measure, memory: memory) { url in
            FileStatus.of(url).map {
                FileStatus(
                    identity: $0.identity, flags: $0.flags | UInt32(SF_DATALESS),
                    modifiedSeconds: $0.modifiedSeconds, modifiedNanoseconds: $0.modifiedNanoseconds, byteSize: $0.byteSize
                )
            }
        }

        let sizes = try await scan(scanner, directory)

        #expect(sizes["a.png"] == .some(nil))
        #expect(counter.paths.isEmpty)
        #expect(memory.count == 0)
    }

    @Test("A file whose status cannot be read is not opened")
    func noStatusIsSkipped() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("a.png", in: directory, width: 20, height: 10, type: .png)
        let counter = MeasureCounter()
        let scanner = FileSystemScanner(measure: counter.measure, status: { _ in nil })

        let sizes = try await scan(scanner, directory)

        #expect(sizes["a.png"] == .some(nil))
        #expect(counter.paths.isEmpty)
    }

    @Test("A scan that does not ask for sizes neither reads nor forgets them")
    func unaskedScanLeavesMemoryAlone() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("a.png", in: directory, width: 20, height: 10, type: .png)
        let counter = MeasureCounter()
        let scanner = FileSystemScanner(measure: counter.measure)

        _ = try await scan(scanner, directory)
        _ = try await scanner.scan(
            ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: false, exclusions: .standard)
        )
        _ = try await scan(scanner, directory)

        #expect(counter.paths == ["a.png"])
    }

    @Test("An excluded image is neither measured nor given a size")
    func excludedImageIsSkipped() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("keep.png", in: directory, width: 20, height: 10, type: .png)
        _ = try SampleImage.write("skip.png", in: directory, width: 20, height: 10, type: .png)
        var exclusions = ExclusionPolicy.standard
        exclusions.ignoredRelativePaths = ["skip.png"]
        let counter = MeasureCounter()

        let result = try await FileSystemScanner(measure: counter.measure).scan(
            ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: true, exclusions: exclusions)
        )

        #expect(counter.paths == ["keep.png"])
        #expect(result.candidates.first { $0.relativePath == "skip.png" }?.pixelSize == nil)
    }

    // MARK: The memory itself

    private func status(_ inode: UInt64, seconds: Int = 1_000, nanoseconds: Int = 0, bytes: Int64 = 1) -> FileStatus {
        FileStatus(
            identity: FileStatus.Identity(device: 1, inode: inode), flags: 0,
            modifiedSeconds: seconds, modifiedNanoseconds: nanoseconds, byteSize: bytes
        )
    }

    @Test("The same file with a different length or time, to the nanosecond, is a different picture")
    func keyedByTimeAndLength() {
        let memory = PixelSizeMemory()
        let scan = memory.beginScan()
        var reads = 0
        let measure = { () -> ImageSizeReader.Measurement in reads += 1; return .noSize }

        _ = memory.size(for: status(1), scan: scan, measure: measure)
        _ = memory.size(for: status(1, bytes: 2), scan: scan, measure: measure)
        _ = memory.size(for: status(1, nanoseconds: 1, bytes: 2), scan: scan, measure: measure)
        _ = memory.size(for: status(1, nanoseconds: 1, bytes: 2), scan: scan, measure: measure)
        _ = memory.size(for: status(2, nanoseconds: 1, bytes: 2), scan: scan, measure: measure)

        #expect(reads == 4)
    }

    /// Full, the memory makes room from files the current scan has not
    /// touched — never from its own, and never by forgetting everything.
    @Test("Full, room is made from files this scan has not seen")
    func roomFromUnseenFiles() {
        let memory = PixelSizeMemory(capacity: 2)
        var reads = 0
        let measure = { () -> ImageSizeReader.Measurement in reads += 1; return .size(PixelSize(width: 1, height: 1)) }

        let first = memory.beginScan()
        _ = memory.size(for: status(1), scan: first, measure: measure)
        _ = memory.size(for: status(2), scan: first, measure: measure)

        let second = memory.beginScan()
        _ = memory.size(for: status(2), scan: second, measure: measure)
        _ = memory.size(for: status(3), scan: second, measure: measure)
        #expect(memory.count == 2, "1 went, as the one this scan had not seen")
        #expect(reads == 3)

        _ = memory.size(for: status(2), scan: second, measure: measure)
        _ = memory.size(for: status(3), scan: second, measure: measure)
        #expect(reads == 3, "2 and 3 are both still known")
    }

    @Test("Full of this scan's own files, a new one is read but not remembered")
    func fullOfThisScan() {
        let memory = PixelSizeMemory(capacity: 2)
        var reads = 0
        let measure = { () -> ImageSizeReader.Measurement in reads += 1; return .size(PixelSize(width: 1, height: 1)) }
        let scan = memory.beginScan()

        _ = memory.size(for: status(1), scan: scan, measure: measure)
        _ = memory.size(for: status(2), scan: scan, measure: measure)
        let third = memory.size(for: status(3), scan: scan, measure: measure)
        _ = memory.size(for: status(3), scan: scan, measure: measure)

        #expect(third == PixelSize(width: 1, height: 1))
        #expect(memory.count == 2)
        #expect(reads == 4, "3 is read each time, 1 and 2 kept")
        _ = memory.size(for: status(1), scan: scan, measure: measure)
        #expect(reads == 4)
    }

    @Test("Full of one scan's files, the next scan can still make room")
    func nextScanMakesRoom() {
        let memory = PixelSizeMemory(capacity: 2)
        var reads = 0
        let measure = { () -> ImageSizeReader.Measurement in reads += 1; return .size(PixelSize(width: 1, height: 1)) }

        let first = memory.beginScan()
        for identity in 1 ... 3 { _ = memory.size(for: status(UInt64(identity)), scan: first, measure: measure) }
        let second = memory.beginScan()
        _ = memory.size(for: status(9), scan: second, measure: measure)
        _ = memory.size(for: status(9), scan: second, measure: measure)

        #expect(reads == 4, "9 was remembered: the second scan found room")
    }

    /// The cost this fixes: every image beyond a full memory re-ran a filter
    /// over all of it and gave up again, quadratic in what was left to read.
    @Test("Once full of this scan's own files, the rest of the scan costs no more than reading them")
    func fullStaysCheap() {
        let capacity = 10_000
        let memory = PixelSizeMemory(capacity: capacity)
        let scan = memory.beginScan()
        let measure = { () -> ImageSizeReader.Measurement in .size(PixelSize(width: 1, height: 1)) }
        for identity in 0 ..< capacity { _ = memory.size(for: status(UInt64(identity)), scan: scan, measure: measure) }

        let started = ContinuousClock.now
        for identity in capacity ..< capacity * 2 { _ = memory.size(for: status(UInt64(identity)), scan: scan, measure: measure) }

        #expect(ContinuousClock.now - started < .seconds(3))
        #expect(memory.count == capacity)
    }

    @Test("Scans that overlap share what they read, without losing either's answers")
    func concurrentScans() async throws {
        let directory = try TempDirectory()
        for index in 0 ..< 12 {
            _ = try SampleImage.write("p\(index).png", in: directory, width: 10 + index, height: 5, type: .png)
        }
        let counter = MeasureCounter()
        let scanner = FileSystemScanner(measure: counter.measure)

        let root = directory.url
        let results = try await withThrowingTaskGroup(of: [String: PixelSize?].self) { group in
            for _ in 0 ..< 4 {
                group.addTask {
                    let result = try await scanner.scan(
                        ScanRequest(sourceRoot: root, options: .standard, readsPixelSizes: true, exclusions: .standard)
                    )
                    return Dictionary(uniqueKeysWithValues: result.candidates.map { ($0.relativePath, $0.pixelSize) })
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }

        #expect(results.allSatisfy { $0 == results[0] })
        #expect(results[0]["p11.png"] == PixelSize(width: 21, height: 5))
        #expect(counter.paths.count >= 12)
        _ = try await scan(scanner, directory)
        let afterwards = counter.paths.count
        _ = try await scan(scanner, directory)
        #expect(counter.paths.count == afterwards, "settled, nothing is read again")
    }
}

/// Real files, the real scanner and the real planner: what a person's rule
/// does to a folder of pictures, with nothing stubbed between them.
@Suite("Filing pictures by their size, end to end")
struct ImageSizeEndToEndTests {
    @Test("Smaller than 800×600 goes to Miniatures; a portrait thumbnail too tall for it stays with the images")
    func miniatures() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("icon.png", in: directory, width: 128, height: 128, type: .png)
        _ = try SampleImage.write("thumb.jpg", in: directory, width: 640, height: 480, type: .jpeg)
        // Stored 480×640 on its side: displayed 640 wide and 480 high, so it is small.
        _ = try SampleImage.write("turned.jpg", in: directory, width: 480, height: 640, type: .jpeg, orientation: 6)
        // Stored 640×480, displayed 480×640: too tall for Miniatures.
        _ = try SampleImage.write("portrait.jpg", in: directory, width: 640, height: 480, type: .jpeg, orientation: 8)
        _ = try SampleImage.write("photo.png", in: directory, width: 1_600, height: 1_200, type: .png)
        try directory.makeFile("notes.txt")

        var miniatures = ExampleRules.miniatures
        miniatures.isEnabled = true
        let rules = RuleSet(custom: [miniatures] + KindRules.editableRules, builtIn: [])
        #expect(rules.readsPixelSizes)

        let scanned = try await FileSystemScanner().scan(
            ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: rules.readsPixelSizes, exclusions: .standard)
        )
        let plan = TidyPlanner().makePlan(
            candidates: scanned.candidates,
            rules: rules,
            inventory: DestinationInventory(namesByDirectory: [:]),
            now: Date()
        )

        let destinations = Dictionary(
            uniqueKeysWithValues: plan.allEntries.map { ($0.candidate.name, $0.destinationRelativePath) }
        )
        #expect(destinations["icon.png"] == "Miniatures/icon.png")
        #expect(destinations["thumb.jpg"] == "Miniatures/thumb.jpg")
        #expect(destinations["turned.jpg"] == "Miniatures/turned.jpg")
        #expect(destinations["portrait.jpg"] == "Images/portrait.jpg")
        #expect(destinations["photo.png"] == "Images/photo.png")
        #expect(destinations["notes.txt"] == "Documents/notes.txt")
    }

    @Test("Without a size rule switched on, the same folder is filed by kind alone, and no size is read")
    func noSizeRuleReadsNothing() async throws {
        let directory = try TempDirectory()
        _ = try SampleImage.write("icon.png", in: directory, width: 128, height: 128, type: .png)
        let rules = RuleSet(custom: ShippedRules.all, builtIn: [])
        #expect(!rules.readsPixelSizes, "the size examples ship switched off")

        let scanned = try await FileSystemScanner().scan(
            ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: rules.readsPixelSizes, exclusions: .standard)
        )

        #expect(scanned.candidates.allSatisfy { $0.pixelSize == nil })
        let plan = TidyPlanner().makePlan(
            candidates: scanned.candidates, rules: rules,
            inventory: DestinationInventory(namesByDirectory: [:]), now: Date()
        )
        #expect(plan.allEntries.map(\.destinationRelativePath) == ["Images/icon.png"])
    }
}
