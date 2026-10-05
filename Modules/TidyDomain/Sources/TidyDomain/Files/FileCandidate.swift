public import Foundation

/// How much of a file is actually present on disk.
///
/// `dataless` covers iCloud *and* third-party File Provider placeholders: both
/// report through the same ubiquitous-item keys.
public enum CloudStatus: String, Hashable, Sendable, Codable {
    case local
    case dataless
    case downloading
}

/// One item discovered in a source folder, carrying every fact the rule engine
/// needs. Deliberately free of `URL`-based identity so planning stays pure and
/// testable: paths are relative to the scan root.
public struct FileCandidate: Hashable, Sendable, Identifiable, Codable {
    public let relativePath: String
    public let type: FileTypeDescriptor?
    public let byteSize: Int64
    public let createdAt: Date?
    public let modifiedAt: Date?
    public let addedAt: Date?
    public let isPackage: Bool
    public let isDirectory: Bool
    public let isHidden: Bool
    public let isSymbolicLink: Bool
    public let tags: [String]
    public let cloudStatus: CloudStatus
    /// The image's size as displayed, when it is an image and the scan was
    /// asked to read sizes. `nil` for everything else — including an image
    /// whose size could not be read, or one still in the cloud, which is never
    /// downloaded only to be measured.
    public let pixelSize: PixelSize?

    public var id: String { relativePath }

    public init(
        relativePath: String,
        type: FileTypeDescriptor? = nil,
        byteSize: Int64 = 0,
        createdAt: Date? = nil,
        modifiedAt: Date? = nil,
        addedAt: Date? = nil,
        isPackage: Bool = false,
        isDirectory: Bool = false,
        isHidden: Bool = false,
        isSymbolicLink: Bool = false,
        tags: [String] = [],
        cloudStatus: CloudStatus = .local,
        pixelSize: PixelSize? = nil
    ) {
        self.relativePath = relativePath
        self.type = type
        self.byteSize = byteSize
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.addedAt = addedAt
        self.isPackage = isPackage
        self.isDirectory = isDirectory
        self.isHidden = isHidden
        self.isSymbolicLink = isSymbolicLink
        self.tags = tags
        self.cloudStatus = cloudStatus
        self.pixelSize = pixelSize
    }

    /// The same file, with its size as displayed.
    public func withPixelSize(_ size: PixelSize?) -> FileCandidate {
        FileCandidate(
            relativePath: relativePath,
            type: type,
            byteSize: byteSize,
            createdAt: createdAt,
            modifiedAt: modifiedAt,
            addedAt: addedAt,
            isPackage: isPackage,
            isDirectory: isDirectory,
            isHidden: isHidden,
            isSymbolicLink: isSymbolicLink,
            tags: tags,
            cloudStatus: cloudStatus,
            pixelSize: size
        )
    }

    public var name: String {
        RelativePath.lastComponent(of: relativePath)
    }

    public var pathExtension: String {
        RelativePath.pathExtension(of: name).lowercased()
    }

    public var baseName: String {
        RelativePath.baseName(of: name)
    }

    /// Packages (`.app`, `.rtfd`) are directories that must be treated as single
    /// files: they are moved whole and never descended into.
    public var isMovableAsFile: Bool {
        !isDirectory || isPackage
    }

    public func date(for field: DateField) -> Date? {
        switch field {
        case .created: createdAt
        case .modified: modifiedAt
        case .added: addedAt ?? createdAt
        }
    }
}

public enum DateField: String, Hashable, Sendable, Codable, CaseIterable {
    case created
    case modified
    case added
}
