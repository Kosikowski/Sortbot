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
                try createIntermediateDirectories(
                    RelativePath.parent(of: operation.destinationRelativePath),
                    under: request.destinationRoot,
                    recordingInto: &createdDirectories,
                    fileManager: fileManager
                )

                let moved = try move(
                    from: source,
                    to: destination,
                    operation: operation,
                    isUndo: request.isUndo,
                    trash: trash,
                    fileManager: fileManager
                )
                completed.append(
                    CompletedMove(
                        operation: operation,
                        strategy: moved.strategy,
                        replacedItem: moved.replacedItem,
                        filed: Self.filedFile(at: destination)
                    )
                )
            } catch {
                failures.append(
                    MoveFailure(
                        operation: operation,
                        reason: Self.describe(error, moving: source),
                        isFinal: (error as? MoveError)?.isFinal ?? false
                    )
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
            guard !removeDirectory(url), errno == ENOTEMPTY else { continue }
            // With one exception. A folder the user merely looked at in the
            // Finder holds a `.DS_Store` the Finder put there, and that alone
            // kept every such folder after an undo that called itself complete.
            // Only that file, and only when it is the only thing there: it is
            // the Finder's note about window layout, not anything of the
            // user's, and `rmdir` still refuses if something arrived meanwhile.
            let entries = (try? FileManager().contentsOfDirectory(atPath: url.path)) ?? []
            guard entries == [Self.finderMetadata] else { continue }
            try? FileManager().removeItem(at: url.appending(path: Self.finderMetadata))
            _ = removeDirectory(url)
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
            // Asked of the Trash itself. "No such file" from the move also
            // comes when the folder it goes back into has gone, and taking
            // that for the file being gone settled, for good, a file still
            // sitting in the Trash.
            guard Self.exists(trashed) else {
                throw MoveError.trashedFileGone(destination)
            }
            guard !fileManager.fileExists(atPath: destination.path) else {
                throw MoveError.replacedFileInTrash(destination)
            }
            do {
                try fileManager.moveItem(at: trashed, to: destination)
            } catch {
                // Most often the sandbox: the Trash is outside every folder this
                // app was given. The file is still there for the Finder.
                throw MoveError.replacedFileInTrash(destination)
            }
        }
    }

    /// The file the Finder leaves in a folder it has shown.
    private static let finderMetadata = ".DS_Store"

    /// `rmdir`, which removes a directory only while it is empty.
    private static func removeDirectory(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return rmdir(path) == 0
        }
    }

    // MARK: Moving

    private static func move(
        from source: URL,
        to destination: URL,
        operation: FileOperation,
        isUndo: Bool,
        trash: Trash,
        fileManager: FileManager
    ) throws -> (strategy: MoveStrategy, replacedItem: URL?) {
        // Asked of the volume before anything is touched: whether the original
        // only has to be renamed, or copied and then removed, decides what it
        // takes for it to leave. A source that has gone is said as such first,
        // rather than as whatever reading its volume threw.
        guard exists(source) else {
            throw isUndo ? MoveError.filedFileGone(source) : MoveError.sourceGone(source)
        }
        // An undo moves back only the file its tidy put there. A file that has
        // since taken the name — the filed one deleted, a later tidy filing
        // another — is somebody else's, and "restored" would be a lie about it.
        if let expected = operation.expectedAtSource, !expected.matches(filedFile(at: source)) {
            throw MoveError.notTheFiledFile(source)
        }
        // A rename is only a rename for a file with nothing to lose. With the
        // user-selected executable entitlement, renaming a quarantined file in
        // the sandbox takes its flag away, and the sandbox refuses to put it
        // back, so a sorted download would skip Gatekeeper's first-launch check.
        // A copy keeps the flag. Measured on macOS 26; see docs/05.
        let mustCopy = try !isSameVolume(source, destination) || carriesQuarantine(source, fileManager: fileManager)

        // And whether it can leave at all, before a Replace sends anything to
        // the Trash. A source that had gone, or was locked, used to be found
        // only after the file it was replacing was already in the Trash, and
        // putting that one back is a move out of the Trash that the sandbox
        // usually refuses.
        try ensureCanLeave(source, wholeTree: mustCopy, fileManager: fileManager)

        var trashed: URL?
        if fileManager.fileExists(atPath: destination.path) {
            switch operation.resolution {
            case .replace:
                // Only the file the preview showed. One that arrived or changed
                // since is not what the user agreed to lose — and a replace
                // that carries no picture of the file at all cannot say which
                // file that was, so it loses nothing.
                guard let expected = operation.expectedAtDestination,
                      FileFingerprint(of: destination) == expected
                else {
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
            if !mustCopy {
                try fileManager.moveItem(at: source, to: destination)
                return (.move, trashed)
            }
            try copyVerifyDelete(from: source, to: destination, fileManager: fileManager)
            return (.copyThenDelete, trashed)
        } catch {
            // Put the replaced file back before reporting the failure. If even
            // that fails it is still in the Trash, so say so — silence would
            // leave the user hunting for it.
            guard let trashed else { throw error }
            // A copy kept at the destination — whole, beside an original only
            // partly removed, or a part that could not be cleared — has the
            // place. Putting the replaced file back there could only fail, and
            // its failure used to stand in for the one that says where the
            // copy and the original are.
            guard !exists(destination) else {
                throw MoveError.replacedFileLeftInTrash(destination, because: describe(error, moving: source))
            }
            do {
                try fileManager.moveItem(at: trashed, to: destination)
            } catch {
                throw MoveError.replaceFailedAfterTrashing(destination)
            }
            throw error
        }
    }

    /// Whether the item, or anything inside a folder or package, has the
    /// quarantine flag. Reading a flag never downloads a cloud placeholder.
    ///
    /// Anything inside that cannot be read counts as flagged: the copy is only
    /// slower, and a rename could lose a flag nobody saw.
    static func carriesQuarantine(_ url: URL, fileManager: FileManager) -> Bool {
        if hasQuarantineFlag(url) { return true }
        guard isDirectory(url) else { return false }
        var couldNotRead = false
        let contents = fileManager.enumerator(at: url, includingPropertiesForKeys: nil) { _, _ in
            couldNotRead = true
            return true
        }
        while let item = contents?.nextObject() as? URL {
            if hasQuarantineFlag(item) { return true }
        }
        return couldNotRead || contents == nil
    }

    private static func hasQuarantineFlag(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
        }
    }

    /// Cross-volume: `moveItem` is not atomic across volumes, so copy, verify the
    /// bytes landed, and only then remove the original.
    ///
    /// Removing a folder is not atomic either: `removeItem` deletes what it
    /// contains one item at a time and stops at the first it cannot delete. So
    /// the original is checked first, all of it, for anything that would stop
    /// it going; and if removing it fails anyway, what it lost is copied back
    /// from the copy before the copy is touched. The copy is the only complete
    /// version of the folder at that moment, and it was once deleted there —
    /// leaving files in neither place.
    ///
    /// - Parameter removeOriginal: how the original is removed. A parameter
    ///   only so a test can make it fail part-way, which the file system will
    ///   not do on demand.
    static func copyVerifyDelete(
        from source: URL,
        to destination: URL,
        fileManager: FileManager,
        removeOriginal: (URL) throws -> Void = { try FileManager().removeItem(at: $0) }
    ) throws {
        try ensureCanLeave(source, wholeTree: true, fileManager: fileManager)
        let sourceSummary = try summary(of: source)

        do {
            try fileManager.copyItem(at: source, to: destination)

            guard try summary(of: destination) == sourceSummary else {
                throw MoveError.copyVerificationFailed(source)
            }
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            // Something took the place between the look and the copy. Nothing
            // there is this call's, so nothing there is cleared away.
            throw MoveError.destinationOccupied(destination)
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

        // A copy is a new file, and a new file is born now. Rules that read the
        // date a file was created would otherwise treat every file filed onto
        // another disk as brand new.
        carryCreationDates(from: source, to: destination)

        do {
            try removeOriginal(source)
        } catch {
            try recoverFromFailedRemoval(of: source, copy: destination, fileManager: fileManager)
            throw error
        }
    }

    /// Puts things back after the original could not be removed: the original
    /// made whole from the copy, and only then the copy taken away.
    ///
    /// A single file is removed in one step or not at all, so for one the copy
    /// can simply go. A folder may have lost some of its contents first.
    private static func recoverFromFailedRemoval(
        of source: URL,
        copy: URL,
        fileManager: FileManager
    ) throws {
        if isDirectory(copy) {
            do {
                try restoreMissing(in: source, from: copy, fileManager: fileManager)
            } catch {
                // The original stays short of what it lost, and the copy is the
                // only place those files still are. It stays, and the message
                // says where both are.
                throw MoveError.originalPartlyRemoved(original: source, copy: copy)
            }
        }
        // A file the receipt says stayed put must not also be sitting at the
        // destination with nothing on record.
        do {
            try removeCopy(copy, fileManager: fileManager)
        } catch {
            throw MoveError.copyLeftBehind(copy)
        }
    }

    /// Copies back into a folder whatever is in its copy and no longer in it.
    private static func restoreMissing(in original: URL, from copy: URL, fileManager: FileManager) throws {
        guard fileManager.fileExists(atPath: original.path) || isSymbolicLink(original) else {
            try fileManager.copyItem(at: copy, to: original)
            return
        }
        let base = copy.standardizedFileURL.path
        guard let items = fileManager.enumerator(
            at: copy,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else { throw CocoaError(.fileReadUnknown) }

        for case let item as URL in items {
            let relative = String(item.standardizedFileURL.path.dropFirst(base.count + 1))
            let target = original.appending(path: relative)
            guard !fileManager.fileExists(atPath: target.path), !isSymbolicLink(target) else { continue }
            if isDirectory(item) {
                // Its contents follow, one at a time, as the walk reaches them.
                try fileManager.createDirectory(at: target, withIntermediateDirectories: false)
            } else {
                try fileManager.copyItem(at: item, to: target)
            }
        }
    }

    /// Removes a copy this call made, locks and all: `copyItem` carries a
    /// locked original's flags, and a read-only folder's permissions, across
    /// with it, and the copy is ours to remove — every part of it, not only
    /// the top, or a locked file inside a copied folder stops the removal half
    /// way.
    private static func removeCopy(_ url: URL, fileManager: FileManager) throws {
        guard fileManager.fileExists(atPath: url.path) || isSymbolicLink(url) else { return }
        makeRemovable(url)
        if isDirectory(url), let items = fileManager.enumerator(at: url, includingPropertiesForKeys: nil, options: []) {
            for case let item as URL in items {
                makeRemovable(item)
            }
        }
        try fileManager.removeItem(at: url)
    }

    /// Clears the locks on one item, and opens a folder for its own contents
    /// to be removed. Never follows a link: a link in a copy points at
    /// something that is not ours.
    private static func makeRemovable(_ url: URL) {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return }
            var info = stat()
            guard lstat(path, &info) == 0 else { return }
            if info.st_flags & Self.lockFlags != 0 {
                _ = lchflags(path, info.st_flags & ~Self.lockFlags)
            }
            if info.st_mode & S_IFMT == S_IFDIR {
                _ = chmod(path, info.st_mode | S_IRWXU)
            }
        }
    }

    // MARK: Whether something can leave

    /// Flags that stop an item being removed, or a folder's contents being
    /// removed: locked by the user or the system, or append-only.
    private static let lockFlags = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND)

    /// Throws unless `source` can be taken away from where it is — the item
    /// itself, and for a move between volumes everything inside it too.
    ///
    /// Asked before anything is copied or sent to the Trash, so the usual
    /// reasons a move would fail half way — a locked file deep in a package,
    /// a folder made read-only — are found while nothing has changed yet.
    static func ensureCanLeave(_ source: URL, wholeTree: Bool, fileManager: FileManager) throws {
        var info = stat()
        let found = source.withUnsafeFileSystemRepresentation { path in
            path.map { lstat($0, &info) == 0 } ?? false
        }
        guard found else { throw MoveError.sourceGone(source) }

        let isFolder = info.st_mode & S_IFMT == S_IFDIR
        guard info.st_flags & lockFlags == 0,
              fileManager.isDeletableFile(atPath: source.path),
              !isFolder || canEmpty(source)
        else {
            throw MoveError.originalNotRemovable(source, blocker: source.lastPathComponent)
        }
        guard wholeTree, isFolder else { return }

        guard let items = fileManager.enumerator(at: source, includingPropertiesForKeys: nil, options: []) else {
            throw MoveError.originalNotRemovable(source, blocker: source.lastPathComponent)
        }
        for case let item as URL in items {
            var itemInfo = stat()
            let readable = item.withUnsafeFileSystemRepresentation { path in
                path.map { lstat($0, &itemInfo) == 0 } ?? false
            }
            let blocked = !readable
                || itemInfo.st_flags & lockFlags != 0
                || (itemInfo.st_mode & S_IFMT == S_IFDIR && !canEmpty(item))
            if blocked {
                throw MoveError.originalNotRemovable(source, blocker: item.lastPathComponent)
            }
        }
    }

    /// Whether a folder's contents can be listed and taken out of it.
    private static func canEmpty(_ folder: URL) -> Bool {
        folder.withUnsafeFileSystemRepresentation { path in
            path.map { access($0, R_OK | W_OK | X_OK) == 0 } ?? false
        }
    }

    // MARK: Checking a copy

    /// How many items a file or folder holds and how many bytes its files
    /// come to — what a copy has to match before the original may go.
    ///
    /// A folder used to count as verified as soon as `copyItem` returned. Its
    /// contents are now counted too, so a copy that came up short is caught
    /// while the original is still whole.
    struct Summary: Equatable {
        var items = 0
        var bytes: Int64 = 0
    }

    static func summary(of url: URL) throws -> Summary {
        guard isDirectory(url) else {
            return Summary(items: 1, bytes: try fileSize(of: url))
        }
        var total = Summary(items: 1, bytes: 0)
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        guard let items = FileManager().enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [])
        else { throw CocoaError(.fileReadUnknown) }
        for case let item as URL in items {
            total.items += 1
            let values = try item.resourceValues(forKeys: keys)
            if values.isRegularFile == true {
                total.bytes += Int64(values.fileSize ?? 0)
            }
        }
        return total
    }

    /// Gives every item in a copy the creation date of the item it was copied
    /// from. Best effort: a date that cannot be set leaves the file as the
    /// copy made it, which is no worse than before.
    private static func carryCreationDates(from source: URL, to destination: URL) {
        func carry(_ from: URL, _ to: URL) {
            guard let created = try? from.resourceValues(forKeys: [.creationDateKey]).creationDate else { return }
            var values = URLResourceValues()
            values.creationDate = created
            var target = to
            try? target.setResourceValues(values)
        }
        carry(source, destination)
        guard isDirectory(source),
              let items = FileManager().enumerator(at: source, includingPropertiesForKeys: [.creationDateKey], options: [])
        else { return }
        let base = source.standardizedFileURL.path
        for case let item as URL in items {
            let relative = String(item.standardizedFileURL.path.dropFirst(base.count + 1))
            carry(item, destination.appending(path: relative))
        }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
            .map { $0.isDirectory == true && $0.isSymbolicLink != true } ?? false
    }

    /// A file as it is now, the way the journal keeps it.
    static func filedFile(at url: URL) -> FiledFile {
        FiledFile(
            identity: FolderIdentity.of(url),
            fingerprint: FileFingerprint(of: url),
            createdAt: try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
        )
    }

    /// Whether anything is at `url`, a link included, without following it.
    private static func exists(_ url: URL) -> Bool {
        url.withUnsafeFileSystemRepresentation { path in
            var info = stat()
            return path.map { lstat($0, &info) == 0 } ?? false
        }
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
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
    ///
    /// Each level is recorded as it is made, not when the whole chain is done:
    /// a chain that fails part-way — `Finance` made, `Finance/2026` refused for
    /// a full disk — has still made `Finance`, and a level nobody recorded is a
    /// level no undo removes.
    private static func createIntermediateDirectories(
        _ relativeDirectory: String,
        under root: URL,
        recordingInto created: inout Set<String>,
        fileManager: FileManager
    ) throws {
        var levels: [String] = []

        for component in RelativePath.components(of: relativeDirectory) {
            levels.append(component)
            let relativePath = RelativePath.joining(levels)
            let url = root.appending(path: relativePath, directoryHint: .isDirectory)
            guard !fileManager.fileExists(atPath: url.path) else { continue }

            try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
            created.insert(relativePath)
        }
    }

    private static func describe(_ error: any Error, moving source: URL) -> String {
        if let moveError = error as? MoveError {
            return moveError.description
        }
        // Foundation calls a path that is too long an invalid file name, and
        // names the folder it could not make — which reads as though the
        // folder's name, or the file's, were wrong.
        if isNameTooLong(error) {
            return MoveError.nameTooLong(source).description
        }
        return (error as NSError).localizedDescription
    }

    /// Whether the volume refused a name or a path for its length, however
    /// deep in the error that is said.
    static func isNameTooLong(_ error: any Error) -> Bool {
        var current: NSError? = error as NSError
        while let error = current {
            if error.domain == NSPOSIXErrorDomain, error.code == Int(ENAMETOOLONG) { return true }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}

public enum MoveError: Error, Equatable, Sendable, CustomStringConvertible, LocalizedError, ReplacedItemRestoreError {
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
    /// Nothing was copied or moved: something in the original — named by
    /// `blocker` — is locked or read-only, so it could not have been removed
    /// once copied.
    case originalNotRemovable(URL, blocker: String)
    /// Removing a folder's original failed part-way and what it lost could not
    /// be put back, so the complete copy was kept where it is.
    case originalPartlyRemoved(original: URL, copy: URL)
    /// The file the plan names is no longer where the preview found it.
    case sourceGone(URL)
    /// An undo found nothing where its tidy had left a file.
    case filedFileGone(URL)
    /// An undo found a different file where its tidy had left one.
    case notTheFiledFile(URL)
    /// The disk refused the name the file would have, or the path of folders
    /// it would go into, as too long; the file is where it was.
    case nameTooLong(URL)
    /// A Replace sent the file in the way to the Trash, and the move then
    /// failed leaving something in its place, so that file stayed in the
    /// Trash. `because` says what the move left, and where.
    case replacedFileLeftInTrash(URL, because: String)

    public var isGone: Bool {
        if case .trashedFileGone = self { return true }
        return false
    }

    /// Whether trying the same move again could only fail the same way: the
    /// file is not there, or is not the one the move was for.
    public var isFinal: Bool {
        switch self {
        case .sourceGone, .filedFileGone, .notTheFiledFile: true
        default: false
        }
    }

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
        case let .originalNotRemovable(url, blocker) where blocker == url.lastPathComponent:
            localised("\(url.lastPathComponent) is locked or read-only, so it was left where it is")
        case let .originalNotRemovable(url, blocker):
            localised(
                "\(url.lastPathComponent) was left where it is: \(blocker) inside it is locked or read-only"
            )
        case let .originalPartlyRemoved(original, copy):
            localised(
                "\(original.lastPathComponent) could only be partly removed after copying. Everything in it is in the copy at \(copy.deletingLastPathComponent().lastPathComponent); what is left of the original is still in \(original.deletingLastPathComponent().lastPathComponent)"
            )
        case let .sourceGone(url):
            localised("\(url.lastPathComponent) is no longer where the preview found it")
        case let .filedFileGone(url):
            localised("\(url.lastPathComponent) is no longer where the sort put it, so it could not be put back")
        case let .notTheFiledFile(url):
            localised(
                "The \(url.lastPathComponent) there now is not the one the sort filed, so it was left where it is"
            )
        case let .nameTooLong(url):
            localised(
                "\(url.lastPathComponent) was left where it is: its name, or the folders it would go into, are too long for that disk"
            )
        case let .replacedFileLeftInTrash(url, because):
            localised(
                "\(because). The \(url.lastPathComponent) it was replacing is in the Trash; use Put Back in the Finder to restore it"
            )
        }
    }

    public var errorDescription: String? { description }
}
