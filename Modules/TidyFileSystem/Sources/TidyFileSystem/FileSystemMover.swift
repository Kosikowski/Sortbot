public import Foundation
public import TidyApplication
internal import Darwin
internal import TidyDomain

/// Performs a plan against the real file system.
///
/// Two rules shape everything here: a failure on one file never touches the
/// others (it stays put and is reported), and nothing is deleted until its copy
/// is verified.
public struct FileSystemMover: FileMoving {
    /// Sends a file to the Trash and returns where it went.
    public typealias Trash = @Sendable (URL) throws -> URL

    private let trash: Trash

    /// - Parameter trash: where *Replace* sends the file it displaces. A
    ///   parameter so tests can keep a Trash of their own instead of filling the
    ///   one in the developer's Dock.
    public init(trash: @escaping Trash = FileSystemMover.systemTrash) {
        self.trash = trash
    }

    public static let systemTrash: Trash = { url in
        var resulting: NSURL?
        try FileManager().trashItem(at: url, resultingItemURL: &resulting)
        guard let resulting else { throw CocoaError(.fileWriteUnknown) }
        return resulting as URL
    }

    /// Performs the plan, off the cooperative pool.
    ///
    /// Deliberately not cancellable, unlike the scan. A tidy stopped between two
    /// moves leaves a folder half rearranged, and by the time this runs the
    /// caller has already written down that it was going to happen — so the
    /// honest thing is to finish and report, which is what the receipt is for.
    public func perform(_ request: MoveRequest) async throws -> MoveOutcome {
        let trash = self.trash
        return try await BlockingWork.run { try Self.performSynchronously(request, trash: trash) }
    }

    private static func performSynchronously(
        _ request: MoveRequest,
        trash: Trash
    ) throws -> MoveOutcome {
        let fileManager = FileManager()
        var completed: [CompletedMove] = []
        var failures: [MoveFailure] = []
        var createdDirectories: Set<String> = []

        for operation in request.operations {
            let source = request.sourceRoot.appending(
                path: operation.sourceRelativePath,
                directoryHint: .notDirectory
            )
            let destination = request.destinationRoot.appending(
                path: operation.destinationRelativePath,
                directoryHint: .notDirectory
            )

            do {
                let created = try createIntermediateDirectories(
                    RelativePath.parent(of: operation.destinationRelativePath),
                    under: request.destinationRoot,
                    fileManager: fileManager
                )
                createdDirectories.formUnion(created)

                let moved = try move(
                    from: source,
                    to: destination,
                    operation: operation,
                    trash: trash,
                    fileManager: fileManager
                )
                completed.append(
                    CompletedMove(
                        operation: operation,
                        strategy: moved.strategy,
                        replacedItem: moved.replacedItem
                    )
                )
            } catch {
                failures.append(
                    MoveFailure(operation: operation, reason: Self.describe(error))
                )
            }
        }

        return MoveOutcome(
            completed: completed,
            failures: failures,
            createdDirectories: createdDirectories.sorted()
        )
    }

    public func removeEmptyDirectories(_ relativePaths: [String], under root: URL) async {
        // Off the pool for the same reason as the moves: `rmdir` is a blocking
        // syscall, and a tidy can empty a great many folders.
        try? await BlockingWork.run { Self.removeEmptyDirectoriesSynchronously(relativePaths, under: root) }
    }

    private static func removeEmptyDirectoriesSynchronously(
        _ relativePaths: [String],
        under root: URL
    ) {
        for relativePath in relativePaths where !relativePath.isEmpty {
            let url = root.appending(path: relativePath, directoryHint: .isDirectory)
            // `rmdir` is the whole guarantee: it removes a directory only while
            // it is empty and fails otherwise, in one step. Checking first and
            // deleting after leaves a window in which a file the user dropped in
            // would be deleted along with the folder, because the delete that
            // follows such a check is recursive.
            //
            // Failure means "not ours to remove", which is the outcome we want:
            // the folder stays.
            url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return }
                _ = rmdir(path)
            }
        }
    }

    public func restoreReplaced(
        trashedPath: String,
        to relativePath: String,
        under root: URL
    ) async throws {
        try await BlockingWork.run {
            let fileManager = FileManager()
            let trashed = URL(fileURLWithPath: trashedPath)
            let destination = root.appending(path: relativePath, directoryHint: .notDirectory)
            guard !fileManager.fileExists(atPath: destination.path) else {
                throw MoveError.replacedFileInTrash(destination)
            }
            do {
                try fileManager.moveItem(at: trashed, to: destination)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                throw MoveError.trashedFileGone(destination)
            } catch {
                // Most often the sandbox: the Trash is outside every folder this
                // app was given. The file is still there for the Finder.
                throw MoveError.replacedFileInTrash(destination)
            }
        }
    }

    // MARK: Moving

    private static func move(
        from source: URL,
        to destination: URL,
        operation: FileOperation,
        trash: Trash,
        fileManager: FileManager
    ) throws -> (strategy: MoveStrategy, replacedItem: URL?) {
        var trashed: URL?
        if fileManager.fileExists(atPath: destination.path) {
            switch operation.resolution {
            case .replace:
                // Only the file the preview showed. One that arrived or changed
                // since is not what the user agreed to lose.
                if let expected = operation.expectedAtDestination,
                   FileFingerprint(of: destination) != expected {
                    throw MoveError.changedSincePreview(destination)
                }
                // To the Trash rather than deleted, so a replace can be put back
                // — by undo, or by the user from the Finder.
                do {
                    trashed = try trash(destination)
                } catch {
                    throw MoveError.replacedFileNotTrashed(destination)
                }
            case .skip, .keepBoth:
                // The planner resolves keep-both names up front, and an undo
                // leaves a file where it is rather than number it back into a
                // folder: arriving here means the place is taken, so the file
                // stays put and is reported.
                throw MoveError.destinationOccupied(destination)
            }
        }

        do {
            if try isSameVolume(source, destination) {
                try fileManager.moveItem(at: source, to: destination)
                return (.move, trashed)
            }
            try copyVerifyDelete(from: source, to: destination, fileManager: fileManager)
            return (.copyThenDelete, trashed)
        } catch {
            // Put the replaced file back before reporting the failure. If even
            // that fails it is still in the Trash, so say so — silence would
            // leave the user hunting for it.
            if let trashed {
                do {
                    try fileManager.moveItem(at: trashed, to: destination)
                } catch {
                    throw MoveError.replaceFailedAfterTrashing(destination)
                }
            }
            throw error
        }
    }

    /// Cross-volume: `moveItem` is not atomic across volumes, so copy, verify the
    /// bytes landed, and only then remove the original.
    static func copyVerifyDelete(
        from source: URL,
        to destination: URL,
        fileManager: FileManager
    ) throws {
        let sourceSize = try fileSize(of: source)

        do {
            try fileManager.copyItem(at: source, to: destination)

            let copiedSize = try fileSize(of: destination)
            guard copiedSize == sourceSize else {
                throw MoveError.copyVerificationFailed(source)
            }
        } catch {
            // A copy that fails part-way leaves half a file — or half a tree,
            // for a package — where the user expects the whole thing or
            // nothing. Anything at the destination got there in this call, and
            // the source has not been touched yet, so clearing it is safe.
            do {
                try removeCopy(destination, fileManager: fileManager)
            } catch {
                throw MoveError.partialCopyStranded(destination)
            }
            throw error
        }

        do {
            try fileManager.removeItem(at: source)
        } catch {
            // A locked original, say. The move is reported as failed, so the
            // copy has to go too: a file the receipt says stayed put must not
            // also be sitting at the destination with nothing on record.
            do {
                try removeCopy(destination, fileManager: fileManager)
            } catch {
                throw MoveError.copyLeftBehind(destination)
            }
            throw error
        }
    }

    /// Removes a copy this call made, lock and all: `copyItem` carries a locked
    /// original's flag across, and the copy is ours to remove.
    private static func removeCopy(_ url: URL, fileManager: FileManager) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        try? fileManager.setAttributes([.immutable: false], ofItemAtPath: url.path)
        try fileManager.removeItem(at: url)
    }

    private static func fileSize(of url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        // Directories and packages have no meaningful size; verification for
        // those is the copy succeeding without error.
        if values.isDirectory == true { return -1 }
        return Int64(values.fileSize ?? 0)
    }

    private static func isSameVolume(_ source: URL, _ destination: URL) throws -> Bool {
        let sourceVolume = try source.resourceValues(forKeys: [.volumeIdentifierKey])
            .volumeIdentifier
        let destinationVolume = try destination.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeIdentifierKey])
            .volumeIdentifier

        guard let sourceVolume, let destinationVolume else { return false }
        return sourceVolume.isEqual(destinationVolume)
    }

    // MARK: Directories

    /// Creates the destination's parent chain, returning only the levels this
    /// call actually created.
    ///
    /// Each level is checked separately: reporting a pre-existing folder as
    /// "created" would let undo delete a folder the user already had, as long as
    /// it happened to be empty.
    private static func createIntermediateDirectories(
        _ relativeDirectory: String,
        under root: URL,
        fileManager: FileManager
    ) throws -> [String] {
        var created: [String] = []
        var levels: [String] = []

        for component in RelativePath.components(of: relativeDirectory) {
            levels.append(component)
            let relativePath = RelativePath.joining(levels)
            let url = root.appending(path: relativePath, directoryHint: .isDirectory)
            guard !fileManager.fileExists(atPath: url.path) else { continue }

            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            created.append(relativePath)
        }
        return created
    }

    private static func describe(_ error: any Error) -> String {
        if let moveError = error as? MoveError {
            return moveError.description
        }
        return (error as NSError).localizedDescription
    }
}

public enum MoveError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError {
    case destinationOccupied(URL)
    case copyVerificationFailed(URL)
    /// A replace found something other than the file the preview showed.
    case changedSincePreview(URL)
    /// A replace could not send the file in the way to the Trash, so it left
    /// both files alone.
    case replacedFileNotTrashed(URL)
    /// The move failed after the file it was replacing had gone to the Trash,
    /// and that file could not be brought back.
    case replaceFailedAfterTrashing(URL)
    /// Undo could not bring a replaced file back out of the Trash.
    case replacedFileInTrash(URL)
    /// Undo looked for a replaced file in the Trash and it was gone.
    case trashedFileGone(URL)
    /// A cross-volume copy failed and what it had already written could not be
    /// cleared away, so an incomplete file is sitting at the destination.
    case partialCopyStranded(URL)
    /// The original could not be removed after a verified copy, and neither
    /// could the copy.
    case copyLeftBehind(URL)

    public var description: String {
        switch self {
        case let .destinationOccupied(url):
            localised("A file already exists at \(url.lastPathComponent)")
        case let .copyVerificationFailed(url):
            localised("The copy of \(url.lastPathComponent) could not be verified, so nothing was deleted")
        case let .changedSincePreview(url):
            localised("\(url.lastPathComponent) changed after the preview, so it was not replaced")
        case let .replacedFileNotTrashed(url):
            localised("\(url.lastPathComponent) could not be moved to the Trash, so it was not replaced")
        case let .replaceFailedAfterTrashing(url):
            localised(
                "\(url.lastPathComponent) could not be moved into place. The file it was replacing is in the Trash; use Put Back in the Finder to restore it"
            )
        case let .replacedFileInTrash(url):
            localised("\(url.lastPathComponent) is in the Trash. Use Put Back in the Finder to restore it")
        case let .trashedFileGone(url):
            localised("\(url.lastPathComponent) is no longer in the Trash, so it could not be put back")
        case let .partialCopyStranded(url):
            localised(
                "An incomplete copy of \(url.lastPathComponent) was left at the destination and could not be removed"
            )
        case let .copyLeftBehind(url):
            localised(
                "A copy of \(url.lastPathComponent) was left at the destination because the original could not be removed"
            )
        }
    }

    public var errorDescription: String? { description }
}
