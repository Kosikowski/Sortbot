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
    /// For a clash with another file of this plan, the file that took the
    /// name first — noted by the planner as it found the clash, because which
    /// one that was cannot be told from the plan afterwards: its files are
    /// listed by group, not in the order they were planned.
    public let clashesWith: PlanEntry.ID?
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
        clashesWith: PlanEntry.ID? = nil,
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
        self.clashesWith = conflict == .planCollision ? clashesWith : nil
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
    /// Set as a whole only by the initialiser and `absorb`, which keep
    /// `destinationDirectories` in step with it.
    ///
    /// Not settable from outside the module: a list replaced from there would
    /// leave the directories describing the files it replaced. What the plan
    /// changes in place — a tick, a settled clash — never changes where a file
    /// goes, since an entry's destination is a constant.
    public internal(set) var entries: [PlanEntry]
    private var ruleNames: [String]
    private var namesByRule: [RuleID: String]

    /// Every distinct directory this group's entries are headed for, in the
    /// order they first appear.
    ///
    /// One for an ordinary rule. A dated rule spreads its files across a folder
    /// per period, which is the whole point of the style — so a group is not
    /// promised to have a single destination, and anything that shows one has
    /// to ask.
    ///
    /// Worked out when the entries are set rather than on every read. Every
    /// row of a group asks whether its heading names its folder, and an answer
    /// that walked the whole group made a group of 5,000 files cost 25 million
    /// steps to draw.
    public private(set) var destinationDirectories: [String]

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

    /// The one directory every entry shares, or `nil` when they do not share
    /// one.
    ///
    /// Optional rather than "the first entry's", which is what it used to be: a
    /// heading built from that named one month for a group spanning several,
    /// and was wrong for every file that did not land in it. Optional makes the
    /// caller face the question rather than inherit a wrong answer.
    public var destinationDirectory: String? {
        destinationDirectories.count == 1 ? destinationDirectories[0] : nil
    }

    public init(ruleID: RuleID, title: String, entries: [PlanEntry]) {
        self.ruleID = ruleID
        self.ruleIDs = [ruleID]
        self.title = title
        self.ruleNames = [title]
        self.namesByRule = [ruleID: title]
        self.entries = entries
        self.destinationDirectories = Self.directories(of: entries)
    }

    /// The distinct directories of `entries`, in the order they first appear,
    /// after any already in `known`.
    private static func directories(of entries: [PlanEntry], after known: [String] = []) -> [String] {
        var seen = Set(known)
        return known + entries.lazy
            .map(\.destinationDirectory)
            .filter { seen.insert($0).inserted }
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
        destinationDirectories = Self.directories(of: entries, after: destinationDirectories)
        if !ruleNames.contains(name) {
            ruleNames.append(name)
            title = ruleNames.formatted(.list(type: .and))
        }
    }

    // The directories are derived, so they are left out of the coded form and
    // worked out again when a group is read back: the form stays what it was,
    // and a group decoded from it can never disagree with its own entries.
    private enum CodingKeys: String, CodingKey {
        case ruleID, ruleIDs, title, entries, ruleNames, namesByRule
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ruleID = try container.decode(RuleID.self, forKey: .ruleID)
        ruleIDs = try container.decode([RuleID].self, forKey: .ruleIDs)
        title = try container.decode(String.self, forKey: .title)
        entries = try container.decode([PlanEntry].self, forKey: .entries)
        ruleNames = try container.decode([String].self, forKey: .ruleNames)
        namesByRule = try container.decode([RuleID: String].self, forKey: .namesByRule)
        destinationDirectories = Self.directories(of: entries)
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

    /// The other file of this plan that took the name `entry` wanted, for a
    /// clash between two files moving — nil for any other entry, or when the
    /// plan no longer holds that file.
    public func clashPartner(of entry: PlanEntry) -> PlanEntry? {
        guard let partner = entry.clashesWith else { return nil }
        return allEntries.first { $0.id == partner }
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
    /// For an undo, the file the tidy put at the source. Anything else found
    /// there is not the file the tidy moved, and is not moved back.
    public let expectedAtSource: FiledFile?

    public init(
        sourceRelativePath: String,
        destinationRelativePath: String,
        resolution: ConflictResolution,
        expectedAtDestination: FileFingerprint? = nil,
        expectedAtSource: FiledFile? = nil
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.destinationRelativePath = destinationRelativePath
        self.resolution = resolution
        self.expectedAtDestination = expectedAtDestination
        self.expectedAtSource = expectedAtSource
    }
}

/// A file as a tidy left it, recorded so an undo can tell it from another
/// file that has since taken its name.
///
/// Three ways to know it, because each alone fails somebody: its identity on
/// the volume survives an edit saved in place but not a copy; its size and
/// date survive a copy but not an edit; and its creation date survives the
/// safe save Preview, TextEdit and Pages make — written beside the file and
/// swapped in, which gives it a new identity and a new date. A file is taken
/// as the one the tidy left when any of them still matches. Each is optional
/// — a network volume may offer no identity, or no creation date — and with
/// none of them, nothing is checked.
public struct FiledFile: Hashable, Sendable, Codable {
    public let identity: String?
    public let fingerprint: FileFingerprint?
    /// Nil in records written before it was kept, and on volumes that keep
    /// no creation date.
    public let createdAt: Date?

    public init(identity: String?, fingerprint: FileFingerprint?, createdAt: Date? = nil) {
        self.identity = identity
        self.fingerprint = fingerprint
        self.createdAt = createdAt
    }

    /// Whether `found` is the file this describes.
    public func matches(_ found: FiledFile) -> Bool {
        guard identity != nil || fingerprint != nil || createdAt != nil else { return true }
        if let identity, identity == found.identity { return true }
        if let fingerprint, fingerprint == found.fingerprint { return true }
        if let createdAt, createdAt == found.createdAt { return true }
        return false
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
