internal import Foundation
internal import TidyApplication
internal import TidyDomain

/// What the Workbench sidebar can select while a plan is on screen.
enum WorkbenchSelection: Hashable {
    case needsALook
    case group(RuleID)
    case unsorted
    case skipped
}

/// A plan as the Workbench sidebar reads it: the review queue, every folder the
/// files will move into, and what stays where it is.
///
/// Worked out here rather than in the views so the rules about what is selected
/// — which the user never sees stated, only feels when they are wrong — can be
/// tested.
struct WorkbenchOutline {
    struct Destination: Identifiable, Hashable {
        let id: RuleID
        let title: String
        let symbol: String
        let moving: Int
        let total: Int

        /// "16", or "47 of 48" once something in it will not move.
        var countText: String {
            WorkbenchOutline.countText(moving: moving, total: total)
        }
    }

    let destinations: [Destination]
    let needsALookCount: Int
    let unsortedCount: Int
    let skippedCount: Int

    init(digest: PlanDigest) {
        destinations = digest.plan.groups.map { group in
            Destination(
                id: group.id,
                title: group.title,
                symbol: WorkbenchSymbol.symbol(for: group),
                moving: group.movingEntries.count,
                total: group.entries.count
            )
        }
        needsALookCount = digest.needsALookCount
        unsortedCount = digest.plan.unsorted.count
        skippedCount = digest.plan.skipped.count
    }

    /// Where a freshly opened plan starts: on the queue when there is anything
    /// in it, because those are the files where the app chose for the user,
    /// and otherwise on the first folder.
    var defaultSelection: WorkbenchSelection {
        if needsALookCount > 0 { return .needsALook }
        if let first = destinations.first { return .group(first.id) }
        if unsortedCount > 0 { return .unsorted }
        if skippedCount > 0 { return .skipped }
        return .needsALook
    }

    /// The selection to show: the one the user made, while it still names
    /// something in the plan.
    ///
    /// A re-plan can take a folder away — accepting a suggestion for the only
    /// file in it, say — and a detail left pointing at nothing would be a blank
    /// pane with no way to tell why.
    func resolve(_ selection: WorkbenchSelection?) -> WorkbenchSelection {
        switch selection {
        case .needsALook:
            return .needsALook
        case let .group(id) where destinations.contains { $0.id == id }:
            return .group(id)
        case .unsorted where unsortedCount > 0:
            return .unsorted
        case .skipped where skippedCount > 0:
            return .skipped
        default:
            return defaultSelection
        }
    }

    static func countText(moving: Int, total: Int) -> String {
        moving == total ? total.formatted() : localised("\(moving) of \(total)")
    }
}

/// The symbol a destination folder is drawn with in the sidebar.
enum WorkbenchSymbol {
    /// By rule, for the rules whose files are known in advance. The rest are
    /// drawn as whatever most of their files are, which is what the user
    /// recognises them by.
    private static let symbolsByRule: [String: String] = [
        "builtin.screenshots": "camera.viewfinder",
        "example.dated-screenshots": "camera.viewfinder",
        "builtin.design": "paintbrush",
        "builtin.images": "photo",
        "builtin.videos": "film",
        "builtin.audio": "waveform",
        "builtin.pdfs": "doc.richtext",
        "builtin.ebooks": "book",
        "builtin.fonts": "textformat",
        "builtin.models3d": "cube",
        "builtin.installers": "shippingbox",
        "builtin.applications": "app",
        "builtin.spreadsheets": "tablecells",
        "builtin.presentations": "rectangle.on.rectangle",
        "builtin.code": "chevron.left.forwardslash.chevron.right",
        "builtin.documents": "doc.text",
        "builtin.archives": "archivebox",
        "builtin.desktoparchive": "calendar"
    ]

    static func symbol(for group: PlanGroup) -> String {
        if let known = symbolsByRule[group.ruleID.rawValue] { return known }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for entry in group.entries {
            let symbol = FileIcon.symbol(for: entry.candidate)
            if counts[symbol] == nil { order.append(symbol) }
            counts[symbol, default: 0] += 1
        }
        // Ties go to the first seen, so the symbol does not change between two
        // renders of the same plan.
        return order.max { counts[$0, default: 0] < counts[$1, default: 0] } ?? "folder"
    }
}

/// One file and where it ends up, for the tables that list moves.
struct WorkbenchMove: Identifiable, Hashable {
    let id: String
    let candidate: FileCandidate
    /// The folder it lands in, and its new name when it gets one.
    let nowIn: String

    var name: String { candidate.name }

    /// The moves a plan makes, less the ones that failed.
    ///
    /// - Parameter destination: the folder the plan filed into when it was not
    ///   the tidied one, named so the paths read from somewhere the user knows.
    static func moves(
        in plan: TidyPlan,
        failures: [MoveFailure] = [],
        destination: String? = nil
    ) -> [WorkbenchMove] {
        let failed = Set(failures.map(\.operation.sourceRelativePath))
        return plan.movingEntries
            .filter { !failed.contains($0.id) }
            .map { entry in
                // The folder alone for a file that keeps its name, which is
                // most of them; the whole path once the name is not its own.
                let landing = entry.wasRenamed
                    ? entry.destinationRelativePath
                    : entry.destinationDirectory
                return WorkbenchMove(
                    id: entry.id,
                    candidate: entry.candidate,
                    nowIn: RelativePath.joining(destination ?? "", landing)
                )
            }
    }
}

/// What the Workbench says about a file the plan made a choice for.
enum WorkbenchNote {
    /// Where a file with a name clash is going, when it is going anywhere.
    static func clashLanding(for entry: PlanEntry, destination: String?) -> String? {
        guard entry.resolution != .skip else { return nil }
        return RelativePath.joining(destination ?? "", entry.destinationRelativePath)
    }

    /// The directory a group files into, from where the user stands.
    static func directory(_ directory: String, destination: String?) -> String {
        RelativePath.joining(destination ?? "", directory)
    }

    /// The folder a dated rule's folders all sit in, when they share one.
    static func sharedParent(of group: PlanGroup) -> String? {
        let parents = Set(group.destinationDirectories.map(RelativePath.parent(of:)))
        guard parents.count == 1, let parent = parents.first, !parent.isEmpty else { return nil }
        return parent
    }

    /// Where a file lands, when its folder's heading does not already say so.
    ///
    /// The classic preview's answer, fitted to a table column: a dated rule's
    /// heading names the folder its period folders share, so the column
    /// starts from there — "2026-09/2026-09-22 Screenshot.png" rather than the
    /// whole path, which a column that narrow would cut in half.
    static func landing(for entry: PlanEntry, in group: PlanGroup) -> String? {
        guard let destination = PreviewView.destinationToShow(for: entry, in: group) else {
            return nil
        }
        guard group.destinationDirectory == nil, let parent = sharedParent(of: group),
              destination.hasPrefix(parent + "/")
        else { return destination }
        return String(destination.dropFirst(parent.count + 1))
    }
}

/// One reason in the review queue, with the files that want a look for it.
struct WorkbenchQueueSection: Identifiable {
    let attention: PlanDigest.Attention
    let entries: [PlanEntry]

    var id: PlanDigest.Attention { attention }

    static func sections(of digest: PlanDigest) -> [WorkbenchQueueSection] {
        digest.entriesNeedingALook.map {
            WorkbenchQueueSection(attention: $0.attention, entries: $0.entries)
        }
    }
}
