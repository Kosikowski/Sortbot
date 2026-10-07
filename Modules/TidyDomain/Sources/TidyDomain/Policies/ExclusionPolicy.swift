/// Files the user has put permanently out of reach: the ignore list, a "pinned"
/// Finder tag, and name patterns.
public struct ExclusionPolicy: Hashable, Sendable, Codable {
    public var ignoredRelativePaths: Set<String>
    public var ignoredNameGlobs: [String]
    public var pinnedTag: String?
    public var skipsHiddenFiles: Bool
    public var skipsSymbolicLinks: Bool

    public init(
        ignoredRelativePaths: Set<String> = [],
        ignoredNameGlobs: [String] = [],
        pinnedTag: String? = nil,
        skipsHiddenFiles: Bool = true,
        skipsSymbolicLinks: Bool = true
    ) {
        self.ignoredRelativePaths = ignoredRelativePaths
        self.ignoredNameGlobs = ignoredNameGlobs
        self.pinnedTag = pinnedTag
        self.skipsHiddenFiles = skipsHiddenFiles
        self.skipsSymbolicLinks = skipsSymbolicLinks
    }

    public static let standard = ExclusionPolicy()

    private enum CodingKeys: String, CodingKey {
        case ignoredRelativePaths, ignoredNameGlobs, pinnedTag, skipsHiddenFiles, skipsSymbolicLinks
    }

    /// Written by hand so a key added later defaults instead of failing the
    /// decode, and the settings file with it.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let standard = ExclusionPolicy.standard
        ignoredRelativePaths = try container.decodeIfPresent(Set<String>.self, forKey: .ignoredRelativePaths)
            ?? standard.ignoredRelativePaths
        ignoredNameGlobs = try container.decodeIfPresent([String].self, forKey: .ignoredNameGlobs)
            ?? standard.ignoredNameGlobs
        pinnedTag = try container.decodeIfPresent(String.self, forKey: .pinnedTag)
        skipsHiddenFiles = try container.decodeIfPresent(Bool.self, forKey: .skipsHiddenFiles)
            ?? standard.skipsHiddenFiles
        skipsSymbolicLinks = try container.decodeIfPresent(Bool.self, forKey: .skipsSymbolicLinks)
            ?? standard.skipsSymbolicLinks
    }

    public func excludes(_ candidate: FileCandidate) -> Bool {
        if skipsHiddenFiles, candidate.isHidden || Self.isInsideDotFolder(candidate.relativePath) {
            return true
        }
        if skipsSymbolicLinks, candidate.isSymbolicLink { return true }

        // An ignored folder takes its whole subtree with it.
        if ignoredRelativePaths.contains(where: {
            RelativePath.isDescendant(candidate.relativePath, of: $0)
        }) {
            return true
        }

        if ignoredNameGlobs.contains(where: {
            GlobPattern.matches(pattern: $0, name: candidate.name)
        }) {
            return true
        }

        if let pinnedTag, candidate.tags.contains(where: {
            $0.caseInsensitiveCompare(pinnedTag) == .orderedSame
        }) {
            return true
        }

        return false
    }

    /// Whether some folder above the path is a dot-folder — `.git`, `.venv`,
    /// `.vscode`.
    ///
    /// Hidden is a property of each item, not something a folder passes to
    /// what it holds: `.git` is hidden and `.git/objects/ab/cdef.png` is not.
    /// So with subfolders included, skipping hidden files left every file
    /// inside a hidden folder in the plan, and a cloned repository in
    /// Downloads was proposed for filing into Images and Documents. The
    /// planner also leaves out everything inside any folder this policy
    /// excludes, whatever made it excluded; this is the part that can be told
    /// from the path alone, for a folder the scan never handed over.
    static func isInsideDotFolder(_ relativePath: String) -> Bool {
        RelativePath.components(of: relativePath).dropLast().contains { $0.hasPrefix(".") }
    }
}
