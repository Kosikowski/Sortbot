internal import Foundation
internal import TidyApplication
internal import TidyDomain

/// Which of a group's files the Ledger shows, and which it folds into one line.
///
/// Folded, a group shows the files that need a decision — `PlanDigest`'s "needs
/// a look" — and any the user has already touched, so a row never vanishes from
/// under the click that changed it. Everything ordinary becomes a single line
/// that still names a few of them. Shown in full, it is every file in plan
/// order, so unfolding adds rows between the ones on screen rather than
/// shuffling them.
struct LedgerGroupFold {
    /// A group folds only when that hides at least this many files. One line
    /// standing in for two rows saves nothing worth a click to undo.
    static let minimumHidden = 3

    /// How many hidden names the folded line spells out before it counts.
    static let namedInSample = 3

    let shown: [PlanEntry]
    let hidden: [PlanEntry]
    /// Whether folding would hide anything, which decides whether the group
    /// offers Show All and Show Fewer at all.
    let isFoldable: Bool

    init(
        group: PlanGroup,
        digest: PlanDigest,
        keepingInView kept: Set<PlanEntry.ID> = [],
        isShowingAll: Bool
    ) {
        // A group switched off as a whole is one decision, already shown by
        // its checkbox. Counting each of its files as unticked would unfold
        // every one of them into a row saying the same thing.
        let isGroupOff = !group.entries.contains(where: \.isSelected)
        var lead = group.entries.filter { entry in
            let reasons = digest.attention(for: entry).filter { !(isGroupOff && $0 == .unticked) }
            return !reasons.isEmpty || kept.contains(entry.id)
        }
        // A group that renames or files by date lands its files somewhere the
        // heading does not say. With nothing else to show, one real example of
        // that keeps the fold from hiding what the rule does.
        if lead.isEmpty, let example = group.entries.first(where: {
            PreviewView.destinationToShow(for: $0, in: group) != nil
        }) {
            lead = [example]
        }
        let leadIDs = Set(lead.map(\.id))
        let rest = group.entries.filter { !leadIDs.contains($0.id) }

        isFoldable = rest.count >= Self.minimumHidden
        if isFoldable, !isShowingAll {
            shown = lead
            hidden = rest
        } else {
            shown = group.entries
            hidden = []
        }
    }

    /// The folded line: a few names, then how many more.
    static func sample(of names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        guard names.count > namedInSample else {
            let named = names.dropLast().joined(separator: ", ")
            let last = names[names.count - 1]
            return localised("\(named) and \(last)")
        }
        let named = names.prefix(namedInSample).joined(separator: ", ")
        let rest = localised("\(names.count - namedInSample) more")
        return localised("\(named) and \(rest)")
    }
}

/// The glyph a group is drawn with: the category's own, as spec 04 §3.4 lists
/// them, and for a rule of the user's the kind its files share.
enum LedgerGroupSymbol {
    private static let categories: [RuleID: String] = [
        BuiltInCategories.screenshots.id: "camera.viewfinder",
        BuiltInCategories.design.id: "paintpalette",
        BuiltInCategories.images.id: "photo",
        BuiltInCategories.videos.id: "film",
        BuiltInCategories.audio.id: "waveform",
        BuiltInCategories.pdfs.id: "doc.richtext",
        BuiltInCategories.ebooks.id: "book.closed",
        BuiltInCategories.fonts.id: "textformat",
        BuiltInCategories.models3D.id: "cube",
        BuiltInCategories.installers.id: "shippingbox",
        BuiltInCategories.applications.id: "app",
        BuiltInCategories.spreadsheets.id: "tablecells",
        BuiltInCategories.presentations.id: "rectangle.on.rectangle.angled",
        BuiltInCategories.code.id: "chevron.left.forwardslash.chevron.right",
        BuiltInCategories.documents.id: "doc.text",
        BuiltInCategories.archives.id: "archivebox",
        BuiltInCategories.desktopArchive().id: "archivebox"
    ]

    static func symbol(for group: PlanGroup) -> String {
        if let symbol = categories[group.ruleID] { return symbol }
        let kinds = Set(group.entries.map { FileIcon.symbol(for: $0.candidate) })
        return kinds.count == 1 ? kinds.first ?? "folder" : "folder"
    }
}

/// One line of the receipt: a folder that received files, and how many.
struct LedgerReceiptLine: Identifiable, Hashable {
    let id: Int
    let folder: String
    let symbol: String
    let count: Int

    /// A dated rule's folders are listed one by one, each under its own path,
    /// because that is where a person will go looking for the files.
    static func lines(for folders: [TidiedFolder], plan: TidyPlan?) -> [LedgerReceiptLine] {
        let entries = folders.flatMap { folder in
            // Matched by title: the tidied folders carry no rule, only the
            // group's name, and the glyph is all this is used for.
            let group = plan?.groups.first { $0.title == folder.title }
            let symbol = group.map(LedgerGroupSymbol.symbol(for:)) ?? "folder"
            let parts = folder.subfolders.isEmpty ? [folder] : folder.subfolders
            return parts.map { part in
                (folder: part.directory.isEmpty ? folder.title : part.directory,
                 symbol: symbol,
                 count: part.count)
            }
        }
        return entries.enumerated().map { index, entry in
            LedgerReceiptLine(
                id: index,
                folder: entry.folder,
                symbol: entry.symbol,
                count: entry.count
            )
        }
    }
}

/// Where a group's files go, as its heading says it.
enum LedgerGroupDestination {
    /// The folder, when the group has one; otherwise the folder its dated
    /// folders share, if they share one, and how many there are.
    static func describe(_ group: PlanGroup) -> String {
        if let directory = group.destinationDirectory {
            return directory.isEmpty ? group.title : directory
        }
        let directories = group.destinationDirectories
        let folders = localised("\(directories.count) folders")
        let parents = Set(directories.map(RelativePath.parent(of:)))
        guard parents.count == 1, let parent = parents.first, !parent.isEmpty else {
            return folders
        }
        return "\(parent)/ · \(folders)"
    }
}

/// Why a file was left alone, in the words and glyph the Ledger shows beside it.
enum LedgerSkipReason {
    static func title(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded: localised("On the ignore list")
        case .dataless: localised("Not downloaded")
        case .alreadyInPlace: localised("Already in place")
        }
    }

    static func symbol(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded: "nosign"
        // The other half of the cloud badge on a file that will be fetched:
        // the same cloud, struck through, because it will not be.
        case .dataless: "icloud.slash"
        case .alreadyInPlace: "checkmark.circle"
        }
    }

    /// What the user could do about it — the same account the classic preview
    /// gives, because the setting behind it is the same.
    static func explanation(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded:
            localised(
                "Left alone because it is on the ignore list. Remove it in Settings › Exclusions."
            )
        case .dataless:
            localised(
                "Left where it is because its contents are not on this Mac. Choose “Download, then move” in Settings › General to fetch it first."
            )
        case .alreadyInPlace:
            localised(
                "Already in the folder this rule would file it into, under the name the rule would give it."
            )
        }
    }
}

/// A sentence cut into its numbers and the words between them, so the numbers
/// can be set in the count face while the words stay quiet — wherever a
/// language puts them.
enum LedgerCountSentence {
    struct Segment: Equatable {
        let text: String
        let isNumber: Bool
    }

    static func segments(of sentence: String) -> [Segment] {
        var segments: [Segment] = []
        var cursor = sentence.startIndex
        for range in sentence.ranges(of: /\d+/) {
            if cursor < range.lowerBound {
                let words = String(sentence[cursor ..< range.lowerBound])
                segments.append(Segment(text: words, isNumber: false))
            }
            segments.append(Segment(text: String(sentence[range]), isNumber: true))
            cursor = range.upperBound
        }
        if cursor < sentence.endIndex {
            segments.append(Segment(text: String(sentence[cursor...]), isNumber: false))
        }
        return segments
    }
}
