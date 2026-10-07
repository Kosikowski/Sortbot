/// Path arithmetic on `/`-separated relative paths.
///
/// Deliberately string-based rather than `URL`-based: planning must stay pure,
/// and `URL` normalises in ways (symlink resolution, percent-encoding) that a
/// plan should never depend on.
public enum RelativePath {
    public static func lastComponent(of path: String) -> String {
        guard let index = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: index)...])
    }

    public static func parent(of path: String) -> String {
        guard let index = path.lastIndex(of: "/") else { return "" }
        return String(path[path.startIndex ..< index])
    }

    /// What follows a name's last dot, when that is plausibly an extension —
    /// "" otherwise. See `extensionDot(in:)` for what counts.
    public static func pathExtension(of name: String) -> String {
        guard let index = extensionDot(in: name) else { return "" }
        return String(name[name.index(after: index)...])
    }

    /// The name without its extension, or the whole name when it has none.
    public static func baseName(of name: String) -> String {
        guard let index = extensionDot(in: name) else { return name }
        return String(name[name.startIndex ..< index])
    }

    /// The longest run after a dot still taken for an extension. Long enough
    /// for the package extensions macOS uses — "photoslibrary" is thirteen,
    /// "provisionprofile" sixteen — and for editors' hyphenated ones, up to
    /// "sublime-completions" at nineteen; short enough that a run of words
    /// after a dot is not mistaken for one.
    static let longestExtension = 20

    /// The dot that opens the name's extension, or `nil` when it has none.
    ///
    /// Not every last dot does. "v1.2 Notes", "Mr. Smith" and "Meeting 12.30"
    /// have no extension, and treating "2 Notes" as one numbered the first
    /// "v1 2.2 Notes" — a name that reads as a different version. So the run
    /// after the dot has to look like an extension: short, and made of ASCII
    /// letters and digits, with no spaces or punctuation but a hyphen between
    /// parts ("code-workspace", "sublime-project"). Every part needs a letter,
    /// since a number after a dot or a hyphen is far more often a version, a
    /// time or a decimal than a format: "v1.2-beta" is a version, not a file
    /// of type "2-beta". The few real extensions that break the rule — "001"
    /// on a split archive's parts, "1" on a manual page — are numbered after
    /// the whole name instead ("backup.zip.001 2"), and that is all it costs
    /// them: no kind matches on either.
    ///
    /// A leading dot marks a hidden file, not an extension: ".gitignore" has
    /// none. Nor does a trailing one: "report." keeps its dot as part of its
    /// name, rather than losing it the moment it is numbered.
    private static func extensionDot(in name: String) -> String.Index? {
        guard let index = name.lastIndex(of: "."), index != name.startIndex else { return nil }
        let candidate = name[name.index(after: index)...]
        guard !candidate.isEmpty, candidate.count <= longestExtension else { return nil }

        // Split keeping empty parts, so a leading, trailing or doubled hyphen
        // shows up as one and is refused.
        let parts = candidate.split(separator: "-", omittingEmptySubsequences: false)
        let plausible = parts.allSatisfy { part in
            !part.isEmpty
                && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
                && part.contains(where: \.isLetter)
        }
        return plausible ? index : nil
    }

    public static func joining(_ components: String...) -> String {
        joining(components)
    }

    public static func joining(_ components: [String]) -> String {
        components
            .map { $0.trimmingCharacters(in: ["/"]) }
            .filter { !$0.isEmpty }
            .joined(separator: "/")
    }

    public static func components(of path: String) -> [String] {
        path.split(separator: "/").map(String.init)
    }

    /// A destination directory the app can honour, or `nil` when it would step
    /// outside the folder being tidied.
    ///
    /// Component-based on purpose: a name like "v1.2 Archive" is perfectly fine,
    /// so only whole "." and ".." components are rejected. Each component is
    /// trimmed, because "Finance / Invoices" names the same two folders as
    /// "Finance/Invoices" and nobody typing the first meant the spaces.
    public static func sanitisedDirectory(_ path: String) -> String? {
        let components = trimmedComponents(of: path)
        guard !components.isEmpty,
              !components.contains(".."),
              !components.contains(".") else {
            return nil
        }
        return joining(components)
    }

    /// The components of a path the app itself composes, trimmed and with the
    /// traversal components dropped rather than refused.
    ///
    /// Lenient where `sanitisedDirectory` is strict, and deliberately so: a
    /// destination the user names is worth refusing outright, but a path
    /// assembled from stored settings has to resolve to *something*, and the one
    /// thing it must never resolve to is a folder outside the one being tidied.
    public static func sanitisedComponents(_ path: String) -> [String] {
        trimmedComponents(of: path).filter { $0 != "." && $0 != ".." }
    }

    private static func trimmedComponents(of path: String) -> [String] {
        components(of: path)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Whether `path` is `ancestor` itself or sits underneath it.
    public static func isDescendant(_ path: String, of ancestor: String) -> Bool {
        guard !ancestor.isEmpty else { return true }
        if path == ancestor { return true }
        return path.hasPrefix(ancestor + "/")
    }
}

private extension String {
    func trimmingCharacters(in set: Set<Character>) -> String {
        var slice = Substring(self)
        while let first = slice.first, set.contains(first) { slice = slice.dropFirst() }
        while let last = slice.last, set.contains(last) { slice = slice.dropLast() }
        return String(slice)
    }
}
