/// Why a matched file will not be moved.
public enum SkipReason: String, Hashable, Sendable, Codable {
    case excluded
    case dataless
    case alreadyInPlace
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
    public let resolvedName: String
    public let conflict: ConflictKind?
    public var resolution: ConflictResolution
    public var isSelected: Bool

    public var id: String { candidate.relativePath }

    public var destinationRelativePath: String {
        RelativePath.joining(destinationDirectory, resolvedName)
    }

    /// True when the conflict was resolved by renaming rather than by keeping
    /// the original name.
    public var wasRenamed: Bool {
        resolvedName != candidate.name
    }

    public init(
        candidate: FileCandidate,
        ruleID: RuleID,
        destinationDirectory: String,
        resolvedName: String,
        conflict: ConflictKind? = nil,
        resolution: ConflictResolution = .keepBoth,
        isSelected: Bool = true
    ) {
        self.candidate = candidate
        self.ruleID = ruleID
        self.destinationDirectory = destinationDirectory
        self.resolvedName = resolvedName
        self.conflict = conflict
        self.resolution = resolution
        self.isSelected = isSelected
    }
}

public struct SkippedEntry: Hashable, Sendable, Identifiable, Codable {
    public let candidate: FileCandidate
    public let reason: SkipReason

    public var id: String { candidate.relativePath }

    public init(candidate: FileCandidate, reason: SkipReason) {
        self.candidate = candidate
        self.reason = reason
    }
}

public struct PlanGroup: Hashable, Sendable, Identifiable, Codable {
    public let ruleID: RuleID
    public let title: String
    public var entries: [PlanEntry]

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
        self.title = title
        self.entries = entries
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

    public var isEmpty: Bool {
        groups.allSatisfy(\.entries.isEmpty)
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
                groups[groupIndex].entries[entryIndex].resolution = resolution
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
                    resolution: $0.resolution
                )
            }
    }
}

/// One move, expressed only in paths so the executor needs no domain knowledge.
public struct FileOperation: Hashable, Sendable, Codable {
    public let sourceRelativePath: String
    public let destinationRelativePath: String
    public let resolution: ConflictResolution

    public init(
        sourceRelativePath: String,
        destinationRelativePath: String,
        resolution: ConflictResolution
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.destinationRelativePath = destinationRelativePath
        self.resolution = resolution
    }
}
