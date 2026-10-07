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
        // its checkbox; the digest does not count its files as unticked, in
        // this layout or any other.
        var lead = group.entries.filter { digest.needsALook($0) || kept.contains($0.id) }
        // A group that renames or files by date lands its files somewhere the
        // heading does not say. With nothing else to show, one real example of
        // that keeps the fold from hiding what the rule does.
        if lead.isEmpty, let example = Self.example(in: group) {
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

    /// The first file whose row says where it lands — in a dated group, the
    /// first that is not skipped; in one that renames, the first renamed —
    /// which is the one worth showing from a group that otherwise folds away
    /// whole. An ordinary group has none.
    ///
    /// The heading is read once and handed to every file, rather than asked
    /// again by each: when it walked the group on every ask, a 5,000-file
    /// group with nothing to show took seconds to draw.
    static func example(in group: PlanGroup) -> PlanEntry? {
        let directory = group.destinationDirectory
        return group.entries.first {
            PreviewView.destinationToShow(for: $0, headingNames: directory) != nil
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

/// One line of the receipt: a folder that received files, and how many.
struct LedgerReceiptLine: Identifiable, Hashable {
    /// The tidied folder's own: a dated rule's folders each have one.
    let id: TidiedFolder.ID
    let folder: String
    let symbol: String
    let count: Int

    /// A dated rule's folders are listed one by one, each under its own path,
    /// because that is where a person will go looking for the files.
    static func lines(for folders: [TidiedFolder], plan: TidyPlan?) -> [LedgerReceiptLine] {
        folders.flatMap { folder in
            let symbol = GroupSymbol.symbol(for: folder, in: plan)
            let parts = folder.subfolders.isEmpty ? [folder] : folder.subfolders
            return parts.map { part in
                LedgerReceiptLine(
                    id: part.id,
                    folder: part.directory.isEmpty ? folder.title : part.directory,
                    symbol: symbol,
                    count: part.count
                )
            }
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

/// The glyph the Ledger shows beside a file left alone; the words are
/// `SkipWording`'s, as every preview's are.
enum LedgerSkipReason {
    static func symbol(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded: "nosign"
        // The other half of the cloud badge on a file that will be fetched:
        // the same cloud, struck through, because it will not be.
        case .dataless: "icloud.slash"
        case .alreadyInPlace: "checkmark.circle"
        case .settling: "hourglass"
        case .movedBack: "arrow.uturn.backward"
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
