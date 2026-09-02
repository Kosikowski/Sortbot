/// Produces a free filename at a destination, Finder-style: "report 2.pdf",
/// "report 3.pdf", …
public enum NameResolver {
    /// A name no file at the destination is using.
    ///
    /// Always succeeds, and that is a property worth stating rather than an
    /// accident: `.keepBoth` is the resolution that promises no file is ever
    /// lost, so a resolver that could hand back a name already taken would break
    /// the one guarantee it exists to keep. Each turn tries a number no earlier
    /// turn tried, and the destination holds finitely many names, so a free one
    /// arrives within one turn more than there are names in the folder — in
    /// practice, as soon as the run of numbered siblings ends.
    public static func availableName(
        for name: String,
        in directory: String,
        inventory: DestinationInventory
    ) -> String {
        guard inventory.contains(name, in: directory) else { return name }

        let base = RelativePath.baseName(of: name)
        let ext = RelativePath.pathExtension(of: name)

        var suffix = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
            if !inventory.contains(candidate, in: directory) { return candidate }
            suffix += 1
        }
    }
}
