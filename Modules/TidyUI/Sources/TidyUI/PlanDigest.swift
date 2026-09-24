internal import Foundation
public import TidyApplication
public import TidyDomain

/// The facts about a plan that every layout of the window reads, worked out
/// once and tested here rather than re-derived in each layout's views.
///
/// "Needs a look" is the idea the layouts share: a file where the app made a
/// choice the user may want to change, or that will not simply move — a name
/// clash, a download, a suggestion, a file left unticked. Everything else in a
/// group can be folded away without hiding a decision.
public struct PlanDigest: Sendable {
    /// Why a file wants the user's eye.
    public enum Attention: Hashable, Sendable, CaseIterable {
        case nameClash
        case download
        case suggestion
        case unticked
    }

    /// What becomes of a file the scan saw.
    public enum Fate: Hashable, Sendable {
        case moves
        case needsALook
        case stays
    }

    public let plan: TidyPlan
    private let suggestionsByPath: [String: CategorySuggestion]

    public init(plan: TidyPlan, suggestions: [CategorySuggestion] = []) {
        self.plan = plan
        self.suggestionsByPath = Dictionary(
            suggestions.map { ($0.relativePath, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    // MARK: Counts

    public var movingCount: Int { plan.movingCount }

    /// Every file the scan saw that will not move: unsorted, skipped, unticked,
    /// or a clash resolved as skip.
    public var stayingCount: Int { plan.candidateCount - plan.movingCount }

    public var folderCount: Int { plan.destinationFolderCount }

    // MARK: Needs a look

    /// Every reason an entry wants a look, most pressing first.
    public func attention(for entry: PlanEntry) -> [Attention] {
        var reasons: [Attention] = []
        if entry.conflict != nil { reasons.append(.nameClash) }
        if entry.candidate.cloudStatus != .local { reasons.append(.download) }
        if suggestionsByPath[entry.id] != nil { reasons.append(.suggestion) }
        if !entry.isSelected { reasons.append(.unticked) }
        return reasons
    }

    public func needsALook(_ entry: PlanEntry) -> Bool {
        !attention(for: entry).isEmpty
    }

    public func suggestion(for entry: PlanEntry) -> CategorySuggestion? {
        suggestionsByPath[entry.id]
    }

    /// The entries of one group that need a look. The rest of the group can be
    /// folded behind a count without hiding a decision.
    public func entriesNeedingALook(in group: PlanGroup) -> [PlanEntry] {
        group.entries.filter(needsALook)
    }

    /// Every entry needing a look, under its most pressing reason. A file with
    /// two reasons appears once, so the counts add up to the files.
    public var entriesNeedingALook: [(attention: Attention, entries: [PlanEntry])] {
        let entries = plan.allEntries
        return Attention.allCases.compactMap { reason in
            let matching = entries.filter { attention(for: $0).first == reason }
            return matching.isEmpty ? nil : (reason, matching)
        }
    }

    public var needsALookCount: Int {
        plan.allEntries.filter(needsALook).count
    }

    // MARK: Every file

    public func fate(of candidate: FileCandidate) -> Fate {
        guard let entry = plan.allEntries.first(where: { $0.id == candidate.id }) else {
            return .stays
        }
        if needsALook(entry) { return .needsALook }
        return plan.movingEntries.contains { $0.id == entry.id } ? .moves : .stays
    }

    /// Every file the scan saw, in the order the Finder lists them by name —
    /// the folder as the user knows it, before anything moves.
    public var candidatesByName: [FileCandidate] {
        plan.allCandidates.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

/// A folder a finished tidy filed into, and how many files arrived there.
///
/// Worked out from the plan that ran less the files that failed, so the receipt
/// can say where things went rather than only how many moved.
public struct TidiedFolder: Hashable, Sendable, Identifiable {
    public let title: String
    /// Where it is, relative to the folder tidied into.
    public let directory: String
    public let count: Int
    /// The folders a dated rule spread its files across, when it did.
    public let subfolders: [TidiedFolder]

    public var id: String { directory }

    public init(title: String, directory: String, count: Int, subfolders: [TidiedFolder] = []) {
        self.title = title
        self.directory = directory
        self.count = count
        self.subfolders = subfolders
    }

    public static func list(plan: TidyPlan, failures: [MoveFailure]) -> [TidiedFolder] {
        let failed = Set(failures.map(\.operation.sourceRelativePath))
        return plan.groups.compactMap { group in
            let moved = group.movingEntries.filter { !failed.contains($0.id) }
            guard !moved.isEmpty else { return nil }

            var order: [String] = []
            var counts: [String: Int] = [:]
            for entry in moved {
                let directory = entry.destinationDirectory
                if counts[directory] == nil { order.append(directory) }
                counts[directory, default: 0] += 1
            }
            guard order.count > 1 else {
                return TidiedFolder(title: group.title, directory: order[0], count: moved.count)
            }

            // A dated rule: one folder per period, usually under one parent.
            let parents = Set(order.map(RelativePath.parent(of:)))
            let parent = parents.count == 1 ? parents.first ?? "" : ""
            let subfolders = order.map { directory in
                TidiedFolder(
                    title: parent.isEmpty ? directory : RelativePath.lastComponent(of: directory),
                    directory: directory,
                    count: counts[directory] ?? 0
                )
            }
            return TidiedFolder(
                title: group.title,
                directory: parent,
                count: moved.count,
                subfolders: subfolders
            )
        }
    }
}

/// Which rule took a file, for a group several rules filed into — and nothing
/// for one a single rule filled, whose heading already says so.
func ruleHelp(_ entry: PlanEntry, in group: PlanGroup) -> String {
    group.ruleName(of: entry).map { localised("Taken by the rule “\($0)”") } ?? ""
}
