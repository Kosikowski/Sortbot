public import CoreGraphics
public import Foundation
public import TidyDomain

/// What can be said about one file at a glance: enough to tell two files of
/// the same name apart, and no more.
public struct FileDetails: Sendable {
    /// The name on disk, which can differ in case from the name the plan used.
    public let name: String
    /// What the Finder calls this kind of file, in the person's language.
    public let kind: String?
    public let byteSize: Int64?
    public let modifiedAt: Date?
    /// For an image: its size as displayed.
    public let pixelSize: PixelSize?
    /// For a video or a recording: how long it plays.
    public let duration: TimeInterval?
    /// For a PDF: how many pages it has.
    public let pageCount: Int?
    public let isFolder: Bool
    /// A cloud placeholder: its contents are not on this Mac, and nothing
    /// here downloads them to look.
    public let isInCloud: Bool
    public let thumbnail: CGImage?

    public init(
        name: String,
        kind: String? = nil,
        byteSize: Int64? = nil,
        modifiedAt: Date? = nil,
        pixelSize: PixelSize? = nil,
        duration: TimeInterval? = nil,
        pageCount: Int? = nil,
        isFolder: Bool = false,
        isInCloud: Bool = false,
        thumbnail: CGImage? = nil
    ) {
        self.name = name
        self.kind = kind
        self.byteSize = byteSize
        self.modifiedAt = modifiedAt
        self.pixelSize = pixelSize
        self.duration = duration
        self.pageCount = pageCount
        self.isFolder = isFolder
        self.isInCloud = isInCloud
        self.thumbnail = thumbnail
    }
}

/// Which two files a name clash is between, and where each is: what a
/// comparison was made of.
///
/// A re-plan can change a clash under an open comparison — the other file a
/// different one, or the clash now with a file already there — so a
/// comparison is shown only for the subject it was made of.
public struct ClashSubject: Hashable, Sendable {
    /// Where each file is.
    public enum Place: Hashable, Sendable {
        /// The folder being tidied.
        case source
        /// The folder the plan files into: the one being tidied, unless the
        /// plan files elsewhere.
        case destination
    }

    /// The moving file, by its path in the folder being tidied.
    public let entryID: String
    public let kind: ConflictKind
    /// The file in its way, by its path in `otherPlace`.
    public let other: String
    public let otherPlace: Place

    public init(entryID: String, kind: ConflictKind, other: String, otherPlace: Place) {
        self.entryID = entryID
        self.kind = kind
        self.other = other
        self.otherPlace = otherPlace
    }
}

/// The two files a name clash is between, side by side.
public struct ClashComparison: Sendable {
    public let subject: ClashSubject
    /// The file the plan moves.
    public let incoming: FileDetails
    /// The file in its way: the one already there, or another moving there.
    public let other: FileDetails
    /// True when both files were read from disk, rather than either described
    /// from what the plan knows: only then is it worth reading them through
    /// to tell whether they are the same.
    public let wasRead: Bool

    public init(subject: ClashSubject, incoming: FileDetails, other: FileDetails, wasRead: Bool) {
        self.subject = subject
        self.incoming = incoming
        self.other = other
        self.wasRead = wasRead
    }

    /// Where the other file is now, relative to the folder being tidied, when
    /// it is another file of this plan; nil for one already at the destination.
    public var otherSource: String? {
        subject.otherPlace == .source ? subject.other : nil
    }
}

/// Reads what a file is, for a person choosing between two of the same name.
///
/// Touches the disk, so it is called inside the folder's grant. It must never
/// download a cloud placeholder to describe it: a preview that pulled files
/// down would break the promise that nothing happens before the person says.
public protocol FileInspecting: Sendable {
    /// What can be said about the file at `url`, with a thumbnail no bigger
    /// than `thumbnailSide` pixels a side — nil when nothing is there.
    ///
    /// A file whose name differs from `url`'s only in case is the file meant,
    /// as it is on the volume the planner compared names for.
    func details(of url: URL, thumbnailSide: Int) async -> FileDetails?
    /// Whether two files hold the same bytes: false as soon as they are seen
    /// to differ, nil when that cannot be told without downloading one or
    /// reading something that is not a file.
    func hasSameContents(_ first: URL, _ second: URL) async -> Bool?
}
