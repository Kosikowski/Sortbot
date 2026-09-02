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

    public func scan(_ request: ScanRequest) async throws -> ScanResult {
        let fileManager = FileManager()
        let candidates = try enumerateCandidates(
            root: request.sourceRoot,
            recursive: request.options.includesSubfolders,
            fileManager: fileManager
        )
        let inventory = buildInventory(
            destinationRoot: request.destinationRoot,
            directories: request.destinationDirectories,
            fileManager: fileManager
        )
        return ScanResult(candidates: candidates, inventory: inventory)
    }

    public func inventory(at root: URL, directories: [String]) async -> DestinationInventory {
        buildInventory(
            destinationRoot: root,
            directories: directories,
            fileManager: FileManager()
        )
    }

    private func enumerateCandidates(
        root: URL,
        recursive: Bool,
        fileManager: FileManager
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
            options: options
        ) else {
            throw ScanError.unreadableFolder(root)
        }

        let rootPath = root.standardizedFileURL.path
        var candidates: [FileCandidate] = []

        for case let url as URL in enumerator {
            guard let relativePath = Self.relativePath(of: url, under: rootPath) else { continue }
            candidates.append(makeCandidate(url: url, relativePath: relativePath))
        }

        // Enumeration order is filesystem order; sorting keeps a plan stable
        // across runs so the preview a user approved is the plan that runs.
        return candidates.sorted { $0.relativePath < $1.relativePath }
    }

    private func makeCandidate(url: URL, relativePath: String) -> FileCandidate {
        let values = try? url.resourceValues(forKeys: Set(Self.resourceKeys))

        return FileCandidate(
            relativePath: relativePath,
            type: values?.contentType.map(Self.descriptor(for:)),
            byteSize: Int64(values?.fileSize ?? 0),
            createdAt: values?.creationDate,
            modifiedAt: values?.contentModificationDate,
            addedAt: values?.addedToDirectoryDate,
            isPackage: values?.isPackage ?? false,
            isDirectory: values?.isDirectory ?? false,
            isHidden: values?.isHidden ?? false,
            isSymbolicLink: values?.isSymbolicLink ?? false,
            tags: values?.tagNames ?? [],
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
    private static func cloudStatus(from values: URLResourceValues?) -> CloudStatus {
        guard values?.isUbiquitousItem == true else { return .local }

        switch values?.ubiquitousItemDownloadingStatus {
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
    private func buildInventory(
        destinationRoot: URL,
        directories: [String],
        fileManager: FileManager
    ) -> DestinationInventory {
        var namesByDirectory: [String: Set<String>] = [:]

        func listNames(at relativePath: String) -> Set<String>? {
            let url = relativePath.isEmpty
                ? destinationRoot
                : destinationRoot.appending(path: relativePath, directoryHint: .isDirectory)
            guard let contents = try? fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ) else {
                return nil
            }
            return Set(contents.map(\.lastPathComponent))
        }

        namesByDirectory[""] = listNames(at: "") ?? []

        let rootChildren = (try? fileManager.contentsOfDirectory(
            at: destinationRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: []
        )) ?? []
        for entry in rootChildren {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            guard values?.isDirectory == true, values?.isPackage != true else { continue }
            namesByDirectory[entry.lastPathComponent] = listNames(at: entry.lastPathComponent) ?? []
        }

        for directory in directories where namesByDirectory[directory] == nil {
            // A directory that does not exist yet simply has no names to clash
            // with; recording it as empty keeps lookups uniform.
            namesByDirectory[directory] = listNames(at: directory) ?? []
        }

        return DestinationInventory(namesByDirectory: namesByDirectory)
    }

    private static func relativePath(of url: URL, under rootPath: String) -> String? {
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath + "/") else { return nil }
        return String(path.dropFirst(rootPath.count + 1))
    }
}

public enum ScanError: Error, Equatable, Sendable {
    case unreadableFolder(URL)
}
