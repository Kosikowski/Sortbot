internal import Foundation

/// Produces a free filename at a destination: "report 2.pdf", "report 3.pdf", …
///
/// Always numbers after the whole name, so "report 2.pdf" becomes
/// "report 2 2.pdf" rather than "report 3.pdf". A trailing number in a name is
/// as often a chapter, a year or a version as a copy count, and continuing it
/// would turn "Chapter 12.pdf" into "Chapter 13.pdf" — a new name that says
/// something false about the file.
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
    ///
    /// A name too long to take its number is cut short to make room, which
    /// keeps all of that true: the space and the number close every name
    /// tried, so two numbers can never come out as one name.
    public static func availableName(
        for name: String,
        in directory: String,
        inventory: DestinationInventory
    ) -> String {
        guard inventory.contains(name, in: directory) else { return name }

        let (base, ext) = nameParts(of: name)

        var suffix = 2
        while true {
            let candidate = fitting(base, before: ext.isEmpty ? " \(suffix)" : " \(suffix).\(ext)")
            if !inventory.contains(candidate, in: directory) { return candidate }
            suffix += 1
        }
    }

    /// Suffixes that name one format between them, numbered before as a
    /// whole: "backup 2.tar.gz", not "backup.tar 2.gz".
    ///
    /// Archive Utility expands "backup.tar 2.gz" to "backup.tar 2", which is
    /// a tarball no longer called one, and nothing that opens tarballs knows
    /// what to do with it. Only the pairs that really are one format are here,
    /// so "photo.png.zip" still becomes "photo.png 2.zip"; ".tgz" is already a
    /// single extension and needs nothing.
    static let compoundExtensions: Set<String> = ["tar.gz", "tar.bz2", "tar.xz", "tar.zst"]

    /// The part of a name that is the user's to number or shorten, and the
    /// extension that is kept whole after it — the file's own spelling of
    /// both.
    static func nameParts(of name: String) -> (base: String, extension: String) {
        let base = RelativePath.baseName(of: name)
        let ext = RelativePath.pathExtension(of: name)
        let inner = RelativePath.pathExtension(of: base)
        guard !ext.isEmpty, !inner.isEmpty,
              compoundExtensions.contains("\(inner).\(ext)".lowercased())
        else { return (base, ext) }
        return (RelativePath.baseName(of: base), "\(inner).\(ext)")
    }

    // MARK: Names the volume can hold

    /// The most a name may measure, by `length(of:)`.
    static let longestName = 255

    /// How long a name is to the volume it is written to.
    ///
    /// UTF-8 bytes of the decomposed form, because that is the form
    /// Foundation hands the file system — a composed "é" arrives as "e" and a
    /// combining accent. Tried on APFS under macOS 26, a name of 255 Chinese
    /// characters fits at 765 bytes, so APFS is not counting bytes; but 128
    /// composed "é" do not, though they are 128 characters — 256 UTF-16 units
    /// once decomposed, one over APFS's 255. A volume shared from another
    /// system may count 255 bytes instead. No character takes more UTF-16
    /// units than UTF-8 bytes, so 255 bytes of the decomposed form fits both,
    /// at the price of cutting some long non-Latin names sooner than APFS
    /// alone would need.
    static func length(of name: String) -> Int {
        name.decomposedStringWithCanonicalMapping.utf8.count
    }

    /// `head`, `base` and `tail` run together, with `base` cut short — never
    /// `head` or `tail` — until the whole is a name the volume can hold.
    ///
    /// The extension and the number are the tail because they are what the
    /// name is for: a file that lost its extension would open in nothing, and
    /// one that lost its number would be the clash it was numbered to avoid.
    /// The cut falls between characters as a reader sees them, so an accent
    /// stays on its letter and an emoji is kept or dropped whole, and a space
    /// it leaves at the end goes too, so the number never follows two spaces.
    ///
    /// Left as it is when nothing of the base could stay, since cutting would
    /// then only lose it. No file arrives with such a name, and no date or
    /// number makes one: an extension has at most twenty characters.
    static func fitting(_ base: String, after head: String = "", before tail: String) -> String {
        let whole = head + base + tail
        guard length(of: whole) > longestName else { return whole }

        let budget = longestName - length(of: head) - length(of: tail)
        guard budget > 0 else { return whole }

        // Character by character rather than by measuring ever shorter
        // names: a character decomposes the same way alone as in its name,
        // because canonical reordering never crosses into the next one.
        var used = 0
        var end = base.startIndex
        while end < base.endIndex {
            let next = base.index(after: end)
            let size = length(of: String(base[end ..< next]))
            guard used + size <= budget else { break }
            used += size
            end = next
        }

        var kept = base[base.startIndex ..< end]
        while kept.last?.isWhitespace == true { kept = kept.dropLast() }
        return head + kept + tail
    }
}
