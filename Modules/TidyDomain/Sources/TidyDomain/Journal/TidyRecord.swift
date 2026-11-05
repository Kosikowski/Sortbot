public import Foundation

/// Stable identity for a folder the user has granted access to.
///
/// A UUID rather than the bookmark blob: bookmark data is refreshed when it goes
/// stale, so it can never serve as a key.
public struct FolderID: Hashable, Sendable, Codable, RawRepresentable {
    public let rawValue: UUID

    public init(rawValue: UUID) {
        self.rawValue = rawValue
    }

    public init() {
        self.rawValue = UUID()
    }
}

public enum MoveStrategy: String, Hashable, Sendable, Codable {
    /// Atomic rename within one volume.
    case move
    /// Across volumes, or a quarantined item on any volume: copy, verify, then delete the original.
    case copyThenDelete
}

/// A file a tidy replaced, and where it went.
///
/// Replace sends the file that was in the way to the Trash rather than deleting
/// it, and the journal remembers where, so undo can try to put it back and say
/// where it is when it cannot.
public struct ReplacedItem: Hashable, Sendable, Codable {
    /// Absolute, unlike every other path in the journal: the Trash is not inside
    /// either of the folders the tidy was granted.
    public let trashedPath: String
    public var isRestored: Bool
    /// No longer in the Trash — emptied, or put back by hand — so there is
    /// nothing any undo could bring back from there. Settled, not restored:
    /// without this an emptied Trash left the tidy "partly undone" and offering
    /// Undo for ever.
    public var isGone: Bool

    public init(trashedPath: String, isRestored: Bool = false, isGone: Bool = false) {
        self.trashedPath = trashedPath
        self.isRestored = isRestored
        self.isGone = isGone
    }

    private enum CodingKeys: String, CodingKey {
        case trashedPath, isRestored, isGone
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        trashedPath = try container.decode(String.self, forKey: .trashedPath)
        isRestored = try container.decodeIfPresent(Bool.self, forKey: .isRestored) ?? false
        isGone = try container.decodeIfPresent(Bool.self, forKey: .isGone) ?? false
    }

    /// Whether undo has anything left to try for it.
    public var isSettled: Bool { isRestored || isGone }
}

public struct TidyRecordEntry: Hashable, Sendable, Codable {
    public let sourceRelativePath: String
    public let destinationRelativePath: String
    public let strategy: MoveStrategy
    public var isUndone: Bool
    /// The file this move replaced, when it replaced one.
    public var replaced: ReplacedItem?
    /// The file as the tidy left it at `destinationRelativePath`, so an undo
    /// moves back that file and not another that has since taken its name.
    /// Nil in records written before it was kept: those are undone unchecked,
    /// as they always were.
    public let filed: FiledFile?
    /// True once an undo found the filed file gone from where the tidy left
    /// it, or another file in its place: nothing an undo can do brings it
    /// back, so no undo tries again. Not undone — the file never came back.
    public var isLeft: Bool

    public init(
        sourceRelativePath: String,
        destinationRelativePath: String,
        strategy: MoveStrategy,
        isUndone: Bool = false,
        replaced: ReplacedItem? = nil,
        filed: FiledFile? = nil,
        isLeft: Bool = false
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.destinationRelativePath = destinationRelativePath
        self.strategy = strategy
        self.isUndone = isUndone
        self.replaced = replaced
        self.filed = filed
        self.isLeft = isLeft
    }

    /// Whether undo has anything left to do for this entry.
    public var isSettled: Bool {
        (isUndone || isLeft) && (replaced?.isSettled ?? true)
    }

    /// Whether the entry is back the way it was before the tidy.
    var isBack: Bool {
        isUndone && (replaced?.isSettled ?? true)
    }

    private enum CodingKeys: String, CodingKey {
        case sourceRelativePath, destinationRelativePath, strategy, isUndone, replaced, filed, isLeft
    }

    /// Written by hand so a field added later can default instead of failing the
    /// decode. The journal store treats any failure as damage and sets the whole
    /// file aside, so one new required key would cost every user their history
    /// on the update that added it.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceRelativePath = try container.decode(String.self, forKey: .sourceRelativePath)
        destinationRelativePath =
            try container.decode(String.self, forKey: .destinationRelativePath)
        // Read as text, so a strategy a later version adds reads as a move
        // here rather than failing the decode — and with it the whole journal,
        // which a failed decode sets aside as damaged, every undo in it.
        strategy = try container.decodeIfPresent(String.self, forKey: .strategy)
            .flatMap(MoveStrategy.init(rawValue:)) ?? .move
        isUndone = try container.decodeIfPresent(Bool.self, forKey: .isUndone) ?? false
        replaced = try container.decodeIfPresent(ReplacedItem.self, forKey: .replaced)
        filed = try container.decodeIfPresent(FiledFile.self, forKey: .filed)
        isLeft = try container.decodeIfPresent(Bool.self, forKey: .isLeft) ?? false
    }
}

public enum UndoState: String, Hashable, Sendable, Codable {
    case notUndone
    case partiallyUndone
    case fullyUndone
}

/// The manifest of one completed tidy: everything undo needs, expressed in paths
/// relative to the bookmarked roots so a renamed or moved folder still resolves.
public struct TidyRecord: Hashable, Sendable, Codable, Identifiable {
    public let id: UUID
    public let performedAt: Date
    public let sourceFolderID: FolderID
    public let destinationFolderID: FolderID
    public let sourceFolderName: String
    public var entries: [TidyRecordEntry]
    /// Directories this tidy created, deepest last, so undo can remove exactly
    /// what it added — and only while they are empty.
    public let createdDirectories: [String]
    public let appVersion: String

    public init(
        id: UUID = UUID(),
        performedAt: Date,
        sourceFolderID: FolderID,
        destinationFolderID: FolderID,
        sourceFolderName: String,
        entries: [TidyRecordEntry],
        createdDirectories: [String] = [],
        appVersion: String
    ) {
        self.id = id
        self.performedAt = performedAt
        self.sourceFolderID = sourceFolderID
        self.destinationFolderID = destinationFolderID
        self.sourceFolderName = sourceFolderName
        self.entries = entries
        self.createdDirectories = createdDirectories
        self.appVersion = appVersion
    }

    public var fileCount: Int {
        entries.count
    }

    public var undoState: UndoState {
        // Order matters: an empty record has nothing left to restore, so it is
        // fully undone rather than untouched. A file an undo had to leave is
        // not back, so a tidy with one is never fully undone, and one with
        // nothing back at all is not undone, however settled it is.
        if entries.allSatisfy(\.isBack) { return .fullyUndone }
        if !entries.contains(where: \.isUndone) { return .notUndone }
        return .partiallyUndone
    }

    public var isUndoable: Bool {
        entries.contains { !$0.isSettled }
    }

    /// The moves that put every not-yet-restored file back where it came from,
    /// last move first.
    ///
    /// Reversed because a later move can depend on an earlier one — a file
    /// moved into a place another file had just left — and undoing them in the
    /// order they happened would try to fill that place before it was free.
    ///
    /// Skip, because that is what happens when the original place is taken: the
    /// file stays where the tidy put it and the undo says so. Putting it back
    /// under another name would restore a folder that never existed.
    public func undoOperations() -> [FileOperation] {
        entries
            .reversed()
            .filter { !$0.isUndone && !$0.isLeft }
            .map {
                FileOperation(
                    sourceRelativePath: $0.destinationRelativePath,
                    destinationRelativePath: $0.sourceRelativePath,
                    resolution: .skip,
                    // Only the file the tidy put there goes back. One that took
                    // its name since — the filed file deleted, and a later tidy
                    // filing another of the same name — is not this tidy's.
                    expectedAtSource: $0.filed
                )
            }
    }

    /// Files a tidy replaced whose own move has been undone, so the place they
    /// came from is free again, and which are not back yet.
    ///
    /// One whose replacing file an undo had to leave is tried too: that file
    /// gone, the place is free and the replaced one can have it back; another
    /// file there, the restore says the place is taken, which the person can
    /// see to.
    public var replacedItemsToRestore: [(destinationRelativePath: String, item: ReplacedItem)] {
        entries.reversed().compactMap { entry in
            guard entry.isUndone || entry.isLeft, let replaced = entry.replaced, !replaced.isSettled else {
                return nil
            }
            return (entry.destinationRelativePath, replaced)
        }
    }

    /// Directories to try removing after an undo: deepest first, so nested
    /// folders empty out before their parents are considered.
    public var directoriesToRemoveOnUndo: [String] {
        createdDirectories.sorted {
            RelativePath.components(of: $0).count > RelativePath.components(of: $1).count
        }
    }

    /// Marks the entries the given undo operations restored.
    ///
    /// Matched on both paths, not the destination alone: a record written by a
    /// build that let two files replace each other names one destination twice,
    /// and matching on it marked both files restored when only one had come
    /// back.
    public mutating func markUndone(by restored: [FileOperation]) {
        for operation in restored {
            guard let index = entries.indices.last(where: {
                !entries[$0].isUndone
                    && entries[$0].destinationRelativePath == operation.sourceRelativePath
                    && entries[$0].sourceRelativePath == operation.destinationRelativePath
            }) else { continue }
            entries[index].isUndone = true
        }
    }

    /// Marks the entries whose filed file the given undo operations found
    /// gone, or found another file in place of, so no undo tries them again.
    /// Matched as `markUndone(by:)` matches.
    public mutating func markLeft(by operations: [FileOperation]) {
        for operation in operations {
            guard let index = entries.indices.last(where: {
                !entries[$0].isUndone && !entries[$0].isLeft
                    && entries[$0].destinationRelativePath == operation.sourceRelativePath
                    && entries[$0].sourceRelativePath == operation.destinationRelativePath
            }) else { continue }
            entries[index].isLeft = true
        }
    }

    public mutating func markReplacedItemRestored(trashedPath: String) {
        for index in entries.indices where entries[index].replaced?.trashedPath == trashedPath {
            entries[index].replaced?.isRestored = true
        }
    }

    /// Settles a replaced file the Trash no longer holds: nothing will bring
    /// it back from there, so no undo should keep trying.
    public mutating func markReplacedItemGone(trashedPath: String) {
        for index in entries.indices where entries[index].replaced?.trashedPath == trashedPath {
            entries[index].replaced?.isGone = true
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, performedAt, sourceFolderID, destinationFolderID, sourceFolderName
        case entries, createdDirectories, appVersion
    }

    /// Written by hand for the same reason as `TidyRecordEntry`'s: a field
    /// added later must default, not cost the user every record they have.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        performedAt = try container.decode(Date.self, forKey: .performedAt)
        sourceFolderID = try container.decode(FolderID.self, forKey: .sourceFolderID)
        destinationFolderID =
            try container.decodeIfPresent(FolderID.self, forKey: .destinationFolderID) ?? sourceFolderID
        sourceFolderName =
            try container.decodeIfPresent(String.self, forKey: .sourceFolderName) ?? ""
        entries = try container.decode([TidyRecordEntry].self, forKey: .entries)
        createdDirectories =
            try container.decodeIfPresent([String].self, forKey: .createdDirectories) ?? []
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion) ?? ""
    }
}
