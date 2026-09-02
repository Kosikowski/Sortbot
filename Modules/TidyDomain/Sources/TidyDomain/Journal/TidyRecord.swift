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

public struct TidyRecordEntry: Hashable, Sendable, Codable {
    public let sourceRelativePath: String
    public let destinationRelativePath: String
    public let strategy: MoveStrategy
    public var isUndone: Bool

    public init(
        sourceRelativePath: String,
        destinationRelativePath: String,
        strategy: MoveStrategy,
        isUndone: Bool = false
    ) {
        self.sourceRelativePath = sourceRelativePath
        self.destinationRelativePath = destinationRelativePath
        self.strategy = strategy
        self.isUndone = isUndone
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
        let undone = entries.filter(\.isUndone).count
        switch undone {
        case entries.count: return .fullyUndone
        case 0: return .notUndone
        default: return .partiallyUndone
        }
    }

    public var isUndoable: Bool {
        entries.contains { !$0.isUndone }
    }

    /// The moves that put every not-yet-restored file back where it came from.
    public func undoOperations() -> [FileOperation] {
        entries
            .filter { !$0.isUndone }
            .map {
                FileOperation(
                    sourceRelativePath: $0.destinationRelativePath,
                    destinationRelativePath: $0.sourceRelativePath,
                    resolution: .keepBoth
                )
            }
    }

    /// Directories to try removing after an undo: deepest first, so nested
    /// folders empty out before their parents are considered.
    public var directoriesToRemoveOnUndo: [String] {
        createdDirectories.sorted {
            RelativePath.components(of: $0).count > RelativePath.components(of: $1).count
        }
    }

    public mutating func markUndone(destinationRelativePaths: Set<String>) {
        for index in entries.indices
        where destinationRelativePaths.contains(entries[index].destinationRelativePath) {
            entries[index].isUndone = true
        }
    }
}
