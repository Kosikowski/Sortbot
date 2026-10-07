internal import Foundation
internal import TidyDomain

/// A run of rows folded behind "and N more — Show All".
enum BeforeAfterFold: Hashable, Sendable {
    case group(RuleID)
    /// A dated folder within a group, by its directory.
    case period(String)
    case unsorted
    case skipped

    var key: String {
        switch self {
        case let .group(id): "group:\(id.rawValue)"
        case let .period(directory): "period:\(directory)"
        case .unsorted: "unsorted"
        case .skipped: "skipped"
        }
    }
}

/// What the tree has folded and unfolded that the view model does not keep.
///
/// A group's own fold is the view model's, so it survives a re-plan and is
/// shared with every other layout. "Show All" and the dated folders are this
/// layout's alone.
struct BeforeAfterFolding: Equatable, Sendable {
    var showsAll: Set<BeforeAfterFold> = []
    /// Dated folders the user has opened or closed. One the user has not
    /// touched is open when something in it wants a look, closed otherwise.
    var periods: [String: Bool] = [:]
    /// Files the user has ticked or unticked here. A folded run keeps them in
    /// view, so a row ticked back to ordinary does not fold away from under
    /// the click — the Ledger's rule, and the Workbench queue's.
    var touched: Set<PlanEntry.ID> = []
    /// The file a click on its tile in the Now pane went to, kept in view by
    /// every fold so the row it was taken to is there. One at a time: each
    /// click lets the last one fold away again.
    var revealed: String?
}

/// Where a file of the Now pane is in the tree, and what has to open for its
/// row to be drawn.
struct BeforeAfterReveal: Hashable, Sendable {
    /// The row's id in the tree.
    let rowID: String
    /// The group to unfold, for a file the plan moves.
    let groupID: RuleID?
    /// The dated folder to open, for a file a dated rule files.
    let period: String?
    /// Whether the row can be picked for a rule: a skipped file's cannot.
    let isPickable: Bool
}

/// The After pane's tree, flattened into the rows it draws: the folder the
/// plan will become, as Finder will show it, then what stays behind.
enum BeforeAfterTreeRow: Identifiable, Hashable, Sendable {
    case folder(Folder)
    case period(Period)
    case file(File)
    case more(fold: BeforeAfterFold, hidden: Int, total: Int, depth: Int)
    case fewer(fold: BeforeAfterFold, depth: Int)
    case staysHeader
    case unsorted(count: Int)
    case unsortedFile(FileCandidate)
    case unticked(count: Int, names: [String])
    case skipped(count: Int)
    case skippedFile(SkippedEntry)

    /// A destination folder: one group of the plan.
    struct Folder: Hashable, Sendable {
        let groupID: RuleID
        /// The folder's name as Finder will show it.
        let name: String
        /// The rule's own name, when it is not the folder's — a built-in
        /// category is named in the user's language, its folder is not.
        let ruleTitle: String?
        let total: Int
        let moving: Int
        let allSelected: Bool
        let anySelected: Bool
        let isExpanded: Bool
        let needsALookCount: Int
    }

    /// One of the folders a dated rule spreads its files across.
    struct Period: Hashable, Sendable {
        let groupID: RuleID
        let directory: String
        let name: String
        let total: Int
        let moving: Int
        let isExpanded: Bool
        let needsALookCount: Int
    }

    struct File: Hashable, Sendable {
        let entry: PlanEntry
        let depth: Int

        var moves: Bool { PlanDigest.moves(entry) }

        /// What Finder will show once the tidy has run: the name the file
        /// lands under, or the one it keeps when it is not going anywhere.
        var displayName: String {
            moves ? entry.resolvedName : entry.candidate.name
        }

        /// The second line, when the name on the first is not the whole story.
        var note: BeforeAfterFileNote? {
            guard moves else { return nil }
            if entry.conflict != nil, entry.resolution == .replace { return .replaces }
            guard entry.wasRenamed else { return nil }
            if entry.conflict != nil {
                return .nameTaken(
                    original: entry.candidate.name,
                    folder: RelativePath.lastComponent(of: entry.destinationDirectory)
                )
            }
            return .was(entry.candidate.name)
        }
    }

    var id: String {
        switch self {
        case let .folder(folder): "folder:\(folder.groupID.rawValue)"
        case let .period(period): "period:\(period.groupID.rawValue)/\(period.directory)"
        case let .file(file): "file:\(file.entry.id)"
        case let .more(fold, _, _, _): "more:\(fold.key)"
        case let .fewer(fold, _): "fewer:\(fold.key)"
        case .staysHeader: "stays"
        case .unsorted: "unsorted"
        case let .unsortedFile(candidate): "unsorted:\(candidate.id)"
        case .unticked: "unticked"
        case .skipped: "skipped"
        case let .skippedFile(skipped): "skipped:\(skipped.id)"
        }
    }
}

/// Why a file's row has a second line.
enum BeforeAfterFileNote: Hashable, Sendable {
    /// A rule renamed it.
    case was(String)
    /// Its name was taken where it is going, so it lands numbered.
    case nameTaken(original: String, folder: String)
    /// It will replace the file already there.
    case replaces
}

enum BeforeAfterTree {
    /// The files the rows show that can be picked, in their order.
    static func pickableFiles(in rows: [BeforeAfterTreeRow]) -> [String] {
        rows.compactMap { row in
            switch row {
            case let .file(file): file.entry.id
            case let .unsortedFile(candidate): candidate.relativePath
            default: nil
            }
        }
    }

    /// Where a file the Now pane shows is drawn in the tree, and what has to
    /// open for it to be — or nil for a path the plan does not hold.
    ///
    /// The fold that would hide it among the ordinary files is not named
    /// here: `BeforeAfterFolding.revealed` keeps it out of every fold.
    static func reveal(_ path: String, in plan: TidyPlan) -> BeforeAfterReveal? {
        for group in plan.groups {
            guard let entry = group.entries.first(where: { $0.id == path }) else { continue }
            let isDated = !folderLayout(of: group).periods.isEmpty
            return BeforeAfterReveal(
                rowID: BeforeAfterTreeRow.file(.init(entry: entry, depth: 0)).id,
                groupID: group.id,
                period: isDated ? entry.destinationDirectory : nil,
                isPickable: true
            )
        }
        if let candidate = plan.unsorted.first(where: { $0.id == path }) {
            return BeforeAfterReveal(
                rowID: BeforeAfterTreeRow.unsortedFile(candidate).id,
                groupID: nil,
                period: nil,
                isPickable: true
            )
        }
        if let skipped = plan.skipped.first(where: { $0.id == path }) {
            return BeforeAfterReveal(
                rowID: BeforeAfterTreeRow.skippedFile(skipped).id,
                groupID: nil,
                period: nil,
                isPickable: false
            )
        }
        return nil
    }

    /// How many rows a folded run still shows, so a folder is never reduced to
    /// a count alone.
    static let minimumShown = 3
    /// A run this much longer than what is shown is shown whole: "and 1 more"
    /// costs the same line as the file it hides.
    static let foldTolerance = 2

    /// The rows the tree draws.
    ///
    /// - Parameters:
    ///   - isExpanded: whether a group is open, which the view model keeps.
    ///   - suggestedPaths: the files with a suggestion on offer, so an unsorted
    ///     file with one is never folded away.
    static func rows(
        digest: PlanDigest,
        isExpanded: (RuleID) -> Bool,
        folding: BeforeAfterFolding,
        suggestedPaths: Set<String> = []
    ) -> [BeforeAfterTreeRow] {
        var rows: [BeforeAfterTreeRow] = []
        for group in digest.plan.groups {
            rows += groupRows(
                group,
                digest: digest,
                isExpanded: isExpanded(group.id),
                folding: folding
            )
        }
        rows += staysRows(digest.plan, folding: folding, suggestedPaths: suggestedPaths)
        return rows
    }

    // MARK: Destination folders

    private static func groupRows(
        _ group: PlanGroup,
        digest: PlanDigest,
        isExpanded: Bool,
        folding: BeforeAfterFolding
    ) -> [BeforeAfterTreeRow] {
        let layout = folderLayout(of: group)
        let needsALook = Set(digest.entriesNeedingALook(in: group).map(\.id))
        // What a folded run keeps in view: what needs a look, what the user
        // has just changed, and the file a tile was clicked for. Only the
        // first is counted on the badge.
        let isNotable = { (entry: PlanEntry) in
            needsALook.contains(entry.id) || folding.touched.contains(entry.id)
                || folding.revealed == entry.id
        }
        var rows: [BeforeAfterTreeRow] = [.folder(.init(
            groupID: group.id,
            name: layout.name,
            ruleTitle: layout.name == group.title ? nil : group.title,
            total: group.entries.count,
            moving: group.movingEntries.count,
            allSelected: group.entries.allSatisfy(\.isSelected),
            anySelected: group.entries.contains(where: \.isSelected),
            isExpanded: isExpanded,
            needsALookCount: needsALook.count
        ))]
        guard isExpanded else { return rows }

        guard !layout.periods.isEmpty else {
            rows += folded(group.entries, as: .group(group.id), depth: 1, folding: folding, isNotable: isNotable) {
                .file(.init(entry: $0, depth: 1))
            }
            return rows
        }
        for period in layout.periods {
            let periodNeedsALook = period.entries.filter { needsALook.contains($0.id) }.count
            // Open by itself while something in it wants a look, or the user
            // has just changed a file in it: ticking the one file that kept
            // it open would otherwise fold the period away under the click.
            let isOpen = folding.periods[period.directory]
                ?? (periodNeedsALook > 0 || period.entries.contains { folding.touched.contains($0.id) })
            rows.append(.period(.init(
                groupID: group.id,
                directory: period.directory,
                name: period.name,
                total: period.entries.count,
                moving: period.entries.filter(PlanDigest.moves).count,
                isExpanded: isOpen,
                needsALookCount: periodNeedsALook
            )))
            guard isOpen else { continue }
            rows += folded(
                period.entries,
                as: .period(period.directory),
                depth: 2,
                folding: folding,
                isNotable: isNotable
            ) {
                .file(.init(entry: $0, depth: 2))
            }
        }
        return rows
    }

    /// A run of rows with the fold-the-ordinary rule applied, and the control
    /// that unfolds it — or folds it again, where folding would hide anything.
    private static func folded<Item>(
        _ items: [Item],
        as fold: BeforeAfterFold,
        depth: Int,
        folding: BeforeAfterFolding,
        isNotable: (Item) -> Bool,
        row: (Item) -> BeforeAfterTreeRow
    ) -> [BeforeAfterTreeRow] {
        let showsAll = folding.showsAll.contains(fold)
        let whenFolded = self.fold(items, showsAll: false, isNotable: isNotable)
        let shown = showsAll ? items : whenFolded.shown
        var rows = shown.map(row)
        if !showsAll, whenFolded.hidden > 0 {
            rows.append(
                .more(fold: fold, hidden: whenFolded.hidden, total: items.count, depth: depth)
            )
        } else if showsAll, whenFolded.hidden > 0 {
            rows.append(.fewer(fold: fold, depth: depth))
        }
        return rows
    }

    /// The fold-the-ordinary rule: everything notable, then enough of the rest
    /// to show a few, and a count for what is left — unless what is left is
    /// hardly more than the line that would count it.
    static func fold<Item>(
        _ items: [Item],
        showsAll: Bool,
        isNotable: (Item) -> Bool
    ) -> (shown: [Item], hidden: Int) {
        guard !showsAll else { return (items, 0) }
        let notableCount = items.filter(isNotable).count
        var ordinaryRoom = max(0, minimumShown - notableCount)
        var shown: [Item] = []
        for item in items {
            if isNotable(item) {
                shown.append(item)
            } else if ordinaryRoom > 0 {
                shown.append(item)
                ordinaryRoom -= 1
            }
        }
        let hidden = items.count - shown.count
        return hidden > foldTolerance ? (shown, hidden) : (items, 0)
    }

    /// The name a group's folder goes by, and the dated folders inside it.
    static func folderLayout(of group: PlanGroup) -> BeforeAfterFolderLayout {
        let directories = group.destinationDirectories
        guard directories.count > 1 else {
            return BeforeAfterFolderLayout(name: directories.first ?? group.title, periods: [])
        }
        var byDirectory: [String: [PlanEntry]] = [:]
        for entry in group.entries {
            byDirectory[entry.destinationDirectory, default: []].append(entry)
        }
        // A dated rule files under one parent, one folder per period. Without
        // a shared parent the folders are named in full, under the rule's name.
        let parents = Set(directories.map(RelativePath.parent(of:)))
        let parent = parents.count == 1 ? parents.first ?? "" : ""
        let periods = directories.map { directory in
            BeforeAfterFolderLayout.Period(
                directory: directory,
                name: parent.isEmpty ? directory : RelativePath.lastComponent(of: directory),
                entries: byDirectory[directory] ?? []
            )
        }
        return BeforeAfterFolderLayout(
            name: parent.isEmpty ? group.title : parent,
            periods: periods
        )
    }

    /// A tidied folder's name on disk: its directory, or the rule's name for a
    /// dated rule whose folders share no parent — the same names the plan's
    /// tree gave them.
    static func folderName(of folder: TidiedFolder) -> String {
        folder.directory.isEmpty ? folder.title : folder.directory
    }

    // MARK: What stays

    private static func staysRows(
        _ plan: TidyPlan,
        folding: BeforeAfterFolding,
        suggestedPaths: Set<String>
    ) -> [BeforeAfterTreeRow] {
        let unticked = plan.allEntries.filter { !$0.isSelected }
        guard !plan.unsorted.isEmpty || !plan.skipped.isEmpty || !unticked.isEmpty else {
            return []
        }
        var rows: [BeforeAfterTreeRow] = [.staysHeader]
        if !plan.unsorted.isEmpty {
            rows.append(.unsorted(count: plan.unsorted.count))
            rows += folded(plan.unsorted, as: .unsorted, depth: 1, folding: folding) {
                suggestedPaths.contains($0.id) || folding.revealed == $0.id
            } row: {
                .unsortedFile($0)
            }
        }
        if !unticked.isEmpty {
            rows.append(.unticked(
                count: unticked.count,
                names: unticked.prefix(minimumShown).map(\.candidate.name)
            ))
        }
        if !plan.skipped.isEmpty {
            rows.append(.skipped(count: plan.skipped.count))
            rows += folded(plan.skipped, as: .skipped, depth: 1, folding: folding) {
                folding.revealed == $0.id
            } row: {
                .skippedFile($0)
            }
        }
        return rows
    }
}

/// Where a group's files land, as folders.
struct BeforeAfterFolderLayout {
    struct Period {
        let directory: String
        let name: String
        let entries: [PlanEntry]
    }

    /// The group's folder as Finder names it.
    let name: String
    /// The dated folders inside it; empty when every file lands in one.
    let periods: [Period]
}
