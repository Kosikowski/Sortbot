import Foundation
@testable import TidyDomain

/// Builders that keep the tests about behaviour rather than about constructing
/// twelve-parameter values.
enum Fixture {
    /// Fixed clock: every date-sensitive expectation is relative to this.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func daysAgo(_ days: Int) -> Date {
        now.addingTimeInterval(-Double(days) * 86_400)
    }

    /// An instant named in UTC, for the tests that care which side of midnight
    /// they are on.
    static func instant(_ iso8601: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso8601)!
    }

    /// A calendar pinned to one zone, so a date-sensitive expectation can be
    /// written as the exact string a reader in that zone would see.
    static func calendar(in timeZone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    static let utc = calendar(in: "UTC")
    /// Two hours ahead of UTC in summer: the same instant, a different date.
    static let warsaw = calendar(in: "Europe/Warsaw")

    static func file(
        _ relativePath: String,
        type: FileTypeDescriptor? = nil,
        byteSize: Int64 = 1_024,
        created: Date? = nil,
        modified: Date? = nil,
        added: Date? = nil,
        isPackage: Bool = false,
        isDirectory: Bool = false,
        isHidden: Bool = false,
        isSymbolicLink: Bool = false,
        tags: [String] = [],
        cloudStatus: CloudStatus = .local,
        pixels: PixelSize? = nil
    ) -> FileCandidate {
        FileCandidate(
            relativePath: relativePath,
            type: type,
            byteSize: byteSize,
            createdAt: created ?? now,
            modifiedAt: modified ?? now,
            addedAt: added,
            isPackage: isPackage,
            isDirectory: isDirectory,
            isHidden: isHidden,
            isSymbolicLink: isSymbolicLink,
            tags: tags,
            cloudStatus: cloudStatus,
            pixelSize: pixels
        )
    }

    static func folder(_ relativePath: String) -> FileCandidate {
        file(relativePath, isDirectory: true)
    }

    /// Type descriptors mirroring the real conformance chains that make
    /// classification order load-bearing.
    enum UTI {
        static let png = FileTypeDescriptor(
            identifier: "public.png",
            conformsTo: ["public.image", "public.data", "public.item"]
        )
        static let jpeg = FileTypeDescriptor(
            identifier: "public.jpeg",
            conformsTo: ["public.image", "public.data", "public.item"]
        )
        static let photoshop = FileTypeDescriptor(
            identifier: "com.adobe.photoshop-image",
            conformsTo: ["public.image", "public.data", "public.item"]
        )
        static let illustrator = FileTypeDescriptor(
            identifier: "com.adobe.illustrator.ai-image",
            conformsTo: ["com.adobe.pdf", "public.data", "public.item"]
        )
        static let pdf = FileTypeDescriptor(
            identifier: "com.adobe.pdf",
            conformsTo: ["public.data", "public.composite-content", "public.item"]
        )
        static let swiftSource = FileTypeDescriptor(
            identifier: "public.swift-source",
            conformsTo: ["public.source-code", "public.plain-text", "public.text", "public.data"]
        )
        static let csv = FileTypeDescriptor(
            identifier: "public.comma-separated-values-text",
            conformsTo: ["public.plain-text", "public.text", "public.data"]
        )
        static let plainText = FileTypeDescriptor(
            identifier: "public.plain-text",
            conformsTo: ["public.text", "public.data", "public.item"]
        )
        static let movie = FileTypeDescriptor(
            identifier: "public.mpeg-4",
            conformsTo: ["public.movie", "public.audiovisual-content", "public.data"]
        )
        static let audio = FileTypeDescriptor(
            identifier: "public.mp3",
            conformsTo: ["public.audio", "public.audiovisual-content", "public.data"]
        )
        static let zip = FileTypeDescriptor(
            identifier: "public.zip-archive",
            conformsTo: ["public.archive", "public.data", "public.item"]
        )
        static let epub = FileTypeDescriptor(
            identifier: "org.idpf.epub-container",
            conformsTo: ["public.archive", "public.data", "public.item"]
        )
        static let application = FileTypeDescriptor(
            identifier: "com.apple.application-bundle",
            conformsTo: ["com.apple.application", "public.executable", "public.item"]
        )
        static let unknown = FileTypeDescriptor(
            identifier: "dyn.unknown",
            conformsTo: []
        )
    }
}
