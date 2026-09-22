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
    /// Cross-volume: copy, verify, then delete the original.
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

    public init(trashedPath: String, isRestored: Bool = false) {
        self.trashedPath = trashedPath
        self.isRestored = isRestored
    }
}

public struct TidyRecordEntry: Hashable, Sendable, Codable {
    public let sourceRelativePath: String
    public let destinationRelativePath: String
    public let strategy: MoveStrategy
    public var isUndone: Bool
    /// The file this move replaced, when it replaced one.
    public var replaced: ReplacedItem?

    public init(
        sourceRelativePath: String,
        destinationRelativePath: String,
        strategy: MoveStrategy,
        isUndone: Bool = false,
        replaced: ReplacedItem? = nil
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.destinationRelativePath = destinationRelativePath
        self.strategy = strategy
        self.isUndone = isUndone
        self.replaced = replaced
    }

    /// Whether undo has anything left to do for this entry.
    public var isSettled: Bool {
        isUndone && (replaced?.isRestored ?? true)
    }

    private enum CodingKeys: String, CodingKey {
        case sourceRelativePath, destinationRelativePath, strategy, isUndone, replaced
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
        strategy = try container.decodeIfPresent(MoveStrategy.self, forKey: .strategy) ?? .move
        isUndone = try container.decodeIfPresent(Bool.self, forKey: .isUndone) ?? false
        replaced = try container.decodeIfPresent(ReplacedItem.self, forKey: .replaced)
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
        // fully undone rather than untouched.
        let settled = entries.filter(\.isSettled).count
        switch settled {
        case entries.count: return .fullyUndone
        case 0 where !entries.contains(where: \.isUndone): return .notUndone
        default: return .partiallyUndone
        }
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
            .filter { !$0.isUndone }
            .map {
                FileOperation(
                    sourceRelativePath: $0.destinationRelativePath,
                    destinationRelativePath: $0.sourceRelativePath,
                    resolution: .skip
                )
            }
    }

    /// Files a tidy replaced whose own move has been undone, so the place they
    /// came from is free again, and which are not back yet.
    public var replacedItemsToRestore: [(destinationRelativePath: String, item: ReplacedItem)] {
        entries.reversed().compactMap { entry in
            guard entry.isUndone, let replaced = entry.replaced, !replaced.isRestored else {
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

    public mutating func markReplacedItemRestored(trashedPath: String) {
        for index in entries.indices where entries[index].replaced?.trashedPath == trashedPath {
            entries[index].replaced?.isRestored = true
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
