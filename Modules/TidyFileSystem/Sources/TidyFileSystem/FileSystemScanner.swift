public import Foundation
public import TidyApplication
public import TidyDomain
internal import UniformTypeIdentifiers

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

    public init() {}

    /// Reads the folder, off the cooperative pool and stoppable.
    ///
    /// Every line below this is synchronous `FileManager` work with no
    /// suspension in it, so running it inline would hold one of the pool's
    /// threads for the length of the folder. Cancellation is checked between
    /// entries: a preview nobody is waiting for should stop reading a hundred
    /// thousand files, and the enclosing task is the only thing that knows.
    public func scan(_ request: ScanRequest) async throws -> ScanResult {
        try await BlockingWork.runCancellable { isCancelled in
            let fileManager = FileManager()
            let unreadable = UnreadableEntryLog()

            let candidates = try Self.enumerateCandidates(
                root: request.sourceRoot,
                recursive: request.options.includesSubfolders,
                fileManager: fileManager,
                unreadable: unreadable,
                isCancelled: isCancelled
            )
            let inventory = Self.buildInventory(
                destinationRoot: request.destinationRoot,
                directories: request.destinationDirectories,
                fileManager: fileManager,
                unreadable: unreadable
            )

            // Everything the scan could not read is reported together, and
            // reported as a failure: a plan built from a folder we could only
            // partly see would present itself as the whole account of that
            // folder.
            guard unreadable.isEmpty else { throw ScanError.unreadableEntries(unreadable.entries) }
            return ScanResult(candidates: candidates, inventory: inventory)
        }
    }

    public func inventory(at root: URL, directories: [String]) async -> DestinationInventory {
        // No issue log: this call answers "what names are already there?" for
        // directories chosen after classification, and it cannot throw. A
        // directory it fails to read is left out, and the clash it would have
        // predicted then surfaces at the move itself, which refuses to write
        // over a file it was not told about.
        let inventory = try? await BlockingWork.run {
            Self.buildInventory(
                destinationRoot: root,
                directories: directories,
                fileManager: FileManager(),
                unreadable: nil
            )
        }
        return inventory ?? .empty
    }

    private static func enumerateCandidates(
        root: URL,
        recursive: Bool,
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
            do {
                if let candidate = try makeCandidate(url: url, relativePath: relativePath) {
                    candidates.append(candidate)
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
    private static func cloudStatus(from values: URLResourceValues) -> CloudStatus {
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

        /// The names in one directory, or `nil` when it exists but could not be
        /// read. A directory that is not there yet is not a failure: it has
        /// nothing to clash with, which is what an empty set says.
        func listNames(at relativePath: String) -> Set<String>? {
            let url = relativePath.isEmpty
                ? destinationRoot
                : destinationRoot.appending(path: relativePath, directoryHint: .isDirectory)
            do {
                let contents = try fileManager.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: []
                )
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

        return DestinationInventory(namesByDirectory: namesByDirectory)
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
    case unreadableFolder(URL)
    /// Parts of the folder could not be read. The scan is refused rather than
    /// returned short: files nobody could see would otherwise be reported as
    /// files that are not there.
    case unreadableEntries([UnreadableEntry])
}

/// `LocalizedError` rather than `CustomStringConvertible` because this error
/// escapes the module: the UI's last resort is `localizedDescription`, which
/// honours only this conformance — a description would never be read.
extension ScanError: LocalizedError {
    /// How many unreadable places are named before the rest become an ellipsis.
    private static let namedEntryLimit = 5

    public var errorDescription: String? {
        switch self {
        case let .unreadableFolder(url):
            localised("The folder \(url.lastPathComponent) could not be read")
        case let .unreadableEntries(entries):
            localised("Some of the folder could not be read: \(Self.listing(entries))")
        }
    }

    private static func listing(_ entries: [UnreadableEntry]) -> String {
        var names = entries.prefix(namedEntryLimit).map(\.url.lastPathComponent)
        if entries.count > namedEntryLimit {
            names.append("…")
        }
        return names.joined(separator: ", ")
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

    var isEmpty: Bool { entries.isEmpty }

    func record(_ url: URL, _ error: any Error) {
        record(url, reason: (error as NSError).localizedDescription)
    }

    func record(_ url: URL, reason: String) {
        let entry = UnreadableEntry(url: url.standardizedFileURL, reason: reason)
        guard !entries.contains(entry) else { return }
        entries.append(entry)
    }
}
