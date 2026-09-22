internal import TidyDomain

/// The symbol a file is drawn with, chosen by what the file is rather than
/// what it is called.
enum FileIcon {
    /// Checked in order, most specific first: an installer is also an archive,
    /// and a project is also a package.
    private static let symbolsByType: [(type: String, symbol: String)] = [
        ("com.apple.xcode.project", "hammer"),
        ("com.apple.disk-image", "externaldrive"),
        ("com.apple.installer-package-archive", "shippingbox"),
        ("public.image", "photo"),
        ("public.movie", "film"),
        ("public.audio", "waveform"),
        ("com.adobe.pdf", "doc.richtext"),
        ("public.spreadsheet", "tablecells"),
        ("public.presentation", "rectangle.on.rectangle"),
        ("public.source-code", "chevron.left.forwardslash.chevron.right"),
        ("public.archive", "archivebox"),
        ("public.font", "textformat"),
        ("public.text", "doc.text"),
        ("com.apple.package", "shippingbox")
    ]

    static func symbol(for candidate: FileCandidate) -> String {
        if candidate.isDirectory, !candidate.isPackage { return "folder" }
        guard let type = candidate.type else { return "doc" }
        return symbolsByType.first { type.conforms(to: $0.type) }?.symbol ?? "doc"
    }
}
