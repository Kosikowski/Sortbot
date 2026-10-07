internal import CoreGraphics
internal import Foundation
internal import TidyApplication
internal import TidyDomain

/// One file in the "now" pane: the folder as it is, one small tile per file.
struct BeforeAfterTile: Identifiable, Hashable, Sendable {
    /// How a tile is drawn. Each differs by more than colour: a filled square,
    /// a dashed outline, a faint ghost, a blank placeholder.
    enum Look: Hashable, Sendable {
        /// Here, and moving (or, after an undo, simply here).
        case filled
        /// Here, and staying.
        case outlined
        /// Moved out by the tidy: only its place is left.
        case ghost
        /// Not read yet.
        case placeholder
    }

    /// The file's relative path, or a placeholder's number.
    let id: String
    let symbol: String
    let look: Look
    /// Worth a look in the preview; could not move on the receipt.
    let isFlagged: Bool
    /// The file a caution is about, ringed so it can be found in the field.
    let isCautionSubject: Bool
    /// The group the file belongs to, when it is in one.
    let groupID: RuleID?
    /// The folder it lands in, when it moves.
    let directory: String?
}

/// A folder in the After tree whose files are lit up in the Now pane: a whole
/// group, or one dated folder within it.
struct BeforeAfterHighlight: Hashable, Sendable {
    let groupID: RuleID
    var directory: String?

    func covers(_ tile: BeforeAfterTile) -> Bool {
        guard tile.groupID == groupID else { return false }
        guard let directory else { return true }
        return tile.directory == directory
    }
}

/// Every tile in the Now pane, and the counts its key reports, worked out once
/// per plan.
///
/// Each file's entry is found once, through a table made in one pass, and
/// handed to `PlanDigest.fate(of:)` — the one place a file's fate is decided —
/// so a field of a few thousand tiles is not a search of the plan per tile.
struct BeforeAfterTileField: Sendable {
    let tiles: [BeforeAfterTile]
    /// Filled tiles: moving in a preview, moved-in-full after an undo.
    let filledCount: Int
    let outlinedCount: Int
    let ghostCount: Int
    let flaggedCount: Int

    init(tiles: [BeforeAfterTile]) {
        self.tiles = tiles
        var filled = 0, outlined = 0, ghost = 0, flagged = 0
        for tile in tiles {
            switch tile.look {
            case .filled: filled += 1
            case .outlined: outlined += 1
            case .ghost: ghost += 1
            case .placeholder: break
            }
            if tile.isFlagged { flagged += 1 }
        }
        filledCount = filled
        outlinedCount = outlined
        ghostCount = ghost
        flaggedCount = flagged
    }

    /// The folder as it is, before anything moves: what moves is filled, what
    /// stays is outlined, and what wants a look is flagged.
    ///
    /// - Parameter byName: the plan's files already in the Finder's order,
    ///   when the caller keeps that order from one drawing to the next.
    static func preview(_ digest: PlanDigest, byName: [FileCandidate]? = nil) -> Self {
        let entries = Dictionary(
            digest.plan.allEntries.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // A group can hold several rules' files, so a file's group is looked
        // up, not assumed to be named after the rule that took it.
        let groupOfEntry = Dictionary(
            digest.plan.groups.flatMap { group in group.entries.map { ($0.id, group.id) } },
            uniquingKeysWith: { first, _ in first }
        )
        let cautionSubjects = cautionSubjects(of: digest.plan)
        return Self(tiles: (byName ?? digest.candidatesByName).map { candidate in
            let entry = entries[candidate.id]
            let fate = digest.fate(of: entry)
            return BeforeAfterTile(
                id: candidate.id,
                symbol: FileIcon.symbol(for: candidate),
                look: entry.map(PlanDigest.moves) == true ? .filled : .outlined,
                isFlagged: fate == .needsALook,
                isCautionSubject: cautionSubjects.contains(candidate.name),
                groupID: groupOfEntry[candidate.id],
                directory: entry?.destinationDirectory
            )
        })
    }

    /// The folder while the plan runs. Nothing is reported per file until the
    /// tidy returns, so every file the plan moves is shown as moving rather
    /// than guessed to have gone.
    static func tidying(_ plan: TidyPlan) -> Self {
        preview(PlanDigest(plan: plan)).unflagged
    }

    /// The folder once the tidy has run: the moved files' places are empty,
    /// what stayed is outlined, and a file that could not move is flagged.
    static func done(plan: TidyPlan, failures: [MoveFailure]) -> Self {
        let failed = Set(failures.map(\.operation.sourceRelativePath))
        let moved = Set(plan.movingEntries.map(\.id)).subtracting(failed)
        let before = preview(PlanDigest(plan: plan))
        return Self(tiles: before.tiles.map { tile in
            BeforeAfterTile(
                id: tile.id,
                symbol: tile.symbol,
                look: moved.contains(tile.id) ? .ghost : .outlined,
                isFlagged: failed.contains(tile.id),
                isCautionSubject: tile.isCautionSubject,
                groupID: tile.groupID,
                directory: tile.directory
            )
        })
    }

    /// The folder after an undo: every file that came back is here; one the
    /// undo could not put back is still in the folder the tidy filed it in,
    /// so its place here is empty, and flagged.
    ///
    /// Every tile used to be drawn back, whatever the undo had managed: an
    /// undo that left files behind showed them home.
    static func undone(plan: TidyPlan, receipt: UndoReceipt) -> Self {
        // An undo runs each move backwards, so a failure's destination is
        // the file's place in this folder, and its source where it still is.
        // One going nowhere is a replaced file that could not come out of the
        // Trash: no file of this folder's, whatever its path happens to be.
        let stayed = Set(
            receipt.failures
                .map(\.operation)
                .filter { $0.sourceRelativePath != $0.destinationRelativePath }
                .map(\.destinationRelativePath)
        )
        let before = preview(PlanDigest(plan: plan))
        return Self(tiles: before.tiles.map { tile in
            let isAway = stayed.contains(tile.id)
            return BeforeAfterTile(
                id: tile.id,
                symbol: tile.symbol,
                look: isAway ? .ghost : .filled,
                isFlagged: isAway,
                isCautionSubject: false,
                groupID: nil,
                directory: nil
            )
        })
    }

    /// A field still being read: blank tiles, and no count, because the scan
    /// reports none until it is finished.
    static func reading(placeholders count: Int) -> Self {
        Self(tiles: (0 ..< count).map {
            BeforeAfterTile(
                id: "placeholder-\($0)",
                symbol: "",
                look: .placeholder,
                isFlagged: false,
                isCautionSubject: false,
                groupID: nil,
                directory: nil
            )
        })
    }

    private static func cautionSubjects(of plan: TidyPlan) -> Set<String> {
        Set(plan.cautions.compactMap {
            if case let .holdsAProject(name) = $0 { return name }
            return nil
        })
    }

    private var unflagged: Self {
        Self(tiles: tiles.map {
            BeforeAfterTile(
                id: $0.id,
                symbol: $0.symbol,
                look: $0.look,
                isFlagged: false,
                isCautionSubject: $0.isCautionSubject,
                groupID: $0.groupID,
                directory: $0.directory
            )
        })
    }
}

/// How big the tiles are drawn, which depends on how many there are.
///
/// A glyph on every tile reads well for a Downloads folder of a hundred or two;
/// a folder of thousands would be a wall of scrolling, so past that the tiles
/// shrink to marks, like a waffle chart, and the field stays an overview.
struct BeforeAfterTileMetrics: Equatable, Sendable {
    let size: CGFloat
    let spacing: CGFloat
    let showsGlyph: Bool

    /// The Now pane's share of the width the two panes split: about 330 points
    /// in a window of the size the layout was designed at, and more in a
    /// bigger one, so a bigger window shows more of the folder and not only a
    /// wider tree.
    static let paneShare: CGFloat = 0.43
    /// The narrowest the Now pane gets.
    static let minimumPaneWidth: CGFloat = 300
    /// The field's inset from its rounded ground.
    static let inset: CGFloat = 12

    /// The width of the Now pane, which the tiles are laid out in, out of the
    /// `width` the two panes split.
    static func paneWidth(splitting width: CGFloat) -> CGFloat {
        max(minimumPaneWidth, (width * paneShare).rounded())
    }

    init(count: Int) {
        switch count {
        case ..<241:
            size = 18; spacing = 4; showsGlyph = true
        case ..<801:
            size = 11; spacing = 3; showsGlyph = false
        default:
            size = 7; spacing = 2; showsGlyph = false
        }
    }

    /// Columns that fit across `width`.
    func columns(in width: CGFloat) -> Int {
        max(1, Int((width + spacing) / (size + spacing)))
    }

    /// The height the tiles need, unscrolled, laid out across `width`.
    func contentHeight(for count: Int, in width: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        let rows = (count + columns(in: width) - 1) / columns(in: width)
        return CGFloat(rows) * size + CGFloat(rows - 1) * spacing
    }
}
