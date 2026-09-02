/// Produces a free filename at a destination, Finder-style: "report 2.pdf",
/// "report 3.pdf", …
public enum NameResolver {
    public static func availableName(
        for name: String,
        in directory: String,
        inventory: DestinationInventory
    ) -> String {
        guard inventory.contains(name, in: directory) else { return name }

        let base = RelativePath.baseName(of: name)
        let ext = RelativePath.pathExtension(of: name)

        // Bounded to keep a pathological directory from spinning; the caller
        // treats exhaustion as a conflict it cannot auto-resolve.
        for suffix in 2 ... 9_999 {
            let candidate = ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
            if !inventory.contains(candidate, in: directory) { return candidate }
        }
        return name
    }
}
