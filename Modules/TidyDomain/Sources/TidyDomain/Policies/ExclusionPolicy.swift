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

    public func excludes(_ candidate: FileCandidate) -> Bool {
        if skipsHiddenFiles, candidate.isHidden { return true }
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
}
