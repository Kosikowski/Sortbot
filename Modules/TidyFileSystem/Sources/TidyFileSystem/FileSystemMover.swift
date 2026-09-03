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
    public init() {}

    /// Performs the plan, off the cooperative pool.
    ///
    /// Deliberately not cancellable, unlike the scan. A tidy stopped between two
    /// moves leaves a folder half rearranged, and by the time this runs the
    /// caller has already written down that it was going to happen — so the
    /// honest thing is to finish and report, which is what the receipt is for.
    public func perform(_ request: MoveRequest) async throws -> MoveOutcome {
        try await BlockingWork.run { try Self.performSynchronously(request) }
    }

    private static func performSynchronously(_ request: MoveRequest) throws -> MoveOutcome {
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

                let strategy = try move(
                    from: source,
                    to: destination,
                    resolution: operation.resolution,
                    fileManager: fileManager
                )
                completed.append(CompletedMove(operation: operation, strategy: strategy))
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

    // MARK: Moving

    private static func move(
        from source: URL,
        to destination: URL,
        resolution: ConflictResolution,
        fileManager: FileManager
    ) throws -> MoveStrategy {
        var displaced: URL?
        if fileManager.fileExists(atPath: destination.path) {
            switch resolution {
            case .replace:
                // Move the existing file aside rather than deleting it: if the
                // move then fails, the user would be left with neither file.
                // The name is unique so it cannot clobber a real file that
                // happens to sit there.
                let aside = destination.appendingPathExtension(
                    "tidyfolder-replacing-\(UUID().uuidString)"
                )
                try fileManager.moveItem(at: destination, to: aside)
                displaced = aside
            case .skip, .keepBoth:
                // The planner resolves keep-both names up front; arriving here
                // means the folder changed under us since the preview.
                throw MoveError.destinationOccupied(destination)
            }
        }

        let strategy: MoveStrategy
        do {
            if try isSameVolume(source, destination) {
                try fileManager.moveItem(at: source, to: destination)
                strategy = .move
            } else {
                try copyVerifyDelete(from: source, to: destination, fileManager: fileManager)
                strategy = .copyThenDelete
            }
        } catch {
            // Put the displaced file back before reporting the failure. If even
            // that fails the file still exists, so say where — silence would
            // leave the user hunting for it.
            if let displaced {
                do {
                    try fileManager.moveItem(at: displaced, to: destination)
                } catch {
                    throw MoveError.replacedFileStranded(
                        original: destination,
                        strandedAt: displaced
                    )
                }
            }
            throw error
        }

        if let displaced {
            do {
                try fileManager.removeItem(at: displaced)
            } catch {
                // The bytes landed, but the file they replaced could not be
                // removed. Reporting success would leave the user with a stray
                // copy under a machine-made name they never asked for, so the
                // move is undone and the failure reported instead.
                try rollBack(
                    from: destination,
                    to: source,
                    restoring: displaced,
                    fileManager: fileManager
                )
                throw error
            }
        }
        return strategy
    }

    /// Puts a completed move back where it came from and restores the file it
    /// replaced, so a failure discovered after the bytes landed still leaves the
    /// folder exactly as it was found.
    private static func rollBack(
        from destination: URL,
        to source: URL,
        restoring displaced: URL,
        fileManager: FileManager
    ) throws {
        do {
            try fileManager.moveItem(at: destination, to: source)
            try fileManager.moveItem(at: displaced, to: destination)
        } catch {
            throw MoveError.replacedFileStranded(original: destination, strandedAt: displaced)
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
                try removeIfPresent(destination, fileManager: fileManager)
            } catch {
                throw MoveError.partialCopyStranded(destination)
            }
            throw error
        }

        try fileManager.removeItem(at: source)
    }

    private static func removeIfPresent(_ url: URL, fileManager: FileManager) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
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

public enum MoveError: Error, Equatable, Sendable, CustomStringConvertible {
    case destinationOccupied(URL)
    case copyVerificationFailed(URL)
    /// The move failed and the file it was replacing could not be put back. The
    /// file still exists, under the name reported here.
    case replacedFileStranded(original: URL, strandedAt: URL)
    /// A cross-volume copy failed and what it had already written could not be
    /// cleared away, so an incomplete file is sitting at the destination.
    case partialCopyStranded(URL)

    public var description: String {
        switch self {
        case let .destinationOccupied(url):
            localised("A file already exists at \(url.lastPathComponent)")
        case let .copyVerificationFailed(url):
            localised("The copy of \(url.lastPathComponent) could not be verified, so nothing was deleted")
        case let .replacedFileStranded(original, strandedAt):
            localised(
                "\(original.lastPathComponent) could not be replaced, and the file that was there is now named \(strandedAt.lastPathComponent)"
            )
        case let .partialCopyStranded(url):
            localised(
                "An incomplete copy of \(url.lastPathComponent) was left at the destination and could not be removed"
            )
        }
    }
}
