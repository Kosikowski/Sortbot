import Foundation
import Testing
import TidyApplication
import TidyDomain
import TidyIntelligence
import TidyPersistence
import TidyUI
@testable import Sortbot

// MARK: Doubles

/// Records what the workflow asked the coordinator to do, and replays a script.
private final class CoordinatorSpy: TidyCoordinating, @unchecked Sendable {
    private let lock = NSLock()

    struct UndoCall: Sendable {
        let recordID: UUID
        let folder: FolderReference
        let destination: FolderReference?
    }

    struct PreviewCall: Sendable {
        let folder: FolderReference
        let destination: FolderReference?
        let rules: RuleSet
        let exclusions: ExclusionPolicy
        let options: TidyOptions
        let watch: WatchPolicy
        let acceptedSuggestions: [String: String]
    }

    private var _previews: [PreviewCall] = []
    private var _undos: [UndoCall] = []
    private var _executes: [TidyOptions] = []
    private var _executeDestinations: [FolderReference?] = []

    var previews: [PreviewCall] { lock.withLock { _previews } }
    var undos: [UndoCall] { lock.withLock { _undos } }
    var executes: [TidyOptions] { lock.withLock { _executes } }
    var executeDestinations: [FolderReference?] { lock.withLock { _executeDestinations } }

    var previewError: (any Error)?
    /// What an execute reports having moved, and what an undo reports.
    var movedCount = 0
    var undoState: UndoState = .fullyUndone
    var records: [TidyRecord] = []
    var intents: [TidyIntent] = []

    func preview(
        folder: FolderReference,
        destination: FolderReference?,
        rules: RuleSet,
        exclusions: ExclusionPolicy,
        options: TidyOptions,
        watch: WatchPolicy,
        acceptedSuggestions: [String: String]
    ) async throws -> TidyPlan {
        lock.withLock {
            _previews.append(
                PreviewCall(
                    folder: folder,
                    destination: destination,
                    rules: rules,
                    exclusions: exclusions,
                    options: options,
                    watch: watch,
                    acceptedSuggestions: acceptedSuggestions
                )
            )
        }
        if let previewError { throw previewError }
        return TidyPlan()
    }

    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        destination: FolderReference?,
        options: TidyOptions
    ) async throws -> TidyReceipt {
        lock.withLock {
            _executes.append(options)
            _executeDestinations.append(destination)
        }
        return TidyReceipt(
            recordID: UUID(),
            movedCount: movedCount,
            folderCount: 0,
            failures: [],
            duration: 0
        )
    }

    func undo(
        recordID: UUID,
        folder: FolderReference,
        destination: FolderReference?
    ) async throws -> UndoReceipt {
        lock.withLock {
            _undos.append(
                UndoCall(recordID: recordID, folder: folder, destination: destination)
            )
        }
        return UndoReceipt(
            recordID: recordID,
            restoredCount: 0,
            failures: [],
            state: undoState
        )
    }

    /// Stands in for a journal that cannot be read back.
    var historyError: (any Error)?
    func history() async throws -> [TidyRecord] {
        if let historyError { throw historyError }
        return lock.withLock { records }
    }
    func unfinishedTidies() async throws -> [TidyIntent] { lock.withLock { intents } }
    /// Stands in for a tidy part way through.
    var workInFlight = false
    var isWorkInFlight: Bool { get async { lock.withLock { workInFlight } } }
    /// Stands in for a journal file that could not be read at all.
    var lostHistory = false
    func historyWasLost() async -> Bool { lock.withLock { lostHistory } }
    func clearHistory() async throws { lock.withLock { records.removeAll() } }

    /// How deep the caller is in work a quit waits for, as each thing it does
    /// happens — so a test can ask what was done inside it.
    private var _held = 0
    var held: Int { lock.withLock { _held } }

    func holdingQuit<T: Sendable>(_ work: @Sendable () async throws -> T) async rethrows -> T {
        lock.withLock { _held += 1 }
        defer { lock.withLock { _held -= 1 } }
        return try await work()
    }
}

/// In-memory state, with the two writes the workflow makes observable.
private final class StateStoreSpy: FolderStateStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _state: AppState
    private var _remembered: [(url: URL, bookmark: Data, now: Date)] = []
    private var _accessLost: [FolderID] = []

    var remembered: [(url: URL, bookmark: Data, now: Date)] { lock.withLock { _remembered } }
    var accessLost: [FolderID] { lock.withLock { _accessLost } }

    /// Set when the workflow should find the state unwritable, as a full disk or
    /// a revoked container would leave it.
    var rememberError: (any Error)?
    var markAccessLostError: (any Error)?

    init(state: AppState = AppState()) {
        self._state = state
    }

    func currentState() async -> AppState { lock.withLock { _state } }

    /// Lets a test move the settings on between a preview and a tidy, which
    /// is the one interleaving the filing has to survive.
    func replaceState(_ new: AppState) { lock.withLock { _state = new } }

    private(set) var rememberedIdentities: [String?] = []

    func remember(url: URL, bookmark: Data, identity: String?, now: Date) async throws -> RememberedFolder {
        lock.withLock { rememberedIdentities.append(identity) }
        lock.withLock { _remembered.append((url, bookmark, now)) }
        if let rememberError { throw rememberError }
        let folder = RememberedFolder(
            id: FolderID(),
            bookmark: bookmark,
            lastKnownPath: url.path,
            displayName: url.lastPathComponent,
            lastUsedAt: now
        )
        lock.withLock { _state.folders.append(folder) }
        return folder
    }

    func markAccessLost(id: FolderID) async throws {
        lock.withLock { _accessLost.append(id) }
        if let markAccessLostError { throw markAccessLostError }
    }

    private var _used: [(id: FolderID, now: Date)] = []
    var used: [(id: FolderID, now: Date)] { lock.withLock { _used } }
    var markUsedError: (any Error)?

    func markUsed(id: FolderID, now: Date) async throws {
        lock.withLock { _used.append((id, now)) }
        if let markUsedError { throw markUsedError }
        lock.withLock {
            guard let index = _state.folders.firstIndex(where: { $0.id == id }) else { return }
            _state.folders[index].lastUsedAt = now
        }
    }

    private var _ignored: [String] = []
    var ignored: [String] { lock.withLock { _ignored } }
    var addIgnoredPathError: (any Error)?

    func addIgnoredPath(_ relativePath: String) async throws {
        if let addIgnoredPathError { throw addIgnoredPathError }
        lock.withLock { _ignored.append(relativePath) }
    }

    private var _pruned: [Set<FolderID>] = []
    /// Each set of folders a prune was told to keep.
    var pruned: [Set<FolderID>] { lock.withLock { _pruned } }

    func pruneRetiredFolders(keeping referenced: Set<FolderID>) async throws {
        lock.withLock {
            _pruned.append(referenced)
            _state.retiredFolders.removeAll { !referenced.contains($0.id) }
        }
    }
}

/// Resolves every folder to its own URL, standing in for a live grant.
private struct GrantingAccess: FolderAccessing {
    var refuses = false

    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        if refuses { throw FolderAccessError.accessLost(folders[0].id) }
        return try await perform(Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.url) }))
    }
}

/// Records what the app asked the Finder to show, instead of showing it.
private final class FinderSpy: FinderRevealing, @unchecked Sendable {
    private let lock = NSLock()
    private var _revealed: [URL] = []
    var revealed: [URL] { lock.withLock { _revealed } }

    func reveal(_ url: URL) {
        lock.withLock { _revealed.append(url) }
    }
}

private struct NoSuggestions: SuggestionProviding {
    /// A machine that could suggest something, so the preview's own decision to
    /// ask is not what a test of the workflow is measuring.
    var availability: IntelligenceAvailability { .available }

    func suggestions(
        for plan: TidyPlan,
        rules: RuleSet,
        folder: FolderReference
    ) async -> [CategorySuggestion] { [] }
}

/// Stands in for the sandbox: mints a fixed blob and records every grant it
/// was handed, and where from.
private final class BookmarkSpy: BookmarkMaking, @unchecked Sendable {
    struct Handed: Equatable {
        let url: URL
        let origin: FolderOrigin
    }

    private let lock = NSLock()
    private var _minted: [Handed] = []
    private var _setAside: [Handed] = []

    var minted: [Handed] { lock.withLock { _minted } }
    var setAside: [Handed] { lock.withLock { _setAside } }
    var mintError: (any Error)?

    func makeBookmark(for url: URL, origin: FolderOrigin) async throws -> Data {
        lock.withLock { _minted.append(Handed(url: url, origin: origin)) }
        if let mintError { throw mintError }
        return Data("bookmark:\(url.path)".utf8)
    }

    func setAside(_ url: URL, origin: FolderOrigin) {
        lock.withLock { _setAside.append(Handed(url: url, origin: origin)) }
    }

    var identities: [URL: String] = [:]

    func identity(of url: URL, origin: FolderOrigin) -> String? {
        lock.withLock { identities[url] }
    }

    /// What is a file rather than a folder, by URL.
    var files: Set<URL> = []

    func isFolder(_ url: URL, origin: FolderOrigin) -> Bool {
        lock.withLock { !files.contains(url) }
    }
}

private enum Sample {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let url = URL(fileURLWithPath: "/Users/tester/Downloads", isDirectory: true)

    static func folder(
        id: FolderID = FolderID(),
        path: String = "/Users/tester/Downloads"
    ) -> RememberedFolder {
        RememberedFolder(
            id: id,
            bookmark: Data("bookmark".utf8),
            lastKnownPath: path,
            displayName: URL(fileURLWithPath: path).lastPathComponent,
            lastUsedAt: now
        )
    }

    static func record(
        source: FolderID,
        destination: FolderID
    ) -> TidyRecord {
        TidyRecord(
            performedAt: now,
            sourceFolderID: source,
            destinationFolderID: destination,
            sourceFolderName: "Downloads",
            entries: [
                TidyRecordEntry(
                    sourceRelativePath: "a.png",
                    destinationRelativePath: "Images/a.png",
                    strategy: .move
                )
            ],
            appVersion: "1.0"
        )
    }

    static func makeWorkflow(
        coordinator: CoordinatorSpy = CoordinatorSpy(),
        stateStore: StateStoreSpy,
        bookmarks: BookmarkSpy = BookmarkSpy(),
        access: GrantingAccess = GrantingAccess(),
        finder: FinderSpy = FinderSpy(),
        accessGate: AccessGateSpy = AccessGateSpy(),
        foldersChanged: FolderChangeSpy = FolderChangeSpy(),
        granted: GrantCount = GrantCount()
    ) -> AppTidyWorkflow {
        AppTidyWorkflow(
            coordinator: coordinator,
            stateStore: stateStore,
            suggestionService: NoSuggestions(),
            access: access,
            accessGate: accessGate,
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            bookmarks: bookmarks,
            finder: finder,
            now: { now },
            onFoldersChanged: { await foldersChanged.record() },
            onFolderGranted: { granted.add() }
        )
    }
}

/// Counts the times the workflow says the remembered folders changed.
actor FolderChangeSpy {
    private(set) var count = 0

    func record() {
        count += 1
    }
}

// MARK: Tests

@Suite("AppTidyWorkflow — turning a URL into a grant")
struct AppTidyWorkflowGrantTests {
    @Test("A folder the user chose is remembered with a freshly minted bookmark")
    func openFolderMintsAndRemembers() async throws {
        let stateStore = StateStoreSpy()
        let bookmarks = BookmarkSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: stateStore,
            bookmarks: bookmarks
        )

        _ = try await workflow.openFolder(at: Sample.url, origin: .fileImporter)

        #expect(stateStore.remembered.count == 1)
        #expect(stateStore.remembered.first?.url == Sample.url)
        #expect(stateStore.remembered.first?.bookmark == Data("bookmark:\(Sample.url.path)".utf8))
        // Injected, so the remembered moment is the test's and not the clock's.
        #expect(stateStore.remembered.first?.now == Sample.now)
    }

    @Test("A file dropped instead of a folder is let go and said to be a file; nothing is granted or remembered")
    func fileDroppedIsRefused() async throws {
        let store = StateStoreSpy()
        let bookmarks = BookmarkSpy()
        let file = URL(fileURLWithPath: "/Users/tester/Downloads/report.pdf")
        bookmarks.files = [file]
        let workflow = Sample.makeWorkflow(stateStore: store, bookmarks: bookmarks)

        await #expect(throws: TidyError.notAFolder(name: "report.pdf")) {
            _ = try await workflow.openFolder(at: file, origin: .drop)
        }

        #expect(bookmarks.minted.isEmpty)
        #expect(bookmarks.setAside == [.init(url: file, origin: .drop)])
        #expect(store.remembered.isEmpty)
    }

    @Test("A folder is remembered with its identity, read before the grant is given back")
    func rememberedWithIdentity() async throws {
        let store = StateStoreSpy()
        let bookmarks = BookmarkSpy()
        bookmarks.identities[Sample.url] = "volume:42"
        let workflow = Sample.makeWorkflow(stateStore: store, bookmarks: bookmarks)

        _ = try await workflow.openFolder(at: Sample.url, origin: .drop)

        #expect(store.rememberedIdentities == ["volume:42"])
    }

    @Test("A folder the user hands over is announced, so the menu bar lists it")
    func openFolderAnnouncesTheChange() async throws {
        let foldersChanged = FolderChangeSpy()
        let workflow = Sample.makeWorkflow(stateStore: StateStoreSpy(), foldersChanged: foldersChanged)

        _ = try await workflow.openFolder(at: Sample.url, origin: .fileImporter)

        #expect(await foldersChanged.count == 1)
    }

    @Test("A folder is minted with the origin it arrived from", arguments: [FolderOrigin.drop, .fileImporter, .finder])
    func theOriginReachesTheMint(origin: FolderOrigin) async throws {
        let bookmarks = BookmarkSpy()
        _ = try await Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: StateStoreSpy(),
            bookmarks: bookmarks
        ).openFolder(at: Sample.url, origin: origin)

        // Whether the system started the scope depends on the origin, and the
        // grant is balanced by it: a stop too many takes access away.
        #expect(bookmarks.minted == [.init(url: Sample.url, origin: origin)])
        #expect(bookmarks.setAside.isEmpty)
    }

    @Test("Folders that are set aside still give their grants back")
    func setAsideFoldersAreGivenBack() {
        let bookmarks = BookmarkSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: StateStoreSpy(),
            bookmarks: bookmarks
        )
        let others = [
            URL(filePath: "/Users/tester/Desktop"),
            URL(filePath: "/Users/tester/Documents")
        ]

        workflow.setAside(others, origin: .drop)
        workflow.setAside(others, origin: .finder)

        #expect(bookmarks.setAside == others.map { .init(url: $0, origin: .drop) }
            + others.map { .init(url: $0, origin: .finder) })
    }

    @Test("A folder whose bookmark cannot be minted is not remembered")
    func aFailedMintIsNotRemembered() async {
        let bookmarks = BookmarkSpy()
        bookmarks.mintError = TestFailure.scripted
        let stateStore = StateStoreSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: stateStore,
            bookmarks: bookmarks
        )

        await #expect(throws: TestFailure.self) {
            _ = try await workflow.openFolder(at: Sample.url, origin: .drop)
        }
        // Giving the grant back is the mint's own business, failure or not;
        // what is left here is to keep no record of a folder with no grant.
        #expect(stateStore.remembered.isEmpty)
    }
}

@Suite("AppTidyWorkflow — a grant that stopped working")
struct AppTidyWorkflowAccessTests {
    @Test("A folder whose grant is gone is written down, so it can be flagged")
    func accessLossIsRecorded() async {
        let folder = Sample.folder()
        let coordinator = CoordinatorSpy()
        coordinator.previewError = FolderAccessError.accessLost(folder.id)
        var state = AppState()
        state.folders = [folder]
        let stateStore = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: stateStore)

        await #expect(throws: FolderAccessError.self) {
            _ = try await workflow.openRecentFolder(id: folder.id)
        }

        #expect(stateStore.accessLost == [folder.id])
    }

    /// The bug: the folder being previewed was flagged when the folder it
    /// files into was the one that had gone.
    @Test("A destination whose grant is gone is the folder flagged, not the one previewed")
    func lostDestinationIsTheOneFlagged() async {
        let folder = Sample.folder()
        let archive = Sample.folder(path: "/Users/tester/Archive")
        let coordinator = CoordinatorSpy()
        coordinator.previewError = FolderAccessError.accessLost(archive.id)
        var state = AppState(folders: [folder, archive])
        state.folders[0].profile.destination = .folder(id: archive.id, isDated: false)
        let stateStore = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: stateStore)

        await #expect(throws: FolderAccessError.accessLost(archive.id)) {
            _ = try await workflow.openRecentFolder(id: folder.id)
        }

        #expect(stateStore.accessLost == [archive.id])
    }

    @Test("A folder found shut is announced, so the menu bar stops offering it")
    func accessLossIsAnnounced() async {
        let folder = Sample.folder()
        let coordinator = CoordinatorSpy()
        coordinator.previewError = FolderAccessError.accessLost(folder.id)
        var state = AppState()
        state.folders = [folder]
        let foldersChanged = FolderChangeSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: state),
            foldersChanged: foldersChanged
        )

        await #expect(throws: FolderAccessError.self) {
            _ = try await workflow.openRecentFolder(id: folder.id)
        }

        // At least once: opening the folder stamps it as used and says so,
        // and finding it shut says so again. Both are worth a re-read.
        #expect(await foldersChanged.count >= 1)
    }

    @Test("A failure other than a lost grant is passed on without marking the folder")
    func otherFailuresLeaveTheFolderAlone() async {
        let folder = Sample.folder()
        let coordinator = CoordinatorSpy()
        coordinator.previewError = TestFailure.scripted
        var state = AppState()
        state.folders = [folder]
        let stateStore = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: stateStore)

        await #expect(throws: TestFailure.self) {
            _ = try await workflow.openRecentFolder(id: folder.id)
        }

        // Marking a folder unreachable because a scan failed would put a
        // re-grant prompt in front of a user whose grant is perfectly good.
        #expect(stateStore.accessLost.isEmpty)
    }

    @Test("A folder the app never had a grant for is refused before anything is read")
    func unknownFolderIsRefused() async {
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy())

        await #expect(throws: FolderAccessError.self) {
            _ = try await workflow.openRecentFolder(id: FolderID())
        }

        #expect(coordinator.previews.isEmpty)
    }
}

@Suite("AppTidyWorkflow — undoing from the history")
struct AppTidyWorkflowUndoTests {
    @Test("A tidy that stayed in one folder is undone against that folder alone")
    func sameFolderUndoNamesNoDestination() async throws {
        let folder = Sample.folder()
        var state = AppState()
        state.folders = [folder]
        let record = Sample.record(source: folder.id, destination: folder.id)
        let coordinator = CoordinatorSpy()
        coordinator.records = [record]
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: state)
        )

        _ = try await workflow.undo(recordID: record.id)

        #expect(coordinator.undos.count == 1)
        #expect(coordinator.undos.first?.folder.id == folder.id)
        #expect(coordinator.undos.first?.destination == nil)
    }

    @Test("A tidy that filed into another folder is undone with both grants resolved")
    func crossFolderUndoNamesBothFolders() async throws {
        let source = Sample.folder(path: "/Users/tester/Downloads")
        let destination = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState()
        state.folders = [source, destination]
        let record = Sample.record(source: source.id, destination: destination.id)
        let coordinator = CoordinatorSpy()
        coordinator.records = [record]
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: state)
        )

        _ = try await workflow.undo(recordID: record.id)

        // Undo reads the folder the files were filed into; without this the
        // restore looks for every file in the one place it is not.
        #expect(coordinator.undos.first?.folder.id == source.id)
        #expect(coordinator.undos.first?.destination?.id == destination.id)
        #expect(
            coordinator.undos.first?.destination?.url.path == "/Users/tester/Archive"
        )
    }

    @Test("An undo whose destination folder is no longer granted is refused, not guessed")
    func aMissingDestinationGrantIsRefused() async {
        let source = Sample.folder()
        var state = AppState()
        state.folders = [source]
        let record = Sample.record(source: source.id, destination: FolderID())
        let coordinator = CoordinatorSpy()
        coordinator.records = [record]
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: state)
        )

        await #expect(throws: FolderAccessError.self) {
            _ = try await workflow.undo(recordID: record.id)
        }

        // Better to say so than to undo against the source root and report
        // every file as one that could not be put back.
        #expect(coordinator.undos.isEmpty)
    }

    @Test("The receipt screen's undo resolves the destination, exactly as the history's does")
    func theReceiptPathResolvesBothFoldersToo() async throws {
        // The regression this pins: the receipt screen had an undo path of its
        // own that named no destination at all, so every undo of a tidy filed
        // into a second folder was refused — with a message naming a Swift type.
        let source = Sample.folder(path: "/Users/tester/Downloads")
        let destination = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState()
        state.folders = [source, destination]
        let record = Sample.record(source: source.id, destination: destination.id)
        let coordinator = CoordinatorSpy()
        coordinator.records = [record]
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: state)
        )

        _ = try await workflow.undo(recordID: record.id)

        #expect(coordinator.undos.first?.destination?.id == destination.id)
    }

    @Test("An undo naming a record the journal has never heard of is refused")
    func anUnknownRecordIsRefused() async {
        let folder = Sample.folder()
        var state = AppState()
        state.folders = [folder]
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: state)
        )

        await #expect(throws: TidyError.self) {
            _ = try await workflow.undo(recordID: UUID())
        }
        #expect(coordinator.undos.isEmpty)
    }

    @Test("An undo whose source folder has been forgotten is refused rather than approximated")
    func aMissingSourceGrantIsRefused() async {
        let record = Sample.record(source: FolderID(), destination: FolderID())
        let coordinator = CoordinatorSpy()
        coordinator.records = [record]
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: AppState())
        )

        await #expect(throws: FolderAccessError.self) {
            _ = try await workflow.undo(recordID: record.id)
        }
        #expect(coordinator.undos.isEmpty)
    }
}

@Suite("AppTidyWorkflow — which folders it offers")
struct AppTidyWorkflowFolderListTests {
    /// Six folders, so the five-chip cap has something to cut.
    private func stateWithSixFolders() -> (AppState, [RememberedFolder]) {
        var state = AppState()
        let folders = (1 ... 6).map { index in
            Sample.folder(path: "/Users/tester/Folder\(index)")
        }
        // Oldest first, so the sixth is the one the chip list drops.
        state.folders = folders.enumerated().map { offset, folder in
            var folder = folder
            folder.lastUsedAt = Date(timeIntervalSince1970: TimeInterval(1_000 - offset))
            return folder
        }
        return (state, state.folders)
    }

    @Test("A folder opened from a chip or the menu bar goes to the top of the list")
    func openingARememberedFolderMovesItUp() async throws {
        let (state, folders) = stateWithSixFolders()
        let stateStore = StateStoreSpy(state: state)
        let foldersChanged = FolderChangeSpy()
        let workflow = Sample.makeWorkflow(stateStore: stateStore, foldersChanged: foldersChanged)
        let last = try #require(folders.last)

        _ = try await workflow.openRecentFolder(id: last.id)

        // Opening a folder is using it, whether it was handed over again or
        // picked from a list of ones already granted.
        #expect(stateStore.used.map(\.id) == [last.id])
        #expect(stateStore.used.first?.now == Sample.now)
        #expect(await workflow.recentFolders().first?.id == last.id)
        // And the menu bar is told, since it lists the first of them.
        #expect(await foldersChanged.count == 1)
    }

    @Test("A folder whose used-at stamp cannot be written still opens")
    func aFailedStampDoesNotStopTheFolderOpening() async throws {
        let (state, folders) = stateWithSixFolders()
        let stateStore = StateStoreSpy(state: state)
        stateStore.markUsedError = TestFailure.scripted
        let workflow = Sample.makeWorkflow(stateStore: stateStore)

        // The order is a convenience; refusing to open the folder over it
        // would cost the user the one thing they asked for.
        _ = try await workflow.openRecentFolder(id: try #require(folders.last).id)
    }

    @Test("The chip list is capped, because a row of buttons has to end somewhere")
    func chipsAreCapped() async {
        let (state, _) = stateWithSixFolders()
        let workflow = Sample.makeWorkflow(stateStore: StateStoreSpy(state: state))

        #expect(await workflow.recentFolders().count == AppStateStore.maximumRecentChips)
    }

    @Test("Every granted folder can still be named, however long ago it was used")
    func grantedFoldersAreNotCapped() async {
        let (state, folders) = stateWithSixFolders()
        let workflow = Sample.makeWorkflow(stateStore: StateStoreSpy(state: state))

        let granted = await workflow.grantedFolders()

        // The regression: Shortcuts and the menu bar both resolved folders
        // through the chip list, so a folder that fell past fifth place stopped
        // resolving — a saved shortcut simply failed, with nothing said.
        #expect(granted.count == 6)
        #expect(Set(granted.map(\.id)) == Set(folders.map(\.id)))
    }

    @Test("The folder tidies file into is offered as a grant, though never as a chip")
    func theDestinationIsGrantedButNotAChip() async {
        let source = Sample.folder(path: "/Users/tester/Downloads")
        let archive = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState()
        state.folders = [source, archive]
        state.destination = .folder(id: archive.id, isDated: false)
        let workflow = Sample.makeWorkflow(stateStore: StateStoreSpy(state: state))

        #expect(await !workflow.recentFolders().contains { $0.id == archive.id })
        #expect(await workflow.grantedFolders().contains { $0.id == archive.id })
    }
}

/// The interactive preview and the menu bar used to work this out separately.
/// One recomputed the dated wrapper per preview and refused a destination it
/// could not find; the other computed the wrapper once at launch and quietly
/// fell back to filing in place — so the menu bar could badge a folder as ready
/// for a tidy the preview would then refuse.
@Suite("Filing — one answer, used by everything that asks")
struct FilingTests {
    private let moment = Date(timeIntervalSince1970: 1_756_000_000)

    @Test("Filing in place names no destination and adds no wrapper")
    func inPlaceIsPlain() throws {
        let filing = try Filing.resolve(from: AppState(), now: moment)

        #expect(filing.destination == nil)
        #expect(filing.options.destinationPrefix.isEmpty)
    }

    @Test("A dated destination's wrapper is the day it is asked for")
    func theWrapperFollowsTheDay() throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState()
        state.folders = [archive]
        state.destination = .folder(id: archive.id, isDated: true)

        let today = try Filing.resolve(from: state, now: moment)
        let tomorrow = try Filing.resolve(from: state, now: moment.addingTimeInterval(86_400))

        #expect(today.destination?.id == archive.id)
        #expect(today.options.destinationPrefix.hasPrefix("Sorted "))
        // An app left open overnight must not go on filing into yesterday.
        #expect(today.options.destinationPrefix != tomorrow.options.destinationPrefix)
    }

    @Test("An undated destination is named without a wrapper")
    func anUndatedDestinationHasNoWrapper() throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState()
        state.folders = [archive]
        state.destination = .folder(id: archive.id, isDated: false)

        let filing = try Filing.resolve(from: state, now: moment)

        #expect(filing.destination?.id == archive.id)
        #expect(filing.options.destinationPrefix.isEmpty)
    }

    @Test("A destination the app cannot find is refused, never replaced with the source")
    func aMissingDestinationIsRefused() {
        var state = AppState()
        state.destination = .folder(id: FolderID(), isDated: false)

        // Filing in place instead would move a user's files somewhere the
        // visible setting denies.
        #expect(throws: FolderAccessError.self) {
            _ = try Filing.resolve(from: state, now: moment)
        }
    }

    @Test("The options a tidy runs with are the user's, wrapper aside")
    func theRestOfTheOptionsSurvive() throws {
        var state = AppState()
        state.options.includesSubfolders = true
        state.options.defaultConflictResolution = .skip

        let filing = try Filing.resolve(from: state, now: moment)

        #expect(filing.options.includesSubfolders)
        #expect(filing.options.defaultConflictResolution == .skip)
    }
}

@Suite("AppTidyWorkflow — a journal it could not read")
struct AppTidyWorkflowLostHistoryTests {
    @Test("A journal that could not be read is reported, not passed off as an empty one")
    func aLostJournalIsReported() async {
        let coordinator = CoordinatorSpy()
        coordinator.lostHistory = true
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: AppState())
        )

        #expect(await workflow.historyWasLost())
    }

    @Test("A journal that reads fine makes no such claim")
    func areadableJournalIsNotReported() async {
        let workflow = Sample.makeWorkflow(stateStore: StateStoreSpy(state: AppState()))

        #expect(await !workflow.historyWasLost())
    }
}

@Suite("AppTidyWorkflow — what it reads back")
struct AppTidyWorkflowHistoryTests {
    @Test("Unfinished tidies are passed through to the history")
    func unfinishedTidiesArePassedThrough() async throws {
        let folderID = FolderID()
        let coordinator = CoordinatorSpy()
        coordinator.intents = [
            TidyIntent(
                startedAt: Sample.now,
                sourceFolderID: folderID,
                destinationFolderID: folderID,
                sourceFolderName: "Downloads",
                plannedMoves: [
                    PlannedMove(
                        sourceRelativePath: "a.png",
                        destinationRelativePath: "Images/a.png"
                    )
                ],
                appVersion: "1.0"
            )
        ]
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy())

        let unfinished = try await workflow.unfinishedTidies()

        #expect(unfinished.count == 1)
        #expect(unfinished.first?.sourceFolderName == "Downloads")
    }

    /// This asserted the opposite until the options could change under a
    /// preview and did: a plan's paths are fixed when it is made, so a tidy
    /// reading the settings afresh runs something the user never approved.
    @Test("A tidy runs with the options the plan was previewed with")
    func executeUsesThePreviewedOptions() async throws {
        var options = TidyOptions.standard
        options.removesEmptiedFolders.toggle()
        var state = AppState()
        state.options = options
        let coordinator = CoordinatorSpy()
        let store = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: store)

        let preview = try await workflow.openFolder(at: Sample.url, origin: .fileImporter)

        // Moved on afterwards, and ignored: the preview is the contract.
        var later = await store.currentState()
        later.options.removesEmptiedFolders.toggle()
        store.replaceState(later)

        _ = try await workflow.execute(
            plan: preview.plan,
            folder: preview.folder,
            filing: preview.filing
        )

        #expect(coordinator.executes == [options])
    }
}

enum TestFailure: Error { case scripted }


@Suite("AppTidyWorkflow — where tidies file")
struct AppTidyWorkflowDestinationTests {
    private func state(destination: DestinationSetting, folders: [RememberedFolder]) -> AppState {
        var state = AppState()
        state.folders = folders
        state.destination = destination
        return state
    }

    @Test("Filing in place names no destination and adds no wrapper")
    func inPlaceFilesInPlace() async throws {
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(state: state(destination: .inPlace, folders: []))
        )

        _ = try await workflow.openFolder(at: Sample.url, origin: .fileImporter)

        #expect(coordinator.previews.first?.destination == nil)
        #expect(coordinator.previews.first?.options.destinationPrefix == "")
    }

    @Test("A chosen folder is passed as the destination, and named in the preview")
    func filesIntoAnotherFolder() async throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(
                state: state(
                    destination: .folder(id: archive.id, isDated: false),
                    folders: [archive]
                )
            )
        )

        let preview = try await workflow.openFolder(at: Sample.url, origin: .fileImporter)

        #expect(coordinator.previews.first?.destination?.id == archive.id)
        #expect(coordinator.previews.first?.destination?.url.path == "/Users/tester/Archive")
        // The preview says so: "tidy this folder" and "move everything out of
        // this folder" are too different to leave the user inferring which.
        #expect(preview.destinationFolderName == "Archive")
    }

    @Test("The dated wrapper is this tidy's date, not one written down earlier")
    func datedWrapperIsComputedPerTidy() async throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(
                state: state(
                    destination: .folder(id: archive.id, isDated: true),
                    folders: [archive]
                )
            )
        )

        _ = try await workflow.openFolder(at: Sample.url, origin: .fileImporter)

        let expected = DestinationSetting.folder(id: archive.id, isDated: true)
            .wrapperDirectory(on: Sample.now)
        #expect(coordinator.previews.first?.options.destinationPrefix == expected)
        // Never persisted: a prefix saved with the settings would have an app
        // left open overnight go on filing into yesterday.
        #expect(!expected.isEmpty)
    }

    /// Named for this invariant since it was written, and it never previewed
    /// anything — it called `execute` against a fixed state and asserted the
    /// destination resolved, which is a test of `Filing`. It previews now.
    @Test("A tidy runs against the same destination the preview used")
    func executeFilesWhereThePreviewSaid() async throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(
                state: state(
                    destination: .folder(id: archive.id, isDated: true),
                    folders: [archive]
                )
            )
        )

        let preview = try await workflow.openFolder(at: Sample.url, origin: .fileImporter)
        _ = try await workflow.execute(
            plan: preview.plan,
            folder: preview.folder,
            filing: preview.filing
        )

        #expect(coordinator.previews.first?.destination?.id == archive.id)
        #expect(coordinator.executeDestinations.first??.id == archive.id)
    }

    @Test("A destination folder that is no longer remembered is refused, not replaced")
    func anUnknownDestinationIsRefused() async {
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(
                state: state(destination: .folder(id: FolderID(), isDated: true), folders: [])
            )
        )

        await #expect(throws: FolderAccessError.self) {
            _ = try await workflow.openFolder(at: Sample.url, origin: .fileImporter)
        }

        // Quietly filing in place would move a user's files somewhere they did
        // not ask for, using a setting they can see says otherwise.
        #expect(coordinator.previews.isEmpty)
    }
}

@Suite("AppTidyWorkflow — showing a folder and leaving a file alone")
struct AppTidyWorkflowFinderTests {
    @Test("A folder is shown at where its grant resolves, not its remembered path")
    func revealsThroughTheGrant() async {
        let folder = Sample.folder()
        var state = AppState()
        state.folders = [folder]
        let finder = FinderSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: StateStoreSpy(state: state),
            finder: finder
        )

        let shown = await workflow.showInFinder(folderID: folder.id)

        #expect(shown)
        #expect(finder.revealed.map(\.path) == [folder.lastKnownPath])
    }

    @Test("A folder the app has no grant for is refused rather than silently ignored")
    func refusesAnUnreachableFolder() async {
        let folder = Sample.folder()
        var state = AppState()
        state.folders = [folder]
        let finder = FinderSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: StateStoreSpy(state: state),
            access: GrantingAccess(refuses: true),
            finder: finder
        )

        let shown = await workflow.showInFinder(folderID: folder.id)

        #expect(!shown)
        #expect(finder.revealed.isEmpty)
    }

    @Test("A folder the app never knew is refused before any grant is asked for")
    func refusesAnUnknownFolder() async {
        let finder = FinderSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: StateStoreSpy(),
            finder: finder
        )

        #expect(!(await workflow.showInFinder(folderID: FolderID())))
        #expect(finder.revealed.isEmpty)
    }

    @Test("Never moving a file writes it to the ignore list")
    func neverMoveIsRecorded() async throws {
        let stateStore = StateStoreSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: stateStore
        )

        try await workflow.neverMove(relativePath: "Screenshots/a.png")

        #expect(stateStore.ignored == ["Screenshots/a.png"])
    }

    @Test("A failure to write the ignore list is passed on, not swallowed")
    func neverMoveFailurePropagates() async {
        let stateStore = StateStoreSpy()
        stateStore.addIgnoredPathError = TestFailure.scripted
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: stateStore
        )

        await #expect(throws: TestFailure.self) {
            try await workflow.neverMove(relativePath: "a.png")
        }
    }
}


/// Spec 03 §5.3 lets a folder file somewhere of its own. `Filing` is the single
/// place that answers "where does a tidy file", so the layering is pinned here
/// rather than at each of the three call sites that ask.
@Suite("Filing — a folder's own answer outranks the global one")
struct FolderFilingTests {
    private let moment = Sample.now

    private func state(
        global: DestinationSetting,
        folderDestination: DestinationSetting?,
        extraFolders: [RememberedFolder] = []
    ) -> (AppState, FolderID) {
        var source = Sample.folder(path: "/Users/tester/Downloads")
        source.profile.destination = folderDestination

        var state = AppState()
        state.folders = [source] + extraFolders
        state.destination = global
        return (state, source.id)
    }

    @Test("A folder with no answer of its own uses the global one")
    func silentFolderFollowsGlobal() throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        let (state, source) = state(
            global: .folder(id: archive.id, isDated: false),
            folderDestination: nil,
            extraFolders: [archive]
        )

        let filing = try Filing.resolve(from: state, forFolder: source, now: moment)

        #expect(filing.destination?.id == archive.id)
    }

    /// The case the third state exists for: the app files everything into an
    /// archive, and this one folder is told to tidy itself in place.
    @Test("A folder that files in place is not dragged into the global archive")
    func folderCanOptOutOfTheGlobalArchive() throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        let (state, source) = state(
            global: .folder(id: archive.id, isDated: false),
            folderDestination: .inPlace,
            extraFolders: [archive]
        )

        let filing = try Filing.resolve(from: state, forFolder: source, now: moment)

        #expect(filing.destination == nil)
        #expect(filing.options.destinationPrefix.isEmpty)
    }

    @Test("A folder that names its own destination uses that one")
    func folderCanNameItsOwn() throws {
        let globalArchive = Sample.folder(path: "/Users/tester/Archive")
        let ownArchive = Sample.folder(path: "/Users/tester/Receipts")
        let (state, source) = state(
            global: .folder(id: globalArchive.id, isDated: false),
            folderDestination: .folder(id: ownArchive.id, isDated: false),
            extraFolders: [globalArchive, ownArchive]
        )

        let filing = try Filing.resolve(from: state, forFolder: source, now: moment)

        #expect(filing.destination?.id == ownArchive.id)
        #expect(filing.destination?.url.path == "/Users/tester/Receipts")
    }

    @Test("A folder's own dated wrapper is the day it is asked for")
    func folderWrapperIsPerTidy() throws {
        let ownArchive = Sample.folder(path: "/Users/tester/Receipts")
        let (state, source) = state(
            global: .inPlace,
            folderDestination: .folder(id: ownArchive.id, isDated: true),
            extraFolders: [ownArchive]
        )

        let today = try Filing.resolve(from: state, forFolder: source, now: moment)
        let tomorrow = try Filing.resolve(
            from: state,
            forFolder: source,
            now: moment.addingTimeInterval(86_400)
        )

        #expect(today.options.destinationPrefix.hasPrefix("Sorted "))
        #expect(today.options.destinationPrefix != tomorrow.options.destinationPrefix)
    }

    /// Refused rather than quietly replaced with the global setting, for the
    /// same reason the global one is never replaced with the source folder:
    /// filing somewhere the visible setting denies is worse than not filing.
    @Test("A folder's own destination that cannot be found is refused")
    func missingFolderDestinationIsRefused() {
        let (state, source) = state(
            global: .inPlace,
            folderDestination: .folder(id: FolderID(), isDated: false)
        )

        #expect(throws: (any Error).self) {
            _ = try Filing.resolve(from: state, forFolder: source, now: moment)
        }
    }

    @Test("Asking without a folder gets the global answer, never a guess at one")
    func noFolderGetsTheGlobalAnswer() throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        let (state, _) = state(
            global: .folder(id: archive.id, isDated: false),
            folderDestination: .inPlace,
            extraFolders: [archive]
        )

        let filing = try Filing.resolve(from: state, now: moment)

        #expect(filing.destination?.id == archive.id)
    }
}


/// The Critical this closes: `execute` used to resolve the destination afresh
/// from the settings as they stood when Tidy was pressed. The plan's paths were
/// already fixed against the answer the preview was shown for, so changing the
/// setting in between sent the files somewhere the approved plan denied.
@Suite("A tidy runs the plan it was shown, not the settings as they stand")
struct PreviewedFilingTests {
    private func workflow(
        _ coordinator: CoordinatorSpy,
        _ store: StateStoreSpy
    ) -> AppTidyWorkflow {
        Sample.makeWorkflow(coordinator: coordinator, stateStore: store)
    }

    @Test("The preview carries the filing it was built with")
    func previewCarriesItsFiling() async throws {
        let archive = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState()
        state.folders = [archive]
        state.destination = .folder(id: archive.id, isDated: false)

        let preview = try await workflow(CoordinatorSpy(), StateStoreSpy(state: state))
            .openFolder(at: Sample.url, origin: .fileImporter)

        #expect(preview.filing.destination?.id == archive.id)
    }

    @Test("Changing the destination mid-preview does not change where the tidy files")
    func destinationCannotChangeUnderThePreview() async throws {
        let coordinator = CoordinatorSpy()
        var inPlace = AppState()
        inPlace.destination = .inPlace
        let store = StateStoreSpy(state: inPlace)

        // 1. Previewed while tidies file in place.
        let preview = try await workflow(coordinator, store)
            .openFolder(at: Sample.url, origin: .fileImporter)
        #expect(preview.filing.destination == nil)

        // 2. The user picks another folder in Settings, without re-previewing.
        let archive = Sample.folder(path: "/Users/tester/Archive")
        var moved = await store.currentState()
        moved.folders.append(archive)
        moved.destination = .folder(id: archive.id, isDated: false)
        store.replaceState(moved)

        // 3. Tidy, on the preview that is still on screen.
        _ = try await workflow(coordinator, store).execute(
            plan: preview.plan,
            folder: preview.folder,
            filing: preview.filing
        )

        // The plan promised the files would stay inside the folder, and they do.
        #expect(coordinator.executeDestinations.first ?? nil == nil)
    }

    /// The same rule in the other direction: a preview taken against an archive
    /// still files into it, even if the setting has since gone back in place.
    @Test("A previewed destination survives the setting being taken away")
    func previewedDestinationSurvivesRemoval() async throws {
        let coordinator = CoordinatorSpy()
        let archive = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState()
        state.folders = [archive]
        state.destination = .folder(id: archive.id, isDated: false)
        let store = StateStoreSpy(state: state)

        let preview = try await workflow(coordinator, store)
            .openFolder(at: Sample.url, origin: .fileImporter)

        var backInPlace = await store.currentState()
        backInPlace.destination = .inPlace
        store.replaceState(backInPlace)

        _ = try await workflow(coordinator, store).execute(
            plan: preview.plan,
            folder: preview.folder,
            filing: preview.filing
        )

        #expect(coordinator.executeDestinations.first??.id == archive.id)
    }

    /// The dated wrapper is part of the filing, and the plan's paths already
    /// carry it — so a tidy that ran after midnight must not file against
    /// today's folder when the plan was built against yesterday's.
    @Test("The dated wrapper the plan was built with is the one the tidy uses")
    func datedWrapperComesFromThePreview() async throws {
        let coordinator = CoordinatorSpy()
        let archive = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState()
        state.folders = [archive]
        state.destination = .folder(id: archive.id, isDated: true)
        let store = StateStoreSpy(state: state)

        let preview = try await workflow(coordinator, store)
            .openFolder(at: Sample.url, origin: .fileImporter)
        _ = try await workflow(coordinator, store).execute(
            plan: preview.plan,
            folder: preview.folder,
            filing: preview.filing
        )

        #expect(
            coordinator.executes.first?.destinationPrefix
                == preview.filing.options.destinationPrefix
        )
        #expect(!(preview.filing.options.destinationPrefix.isEmpty))
    }
}

/// Answers whatever access the test scripts, and records what was used up and
/// given back.
final class AccessGateSpy: TidyAccessGating, @unchecked Sendable {
    private let lock = NSLock()
    private var _used: [UUID] = []
    private var _returned: [UUID] = []
    private let answer: TidyAccess
    /// Asked, at each count, whether a quit would wait for it.
    var isHeld: @Sendable () -> Bool = { false }
    private var _countedWhileHeld: [Bool] = []

    init(_ answer: TidyAccess = .unlocked) {
        self.answer = answer
    }

    var used: [UUID] { lock.withLock { _used } }
    var returned: [UUID] { lock.withLock { _returned } }
    var countedWhileHeld: [Bool] { lock.withLock { _countedWhileHeld } }

    func access() async -> TidyAccess { answer }
    func useFreeTidy(_ recordID: UUID) async {
        let held = isHeld()
        lock.withLock {
            _used.append(recordID)
            _countedWhileHeld.append(held)
        }
    }
    func returnFreeTidy(_ recordID: UUID) async {
        let held = isHeld()
        lock.withLock {
            _returned.append(recordID)
            _countedWhileHeld.append(held)
        }
    }
}

@Suite("AppTidyWorkflow — the free tidies")
struct AppTidyWorkflowFreeTidyTests {
    /// Counted after the tidy, a Quit landing in between let the app exit with
    /// a free tidy used and never written down.
    @Test("A free tidy is counted, and given back, inside the work a quit waits for")
    func countedWhileHeld() async throws {
        let coordinator = CoordinatorSpy()
        coordinator.movedCount = 3
        let gate = AccessGateSpy(.free(remaining: 3))
        gate.isHeld = { coordinator.held > 0 }
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy(), accessGate: gate)

        let receipt = try await workflow.execute(
            plan: TidyPlan(), folder: FolderReference(id: FolderID(), url: Sample.url),
            filing: PreviewedFiling(destination: nil, options: .standard)
        )
        #expect(gate.used == [receipt.recordID])

        coordinator.records = [TidyRecord(
            id: receipt.recordID, performedAt: Sample.now, sourceFolderID: FolderID(),
            destinationFolderID: FolderID(), sourceFolderName: "Downloads", entries: [], appVersion: "1.0"
        )]
        _ = try? await workflow.undo(recordID: receipt.recordID)

        #expect(gate.countedWhileHeld.allSatisfy { $0 })
        #expect(!gate.countedWhileHeld.isEmpty)
    }

    @Test("Clearing History while a tidy runs keeps every forgotten folder's grant")
    func clearHistoryDuringATidy() async throws {
        let coordinator = CoordinatorSpy()
        coordinator.workInFlight = true
        let store = StateStoreSpy()
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: store)

        try await workflow.clearHistory()

        #expect(store.pruned.isEmpty)
    }

    private func previewedFiling() -> PreviewedFiling {
        PreviewedFiling(destination: nil, options: .standard)
    }

    private func folderReference() -> FolderReference {
        FolderReference(id: FolderID(), url: Sample.url)
    }

    @Test("A free tidy that moved files uses one up")
    func freeTidyIsCounted() async throws {
        let coordinator = CoordinatorSpy()
        coordinator.movedCount = 12
        let gate = AccessGateSpy(.free(remaining: 3))
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator, stateStore: StateStoreSpy(), accessGate: gate
        )

        let receipt = try await workflow.execute(
            plan: TidyPlan(), folder: folderReference(), filing: previewedFiling()
        )

        #expect(gate.used == [receipt.recordID])
    }

    @Test("A tidy that moved nothing uses nothing up")
    func emptyTidyIsFree() async throws {
        let gate = AccessGateSpy(.free(remaining: 3))
        let workflow = Sample.makeWorkflow(
            coordinator: CoordinatorSpy(), stateStore: StateStoreSpy(), accessGate: gate
        )

        _ = try await workflow.execute(
            plan: TidyPlan(), folder: folderReference(), filing: previewedFiling()
        )

        #expect(gate.used.isEmpty)
    }

    @Test("An unlocked tidy is never counted")
    func unlockedTidyIsNotCounted() async throws {
        let coordinator = CoordinatorSpy()
        coordinator.movedCount = 12
        let gate = AccessGateSpy(.unlocked)
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator, stateStore: StateStoreSpy(), accessGate: gate
        )

        _ = try await workflow.execute(
            plan: TidyPlan(), folder: folderReference(), filing: previewedFiling()
        )

        #expect(gate.used.isEmpty)
    }

    @Test("With the free tidies used up, nothing moves")
    func exhaustedRefusesBeforeMoving() async {
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator,
            stateStore: StateStoreSpy(),
            accessGate: AccessGateSpy(.exhausted)
        )

        await #expect(throws: TidyAccessError.unlockRequired) {
            _ = try await workflow.execute(
                plan: TidyPlan(), folder: folderReference(), filing: previewedFiling()
            )
        }
        #expect(coordinator.executes.isEmpty)
    }

    @Test("A tidy undone in full gives its free one back; a partial undo does not")
    func fullUndoGivesTheTidyBack() async throws {
        let folder = Sample.folder()
        var state = AppState()
        state.folders = [folder]
        let record = Sample.record(source: folder.id, destination: folder.id)

        let coordinator = CoordinatorSpy()
        coordinator.records = [record]
        let gate = AccessGateSpy(.free(remaining: 2))
        let workflow = Sample.makeWorkflow(
            coordinator: coordinator, stateStore: StateStoreSpy(state: state), accessGate: gate
        )
        _ = try await workflow.undo(recordID: record.id)
        #expect(gate.returned == [record.id])

        let partly = CoordinatorSpy()
        partly.records = [record]
        partly.undoState = .partiallyUndone
        let partlyGate = AccessGateSpy(.free(remaining: 2))
        _ = try await Sample.makeWorkflow(
            coordinator: partly, stateStore: StateStoreSpy(state: state), accessGate: partlyGate
        ).undo(recordID: record.id)
        #expect(partlyGate.returned.isEmpty)
    }
}

/// A rule given to some folders reaches those folders' plans, and no other's.
/// The resolution itself is tested in the persistence package; this is the
/// path from a remembered folder, through the workflow, to what the planner is
/// handed and what the preview says about it.
@Suite("AppTidyWorkflow — rules given to folders")
struct AppTidyWorkflowFolderRuleTests {
    private func folder(_ name: String, profile: FolderProfile = .empty) -> RememberedFolder {
        RememberedFolder(
            bookmark: Data(name.utf8),
            lastKnownPath: "/Users/tester/\(name)",
            displayName: name,
            lastUsedAt: Sample.now,
            profile: profile
        )
    }

    @Test("A rule given to one folder, and one taken from it, reach its plan alone")
    func scopedRulesStayWithTheirFolders() async throws {
        let downloads = folder("Downloads")
        let desktop = folder("Desktop")
        let statements = TidyRule(
            id: RuleID("custom.statements"),
            name: "Bank statements",
            destinationSubpath: "Finance/Statements",
            condition: .nameContains("statement"),
            scope: .folders([downloads.id])
        )
        var rules = [statements] + ShippedRules.all
        let pdfs = try #require(rules.firstIndex { $0.id == KindRules.pdfs.id })
        rules[pdfs].scope = .folders([desktop.id])
        var state = AppState(customRules: rules)
        state.folders = [downloads, desktop]
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy(state: state))

        let downloadsPreview = try await workflow.openRecentFolder(id: downloads.id)
        let desktopPreview = try await workflow.openRecentFolder(id: desktop.id)

        let inDownloads = try #require(coordinator.previews.first?.rules)
        let inDesktop = try #require(coordinator.previews.last?.rules)
        #expect(inDownloads.resolutionOrder.first?.id == statements.id)
        #expect(!inDownloads.resolutionOrder.contains { $0.id == KindRules.pdfs.id })
        #expect(inDesktop.resolutionOrder.contains { $0.id == KindRules.pdfs.id })
        #expect(!inDesktop.resolutionOrder.contains { $0.id == statements.id })

        let listed = rules.count(where: \.isEnabled)
        #expect(downloadsPreview.ruleUse == RuleUse(applied: listed - 1, listed: listed))
        #expect(desktopPreview.ruleUse == RuleUse(applied: listed - 1, listed: listed))
    }

    @Test("A folder that every rule applies to says it differs in nothing")
    func everyRuleDiffersInNothing() async throws {
        let downloads = folder("Downloads")
        var state = AppState(customRules: ShippedRules.all)
        state.folders = [downloads]
        let workflow = Sample.makeWorkflow(coordinator: CoordinatorSpy(), stateStore: StateStoreSpy(state: state))

        let preview = try await workflow.openRecentFolder(id: downloads.id)

        #expect(!preview.ruleUse.differs)
    }

    @Test("A swept folder is planned with the sweep first, and says it is swept")
    func sweptFolderIsPlannedWithTheSweep() async throws {
        let swept = folder("Desktop", profile: FolderProfile(archivesInsteadOfSorting: true))
        let sorted = folder("Downloads")
        var state = AppState(customRules: ShippedRules.all)
        state.folders = [swept, sorted]
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy(state: state))

        let preview = try await workflow.openRecentFolder(id: swept.id)
        _ = try await workflow.openRecentFolder(id: sorted.id)

        #expect(coordinator.previews.first?.rules.resolutionOrder.first?.id == KindRules.desktopArchive().id)
        #expect(coordinator.previews.last?.rules.resolutionOrder.contains { $0.id == KindRules.desktopArchive().id } == false)
        #expect(preview.ruleUse.sweeps)
    }

    @Test("What a plan is made from changes with its own settings, and only with them")
    func planInputsFollowOnlyThisFolder() async throws {
        let downloads = folder("Downloads")
        let desktop = folder("Desktop")
        // Switched off, and given to the other folder alone.
        var rules = ShippedRules.all
        let invoices = try #require(rules.firstIndex { $0.id == ExampleRules.invoices.id })
        rules[invoices].scope = .folders([desktop.id])
        var state = AppState(customRules: rules)
        state.folders = [downloads, desktop]
        let store = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(coordinator: CoordinatorSpy(), stateStore: store)

        let preview = try await workflow.openRecentFolder(id: downloads.id)
        let made = try #require(preview.inputs)
        #expect(await workflow.planInputs(forFolder: downloads.id) == made)

        // Another folder watched: nothing this plan was made from.
        var watched = await store.currentState()
        watched.folders[1].profile.watchPolicy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3600)
        store.replaceState(watched)
        #expect(await workflow.planInputs(forFolder: downloads.id) == made)

        // That rule switched on: this folder's rules are the same, but how many
        // of the list it uses — said beside its plan — is not.
        var counted = await store.currentState()
        counted.customRules[invoices].isEnabled = true
        store.replaceState(counted)
        let recounted = await workflow.planInputs(forFolder: downloads.id)
        #expect(recounted != made)
        let reopened = try await workflow.openRecentFolder(id: downloads.id)
        #expect(reopened.inputs == recounted)
        #expect(reopened.ruleUse == RuleUse(
            applied: counted.customRules.count { $0.isEnabled && $0.scope.includes(downloads.id) },
            listed: counted.customRules.count(where: \.isEnabled)
        ))

        // A file of this folder on the ignore list: something it was.
        var ignoring = await store.currentState()
        ignoring.exclusions.ignoredRelativePaths.insert("report.pdf")
        store.replaceState(ignoring)
        #expect(await workflow.planInputs(forFolder: downloads.id) != recounted)

        // Forgotten: nothing to compare, so the folder is read again.
        var forgotten = await store.currentState()
        forgotten.folders.removeAll { $0.id == downloads.id }
        store.replaceState(forgotten)
        #expect(await workflow.planInputs(forFolder: downloads.id) == nil)
    }

    @Test("A rule given to the folder but switched off is not counted as one its plan uses")
    func switchedOffRuleIsNotCounted() async throws {
        let downloads = folder("Downloads")
        let off = TidyRule(
            id: RuleID("custom.statements"),
            name: "Bank statements",
            destinationSubpath: "Finance/Statements",
            condition: .nameContains("statement"),
            isEnabled: false,
            scope: .folders([downloads.id])
        )
        var state = AppState(customRules: [off] + ShippedRules.all)
        state.folders = [downloads]
        let workflow = Sample.makeWorkflow(coordinator: CoordinatorSpy(), stateStore: StateStoreSpy(state: state))

        let preview = try await workflow.openRecentFolder(id: downloads.id)

        let listed = ShippedRules.all.count(where: \.isEnabled)
        #expect(preview.ruleUse == RuleUse(applied: listed, listed: listed))
    }
}

/// Records what the workflow asked for suggestions with, and answers with one.
private final class SuggestionSpy: SuggestionProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _asked: [(rules: RuleSet, folder: FolderReference)] = []
    private let isAvailable: Bool

    init(isAvailable: Bool = true) {
        self.isAvailable = isAvailable
    }

    var asked: [(rules: RuleSet, folder: FolderReference)] { lock.withLock { _asked } }

    var availability: IntelligenceAvailability {
        get async { isAvailable ? .available : .modelNotReady }
    }

    func suggestions(for plan: TidyPlan, rules: RuleSet, folder: FolderReference) async -> [CategorySuggestion] {
        lock.withLock { _asked.append((rules, folder)) }
        return [CategorySuggestion(relativePath: "scan.pdf", category: .invoice)].compactMap { $0 }
    }
}

@Suite("AppTidyWorkflow — what the on-device model is asked")
struct AppTidyWorkflowSuggestionTests {
    private func workflow(_ state: StateStoreSpy, suggestions: SuggestionSpy) -> AppTidyWorkflow {
        AppTidyWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: state,
            suggestionService: suggestions,
            access: GrantingAccess(),
            accessGate: AccessGateSpy(),
            bookmarks: BookmarkSpy(),
            finder: FinderSpy(),
            now: { Sample.now }
        )
    }

    @Test("Whether files can be read for suggestions is the model's answer", arguments: [true, false])
    func availabilityIsPassedOn(isAvailable: Bool) async {
        let workflow = workflow(StateStoreSpy(), suggestions: SuggestionSpy(isAvailable: isAvailable))
        #expect(await workflow.canSuggestCategories() == isAvailable)
    }

    /// Suggested against the whole list, the model would offer to file what
    /// a rule this folder does not use would have claimed.
    @Test("Suggestions are asked for with the rules this folder uses, and passed on as given")
    func suggestionsUseTheFoldersRules() async throws {
        let folder = Sample.folder()
        let own = TidyRule(
            id: RuleID("own"), name: "Own", destinationSubpath: "Own",
            condition: .nameContains("own"), scope: .folders([folder.id])
        )
        var elsewhere = KindRules.pdfs
        elsewhere.scope = .folders([FolderID()])
        let state = AppState(customRules: [own, elsewhere], folders: [folder])
        let suggestions = SuggestionSpy()
        let reference = FolderReference(id: folder.id, url: Sample.url)

        let offered = await workflow(StateStoreSpy(state: state), suggestions: suggestions)
            .suggestions(for: TidyPlan(), folder: reference)

        #expect(offered.map(\.relativePath) == ["scan.pdf"])
        let asked = try #require(suggestions.asked.first)
        #expect(asked.folder == reference)
        #expect(asked.rules == state.ruleSet(forFolder: folder.id))
        #expect(asked.rules.custom == [own])
    }
}


/// Counts the times the workflow says a folder was granted.
private final class GrantCount: @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0
    var count: Int { lock.withLock { _count } }
    func add() { lock.withLock { _count += 1 } }
}

@Suite("AppTidyWorkflow — refusing before remembering")
struct AppTidyWorkflowRefusalTests {
    /// The bug: the coordinator refused such a folder only once the preview
    /// was asked for, by which time it had been granted for good and sat in
    /// the chips, the menu bar and Settings as a folder to tidy.
    @Test(
        "A folder Sortbot will not tidy is refused before it is remembered, and its grant is given back",
        arguments: [
            ("/Users/tester/.Trash/Old Downloads", ProtectedLocationReason.inTrash),
            ("/Users/tester/Library/Caches", .libraryFolder),
            ("/Users/tester", .homeRoot)
        ]
    )
    func protectedFoldersAreNeverRemembered(path: String, reason: ProtectedLocationReason) async {
        let stateStore = StateStoreSpy()
        let bookmarks = BookmarkSpy()
        let granted = GrantCount()
        let workflow = Sample.makeWorkflow(stateStore: stateStore, bookmarks: bookmarks, granted: granted)
        let url = URL(fileURLWithPath: path, isDirectory: true)

        await #expect(throws: TidyError.folderRefused(reason)) {
            try await workflow.openFolder(at: url, origin: .drop)
        }

        #expect(bookmarks.minted.isEmpty)
        #expect(bookmarks.setAside == [.init(url: url, origin: .drop)])
        #expect(stateStore.remembered.isEmpty)
        #expect(granted.count == 0)
    }

    @Test("A folder that can be tidied is remembered, and the app is told it was granted")
    func ordinaryFolderIsGranted() async throws {
        let stateStore = StateStoreSpy()
        let granted = GrantCount()
        let workflow = Sample.makeWorkflow(stateStore: stateStore, granted: granted)

        _ = try await workflow.openFolder(at: Sample.url, origin: .drop)

        #expect(stateStore.remembered.count == 1)
        #expect(granted.count == 1)
    }
}

@Suite("AppTidyWorkflow — a watched folder's preview")
struct AppTidyWorkflowWatchTests {
    @Test("A watched folder is previewed with its watch, so the plan leaves alone what the menu bar did not count")
    func previewCarriesTheWatch() async throws {
        let policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600, learnedExceptions: ["kept.png"])
        var folder = Sample.folder()
        folder.profile.watchPolicy = policy
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy(state: AppState(folders: [folder])))

        _ = try await workflow.openRecentFolder(id: folder.id)

        #expect(coordinator.previews.last?.watch == policy)
        #expect(await workflow.planInputs(forFolder: folder.id) == PlanInputs(
            rules: AppState(folders: [folder]).ruleSet(forFolder: folder.id),
            exclusions: .standard,
            destination: nil,
            options: .standard,
            ruleUse: AppTidyWorkflow.ruleUse(in: AppState(folders: [folder]), forFolder: folder.id),
            watch: policy
        ))
    }

    @Test("A folder that is not watched is previewed holding nothing back")
    func unwatchedPreviewHasNoWatch() async throws {
        let folder = Sample.folder()
        let coordinator = CoordinatorSpy()
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy(state: AppState(folders: [folder])))

        _ = try await workflow.openRecentFolder(id: folder.id)

        #expect(coordinator.previews.last?.watch == .disabled)
    }

    @Test("A longer grace period changes what the plan on screen was planned with")
    func gracePeriodChangesThePlanInputs() async throws {
        var folder = Sample.folder()
        folder.profile.watchPolicy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600)
        let stateStore = StateStoreSpy(state: AppState(folders: [folder]))
        let workflow = Sample.makeWorkflow(stateStore: stateStore)
        let before = await workflow.planInputs(forFolder: folder.id)

        folder.profile.watchPolicy.gracePeriodSeconds = 86_400
        stateStore.replaceState(AppState(folders: [folder]))

        #expect(await workflow.planInputs(forFolder: folder.id) != before)
    }
}

@Suite("AppTidyWorkflow — undo of a folder that has been forgotten")
struct AppTidyWorkflowForgottenFolderTests {
    /// The trap: History offered Undo, the undo said to open the folder again,
    /// and opening it again could never help.
    @Test("A tidy of a folder forgotten since is undone through the grant kept for it")
    func undoReachesARetiredFolder() async throws {
        let forgotten = Sample.folder()
        var state = AppState()
        state.retiredFolders = [forgotten]
        let record = Sample.record(source: forgotten.id, destination: forgotten.id)
        let coordinator = CoordinatorSpy()
        coordinator.records = [record]
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy(state: state))

        _ = try await workflow.undo(recordID: record.id)

        #expect(coordinator.undos.first?.folder.id == forgotten.id)
        #expect(coordinator.undos.first?.folder.url.path == forgotten.lastKnownPath)
    }

    @Test("A tidy that filed into a folder forgotten since is undone through that folder's kept grant")
    func undoReachesARetiredDestination() async throws {
        let source = Sample.folder()
        let archive = Sample.folder(path: "/Users/tester/Archive")
        var state = AppState(folders: [source])
        state.retiredFolders = [archive]
        let record = Sample.record(source: source.id, destination: archive.id)
        let coordinator = CoordinatorSpy()
        coordinator.records = [record]
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: StateStoreSpy(state: state))

        _ = try await workflow.undo(recordID: record.id)

        #expect(coordinator.undos.first?.destination?.id == archive.id)
    }

    @Test("A forgotten folder History still names can be shown in the Finder")
    func showInFinderReachesARetiredFolder() async {
        let forgotten = Sample.folder()
        var state = AppState()
        state.retiredFolders = [forgotten]
        let finder = FinderSpy()
        let workflow = Sample.makeWorkflow(stateStore: StateStoreSpy(state: state), finder: finder)

        #expect(await workflow.showInFinder(folderID: forgotten.id))
        #expect(finder.revealed.map(\.path) == [forgotten.lastKnownPath])
    }

    @Test("A forgotten folder is never offered as one to open")
    func retiredFoldersAreNotOpened() async {
        let forgotten = Sample.folder()
        var state = AppState()
        state.retiredFolders = [forgotten]
        let workflow = Sample.makeWorkflow(stateStore: StateStoreSpy(state: state))

        await #expect(throws: FolderAccessError.notGranted(forgotten.id)) {
            try await workflow.openRecentFolder(id: forgotten.id)
        }
        #expect(await workflow.grantedFolders().isEmpty)
    }

    @Test("Clearing History lets every kept grant go")
    func clearingHistoryPrunesEverything() async throws {
        var state = AppState()
        state.retiredFolders = [Sample.folder()]
        let stateStore = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(stateStore: stateStore)

        try await workflow.clearHistory()

        #expect(stateStore.pruned == [[]])
        #expect(await stateStore.currentState().retiredFolders.isEmpty)
    }

    @Test("At launch, only the grants History still names are kept, as source or destination")
    func launchPrunesWhatHistoryNoLongerNames() async {
        let named = Sample.folder()
        let filedInto = Sample.folder(path: "/Users/tester/Archive")
        let unnamed = Sample.folder(path: "/Users/tester/Old")
        var state = AppState()
        state.retiredFolders = [named, filedInto, unnamed]
        let coordinator = CoordinatorSpy()
        coordinator.records = [Sample.record(source: named.id, destination: filedInto.id)]
        let stateStore = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: stateStore)

        await workflow.pruneRetiredGrants()

        #expect(Set(await stateStore.currentState().retiredFolders.map(\.id)) == [named.id, filedInto.id])
    }

    @Test("A grant an unfinished tidy names is kept")
    func unfinishedTidiesKeepTheirGrants() async {
        let interrupted = Sample.folder()
        var state = AppState()
        state.retiredFolders = [interrupted]
        let coordinator = CoordinatorSpy()
        coordinator.intents = [TidyIntent(
            startedAt: Sample.now,
            sourceFolderID: interrupted.id,
            destinationFolderID: interrupted.id,
            sourceFolderName: "Downloads",
            plannedMoves: [],
            appVersion: "1.0"
        )]
        let stateStore = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: stateStore)

        await workflow.pruneRetiredGrants()

        #expect(await stateStore.currentState().retiredFolders.map(\.id) == [interrupted.id])
    }

    /// Its record may be about to name a folder forgotten a moment ago.
    @Test("Nothing is let go while a tidy is part way through")
    func noPruningMidTidy() async {
        var state = AppState()
        state.retiredFolders = [Sample.folder()]
        let coordinator = CoordinatorSpy()
        coordinator.workInFlight = true
        let stateStore = StateStoreSpy(state: state)
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: stateStore)

        await workflow.pruneRetiredGrants()

        #expect(stateStore.pruned.isEmpty)
    }

    @Test("A history that cannot be read keeps every grant")
    func unreadableHistoryKeepsEverything() async {
        var state = AppState()
        state.retiredFolders = [Sample.folder()]
        let stateStore = StateStoreSpy(state: state)
        let coordinator = CoordinatorSpy()
        coordinator.historyError = CocoaError(.fileReadCorruptFile)
        let workflow = Sample.makeWorkflow(coordinator: coordinator, stateStore: stateStore)

        await workflow.pruneRetiredGrants()

        #expect(stateStore.pruned.isEmpty)
        #expect(await stateStore.currentState().retiredFolders.count == 1)
    }
}

/// Notes the files it is asked about, and calls any two the same.
private final class InspectorSpy: FileInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var _described: [URL] = []
    private var _compared: [[URL]] = []

    var described: [URL] { lock.withLock { _described } }
    var compared: [[URL]] { lock.withLock { _compared } }

    func details(of url: URL, thumbnailSide: Int) async -> FileDetails? {
        lock.withLock { _described.append(url) }
        return FileDetails(name: url.lastPathComponent, byteSize: 1)
    }

    func hasSameContents(_ first: URL, _ second: URL) async -> Bool? {
        lock.withLock { _compared.append([first, second]) }
        return true
    }
}

@Suite("AppTidyWorkflow — comparing the two files of a clash")
struct AppTidyWorkflowClashTests {
    private let downloads = FolderReference(id: FolderID(), url: URL(fileURLWithPath: "/Users/tester/Downloads"))
    private let archive = FolderReference(id: FolderID(), url: URL(fileURLWithPath: "/Users/tester/Archive"))
    private let clash = PlanEntry(
        candidate: FileCandidate(relativePath: "new/photo.png"),
        ruleID: KindRules.images.id,
        destinationDirectory: "Images",
        intendedName: "photo.png",
        numberedName: "photo 2.png",
        conflict: .existingFile
    )

    private var plan: TidyPlan {
        TidyPlan(groups: [PlanGroup(ruleID: KindRules.images.id, title: "Images", entries: [clash])])
    }

    private func workflow(_ inspector: InspectorSpy, access: GrantingAccess = GrantingAccess()) -> AppTidyWorkflow {
        AppTidyWorkflow(
            coordinator: CoordinatorSpy(),
            stateStore: StateStoreSpy(),
            suggestionService: NoSuggestions(),
            access: access,
            inspector: inspector,
            accessGate: AccessGateSpy(),
            bookmarks: BookmarkSpy(),
            finder: FinderSpy()
        )
    }

    private func filing(_ destination: FolderReference?) -> PreviewedFiling {
        PreviewedFiling(destination: destination, options: .standard)
    }

    /// The previewed filing, not wherever filing points now: the file in the
    /// way is the one this plan was made against.
    @Test("The file in the way is read where the previewed plan files", arguments: [false, true])
    func readsWhereThePlanFiles(filesElsewhere: Bool) async throws {
        let inspector = InspectorSpy()
        let destination = filesElsewhere ? archive : nil

        let comparison = try #require(await workflow(inspector).clashComparison(
            of: clash, in: plan, folder: downloads, filing: filing(destination)
        ))

        let root = (destination ?? downloads).url
        // Read side by side, so in either order.
        #expect(Set(inspector.described) == [
            downloads.url.appending(path: "new/photo.png"),
            root.appending(path: "Images/photo.png")
        ])
        #expect(comparison.incoming.name == "photo.png")
    }

    @Test("Whether the two are the same is asked about the same two files")
    func sameContentsOfTheSameFiles() async {
        let inspector = InspectorSpy()

        let same = await workflow(inspector).clashHasSameContents(
            of: clash, in: plan, folder: downloads, filing: filing(archive)
        )

        #expect(same == true)
        #expect(inspector.compared == [[
            downloads.url.appending(path: "new/photo.png"),
            archive.url.appending(path: "Images/photo.png")
        ]])
    }

    @Test("A grant refused reads nothing, and answers nothing")
    func refusedGrant() async {
        let inspector = InspectorSpy()
        let workflow = workflow(inspector, access: GrantingAccess(refuses: true))

        #expect(await workflow.clashComparison(of: clash, in: plan, folder: downloads, filing: filing(nil)) == nil)
        #expect(await workflow.clashHasSameContents(of: clash, in: plan, folder: downloads, filing: filing(nil)) == nil)
        #expect(inspector.described.isEmpty)
        #expect(inspector.compared.isEmpty)
    }
}
