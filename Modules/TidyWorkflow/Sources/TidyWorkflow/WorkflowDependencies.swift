import AppKit
import Bookmarks
public import Foundation
public import TidyApplication
public import TidyDomain
import TidyFileSystem
public import TidyPersistence
public import TidyUI

/// The seams `AppTidyWorkflow` is built on.
///
/// The composition root otherwise names only concrete production types, which
/// left the one class in the app target holding real logic — grant minting,
/// access-lost bookkeeping, deciding which folder an undo reads — impossible to
/// drive without a sandbox, a real Application Support directory and a live
/// on-device model. Each protocol below is exactly what that class uses and
/// nothing more; the production types satisfy them as they already stand.

/// The coordinator, as the workflow asks for it.
public protocol TidyCoordinating: Sendable {
    func preview(
        folder: FolderReference,
        destination: FolderReference?,
        rules: RuleSet,
        exclusions: ExclusionPolicy,
        options: TidyOptions,
        watch: WatchPolicy,
        acceptedSuggestions: [String: String]
    ) async throws -> TidyPlan

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        destination: FolderReference?,
        options: TidyOptions
    ) async throws -> TidyReceipt

    func undo(
        recordID: UUID,
        folder: FolderReference,
        destination: FolderReference?
    ) async throws -> UndoReceipt

    func history() async throws -> [TidyRecord]
    func unfinishedTidies() async throws -> [TidyIntent]
    /// True while a tidy or undo is between being asked for and being recorded.
    var isWorkInFlight: Bool { get async }
    func historyWasLost() async -> Bool
    func clearHistory() async throws
    /// Runs `work` as work a quit waits for, so what happens just after a tidy
    /// or an undo — the free tidy counted or given back — is not cut off.
    func holdingQuit<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T
}

extension TidyCoordinating {
    /// For a coordinator nothing quits under.
    public func holdingQuit<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
        try await work()
    }
}

extension TidyCoordinator: TidyCoordinating {}

/// The persisted state, as the workflow asks for it.
public protocol FolderStateStoring: Sendable {
    func currentState() async -> AppState
    /// `identity` is the directory's own identity on its volume, so a folder
    /// renamed since it was last handed over is still the one remembered.
    func remember(url: URL, bookmark: Data, identity: String?, now: Date) async throws -> RememberedFolder
    func markAccessLost(id: FolderID) async throws
    /// Stamps a folder as used now, so the lists that offer folders put the
    /// one just opened first.
    func markUsed(id: FolderID, now: Date) async throws
    /// Adds one file to the ignore list, so no tidy proposes moving it again.
    func addIgnoredPath(_ relativePath: String) async throws
    /// Lets go of the grants of forgotten folders that `referenced` does not
    /// name.
    func pruneRetiredFolders(keeping referenced: Set<FolderID>) async throws
}

extension AppStateStore: FolderStateStoring {
    /// Spelled out here rather than left to the generic `update`, so the seam
    /// exposes the one change the workflow makes and not the whole state.
    public func addIgnoredPath(_ relativePath: String) throws {
        try update { $0.exclusions.ignoredRelativePaths.insert(relativePath) }
    }

    public func markUsed(id: FolderID, now: Date) throws {
        try update { state in
            guard let index = state.folders.firstIndex(where: { $0.id == id }) else { return }
            state.folders[index].lastUsedAt = now
        }
    }
}

/// Shows a folder to the user in the Finder.
///
/// A seam because it is a system side effect: a test asserting the history
/// offers to open a folder must not open one.
public protocol FinderRevealing: Sendable {
    func reveal(_ url: URL)
}

public struct WorkspaceFinder: FinderRevealing {
    public init() {}

    public func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

/// What the app has to say about the files in a plan, if anything.
public protocol SuggestionProviding: Sendable {
    var availability: IntelligenceAvailability { get async }
    func suggestions(
        for plan: TidyPlan,
        rules: RuleSet,
        folder: FolderReference
    ) async -> [CategorySuggestion]
}

extension CategorySuggestionService: SuggestionProviding {}

/// Turning a URL the user just handed us into a grant that outlives the launch.
///
/// A seam because both halves touch the sandbox: minting reaches for a
/// security-scoped bookmark, and giving a URL back stops whatever scope the
/// system started for it. A test that could do neither could not reach anything
/// either method guards.
public protocol BookmarkMaking: Sendable {
    /// Mints a bookmark and gives the URL's grant back, whether or not the
    /// mint worked.
    func makeBookmark(for url: URL, origin: FolderOrigin) async throws -> Data
    /// Gives back the grant of a URL that will not be kept.
    func setAside(_ url: URL, origin: FolderOrigin)
    /// The folder's identity on its volume, read while its grant is still open
    /// — before `makeBookmark`, which gives the grant back.
    func identity(of url: URL, origin: FolderOrigin) -> String?
    /// Whether what was handed over is a folder that can be tidied — not a
    /// file, and not a document package. Read while its grant is open, like
    /// the identity, and only once the drop has been taken: reading a dropped
    /// URL while the drag is still being judged voids its grant.
    func isFolder(_ url: URL, origin: FolderOrigin) -> Bool
}

public struct SecurityScopedBookmarks: BookmarkMaking {
    private let grants = FolderGrants()

    public init() {}

    public func makeBookmark(for url: URL, origin: FolderOrigin) async throws -> Data {
        try await grants.makeBookmark(for: Grant(url: url, origin: origin.grantOrigin))
    }

    public func setAside(_ url: URL, origin: FolderOrigin) {
        grants.relinquish(Grant(url: url, origin: origin.grantOrigin))
    }

    /// A drop and a Finder open arrive with their scope started; an open
    /// panel's never does, so it is started here for the one read and
    /// stopped straight after — a balanced pair, which leaves the grant the
    /// bookmark mint then balances exactly as it was.
    public func identity(of url: URL, origin: FolderOrigin) -> String? {
        let started = origin == .fileImporter && url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        return FolderIdentity.of(url)
    }

    /// Judged by what a link points at: a link to a folder — `~/Dropbox`
    /// made one by hand, say — reads as no folder at all of itself, and was
    /// turned away.
    public func isFolder(_ url: URL, origin: FolderOrigin) -> Bool {
        let started = origin == .fileImporter && url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resolvingSymlinksInPath()
            .resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        else {
            // Nothing could be read about it. The scan finds out properly, and
            // says so; refusing here would blame a folder for a hiccup.
            return true
        }
        return values.isDirectory == true && values.isPackage != true
    }
}

private extension FolderOrigin {
    var grantOrigin: Grant.Origin {
        switch self {
        case .drop: .appKitDrop
        case .fileImporter: .fileImporter
        case .finder: .finderOpen
        }
    }
}
