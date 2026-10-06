public import Foundation

/// Why a matched file will not be moved.
public enum SkipReason: String, Hashable, Sendable, Codable, CaseIterable {
    case excluded
    case dataless
    case alreadyInPlace
    /// The folder is watched and the file is still inside its grace period.
    case settling
    /// The folder is watched and the user put the file back after a tidy.
    case movedBack
}

/// What makes a destination name unavailable.
public enum ConflictKind: String, Hashable, Sendable, Codable {
    /// A file of that name already exists at the destination.
    case existingFile
    /// Two files in this same plan want the same destination name.
    case planCollision
}

public struct PlanEntry: Hashable, Sendable, Identifiable, Codable {
    public let candidate: FileCandidate
    public let ruleID: RuleID
    public let destinationDirectory: String
    /// The name the rule gives the file.
    public let intendedName: String
    /// The name *Keep Both* files it under: the intended name when nothing is in
    /// the way, otherwise a numbered one reserved for this entry at planning
    /// time.
    ///
    /// Reserved whatever the resolution, so switching a clash to Keep Both in
    /// the preview lands on a name no later entry in the plan can have taken.
    public let numberedName: String
    public let conflict: ConflictKind?
    public private(set) var resolution: ConflictResolution
    public var isSelected: Bool
    /// What the file already at the destination looked like when the plan was
    /// made, carried so *Replace* can refuse to replace anything else.
    public let replacing: FileFingerprint?

    public var id: String { candidate.relativePath }

    /// The name the file will carry, which depends on how its clash is resolved.
    public var resolvedName: String {
        resolution == .keepBoth ? numberedName : intendedName
    }

    public var destinationRelativePath: String {
        RelativePath.joining(destinationDirectory, resolvedName)
    }

    /// True when the conflict was resolved by renaming rather than by keeping
    /// the original name.
    public var wasRenamed: Bool {
        resolvedName != candidate.name
    }

    /// Replace is a promise about a file that was there before the tidy. Against
    /// another file in this same plan it would destroy one of the user's own
    /// files to make room for another.
    public var offersReplace: Bool {
        conflict == .existingFile
    }

    public init(
        candidate: FileCandidate,
        ruleID: RuleID,
        destinationDirectory: String,
        intendedName: String,
        numberedName: String? = nil,
        conflict: ConflictKind? = nil,
        resolution: ConflictResolution = .keepBoth,
        isSelected: Bool = true,
        replacing: FileFingerprint? = nil
    ) {
        self.candidate = candidate
        self.ruleID = ruleID
        self.destinationDirectory = destinationDirectory
        self.intendedName = intendedName
        self.numberedName = numberedName ?? intendedName
        self.conflict = conflict
        self.isSelected = isSelected
        self.replacing = replacing
        self.resolution = resolution == .replace && conflict != .existingFile
            ? .keepBoth
            : resolution
    }

    /// Changes how the clash is resolved. Replace is ignored where the entry
    /// does not offer it.
    public mutating func setResolution(_ resolution: ConflictResolution) {
        guard resolution != .replace || offersReplace else { return }
        self.resolution = resolution
    }
}

public struct SkippedEntry: Hashable, Sendable, Identifiable, Codable {
    public let candidate: FileCandidate
    public let reason: SkipReason
    /// When a settling file stops being held back. `nil` for every other
    /// reason, and for a settling file whose arrival time is unknown.
    public let settlesAt: Date?

    public var id: String { candidate.relativePath }

    public init(candidate: FileCandidate, reason: SkipReason, settlesAt: Date? = nil) {
        self.candidate = candidate
        self.reason = reason
        self.settlesAt = reason == .settling ? settlesAt : nil
    }

    /// The entry for a file a watched folder is holding back.
    public init(candidate: FileCandidate, hold: WatchHold) {
        switch hold {
        case .movedBack:
            self.init(candidate: candidate, reason: .movedBack)
        case let .settling(until):
            self.init(candidate: candidate, reason: .settling, settlesAt: until)
        }
    }
}

/// The files headed for one folder.
///
/// Grouped by where files go rather than by which rule sent them: several rules
/// can file into one folder, and the preview is about folders — two headings
/// both ending "→ PDFs/" read as two places when there is one.
public struct PlanGroup: Hashable, Sendable, Identifiable, Codable {
    /// The first rule, in resolution order, that files into this folder. It
    /// identifies the group and chooses its icon.
    public let ruleID: RuleID
    /// Every rule whose files are in this group, in resolution order.
    public private(set) var ruleIDs: [RuleID]
    /// The rules' names, as a list when there is more than one.
    public private(set) var title: String
    public var entries: [PlanEntry]
    private var ruleNames: [String]
    private var namesByRule: [RuleID: String]

    public var id: RuleID { ruleID }

    public var selectedEntries: [PlanEntry] {
        entries.filter(\.isSelected)
    }

    /// The entries in this group that will actually move.
    ///
    /// The same rule `TidyPlan.movingEntries` applies, for the same reason: an
    /// entry resolved as *skip* stays ticked so the user can see it was
    /// considered, and it is going nowhere.
    public var movingEntries: [PlanEntry] {
        entries.filter { $0.isSelected && $0.resolution != .skip }
    }

    /// Every distinct directory this group's entries are headed for, in the
    /// order they first appear.
    ///
    /// One for an ordinary rule. A dated rule spreads its files across a folder
    /// per period, which is the whole point of the style — so a group is not
    /// promised to have a single destination, and anything that shows one has
    /// to ask.
    public var destinationDirectories: [String] {
        var seen: Set<String> = []
        return entries
            .map(\.destinationDirectory)
            .filter { seen.insert($0).inserted }
    }

    /// The one directory every entry shares, or `nil` when they do not share
    /// one.
    ///
    /// Optional rather than "the first entry's", which is what it used to be: a
    /// heading built from that named one month for a group spanning several,
    /// and was wrong for every file that did not land in it. Optional makes the
    /// caller face the question rather than inherit a wrong answer.
    public var destinationDirectory: String? {
        let directories = destinationDirectories
        return directories.count == 1 ? directories[0] : nil
    }

    public init(ruleID: RuleID, title: String, entries: [PlanEntry]) {
        self.ruleID = ruleID
        self.ruleIDs = [ruleID]
        self.title = title
        self.ruleNames = [title]
        self.namesByRule = [ruleID: title]
        self.entries = entries
    }

    /// Every rule whose files are in this group, with its name, in resolution
    /// order — the ones the user can open to change what the group holds. An
    /// accepted suggestion's stand-in is not a rule anyone wrote, and is left
    /// out.
    public var rules: [(id: RuleID, name: String)] {
        ruleIDs
            .filter { !$0.rawValue.hasPrefix(TidyPlanner.suggestionIDPrefix) }
            .map { (id: $0, name: namesByRule[$0] ?? title) }
    }

    /// The rule that took this entry, named only where there is a choice to
    /// tell apart — in a group one rule filled, the heading already says it.
    public func ruleName(of entry: PlanEntry) -> String? {
        ruleIDs.count > 1 ? namesByRule[entry.ruleID] : nil
    }

    /// Takes in another rule's files for the same folder, after this group's
    /// own — the order they would be checked in.
    mutating func absorb(ruleID: RuleID, name: String, entries: [PlanEntry]) {
        ruleIDs.append(ruleID)
        namesByRule[ruleID] = name
        self.entries += entries
        if !ruleNames.contains(name) {
            ruleNames.append(name)
            title = ruleNames.formatted(.list(type: .and))
        }
    }
}

/// The reviewed plan: exactly what the app will do, before it does anything.
///
/// The preview renders this and the executor consumes it verbatim — what the
/// user saw is what runs.
public struct TidyPlan: Hashable, Sendable, Codable {
    public var groups: [PlanGroup]
    public let unsorted: [FileCandidate]
    public let skipped: [SkippedEntry]
    /// What the user should know about this folder before approving the plan.
    ///
    /// Part of the plan because the preview is where a person decides, and a
    /// caution that arrived anywhere else would be one they could approve
    /// without having read.
    public let cautions: [TidyCaution]

    public init(
        groups: [PlanGroup] = [],
        unsorted: [FileCandidate] = [],
        skipped: [SkippedEntry] = [],
        cautions: [TidyCaution] = []
    ) {
        self.groups = groups
        self.unsorted = unsorted
        self.skipped = skipped
        self.cautions = cautions
    }

    public var allEntries: [PlanEntry] {
        groups.flatMap(\.entries)
    }

    public var selectedEntries: [PlanEntry] {
        groups.flatMap(\.selectedEntries)
    }

    /// The entries that will actually move. An entry resolved as `.skip` stays
    /// ticked — the user can see it was considered — but it is not going
    /// anywhere, so it must never be counted as if it were.
    public var movingEntries: [PlanEntry] {
        selectedEntries.filter { $0.resolution != .skip }
    }

    public var movingCount: Int {
        movingEntries.count
    }

    /// Every file the scan saw, whatever the plan decided about it.
    public var allCandidates: [FileCandidate] {
        allEntries.map(\.candidate) + unsorted + skipped.map(\.candidate)
    }

    public var candidateCount: Int {
        allEntries.count + unsorted.count + skipped.count
    }

    /// Files a watched folder is leaving alone until they settle. Each would
    /// otherwise have moved, so this is the count of what is still to come.
    public var settlingEntries: [SkippedEntry] {
        skipped.filter { $0.reason == .settling }
    }

    /// The next moment one of the settling files stops being held back, if any
    /// of them ever will.
    ///
    /// Only moments after `now` count: one already past belongs to a file that
    /// a plan made now would not have held, and waking for it would be waking
    /// for nothing.
    ///
    /// - Parameter held: paths to leave out — files learnt to be moved back
    ///   since the plan was made, which will never settle into a move.
    public func nextSettling(after now: Date, leaving held: Set<String> = []) -> Date? {
        settlingEntries
            .filter { !held.contains($0.candidate.relativePath) }
            .compactMap(\.settlesAt)
            .filter { $0 > now }
            .min()
    }

    /// Distinct destination folders the moving entries will create or fill.
    public var destinationFolderCount: Int {
        Set(movingEntries.map(\.destinationDirectory)).count
    }

    public mutating func setSelected(_ isSelected: Bool, entryID: PlanEntry.ID) {
        for groupIndex in groups.indices {
            for entryIndex in groups[groupIndex].entries.indices
            where groups[groupIndex].entries[entryIndex].id == entryID {
                groups[groupIndex].entries[entryIndex].isSelected = isSelected
            }
        }
    }

    public mutating func setSelected(_ isSelected: Bool, groupID: PlanGroup.ID) {
        for groupIndex in groups.indices where groups[groupIndex].ruleID == groupID {
            for entryIndex in groups[groupIndex].entries.indices {
                groups[groupIndex].entries[entryIndex].isSelected = isSelected
            }
        }
    }

    public mutating func setResolution(_ resolution: ConflictResolution, entryID: PlanEntry.ID) {
        for groupIndex in groups.indices {
            for entryIndex in groups[groupIndex].entries.indices
            where groups[groupIndex].entries[entryIndex].id == entryID {
                groups[groupIndex].entries[entryIndex].setResolution(resolution)
            }
        }
    }

    /// The executable form of the plan: only selected entries, in a stable order.
    public func operations() -> [FileOperation] {
        movingEntries
            .map {
                FileOperation(
                    sourceRelativePath: $0.candidate.relativePath,
                    destinationRelativePath: $0.destinationRelativePath,
                    resolution: $0.resolution,
                    expectedAtDestination: $0.resolution == .replace ? $0.replacing : nil
                )
            }
    }
}

/// One move, expressed only in paths so the executor needs no domain knowledge.
public struct FileOperation: Hashable, Sendable, Codable {
    public let sourceRelativePath: String
    public let destinationRelativePath: String
    public let resolution: ConflictResolution
    /// For a replace, the file the preview showed at the destination. Anything
    /// else found there is not what the user agreed to replace.
    public let expectedAtDestination: FileFingerprint?

    public init(
        sourceRelativePath: String,
        destinationRelativePath: String,
        resolution: ConflictResolution,
        expectedAtDestination: FileFingerprint? = nil
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.destinationRelativePath = destinationRelativePath
        self.resolution = resolution
        self.expectedAtDestination = expectedAtDestination
    }
}

/// Enough of a file to tell whether it is still the one that was looked at.
public struct FileFingerprint: Hashable, Sendable, Codable {
    public let size: Int64
    public let modifiedAt: Date

    public init(size: Int64, modifiedAt: Date) {
        self.size = size
        self.modifiedAt = modifiedAt
    }
}
