#if SCREENSHOTS
import Foundation
import PurchaseLaunch
import Synchronization
import TidyApplication
import TidyDomain
import TidyLoginItem
import TidyNotifications
import TidyPersistence
import TidyUI
import TidyWorkflow
import UniformTypeIdentifiers

/// The ports a screenshot run is built on: the invented Mac of `DemoMac`, held
/// in memory. Everything above them — the coordinator, the planner, the watch
/// service, the views — is the app's own, so the counts, reasons and states in
/// the pictures are the ones the app really produces.
extension AppAdapters {
    @MainActor
    static func screenshots() throws -> AppAdapters {
        let mac = DemoMac()
        let disk = DemoDisk(files: mac.files)

        // Fresh every launch, so each run starts from the same Mac whatever the
        // last one tidied.
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "Screenshot run", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The App Review picture of the unlock: nothing bought, free sorts gone.
        let showsUnlock = UserDefaults.standard.bool(forKey: "ScreenshotUnlockOffer")
        let stateFile = directory.appending(path: "state.json", directoryHint: .notDirectory)
        try JSONDocumentStore<AppState>(url: stateFile).save(mac.state)
        if showsUnlock {
            // Written into the file: the store that counts them only opens later.
            var written = try JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any] ?? [:]
            written["storedFreeTidies"] = (0..<5).map { _ in UUID().uuidString }
            try JSONSerialization.data(withJSONObject: written).write(to: stateFile)
        }

        // A model that cannot read the run's language says so, exactly as the
        // real one does: a Polish panel must not show suggestions a Polish Mac
        // never makes.
        let intelligence: IntelligenceAvailability = mac.isPolish
            ? .languageNotSupported(languageCode: "pl")
            : .available

        let store = StoreLaunch.make(
            catalogue: TidyProducts.catalogue,
            logger: OSPurchaseLogger(),
            environment: [
                "PURCHASE_SCENARIO": showsUnlock ? "purchase=succeeds" : "owns=\(TidyProducts.unlock.rawValue)"
            ]
        )

        return AppAdapters(
            stateDirectory: directory,
            homeDirectoryPath: DemoMac.home,
            scanner: DemoScanner(disk: disk),
            mover: DemoMover(disk: disk),
            materializer: DemoMaterializer(disk: disk),
            journal: DemoJournal(records: mac.history),
            folderAccess: { _ in DemoFolderAccess() },
            bookmarks: DemoBookmarks(),
            finder: DemoFinder(),
            folderChanges: DemoFolderChanges(),
            loginItems: DemoLoginItems(),
            reminders: DemoReminders(),
            textExtractor: DemoTextExtractor(),
            inspector: DemoInspector(disk: disk),
            categoriser: DemoCategoriser(categories: mac.documentCategories, availability: intelligence),
            ruleSuggester: DemoRuleSuggester(availability: intelligence),
            // Unlocked, unless the run asks for another scenario: the pictures
            // are of the app as a customer who bought it sees it.
            store: store
        )
    }
}

/// The invented Mac's files, which a tidy really moves and an undo really puts
/// back — in memory.
actor DemoDisk {
    /// Files by folder path, then by path inside that folder.
    private var folders: [String: [String: FileCandidate]]

    init(files: [String: [FileCandidate]]) {
        folders = files.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.relativePath, $0) }) }
    }

    func files(in root: URL, recursive: Bool) -> [FileCandidate] {
        let all = folders[root.path, default: [:]].values
        let listed = recursive ? Array(all) : all.filter { RelativePath.parent(of: $0.relativePath).isEmpty }
        return listed.sorted { $0.relativePath < $1.relativePath }
    }

    func inventory(at root: URL, directories: [String]) -> DestinationInventory {
        var names: [String: Set<String>] = [:]
        var fingerprints: [String: [String: FileFingerprint]] = [:]
        for file in folders[root.path, default: [:]].values {
            let parent = RelativePath.parent(of: file.relativePath)
            names[parent, default: []].insert(file.name)
            fingerprints[parent, default: [:]][file.name] = FileFingerprint(
                size: file.byteSize,
                modifiedAt: file.modifiedAt ?? .distantPast
            )
            // A folder's own name is taken in the folder above it.
            var directory = parent
            while !directory.isEmpty {
                let above = RelativePath.parent(of: directory)
                names[above, default: []].insert((directory as NSString).lastPathComponent)
                directory = above
            }
        }
        for directory in [""] + directories where names[directory] == nil {
            names[directory] = []
        }
        return DestinationInventory(namesByDirectory: names, fingerprints: fingerprints)
    }

    func move(_ request: MoveRequest) -> MoveOutcome {
        var completed: [CompletedMove] = []
        var failures: [MoveFailure] = []
        var created: Set<String> = []
        let source = request.sourceRoot.path
        let destination = request.destinationRoot.path

        for operation in request.operations {
            guard let file = folders[source]?[operation.sourceRelativePath] else {
                // Final, as the real mover says it: a file not there now will
                // not be there next time either.
                failures.append(MoveFailure(operation: operation, reason: "It is no longer there", isFinal: true))
                continue
            }
            var replaced: URL?
            if folders[destination]?[operation.destinationRelativePath] != nil {
                guard operation.resolution == .replace else {
                    failures.append(MoveFailure(operation: operation, reason: "A file of that name is already there"))
                    continue
                }
                replaced = URL(fileURLWithPath: "\(DemoMac.home)/.Trash")
                    .appending(path: (operation.destinationRelativePath as NSString).lastPathComponent)
            }

            let parent = RelativePath.parent(of: operation.destinationRelativePath)
            if !parent.isEmpty, !hasDirectory(parent, in: destination) {
                created.insert(parent)
            }
            folders[source]?[operation.sourceRelativePath] = nil
            folders[destination, default: [:]][operation.destinationRelativePath] =
                file.moved(to: operation.destinationRelativePath)
            completed.append(CompletedMove(operation: operation, strategy: .move, replacedItem: replaced))
        }
        return MoveOutcome(completed: completed, failures: failures, createdDirectories: created.sorted())
    }

    func markLocal(_ relativePaths: [String], under root: URL) {
        for path in relativePaths {
            guard let file = folders[root.path]?[path] else { continue }
            folders[root.path]?[path] = file.moved(to: path, cloudStatus: .local)
        }
    }

    /// The invented file at `url`, found the way the volume would find it:
    /// whichever folder it is under, its name compared without case.
    func file(at url: URL) -> FileCandidate? {
        let path = url.path(percentEncoded: false)
        for (root, files) in folders where path.hasPrefix(root + "/") {
            let relative = String(path.dropFirst(root.count + 1)).lowercased()
            if let file = files.first(where: { $0.key.lowercased() == relative })?.value {
                return file
            }
        }
        return nil
    }

    private func hasDirectory(_ directory: String, in root: String) -> Bool {
        folders[root, default: [:]].keys.contains { RelativePath.isDescendant($0, of: directory) }
    }
}

private extension FileCandidate {
    func moved(to relativePath: String, cloudStatus: CloudStatus? = nil) -> FileCandidate {
        FileCandidate(
            relativePath: relativePath,
            type: type,
            byteSize: byteSize,
            createdAt: createdAt,
            modifiedAt: modifiedAt,
            addedAt: addedAt,
            isPackage: isPackage,
            isDirectory: isDirectory,
            isHidden: isHidden,
            isSymbolicLink: isSymbolicLink,
            tags: tags,
            cloudStatus: cloudStatus ?? self.cloudStatus
        )
    }
}

struct DemoScanner: FolderScanning {
    let disk: DemoDisk

    /// Sizes only when asked for, as the real scanner gives them.
    func scan(_ request: ScanRequest) async throws -> ScanResult {
        let files = await disk.files(in: request.sourceRoot, recursive: request.options.includesSubfolders)
        return ScanResult(candidates: request.readsPixelSizes ? files : files.map { $0.withPixelSize(nil) })
    }

    func inventory(at root: URL, directories: [String]) async -> InventoryResult {
        InventoryResult(inventory: await disk.inventory(at: root, directories: directories))
    }
}

struct DemoMover: FileMoving {
    let disk: DemoDisk

    /// About as long as renaming this many files takes, so the receipt's time
    /// and the Tidying screen are the ones a real tidy shows.
    func perform(_ request: MoveRequest) async throws -> MoveOutcome {
        try await Task.sleep(for: .milliseconds(4 * request.operations.count))
        return await disk.move(request)
    }

    func removeEmptyDirectories(_ relativePaths: [String], under root: URL) async {}

    func restoreReplaced(trashedPath: String, to relativePath: String, under root: URL) async throws {}
}

struct DemoMaterializer: FileMaterializing {
    let disk: DemoDisk

    func materialize(_ relativePaths: [String], under root: URL, timeout: Duration) async -> Set<String> {
        await disk.markLocal(relativePaths, under: root)
        return Set(relativePaths)
    }
}

actor DemoJournal: JournalStoring {
    private var records: [TidyRecord]
    private var intents: [TidyIntent] = []

    init(records: [TidyRecord]) {
        self.records = records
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

/// Every folder of the invented Mac is granted, and is where it says it is.
struct DemoFolderAccess: FolderAccessing {
    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        try await perform(Dictionary(folders.map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first }))
    }
}

struct DemoBookmarks: BookmarkMaking {
    func makeBookmark(for url: URL, origin: FolderOrigin) async throws -> Data { Data(url.path.utf8) }
    func setAside(_ url: URL, origin: FolderOrigin) {}
    func identity(of url: URL, origin: FolderOrigin) -> String? { nil }
    func isFolder(_ url: URL, origin: FolderOrigin) -> Bool { true }
}

struct DemoFinder: FinderRevealing {
    func reveal(_ url: URL) {}
}

/// Nothing arrives while a picture is being taken.
struct DemoFolderChanges: FolderChangeObserving {
    /// Held open until the watch lets go of it: a stream whose continuation is
    /// dropped finishes at once, which the watch service rightly reads as a
    /// folder it can no longer watch.
    func events(forPath path: String) -> AsyncStream<FolderWatchEvent> {
        let (stream, continuation) = AsyncStream<FolderWatchEvent>.makeStream()
        continuation.onTermination = { _ in _ = continuation }
        return stream
    }
}

final class DemoLoginItems: LoginItemBackend {
    private let status = Mutex(LoginItemStatus.notRegistered)

    var currentStatus: LoginItemStatus { status.withLock { $0 } }
    func register() throws { status.withLock { $0 = .enabled } }
    func unregister() throws { status.withLock { $0 = .notRegistered } }
}

struct DemoReminders: ReminderBackend {
    func currentAuthorization() async -> ReminderAuthorization { .allowed }
    func requestAuthorization() async -> ReminderAuthorization { .allowed }

    func replaceScheduled(_ reminders: [Reminder]) async -> ReminderSchedulingOutcome {
        ReminderSchedulingOutcome(scheduled: reminders)
    }

    func cancelAll() async {}
    func withdrawPending() async {}
}

struct DemoTextExtractor: DocumentTextExtracting {
    func extractText(from url: URL, limit: Int) async -> String? { nil }
}

/// Describes the invented files from what the invented disk holds: no
/// pictures, since there are no contents to draw them from.
struct DemoInspector: FileInspecting {
    let disk: DemoDisk

    func details(of url: URL, thumbnailSide: Int) async -> FileDetails? {
        guard let file = await disk.file(at: url) else { return nil }
        return FileDetails(
            name: file.name,
            kind: file.type.flatMap { UTType($0.identifier)?.localizedDescription },
            byteSize: file.isDirectory && !file.isPackage ? nil : file.byteSize,
            modifiedAt: file.modifiedAt,
            pixelSize: file.pixelSize,
            isFolder: file.isDirectory && !file.isPackage,
            isInCloud: file.cloudStatus != .local
        )
    }

    /// Copies, on a disk with no contents: the same size and the same date.
    func hasSameContents(_ first: URL, _ second: URL) async -> Bool? {
        guard let first = await disk.file(at: first), let second = await disk.file(at: second) else { return nil }
        return first.byteSize == second.byteSize && first.modifiedAt == second.modifiedAt
    }
}

/// What the on-device model says about the invented files, said at once.
struct DemoCategoriser: FileCategorising {
    let categories: [String: DocumentCategory]
    let availability: IntelligenceAvailability
    let usefulTextLength = 1200

    func suggestCategories(for files: [FileSummary]) async -> [CategorySuggestion] {
        guard availability.isAvailable else { return [] }
        return files.compactMap { file in
            categories[file.fileName].flatMap { CategorySuggestion(relativePath: file.relativePath, category: $0) }
        }
    }
}

/// Understands the one sentence a screenshot types.
struct DemoRuleSuggester: RuleSuggesting {
    let availability: IntelligenceAvailability

    func suggestRule(describedBy text: String) async throws -> RuleSuggestion {
        guard availability.isAvailable else { throw RuleSuggestionError.unavailable(availability) }
        guard text.localizedCaseInsensitiveContains("invoice") else { throw RuleSuggestionError.notUnderstood }
        return RuleSuggestion(nameContains: "invoice", olderThanDays: 30, destination: "Finance/Invoices")
    }
}
#endif
