public import Foundation
public import TidyApplication
internal import TidyDomain
internal import UniformTypeIdentifiers
internal import Darwin

/// Reads a folder with `FileManager`, never Spotlight.
///
/// Spotlight is what makes the incumbent silently sort nothing in unindexed
/// folders; direct enumeration always sees what is actually there.
public struct FileSystemScanner: FolderScanning {
    private static let resourceKeys: [URLResourceKey] = [
        .contentTypeKey,
        .fileSizeKey,
        .totalFileAllocatedSizeKey,
        .creationDateKey,
        .contentModificationDateKey,
        .addedToDirectoryDateKey,
        .isPackageKey,
        .isDirectoryKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .tagNamesKey,
        .isUbiquitousItemKey,
        .ubiquitousItemDownloadingStatusKey
    ]

    /// The sizes read by this scanner, kept for its next scan. One scanner
    /// lives as long as the app, so a watched folder's refreshes share it.
    private let sizes: PixelSizeMemory
    private let measure: @Sendable (URL) -> ImageSizeReader.Measurement
    private let status: @Sendable (URL) -> FileStatus?
    private let isVolumeRoot: @Sendable (URL) -> Bool
    private let isReadOnly: @Sendable (URL) -> Bool

    /// What macOS keeps at the top of every drive, skipped whatever the
    /// exclusions say: hidden files can be switched on, and these still are not
    /// the person's to sort.
    static let volumeHousekeeping: Set<String> = [
        ".spotlight-v100", ".fseventsd", ".trashes", ".temporaryitems", ".documentrevisions-v100"
    ]

    /// What a bootable drive's system is made of. Only on a drive that has a
    /// system: on a data drive, "Library" is just a folder.
    static let bootableSystemFolders: Set<String> = [
        "system", "library", "users", "applications", "private", "usr", "bin", "sbin", "opt", "cores"
    ]

    /// Names at the top of `root` a scan leaves alone, in lower case. Nothing
    /// unless `root` is the top of a drive.
    static func leftAloneAtTop(
        of root: URL,
        isVolumeRoot: (URL) -> Bool,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Set<String> {
        guard isVolumeRoot(root) else { return [] }
        let marker = root.appending(path: "System/Library/CoreServices/SystemVersion.plist").path
        return fileExists(marker) ? volumeHousekeeping.union(bootableSystemFolders) : volumeHousekeeping
    }

    public init() {
        self.init(measure: ImageSizeReader.measure)
    }

    /// With the measuring and the file system stood in for, so a test can
    /// count the reads and play a dataless file.
    init(
        measure: @escaping @Sendable (URL) -> ImageSizeReader.Measurement,
        memory: PixelSizeMemory = PixelSizeMemory(),
        status: @escaping @Sendable (URL) -> FileStatus? = FileStatus.of,
        isVolumeRoot: @escaping @Sendable (URL) -> Bool = { url in
            (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true
        },
        isReadOnly: @escaping @Sendable (URL) -> Bool = { url in
            (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
        }
    ) {
        self.measure = measure
        self.sizes = memory
        self.status = status
        self.isVolumeRoot = isVolumeRoot
        self.isReadOnly = isReadOnly
    }

    /// Reads the folder, off the cooperative pool and stoppable.
    ///
    /// Every line below this is synchronous `FileManager` work with no
    /// suspension in it, so running it inline would hold one of the pool's
    /// threads for the length of the folder. Cancellation is checked between
    /// entries: a preview nobody is waiting for should stop reading a hundred
    /// thousand files, and the enclosing task is the only thing that knows.
    public func isOnReadOnlyDrive(_ folder: URL) -> Bool {
        isReadOnly(folder)
    }

    public func scan(_ request: ScanRequest) async throws -> ScanResult {
        try await BlockingWork.runCancellable { isCancelled in
            let fileManager = FileManager()
            let unreadable = UnreadableEntryLog()

            let sizes = self.sizes
            let measure = self.measure
            let statusOf = self.status
            let exclusions = request.exclusions
            let scan = sizes.beginScan()
            let sizeOf: ((FileCandidate, URL) -> PixelSize?)? = request.readsPixelSizes
                ? { candidate, url in
                    // Asked twice whether the file is all here: of the cloud
                    // status the enumeration read, and of the file system's
                    // own dataless flag — a File Provider that did not report
                    // its placeholder as one must not get it downloaded.
                    guard Self.isWorthMeasuring(candidate, excluding: exclusions),
                          let status = statusOf(url), !status.isDataless
                    else { return nil }
                    return sizes.size(for: status, scan: scan) { measure(url) }
                }
                : nil
            let candidates = try Self.enumerateCandidates(
                root: request.sourceRoot,
                recursive: request.options.includesSubfolders,
                exclusions: exclusions,
                skipping: request.skippedSubtrees,
                leavingAlone: Self.leftAloneAtTop(of: request.sourceRoot, isVolumeRoot: isVolumeRoot),
                sizeOf: sizeOf,
                fileManager: fileManager,
                unreadable: unreadable,
                isCancelled: isCancelled
            )

            // Nothing is inventoried here. Which directories matter is only
            // known once the files have been classified — a dated rule's folder
            // depends on the files themselves — so a scan that guessed at them
            // listed the destination once for an answer nobody read, and
            // `inventory(at:directories:)` listed it again for the one they did.
            //
            // Everything the scan could not read is handed back together, for
            // the plan to say so above itself. It used to be thrown, which kept
            // a partial account from passing as a whole one — and also left a
            // user with a single unreadable file unable to tidy the folder at
            // all, with nothing they could do about it.
            return ScanResult(
                candidates: candidates,
                unreadableItems: unreadable.entries.map(\.url.lastPathComponent)
            )
        }
    }

    /// The names already present where files are about to land, and the
    /// directories that would not be listed.
    ///
    /// Both, from one listing. A directory that cannot be read is reported
    /// rather than quietly left out: an inventory that under-reports is how a
    /// file gets planned on top of one that was already there, and the move
    /// then refuses it — which tells the user at the point where it is too late
    /// to have chosen differently.
    public func inventory(at root: URL, directories: [String]) async -> InventoryResult {
        let result = try? await BlockingWork.run {
            let unreadable = UnreadableEntryLog()
            let inventory = Self.buildInventory(
                destinationRoot: root,
                directories: directories,
                fileManager: FileManager(),
                unreadable: unreadable
            )
            return InventoryResult(
                inventory: inventory,
                unreadableItems: unreadable.entries.map(\.url.lastPathComponent)
            )
        }
        return result ?? InventoryResult(inventory: .empty)
    }

    private static func enumerateCandidates(
        root: URL,
        recursive: Bool,
        exclusions: ExclusionPolicy,
        skipping skippedSubtrees: Set<String>,
        leavingAlone leftAlone: Set<String>,
        sizeOf: ((FileCandidate, URL) -> PixelSize?)?,
        fileManager: FileManager,
        unreadable: UnreadableEntryLog,
        isCancelled: @Sendable () -> Bool
    ) throws -> [FileCandidate] {
        // `enumerator(at:)` happily returns an empty enumerator for a folder that
        // does not exist, which would report "nothing to tidy" for a deleted
        // folder or a lost grant. Checking first turns that silence into an error.
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw ScanError.unreadableFolder(root)
        }

        // Refused at the door, usually "Don't Allow" on the macOS alert. Carried
        // on with, this read as an empty folder with nothing to sort, and the
        // person was never told what would put it right.
        if let directory = opendir(root.path) {
            closedir(directory)
        } else if errno == EPERM || errno == EACCES {
            throw ScanError.accessDenied(root)
        }

        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !recursive {
            options.insert(.skipsSubdirectoryDescendants)
        }

        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: Self.resourceKeys,
            options: options,
            // Without a handler, enumeration stops dead at the first directory
            // it cannot read and returns what it had — silently reporting a
            // fraction of the folder as all of it.
            errorHandler: { url, error in
                unreadable.record(url, error)
                // Carry on, so the report names every unreadable place rather
                // than only the first one the user would have to fix.
                return true
            }
        ) else {
            throw ScanError.unreadableFolder(root)
        }

        // Every spelling of the root. The enumerator reports paths canonically
        // (`/private/var/…`) while URL standardisation gives the short form
        // (`/var/…`), and an entry has to be placed inside the folder under
        // whichever of the two it arrives in.
        let rootPaths = [
            try? root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath,
            root.standardizedFileURL.path,
            root.path
        ].compactMap(\.self)
        var candidates: [FileCandidate] = []

        for case let url as URL in enumerator {
            // Between entries, because a synchronous enumeration cannot be
            // interrupted inside one. A folder nobody is waiting for any more
            // should stop being read, not read to the end and thrown away.
            if isCancelled() { throw CancellationError() }
            guard let relativePath = Self.relativePath(of: url, under: rootPaths) else {
                // An entry the enumerator produced from this root always sits
                // inside it. If one ever does not, saying so beats dropping a
                // file from the account of the folder without a word.
                unreadable.record(url, reason: "Not inside the folder being scanned.")
                continue
            }
            if skippedSubtrees.contains(relativePath) || leftAlone.contains(relativePath.lowercased()) {
                enumerator.skipDescendants()
                continue
            }
            do {
                if let candidate = try makeCandidate(url: url, relativePath: relativePath) {
                    candidates.append(sizeOf.map { candidate.withPixelSize($0(candidate, url)) } ?? candidate)
                    // A folder the plan leaves alone is listed, so the plan can
                    // say it is leaving it alone, and not entered: everything in
                    // a `.git` or a `node_modules` is left with it, and reading
                    // thousands of entries only for each to be skipped was the
                    // cost of every preview of a Downloads with a project in it.
                    if candidate.isDirectory, exclusions.excludes(candidate) {
                        enumerator.skipDescendants()
                    }
                }
            } catch {
                unreadable.record(url, error)
            }
        }

        // Enumeration order is filesystem order; sorting keeps a plan stable
        // across runs so the preview a user approved is the plan that runs.
        return candidates.sorted { $0.relativePath < $1.relativePath }
    }

    /// Reads one entry's metadata, or `nil` when the entry is no longer there.
    ///
    /// A file that disappears between being listed and being read — a download
    /// finishing, a browser renaming its part-file — is not a failure: there is
    /// simply nothing left to tidy. Every other failure is thrown, because
    /// defaulted metadata describes a visible, zero-byte, non-symlink file that
    /// nothing on disk matches, and a rule matching that description would move
    /// something it was never meant to touch.
    static func makeCandidate(url: URL, relativePath: String) throws -> FileCandidate? {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: Set(Self.resourceKeys))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }

        return FileCandidate(
            relativePath: relativePath,
            type: values.contentType.map(Self.descriptor(for:)),
            byteSize: Int64(values.fileSize ?? 0),
            createdAt: values.creationDate,
            modifiedAt: values.contentModificationDate,
            addedAt: values.addedToDirectoryDate,
            isPackage: values.isPackage ?? false,
            isDirectory: values.isDirectory ?? false,
            isHidden: values.isHidden ?? false,
            isSymbolicLink: values.isSymbolicLink ?? false,
            tags: values.tagNames ?? [],
            cloudStatus: Self.cloudStatus(from: values)
        )
    }

    /// Whether a file is worth opening to measure, by what the scan already
    /// knows of it.
    ///
    /// Only an image, by its type: a header read of anything else is a wasted
    /// open, and a folder is never a picture whatever it claims. Only one the
    /// plan will consider: an excluded file goes nowhere, whatever its size.
    /// And only one the cloud keys say is all here — the file system is asked
    /// too, before it is opened.
    static func isWorthMeasuring(_ candidate: FileCandidate, excluding exclusions: ExclusionPolicy) -> Bool {
        candidate.cloudStatus == .local
            && !candidate.isDirectory
            && candidate.type?.conforms(to: "public.image") == true
            && !exclusions.excludes(candidate)
    }

    /// The full transitive conformance chain, so the domain can ask
    /// "does this conform to public.image?" without linking the framework.
    private static func descriptor(for type: UTType) -> FileTypeDescriptor {
        FileTypeDescriptor(
            identifier: type.identifier,
            conformsTo: Set(type.supertypes.map(\.identifier))
        )
    }

    /// Placeholder detection covers iCloud *and* third-party File Providers:
    /// both report through the ubiquitous-item keys.
    ///
    /// `fileSize` is not a materialisation signal — a dataless file reports its
    /// full logical size — so the downloading status is what decides.
    static func cloudStatus(from values: URLResourceValues) -> CloudStatus {
        guard values.isUbiquitousItem == true else { return .local }

        switch values.ubiquitousItemDownloadingStatus {
        case .some(.current), .some(.downloaded):
            return .local
        case .some(.notDownloaded):
            return .dataless
        default:
            return .downloading
        }
    }

    /// Names already present where files are about to land: the destination root
    /// itself, its immediate subdirectories, and every directory the rules
    /// target — the last of these matters because a category can be pointed at a
    /// nested path such as "Media/Images".
    private static func buildInventory(
        destinationRoot: URL,
        directories: [String],
        fileManager: FileManager,
        unreadable: UnreadableEntryLog?
    ) -> DestinationInventory {
        var namesByDirectory: [String: Set<String>] = [:]
        var fingerprints: [String: [String: FileFingerprint]] = [:]

        /// The names in one directory, or `nil` when it exists but could not be
        /// read. A directory that is not there yet is not a failure: it has
        /// nothing to clash with, which is what an empty set says.
        ///
        /// Each file is fingerprinted too, because these are the files a
        /// *Replace* could be aimed at and the move checks it is aimed at the
        /// same one.
        func listNames(at relativePath: String) -> Set<String>? {
            let url = relativePath.isEmpty
                ? destinationRoot
                : destinationRoot.appending(path: relativePath, directoryHint: .isDirectory)
            do {
                let contents = try fileManager.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys:
                        [.isDirectoryKey] + Array(FileFingerprint.resourceKeys),
                    options: []
                )
                for item in contents {
                    fingerprints[relativePath, default: [:]][item.lastPathComponent] =
                        FileFingerprint(of: item)
                }
                return Set(contents.map(\.lastPathComponent))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return []
            } catch {
                unreadable?.record(url, error)
                return nil
            }
        }

        // The root and the directories the rules actually target are where a
        // clash can happen, so failing to read one of them is reported: an
        // inventory that under-reports is how a file gets planned on top of one
        // that was already there.
        for directory in [""] + directories where namesByDirectory[directory] == nil {
            namesByDirectory[directory] = listNames(at: directory) ?? []
        }

        // The root's other subfolders are filled in for free, best effort: one
        // that cannot be read is a folder no rule is aiming at, so it has no
        // bearing on this plan.
        let rootChildren = (try? fileManager.contentsOfDirectory(
            at: destinationRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: []
        )) ?? []
        for entry in rootChildren where namesByDirectory[entry.lastPathComponent] == nil {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            guard values?.isDirectory == true, values?.isPackage != true else { continue }
            namesByDirectory[entry.lastPathComponent] = (try? fileManager.contentsOfDirectory(
                at: entry,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ))
            .map { Set($0.map(\.lastPathComponent)) } ?? []
        }

        return DestinationInventory(namesByDirectory: namesByDirectory, fingerprints: fingerprints)
    }

    /// Where an enumerated entry sits inside the folder being scanned.
    ///
    /// Every spelling of the entry is tried against every spelling of the root,
    /// because standardising is not a text operation: it consults the file
    /// system, and a symbolic link whose target is gone comes back untouched
    /// while its siblings come back shortened. Matching one spelling against one
    /// other dropped exactly those links from the scan, without a word.
    private static func relativePath(of url: URL, under rootPaths: [String]) -> String? {
        for path in [url.path, url.standardizedFileURL.path] {
            for rootPath in rootPaths where path.hasPrefix(rootPath + "/") {
                return String(path.dropFirst(rootPath.count + 1))
            }
        }
        return nil
    }
}

/// Something a scan could not read, and why.
public struct UnreadableEntry: Hashable, Sendable {
    public let url: URL
    /// What went wrong, in the system's own words where it has any, so a report
    /// says what actually happened rather than a guess at it.
    public let reason: String

    public init(url: URL, reason: String) {
        self.url = url
        self.reason = reason
    }
}

public enum ScanError: Error, Equatable, Sendable {
    /// The folder itself could not be read — deleted, or the grant has gone.
    /// Refused, because there is no account of it to give at all.
    case unreadableFolder(URL)
    /// macOS or the folder's permissions refused to list it.
    case accessDenied(URL)
}

/// `LocalizedError` rather than `CustomStringConvertible` because this error
/// escapes the module: the UI's last resort is `localizedDescription`, which
/// honours only this conformance — a description would never be read.
extension ScanError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case let .unreadableFolder(url):
            localised("The folder \(url.lastPathComponent) could not be read")
        case let .accessDenied(url):
            localised("Sortbot isn't allowed to read “\(url.lastPathComponent)”. Allow it in System Settings, under Privacy & Security, then open the folder again.")
        }
    }
}

/// Gathers what a scan could not read.
///
/// A reference type because the enumerator reports its failures through a
/// callback, which has nowhere to return them to. It is confined to one scan
/// call and never crosses a thread: `FileManager.enumerator` calls the handler
/// on the thread doing the enumerating.
final class UnreadableEntryLog {
    private(set) var entries: [UnreadableEntry] = []

    func record(_ url: URL, _ error: any Error) {
        record(url, reason: (error as NSError).localizedDescription)
    }

    func record(_ url: URL, reason: String) {
        let entry = UnreadableEntry(url: url.standardizedFileURL, reason: reason)
        guard !entries.contains(entry) else { return }
        entries.append(entry)
    }
}
