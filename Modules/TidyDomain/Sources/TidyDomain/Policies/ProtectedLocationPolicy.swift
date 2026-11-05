/// Why a folder cannot be tidied.
public enum ProtectedLocationReason: String, Hashable, Sendable, Codable {
    case systemLocation
    case homeRoot
    case volumeRoot
    case libraryFolder
    case insideAPackage
    /// In a Trash: the home folder's, a volume's, or iCloud Drive's.
    case inTrash
    /// `/Users` itself, or someone else's home folder.
    case otherUsers
    /// A hidden folder directly in the home folder, like `~/.ssh`, or inside one.
    case hiddenFolder
    case timeMachineBackup
    /// On a drive that cannot be written. Not a judgement of the path, so the
    /// policy never returns it: the coordinator asks the drive.
    case readOnlyVolume
}

/// Refuses folders where a bulk move would be destructive or nonsensical:
/// system trees, the startup disk, the home root itself, other people's homes,
/// `Library`, the home folder's hidden folders, the inside of a package, Time
/// Machine backups, and anything in a Trash.
///
/// The top level of any other mounted drive is allowed: a drive is often where
/// the mess is. `/Volumes/Macintosh HD` is a link to `/`, and every way a folder
/// arrives hands over the resolved path, so the startup disk stays refused.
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

    /// What Time Machine calls a backup disk's folder and its APFS volumes.
    private static let backupDirectoryName = "backups.backupdb"
    private static let backupVolumeNamePrefix = "backups of "

    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "photoslibrary", "photolibrary", "musiclibrary",
        "tvlibrary", "rtfd", "logicx", "fcpbundle", "sparsebundle", "aplibrary", "backupbundle"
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

        let components = RelativePath.components(of: path)
        if components.first == Self.comparable("Volumes") {
            // The list of drives, which holds no files of its own.
            guard components.count >= 2 else { return .systemLocation }
            // On a volume macOS keeps for itself, at any depth.
            if Self.protectedVolumeNamePrefixes.contains(where: {
                components[1].hasPrefix(Self.comparable($0))
            }) {
                return .systemLocation
            }
            if components[1].hasPrefix(Self.backupVolumeNamePrefix) {
                return .timeMachineBackup
            }
            // Another Mac's system, on a bootable drive. The one name judged
            // here: "Library" or "private" on a data drive are just folders,
            // so the rest are left to the scanner, which can look at the drive.
            if components.count >= 3, components[2] == Self.comparable("System") {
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

        if components.contains(Self.backupDirectoryName) {
            return .timeMachineBackup
        }

        if components.first == Self.comparable("Users"), !isOwnOrShared(path, home: home, components) {
            return .otherUsers
        }

        // `~/.ssh`, `~/.config`: moving what is in them breaks logins and tools.
        if RelativePath.isDescendant(path, of: home) {
            let inside = RelativePath.components(of: String(path.dropFirst(home.count)))
            if inside.first?.hasPrefix(".") == true { return .hiddenFolder }
        }

        if let prefix = Self.protectedPrefixes.first(where: {
            RelativePath.isDescendant(path, of: Self.comparable($0))
        }) {
            return prefix == "/Library" ? .libraryFolder : .systemLocation
        }

        if RelativePath.isDescendant(path, of: homeChild("Library")),
           !isUsersOwnCloudFolder(path) {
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

    /// Whether a path under `~/Library` is one of the folders macOS keeps the
    /// user's own files in there, and shows in the Finder's sidebar as theirs.
    ///
    /// Two, and only from one level down: iCloud Drive
    /// (`Mobile Documents/com~apple~CloudDocs`) and an app's iCloud documents
    /// (`Mobile Documents/<container>/Documents`), and each cloud provider's
    /// folder in `CloudStorage` — Dropbox, Google Drive, OneDrive. The
    /// folders holding them are Library's own and stay refused, as does an
    /// app's container outside its Documents.
    ///
    /// These were only ever tidyable because the home the policy was built
    /// with was the sandbox container's, which made the whole `~/Library`
    /// refusal miss; with the real home, they have to be let through on
    /// purpose.
    private func isUsersOwnCloudFolder(_ path: String) -> Bool {
        let library = homeChild("Library")
        let inside = RelativePath.components(of: String(path.dropFirst(library.count)))
        guard inside.count >= 2 else { return false }
        switch inside[0] {
        case Self.comparable("CloudStorage"):
            return true
        case Self.comparable("Mobile Documents"):
            return inside[1] == Self.comparable("com~apple~CloudDocs")
                || (inside.count >= 3 && inside[2] == Self.comparable("Documents"))
        default:
            return false
        }
    }

    private func isOwnOrShared(_ path: String, home: String, _ components: [String]) -> Bool {
        RelativePath.isDescendant(path, of: home)
            || (components.count >= 2 && components[1] == Self.comparable("Shared"))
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
