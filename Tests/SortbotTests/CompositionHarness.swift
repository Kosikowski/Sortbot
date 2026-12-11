import Foundation
import PurchaseLaunch
import Synchronization
import Testing
import TidyApplication
import TidyDomain
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI
import TidyWorkflow
@testable import Sortbot

/// The whole composition root, built over system boundaries held in memory.
///
/// The coordinator, the watch service, the stores and every view model are the
/// app's own; only the ports that touch the Mac are stood in for. So nothing
/// built here reads the real Application Support folder, registers a login
/// item, posts a notification or asks the App Store anything.
@MainActor
final class CompositionHarness {
    nonisolated static let home = "/Users/tester"
    nonisolated static let unlocked = "owns=\(TidyProducts.unlock.rawValue)"
    nonisolated static let nothingBought = "purchase=succeeds"

    let directory: URL
    let files = Files()
    let access = Access()
    let bookmarks = Bookmarks()
    let folderChanges = FolderChanges()
    let reminders = Reminders()
    private let loginItems = LoginItems()
    let mover = Mover()
    let journal = Journal()
    let menuBar = MenuBarViewModel()
    private let scenario: String
    private(set) var composition: AppComposition!

    /// - Parameters:
    ///   - state: written as the settings file before the root is built; nil
    ///     leaves no file at all, which is a first run.
    ///   - stateFile: raw bytes to write instead, for a file this build cannot
    ///     read.
    ///   - scenario: the simulated store the launch runs on.
    ///   - builds: false leaves `build()` to the test, for a root expected
    ///     not to stand up.
    init(
        state: AppState? = nil,
        stateFile: Data? = nil,
        scenario: String = CompositionHarness.unlocked,
        builds: Bool = true
    ) throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "CompositionHarness-\(UUID().uuidString)", directoryHint: .isDirectory)
        self.scenario = scenario
        try FileManager().createDirectory(at: directory, withIntermediateDirectories: true)
        if let state {
            try JSONDocumentStore<AppState>(url: stateFileURL).save(state)
        }
        if let stateFile {
            try stateFile.write(to: stateFileURL)
        }
        if builds {
            try build()
        }
    }

    func build() throws {
        composition = try AppComposition(adapters: adapters(scenario: scenario), menuBarViewModel: menuBar)
    }

    deinit {
        try? FileManager().removeItem(at: directory)
    }

    var stateFileURL: URL {
        directory.appending(path: "state.json", directoryHint: .notDirectory)
    }

    /// The settings as they stand on disk, read the way the next launch would.
    func savedState() throws -> AppState {
        try #require(try JSONDocumentStore<AppState>(url: stateFileURL).load(newestSchema: AppState.currentSchemaVersion))
    }

    private func adapters(scenario: String) -> AppAdapters {
        AppAdapters(
            stateDirectory: directory,
            homeDirectoryPath: Self.home,
            scanner: files,
            mover: mover,
            materializer: Materializer(),
            journal: journal,
            folderAccess: { [access] _ in access },
            bookmarks: bookmarks,
            finder: NoFinder(),
            folderChanges: folderChanges,
            loginItems: loginItems,
            reminders: reminders,
            textExtractor: NoText(),
            inspector: NoInspection(),
            categoriser: NoCategories(),
            ruleSuggester: NoRuleSuggestions(),
            store: StoreLaunch.make(
                catalogue: TidyProducts.catalogue,
                arguments: ["-PurchaseScenario", scenario],
                environment: [:]
            )
        )
    }

    /// Waits for something the root does in a task of its own.
    ///
    /// Yields rather than sleeps: the work is already queued, and the suites
    /// that use this carry a time limit for the case where it never happens.
    func until(_ condition: () async -> Bool) async {
        while await !condition() {
            await Task.yield()
        }
    }

    // MARK: Samples

    nonisolated static func folder(
        _ path: String,
        id: FolderID = FolderID(),
        usedAt: Date = Date(timeIntervalSince1970: 1_800_000_000),
        hasLostAccess: Bool = false,
        profile: FolderProfile = .empty
    ) -> RememberedFolder {
        RememberedFolder(
            id: id,
            bookmark: Data(path.utf8),
            lastKnownPath: path,
            displayName: URL(fileURLWithPath: path).lastPathComponent,
            lastUsedAt: usedAt,
            hasLostAccess: hasLostAccess,
            profile: profile
        )
    }

    nonisolated static func rule(_ name: String, into subpath: String? = nil) -> TidyRule {
        TidyRule(
            id: RuleID("custom.\(name)"),
            name: name,
            destinationSubpath: subpath ?? name,
            condition: .nameContains(name)
        )
    }

    // MARK: Ports

    /// Files by folder path, each arrived long enough ago to be past any grace
    /// period.
    final class Files: FolderScanning, Sendable {
        private let byFolder = Mutex<[String: [FileCandidate]]>([:])
        private let scans = Mutex(0)
        /// Folders whose reads wait to be let go, and the reads waiting.
        private let held = Mutex<(paths: Set<String>, waiting: [String: [CheckedContinuation<Void, Never>]])>(([], [:]))

        /// How many times any folder has been read.
        var scanCount: Int { scans.withLock { $0 } }

        /// Holds every read of the folder at `path` until it is let go, so a
        /// test can open something else while it is under way.
        func holdScans(of path: String) {
            held.withLock { _ = $0.paths.insert(path) }
        }

        func releaseScans(of path: String) {
            let waiting = held.withLock {
                $0.paths.remove(path)
                return $0.waiting.removeValue(forKey: path) ?? []
            }
            for read in waiting { read.resume() }
        }

        var isHoldingAScan: Bool { held.withLock { !$0.waiting.isEmpty } }

        func put(_ names: [String], in path: String) {
            let candidates = names.map {
                FileCandidate(relativePath: $0, byteSize: 10, addedAt: Date(timeIntervalSince1970: 0))
            }
            byFolder.withLock { $0[path] = candidates }
        }

        func scan(_ request: ScanRequest) async throws -> ScanResult {
            scans.withLock { $0 += 1 }
            let path = request.sourceRoot.path
            await withCheckedContinuation { read in
                let waits = held.withLock {
                    guard $0.paths.contains(path) else { return false }
                    $0.waiting[path, default: []].append(read)
                    return true
                }
                if !waits { read.resume() }
            }
            return ScanResult(candidates: byFolder.withLock { $0[path] ?? [] })
        }

        func inventory(at root: URL, directories: [String]) async -> InventoryResult {
            let empty = ([""] + directories).map { ($0, Set<String>()) }
            return InventoryResult(
                inventory: DestinationInventory(
                    namesByDirectory: Dictionary(empty, uniquingKeysWith: { first, _ in first })
                )
            )
        }
    }

    /// Every folder is where it says it is, unless it has been shut.
    final class Access: FolderAccessing, Sendable {
        private let shut = Mutex<Set<FolderID>>([])

        func shut(_ id: FolderID) {
            _ = shut.withLock { $0.insert(id) }
        }

        /// Opens a folder shut before: the grant given again, or its disk back.
        func reopen(_ id: FolderID) {
            _ = shut.withLock { $0.remove(id) }
        }

        func withAccess<T: Sendable>(
            to folders: [FolderReference],
            perform: sending ([FolderID: URL]) async throws -> T
        ) async throws -> T {
            let closed = shut.withLock { $0 }
            if let folder = folders.first(where: { closed.contains($0.id) }) {
                throw FolderAccessError.accessLost(folder.id)
            }
            return try await perform(
                Dictionary(folders.map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
            )
        }
    }

    final class Bookmarks: BookmarkMaking, Sendable {
        struct Handed: Hashable, Sendable {
            let path: String
            let origin: FolderOrigin
        }

        private let handed = Mutex<(minted: [Handed], setAside: [Handed])>(([], []))

        var minted: [Handed] { handed.withLock { $0.minted } }
        var setAside: [Handed] { handed.withLock { $0.setAside } }

        func makeBookmark(for url: URL, origin: FolderOrigin) async throws -> Data {
            handed.withLock { $0.minted.append(Handed(path: url.path, origin: origin)) }
            return Data(url.path.utf8)
        }

        func setAside(_ url: URL, origin: FolderOrigin) {
            handed.withLock { $0.setAside.append(Handed(path: url.path, origin: origin)) }
        }

        func identity(of url: URL, origin: FolderOrigin) -> String? { nil }
        func isFolder(_ url: URL, origin: FolderOrigin) -> Bool { true }
    }

    /// Records every path a watch is pointed at, and holds each stream open
    /// until the watch lets go of it.
    final class FolderChanges: FolderChangeObserving, Sendable {
        private let streams = Mutex<[(path: String, continuation: AsyncStream<FolderWatchEvent>.Continuation)]>([])

        var watchedPaths: [String] { streams.withLock { $0.map(\.path) } }

        func events(forPath path: String) -> AsyncStream<FolderWatchEvent> {
            let (stream, continuation) = AsyncStream<FolderWatchEvent>.makeStream()
            streams.withLock { $0.append((path, continuation)) }
            return stream
        }

        /// Says something changed in the folder at `path`.
        func touch(_ path: String) {
            let open = streams.withLock { $0.filter { $0.path == path }.map(\.continuation) }
            for continuation in open {
                continuation.yield(
                    FolderWatchEvent(change: FolderChange(watchedPath: path, observedAt: Date()))
                )
            }
        }
    }

    /// Allows every reminder, and records what it was asked to hold.
    final class Reminders: ReminderBackend, Sendable {
        private let calls = Mutex<(scheduled: [[Reminder]], cancelled: Int, withdrawn: Int)>(([], 0, 0))

        /// Each set of reminders the system was asked to hold, in order.
        var scheduled: [[Reminder]] { calls.withLock { $0.scheduled } }
        var cancelled: Int { calls.withLock { $0.cancelled } }
        /// How many times the reminders still to come were taken away.
        var withdrawn: Int { calls.withLock { $0.withdrawn } }

        /// Permission not yet asked for, and a prompt that waits for
        /// `answerPrompt()` — how long a real one waits for a person.
        private let prompt = Mutex<(undecided: Bool, shown: Bool, waiting: CheckedContinuation<Void, Never>?)>((false, false, nil))

        func holdPrompt() {
            prompt.withLock { $0.undecided = true }
        }

        var isPromptShown: Bool { prompt.withLock { $0.shown } }

        func answerPrompt() {
            let waiting = prompt.withLock { state -> CheckedContinuation<Void, Never>? in
                state.undecided = false
                defer { state.waiting = nil }
                return state.waiting
            }
            waiting?.resume()
        }

        func currentAuthorization() async -> ReminderAuthorization {
            prompt.withLock { $0.undecided } ? .notDetermined : .allowed
        }

        func requestAuthorization() async -> ReminderAuthorization {
            await withCheckedContinuation { continuation in
                let answered = prompt.withLock { state -> Bool in
                    guard state.undecided else { return true }
                    state.shown = true
                    state.waiting = continuation
                    return false
                }
                if answered { continuation.resume() }
            }
            return .allowed
        }

        func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
            calls.withLock { $0.scheduled.append(reminders) }
            return ReminderSchedulingOutcome(scheduled: reminders)
        }

        func cancelAll() async {
            calls.withLock { $0.cancelled += 1 }
        }

        func withdrawPending() async {
            calls.withLock { $0.withdrawn += 1 }
        }
    }

    private final class LoginItems: LoginItemBackend, Sendable {
        private let status = Mutex(LoginItemStatus.notRegistered)

        var currentStatus: LoginItemStatus { status.withLock { $0 } }
        func register() throws { status.withLock { $0 = .enabled } }
        func unregister() throws { status.withLock { $0 = .notRegistered } }
    }

    /// Moves every file it is asked to, and can be told to hold a move part
    /// way — which is where a Quit has to wait.
    actor Mover: FileMoving {
        private var isHolding = false
        private var held: [CheckedContinuation<Void, Never>] = []
        private(set) var performed: [MoveRequest] = []

        var isHoldingAMove: Bool { !held.isEmpty }

        func hold() {
            isHolding = true
        }

        func release() {
            isHolding = false
            for continuation in held { continuation.resume() }
            held = []
        }

        func perform(_ request: MoveRequest) async throws -> MoveOutcome {
            performed.append(request)
            if isHolding {
                await withCheckedContinuation { held.append($0) }
            }
            return MoveOutcome(
                completed: request.operations.map { CompletedMove(operation: $0, strategy: .move) },
                failures: [],
                createdDirectories: []
            )
        }

        func removeEmptyDirectories(_ relativePaths: [String], under root: URL) async {}
        func restoreReplaced(trashedPath: String, to relativePath: String, under root: URL) async throws {}
    }

    actor Journal: JournalStoring {
        private var records: [TidyRecord] = []
        private var intents: [TidyIntent] = []

        func seed(_ record: TidyRecord) {
            records.append(record)
        }

        func hasLostItsHistory() -> Bool { false }
        func allRecords() -> [TidyRecord] { records }
        func unfinalisedIntents() -> [TidyIntent] { intents }
        func beginIntent(_ intent: TidyIntent) { intents.append(intent) }

        func append(_ record: TidyRecord) {
            intents.removeAll { $0.id == record.id }
            records.append(record)
        }

        func replace(_ record: TidyRecord) {
            guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
            records[index] = record
        }

        func deleteAll() {
            records = []
            intents = []
        }
    }

    private struct NoFinder: FinderRevealing {
        func reveal(_ url: URL) {}
    }

    private struct Materializer: FileMaterializing {
        func materialize(_ relativePaths: [String], under root: URL, timeout: Duration) async -> Set<String> {
            Set(relativePaths)
        }
    }

    private struct NoText: DocumentTextExtracting {
        func extractText(from url: URL, limit: Int) async -> String? { nil }
    }

    private struct NoInspection: FileInspecting {
        func details(of url: URL, thumbnailSide: Int) async -> FileDetails? { nil }
        func hasSameContents(_ first: URL, _ second: URL) async -> Bool? { nil }
    }

    private struct NoCategories: FileCategorising {
        var availability: IntelligenceAvailability { .deviceNotEligible }
        var usefulTextLength: Int { 0 }
        func suggestCategories(for files: [FileSummary]) async -> [CategorySuggestion] { [] }
    }

    private struct NoRuleSuggestions: RuleSuggesting {
        var availability: IntelligenceAvailability { .deviceNotEligible }
        func suggestRule(describedBy text: String) async throws -> RuleSuggestion {
            throw RuleSuggestionError.unavailable(availability)
        }
    }
}
