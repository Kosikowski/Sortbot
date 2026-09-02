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

    public static func pathExtension(of name: String) -> String {
        // A leading dot marks a hidden file, not an extension: ".gitignore" has none.
        guard let index = name.lastIndex(of: "."), index != name.startIndex else { return "" }
        return String(name[name.index(after: index)...])
    }

    public static func baseName(of name: String) -> String {
        guard let index = name.lastIndex(of: "."), index != name.startIndex else { return name }
        return String(name[name.startIndex ..< index])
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
    /// so only whole "." and ".." components are rejected.
    public static func sanitisedDirectory(_ path: String) -> String? {
        let components = self.components(of: path.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !components.isEmpty,
              !components.contains(".."),
              !components.contains(".") else {
            return nil
        }
        return joining(components)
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
