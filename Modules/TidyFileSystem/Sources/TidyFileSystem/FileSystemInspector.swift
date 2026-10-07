internal import AVFoundation
internal import CoreGraphics
public import Foundation
internal import QuickLookThumbnailing
public import TidyApplication
internal import TidyDomain
internal import UniformTypeIdentifiers

/// Reads what a file is, for the comparison of two files of one name.
///
/// Never downloads a cloud placeholder to describe it. The process already
/// refuses implicit downloads (`DatalessMaterialization`), but a thumbnail is
/// drawn by Quick Look's own process, which that does not cover — so a file
/// whose contents are not on this Mac is described from its metadata alone,
/// and never opened.
///
/// Stops when the task asking is cancelled — the comparison closed — at every
/// step: between the reads off the disk, and inside the two that wait on
/// someone else, Quick Look's thumbnail and AVFoundation's length. Nothing is
/// read for a popover no one is looking at, and the folders' grants, held
/// while it reads, close with it.
public struct FileSystemInspector: FileInspecting {
    /// How much of each file is compared at a time.
    static let chunkSize = 1 << 20

    private static let keys: Set<URLResourceKey> = [
        .nameKey,
        .contentTypeKey,
        .localizedTypeDescriptionKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .isDirectoryKey,
        .isPackageKey,
        .isRegularFileKey,
        .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey
    ]

    /// Whether a file's contents are somewhere else. Given, so a test can
    /// stand in for a placeholder, which it cannot make.
    private let isPlaceholder: @Sendable (URL, URLResourceValues) -> Bool

    public init() {
        self.init(isPlaceholder: Self.isPlaceholder(_:_:))
    }

    init(isPlaceholder: @escaping @Sendable (URL, URLResourceValues) -> Bool) {
        self.isPlaceholder = isPlaceholder
    }

    public func details(of url: URL, thumbnailSide: Int) async -> FileDetails? {
        let isPlaceholder = isPlaceholder
        guard let facts = try? await BlockingWork.runCancellable({ isCancelled in
            try Self.facts(of: url, isPlaceholder: isPlaceholder, isCancelled: isCancelled)
        }) else { return nil }
        let readable = !facts.isInCloud && !facts.isFolder
        let duration = readable && facts.isAudiovisual ? await Self.duration(of: facts.url) : nil
        let thumbnail = facts.isInCloud ? nil : await Self.thumbnail(of: facts.url, side: thumbnailSide)
        // Cancelled on the way, what was read is not the whole of it.
        guard !Task.isCancelled else { return nil }
        return FileDetails(
            name: facts.name,
            kind: facts.kind,
            byteSize: facts.byteSize,
            modifiedAt: facts.modifiedAt,
            pixelSize: facts.pixelSize,
            duration: duration,
            pageCount: facts.pageCount,
            isFolder: facts.isFolder,
            isInCloud: facts.isInCloud,
            thumbnail: thumbnail
        )
    }

    public func hasSameContents(_ first: URL, _ second: URL) async -> Bool? {
        let isPlaceholder = isPlaceholder
        do {
            return try await BlockingWork.runCancellable { isCancelled in
                try Self.compare(first, second, isPlaceholder: isPlaceholder, isCancelled: isCancelled)
            }
        } catch {
            // Cancelled, or a file that could not be read to the end: either
            // way it is not known whether the two are the same.
            return nil
        }
    }

    // MARK: Reading

    /// What is read on the spot, without decoding anything.
    struct Facts: Sendable {
        let url: URL
        let name: String
        let kind: String?
        let byteSize: Int64?
        let modifiedAt: Date?
        let isFolder: Bool
        let isInCloud: Bool
        let isAudiovisual: Bool
        let pixelSize: PixelSize?
        let pageCount: Int?
    }

    /// - Parameter isCancelled: asked between reads; true stops them, with a
    ///   `CancellationError`.
    static func facts(
        of url: URL,
        isPlaceholder: (URL, URLResourceValues) -> Bool = isPlaceholder(_:_:),
        isCancelled: () -> Bool = { false }
    ) throws -> Facts? {
        func stopIfCancelled() throws {
            if isCancelled() { throw CancellationError() }
        }

        try stopIfCancelled()
        guard let url = try locate(url, isCancelled: isCancelled) else { return nil }
        try stopIfCancelled()
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let isFolder = values.isDirectory == true && values.isPackage != true
        let isInCloud = isPlaceholder(url, values)
        let type = values.contentType
        // Only a file whose contents are here is opened, and only for what
        // its kind can say.
        let readable = !isInCloud && !isFolder
        try stopIfCancelled()
        let pixelSize = readable && type?.conforms(to: .image) == true ? ImageSizeReader.size(of: url) : nil
        try stopIfCancelled()
        let pageCount = readable && type?.conforms(to: .pdf) == true ? pageCount(of: url) : nil
        return Facts(
            url: url,
            // The name as the volume spells it, which is not always as asked.
            name: values.name ?? url.lastPathComponent,
            kind: values.localizedTypeDescription,
            byteSize: isFolder ? nil : values.fileSize.map(Int64.init),
            modifiedAt: values.contentModificationDate,
            isFolder: isFolder,
            isInCloud: isInCloud,
            isAudiovisual: type?.conforms(to: .audiovisualContent) == true,
            pixelSize: pixelSize,
            pageCount: pageCount
        )
    }

    /// The file at `url`, or the one whose name differs from it only in case.
    ///
    /// The planner compares names without case, so the file it found in the
    /// way of "photo.png" may be "Photo.PNG" — the same file on the usual
    /// volume, and on a case-sensitive one a different spelling to look for.
    ///
    /// - Parameters:
    ///   - exists: whether a file is at a URL exactly as spelled; given so a
    ///     test can be the case-sensitive volume it is not running on.
    ///   - isCancelled: asked before each folder is listed, which on a large
    ///     one is the slow part; true stops with a `CancellationError`.
    static func locate(
        _ url: URL,
        exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) },
        isCancelled: () -> Bool = { false }
    ) throws -> URL? {
        if exists(url) { return url }
        let parentURL = url.deletingLastPathComponent()
        guard parentURL.path(percentEncoded: false) != url.path(percentEncoded: false),
              let parent = try locate(parentURL, exists: exists, isCancelled: isCancelled)
        else { return nil }
        if isCancelled() { throw CancellationError() }
        guard let siblings = try? FileManager.default.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: nil
        ) else { return nil }
        let name = url.lastPathComponent.lowercased()
        return siblings.first { $0.lastPathComponent.lowercased() == name }
    }

    /// A placeholder by either signal: the cloud keys iCloud and File
    /// Providers report, or the dataless flag one that reports nothing sets.
    static func isPlaceholder(_ url: URL, _ values: URLResourceValues) -> Bool {
        isPlaceholder(status: FileSystemScanner.cloudStatus(from: values), flags: FileStatus.of(url)?.flags)
    }

    static func isPlaceholder(status: CloudStatus, flags: UInt32?) -> Bool {
        status != .local || flags.map(FileStatus.isDataless(flags:)) == true
    }

    static func pageCount(of url: URL) -> Int? {
        guard let document = CGPDFDocument(url as CFURL) else { return nil }
        let pages = document.numberOfPages
        return pages > 0 ? pages : nil
    }

    /// How long a recording plays, or nil — at once when the task is already
    /// cancelled, and AVFoundation told to stop loading when it is cancelled
    /// on the way.
    static func duration(of url: URL) async -> TimeInterval? {
        guard !Task.isCancelled else { return nil }
        let asset = AVURLAsset(url: url)
        let time = await withTaskCancellationHandler {
            try? await asset.load(.duration)
        } onCancel: {
            asset.cancelLoading()
        }
        guard !Task.isCancelled, let time, time.isNumeric else { return nil }
        let seconds = time.seconds
        return seconds > 0 ? seconds : nil
    }

    /// The Finder's own picture of the file: its contents where Quick Look
    /// can draw them, else its icon. Nil at once when the task is already
    /// cancelled, and Quick Look's request withdrawn when it is cancelled on
    /// the way: it draws in a process of its own, which would otherwise carry
    /// on for a popover already closed.
    static func thumbnail(of url: URL, side: Int) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: side, height: side),
            scale: 1,
            representationTypes: .all
        )
        let pending = PendingThumbnail(generator: .shared, request: request)
        let image = await withTaskCancellationHandler {
            try? await pending.generator.generateBestRepresentation(for: pending.request).cgImage
        } onCancel: {
            pending.generator.cancel(pending.request)
        }
        return Task.isCancelled ? nil : image
    }

    // MARK: Comparing

    /// Whether the two files hold the same bytes, read a chunk at a time and
    /// stopped at the first difference — nil for anything that is not a file
    /// here to read.
    static func compare(
        _ first: URL,
        _ second: URL,
        isPlaceholder: (URL, URLResourceValues) -> Bool = isPlaceholder(_:_:),
        isCancelled: () -> Bool
    ) throws -> Bool? {
        guard let first = try locate(first, isCancelled: isCancelled),
              let second = try locate(second, isCancelled: isCancelled),
              let firstValues = try? first.resourceValues(forKeys: keys),
              let secondValues = try? second.resourceValues(forKeys: keys),
              firstValues.isRegularFile == true, secondValues.isRegularFile == true,
              !isPlaceholder(first, firstValues), !isPlaceholder(second, secondValues)
        else { return nil }
        guard firstValues.fileSize == secondValues.fileSize else { return false }

        let firstHandle = try FileHandle(forReadingFrom: first)
        defer { try? firstHandle.close() }
        let secondHandle = try FileHandle(forReadingFrom: second)
        defer { try? secondHandle.close() }
        while true {
            if isCancelled() { throw CancellationError() }
            let firstChunk = try firstHandle.read(upToCount: chunkSize) ?? Data()
            let secondChunk = try secondHandle.read(upToCount: chunkSize) ?? Data()
            guard firstChunk == secondChunk else { return false }
            if firstChunk.isEmpty { return true }
        }
    }
}

/// Quick Look's generator and one request to it, handed to the cancellation
/// handler, which runs on whatever thread cancels.
///
/// Unchecked because neither type says it is `Sendable`, though both are used
/// as such: the generator is Quick Look's shared one, made to be called from
/// any thread, and a request is not changed once it is made.
private struct PendingThumbnail: @unchecked Sendable {
    let generator: QLThumbnailGenerator
    let request: QLThumbnailGenerator.Request
}
