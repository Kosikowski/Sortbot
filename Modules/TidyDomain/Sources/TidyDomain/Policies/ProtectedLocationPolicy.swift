/// Why a folder cannot be tidied.
public enum ProtectedLocationReason: String, Hashable, Sendable, Codable {
    case systemLocation
    case homeRoot
    case volumeRoot
    case libraryFolder
    case insideAPackage
}

/// Refuses folders where a bulk move would be destructive or nonsensical:
/// system trees, the home root itself, a volume root, `Library`, and the inside
/// of a package.
///
/// Absolute paths in, verdict out, no file system access — the caller supplies
/// the home directory, which keeps this pure and testable.
public struct ProtectedLocationPolicy: Sendable {
    private static let protectedPrefixes = [
        "/System",
        "/Library",
        "/private",
        "/usr",
        "/bin",
        "/sbin",
        "/opt",
        "/cores",
        "/Network",
        "/Applications",
        "/Volumes/com.apple"
    ]

    private static let protectedHomeChildren = [
        "Library",
        "Applications"
    ]

    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "photoslibrary", "photolibrary", "musiclibrary",
        "tvlibrary", "rtfd", "logicx", "fcpbundle", "sparsebundle", "aplibrary"
    ]

    public let homeDirectoryPath: String

    public init(homeDirectoryPath: String) {
        self.homeDirectoryPath = homeDirectoryPath
    }

    public func rejectionReason(forPath path: String) -> ProtectedLocationReason? {
        let path = Self.normalised(path)
        let home = Self.normalised(homeDirectoryPath)

        if path == "/" { return .volumeRoot }
        if path == home { return .homeRoot }

        // A bare "/Volumes/Disk" is a volume root; anything deeper is fair game.
        let components = RelativePath.components(of: path)
        if components.count == 2, components[0] == "Volumes" { return .volumeRoot }

        if Self.protectedPrefixes.contains(where: { isDescendant(path, of: $0) }) {
            return path.hasPrefix("/Library") ? .libraryFolder : .systemLocation
        }

        if Self.protectedHomeChildren.contains(where: {
            isDescendant(path, of: "\(home)/\($0)")
        }) {
            return .libraryFolder
        }

        if components.dropLast().contains(where: {
            Self.packageExtensions.contains(RelativePath.pathExtension(of: $0).lowercased())
        }) {
            return .insideAPackage
        }

        if let last = components.last,
           Self.packageExtensions.contains(RelativePath.pathExtension(of: last).lowercased()) {
            return .insideAPackage
        }

        return nil
    }

    public func allows(path: String) -> Bool {
        rejectionReason(forPath: path) == nil
    }

    private func isDescendant(_ path: String, of ancestor: String) -> Bool {
        path == ancestor || path.hasPrefix(ancestor + "/")
    }

    private static func normalised(_ path: String) -> String {
        guard path.count > 1, path.hasSuffix("/") else { return path }
        return String(path.dropLast())
    }
}
