internal import Foundation
public import TidyApplication
public import TidyDomain

/// The facts about a plan that every layout of the window reads, worked out
/// once and tested here rather than re-derived in each layout's views.
///
/// "Needs a look" is the idea the layouts share: a file where the app made a
/// choice the user may want to change, or that will not simply move — a name
/// clash, a download, a suggestion, a file left unticked in a group that is
/// otherwise moving. Everything else in a group can be folded away without
/// hiding a decision.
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
    /// The files of every group switched off as a whole.
    private let switchedOff: Set<PlanEntry.ID>

    public init(plan: TidyPlan, suggestions: [CategorySuggestion] = []) {
        self.plan = plan
        self.suggestionsByPath = Dictionary(
            suggestions.map { ($0.relativePath, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        // Worked out once, so asking about one file stays one look-up however
        // big its group, rather than a walk of the group for every file.
        self.switchedOff = Set(
            plan.groups.lazy.filter(Self.isSwitchedOff).flatMap { $0.entries.lazy.map(\.id) }
        )
    }

    /// True when every file in a group is unticked: the group switched off as
    /// a whole, which is one decision, and its own checkbox already shows it.
    ///
    /// All of them, not most: the line is where the group's checkbox turns
    /// from clear to mixed. So ticking one file back into a switched-off
    /// group lists the rest as unticked, as the mixed box says they are, and
    /// unticking the last one clears them from every queue at once.
    public static func isSwitchedOff(_ group: PlanGroup) -> Bool {
        !group.entries.isEmpty && !group.entries.contains(where: \.isSelected)
    }

    /// The rule `TidyPlan.movingEntries` applies, for one entry: ticked, and
    /// not settled as a skip.
    public static func moves(_ entry: PlanEntry) -> Bool {
        entry.isSelected && entry.resolution != .skip
    }

    // MARK: Counts

    public var movingCount: Int { plan.movingCount }

    /// Every file the scan saw that will not move: unsorted, skipped, unticked,
    /// or a clash resolved as skip.
    public var stayingCount: Int { plan.candidateCount - plan.movingCount }

    public var folderCount: Int { plan.destinationFolderCount }

    // MARK: Needs a look

    /// Every reason an entry wants a look, most pressing first.
    ///
    /// A file in a group switched off as a whole is not unticked on its own
    /// account. Counted file by file, unticking a 2,000-file group put a badge
    /// of 2,000 on the Workbench's queue and 2,000 rows in it, and unfolded
    /// every one of them in Before & After, each saying what the group's
    /// checkbox already said. Its other reasons still count: a clash in it is
    /// still a clash, waiting for the group to be ticked again.
    public func attention(for entry: PlanEntry) -> [Attention] {
        var reasons: [Attention] = []
        if entry.conflict != nil { reasons.append(.nameClash) }
        if entry.candidate.cloudStatus != .local { reasons.append(.download) }
        if suggestionsByPath[entry.id] != nil { reasons.append(.suggestion) }
        if !entry.isSelected, !switchedOff.contains(entry.id) { reasons.append(.unticked) }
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
        entriesNeedingALook(keeping: [:])
    }

    /// The same, with files the user has just changed kept under the reason
    /// they were listed for, whether or not they still need a look — so a row
    /// does not vanish from under the click that made it ordinary again.
    func entriesNeedingALook(
        keeping kept: [PlanEntry.ID: Attention]
    ) -> [(attention: Attention, entries: [PlanEntry])] {
        var byReason: [Attention: [PlanEntry]] = [:]
        for entry in plan.allEntries {
            guard let reason = attention(for: entry).first ?? kept[entry.id] else { continue }
            byReason[reason, default: []].append(entry)
        }
        return Attention.allCases.compactMap { reason in
            byReason[reason].map { (reason, $0) }
        }
    }

    public var needsALookCount: Int {
        plan.allEntries.filter(needsALook).count
    }

    // MARK: Every file

    /// What becomes of a file, from its entry in the plan — nil for a file no
    /// group took, which stays where it is.
    ///
    /// Given the entry rather than the file, so the answer is one look rather
    /// than a search of the plan: Before & After asks it for every tile.
    public func fate(of entry: PlanEntry?) -> Fate {
        guard let entry else { return .stays }
        if needsALook(entry) { return .needsALook }
        return Self.moves(entry) ? .moves : .stays
    }

    /// Every file the scan saw, in the order the Finder lists them by name —
    /// the folder as the user knows it, before anything moves.
    public var candidatesByName: [FileCandidate] {
        let candidates = plan.allCandidates
        return Self.finderOrder(of: candidates).map { candidates[$0] }
    }

    /// The positions of `candidates` in the order the Finder lists them by
    /// name: kept apart from the files themselves, so an order worked out
    /// once can be laid over the same files as a later plan has them.
    static func finderOrder(of candidates: [FileCandidate]) -> [Int] {
        candidates.indices.sorted {
            candidates[$0].name.localizedStandardCompare(candidates[$1].name) == .orderedAscending
        }
    }
}

/// A folder a finished tidy filed into, and how many files arrived there.
///
/// Worked out from the plan that ran less the files that failed, so the receipt
/// can say where things went rather than only how many moved.
public struct TidiedFolder: Hashable, Sendable, Identifiable {
    /// The group a folder holds the files of, and which of its dated folders
    /// it is, when it is one.
    ///
    /// Not the directory, which is what it was: a dated rule's "Screenshots"
    /// and a plain rule filing into "Screenshots" shared one, and two dated
    /// groups at the top of the folder both had "" — and a `ForEach` over two
    /// rows with one identity draws whichever it likes.
    public struct ID: Hashable, Sendable {
        public let groupID: RuleID
        /// A dated folder's directory, or nil for the group's own folder.
        public let period: String?
    }

    public let id: ID
    public let title: String
    /// Where it is, relative to the folder tidied into.
    public let directory: String
    public let count: Int
    /// The folders a dated rule spread its files across, when it did.
    public let subfolders: [TidiedFolder]

    /// The group whose files arrived here.
    public var groupID: RuleID { id.groupID }

    /// A group's folder.
    public init(
        groupID: RuleID,
        title: String,
        directory: String,
        count: Int,
        subfolders: [TidiedFolder] = []
    ) {
        self.init(
            id: ID(groupID: groupID, period: nil),
            title: title,
            directory: directory,
            count: count,
            subfolders: subfolders
        )
    }

    private init(id: ID, title: String, directory: String, count: Int, subfolders: [TidiedFolder]) {
        self.id = id
        self.title = title
        self.directory = directory
        self.count = count
        self.subfolders = subfolders
    }

    /// One of the folders a dated rule spread a group's files across.
    static func period(of groupID: RuleID, title: String, directory: String, count: Int) -> TidiedFolder {
        TidiedFolder(
            id: ID(groupID: groupID, period: directory),
            title: title,
            directory: directory,
            count: count,
            subfolders: []
        )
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
                return TidiedFolder(
                    groupID: group.id,
                    title: group.title,
                    directory: order[0],
                    count: moved.count
                )
            }

            // A dated rule: one folder per period, usually under one parent.
            let parents = Set(order.map(RelativePath.parent(of:)))
            let parent = parents.count == 1 ? parents.first ?? "" : ""
            let subfolders = order.map { directory in
                TidiedFolder.period(
                    of: group.id,
                    title: parent.isEmpty ? directory : RelativePath.lastComponent(of: directory),
                    directory: directory,
                    count: counts[directory] ?? 0
                )
            }
            return TidiedFolder(
                groupID: group.id,
                title: group.title,
                directory: parent,
                count: moved.count,
                subfolders: subfolders
            )
        }
    }
}

/// The glyph a group of the plan is drawn with, in every layout.
///
/// One table, keyed by the rules' own ids. There were two — the Ledger's by
/// id, the Workbench's by hand-typed strings — and they had already drifted:
/// the same category was a palette in one layout and a brush in the other.
enum GroupSymbol {
    /// The built-in categories, as spec 04 §3.4 lists them, and the example
    /// rules whose files are known in advance.
    private static let categories: [RuleID: String] = [
        KindRules.screenshots.id: "camera.viewfinder",
        ExampleRules.datedScreenshots.id: "camera.viewfinder",
        KindRules.design.id: "paintpalette",
        KindRules.images.id: "photo",
        KindRules.videos.id: "film",
        KindRules.audio.id: "waveform",
        KindRules.pdfs.id: "doc.richtext",
        KindRules.ebooks.id: "book.closed",
        KindRules.fonts.id: "textformat",
        KindRules.models3D.id: "cube",
        KindRules.installers.id: "shippingbox",
        KindRules.applications.id: "app",
        KindRules.spreadsheets.id: "tablecells",
        KindRules.presentations.id: "rectangle.on.rectangle.angled",
        KindRules.code.id: "chevron.left.forwardslash.chevron.right",
        KindRules.documents.id: "doc.text",
        KindRules.archives.id: "archivebox",
        KindRules.desktopArchive().id: "archivebox"
    ]

    /// A category's own glyph; for any other rule, whatever most of its files
    /// are, which is what the user recognises it by.
    static func symbol(for group: PlanGroup) -> String {
        if let known = categories[group.ruleID] { return known }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for entry in group.entries {
            let symbol = FileIcon.symbol(for: entry.candidate)
            if counts[symbol] == nil { order.append(symbol) }
            counts[symbol, default: 0] += 1
        }
        // Ties go to the first seen, so the glyph does not change between two
        // drawings of the same plan.
        return order.max { counts[$0, default: 0] < counts[$1, default: 0] } ?? "folder"
    }

    /// The glyph of the group a tidied folder holds the files of.
    static func symbol(for folder: TidiedFolder, in plan: TidyPlan?) -> String {
        plan?.groups.first { $0.id == folder.groupID }.map(symbol(for:)) ?? "folder"
    }
}

/// Which rule took a file, for a group several rules filed into — and nothing
/// for one a single rule filled, whose heading already says so.
func ruleHelp(_ entry: PlanEntry, in group: PlanGroup) -> String {
    group.ruleName(of: entry).map { localised("Taken by the rule “\($0)”") } ?? ""
}
