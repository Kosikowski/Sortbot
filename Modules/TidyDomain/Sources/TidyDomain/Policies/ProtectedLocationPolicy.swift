/// Why a folder cannot be tidied.
public enum ProtectedLocationReason: String, Hashable, Sendable, Codable {
    case systemLocation
    case homeRoot
    case volumeRoot
    case libraryFolder
    case insideAPackage
    /// In a Trash: the home folder's, a volume's, or iCloud Drive's.
    case inTrash
}

/// Refuses folders where a bulk move would be destructive or nonsensical:
/// system trees, the home root itself, a volume root, `Library`, the inside of
/// a package, and anything in a Trash.
///
/// Absolute paths in, verdict out, no file system access — the caller supplies
/// the home directory, which keeps this pure and testable.
///
/// Comparison ignores case, like the volume the paths live on: "/system" opens
/// the same folder as "/System" on a default macOS install, and a guard that
/// only recognised one spelling would not be a guard.
public struct ProtectedLocationPolicy: Sendable {
    /// Judged as spelt: nothing here resolves a link. `/var`, `/etc` and `/tmp`
    /// are links into `/private` and are deliberately not listed, because a
    /// folder reaches this from an open panel, a drop or a bookmark, and all
    /// three hand over the resolved `/private/…` path. The one place the short
    /// spellings arrive is the test suite, whose temporary folders live under
    /// `/var/folders` and are the real folders the end-to-end tests tidy.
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
        "/Applications"
    ]

    /// Volume names macOS synthesises for its own use, matched by prefix.
    ///
    /// A prefix and not a path component: the volumes this is aimed at are
    /// named `com.apple.TimeMachine.localsnapshots` and friends, so the
    /// descendant test the list above uses — which wants `/Volumes/com.apple/`
    /// — matched none of them, at any depth.
    private static let protectedVolumeNamePrefixes = ["com.apple"]

    /// The directories macOS keeps trashed items in: `.Trash` in the home
    /// folder and in iCloud Drive, `.Trashes` at the root of other volumes.
    private static let trashDirectoryNames: Set<String> = [".trash", ".trashes"]

    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "photoslibrary", "photolibrary", "musiclibrary",
        "tvlibrary", "rtfd", "logicx", "fcpbundle", "sparsebundle", "aplibrary"
    ]

    public let homeDirectoryPath: String

    public init(homeDirectoryPath: String) {
        self.homeDirectoryPath = homeDirectoryPath
    }

    public func rejectionReason(forPath path: String) -> ProtectedLocationReason? {
        let path = Self.comparable(path)
        let home = Self.comparable(homeDirectoryPath)

        if path == "/" { return .volumeRoot }
        if path == home { return .homeRoot }

        // A bare "/Volumes/Disk" is a volume root; anything deeper is fair game.
        let components = RelativePath.components(of: path)
        if components.count >= 2, components[0] == Self.comparable("Volumes") {
            if components.count == 2 { return .volumeRoot }
            // Deeper than the root, but on a volume macOS keeps for itself.
            if Self.protectedVolumeNamePrefixes.contains(where: {
                components[1].hasPrefix(Self.comparable($0))
            }) {
                return .systemLocation
            }
        }

        // A remembered folder's bookmark follows it into the Trash, so this is
        // how a folder the user threw away arrives here — still resolving, and
        // still watched, reminded about and offered for a tidy unless refused.
        // Tidying it would rearrange something the person has already
        // discarded, and filing into it would send files to be deleted.
        if components.contains(where: Self.trashDirectoryNames.contains) {
            return .inTrash
        }

        if let prefix = Self.protectedPrefixes.first(where: {
            RelativePath.isDescendant(path, of: Self.comparable($0))
        }) {
            return prefix == "/Library" ? .libraryFolder : .systemLocation
        }

        if RelativePath.isDescendant(path, of: homeChild("Library")) {
            return .libraryFolder
        }
        // Not a library: "~/Applications" holds applications, exactly as
        // "/Applications" does, and calling it the Library folder would tell the
        // user something that is simply not true of the folder they picked.
        if RelativePath.isDescendant(path, of: homeChild("Applications")) {
            return .systemLocation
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

    private func homeChild(_ name: String) -> String {
        Self.comparable("\(homeDirectoryPath)/\(name)")
    }

    /// The form every comparison here is made in: no trailing separator, and
    /// case-folded to match the volume.
    private static func comparable(_ path: String) -> String {
        let path = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        return path.lowercased()
    }
}
