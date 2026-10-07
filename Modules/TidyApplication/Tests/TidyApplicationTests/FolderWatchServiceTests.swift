import Foundation
import Testing
@testable import TidyApplication
import TidyDomain

/// Lets a test push folder changes on demand, instead of waiting on the real
/// file system.
private final class ObserverStub: FolderChangeObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [String: AsyncStream<FolderWatchEvent>.Continuation] = [:]
    private var _watchedPaths: [String] = []
    /// Models an observer that refuses the path outright — the real one's
    /// stream finishes at once when `FSEventStreamCreate` returns nothing.
    private let finishesImmediately: Bool

    init(finishesImmediately: Bool = false) {
        self.finishesImmediately = finishesImmediately
    }

    /// Read through the lock like everything else here. A watch that rebuilds
    /// itself calls `events(forPath:)` from the service's own task while the
    /// test is reading this, which is a genuine race the sanitiser catches.
    var watchedPaths: [String] { lock.withLock { _watchedPaths } }

    func events(forPath path: String) -> AsyncStream<FolderWatchEvent> {
        AsyncStream { continuation in
            lock.withLock {
                _watchedPaths.append(path)
                continuations[path] = continuation
            }
            if finishesImmediately { continuation.finish() }
        }
    }

    var activePathCount: Int {
        lock.withLock { continuations.count }
    }

    func emitChange(
        at path: String,
        disruptions: Set<FolderWatchDisruption> = []
    ) {
        let continuation = lock.withLock { continuations[path] }
        continuation?.yield(
            FolderWatchEvent(
                change: FolderChange(watchedPath: path, observedAt: Date()),
                disruptions: disruptions
            )
        )
    }

    func finish(path: String) {
        let continuation = lock.withLock { continuations.removeValue(forKey: path) }
        continuation?.finish()
    }
}

/// A clock the test drives, so an out-of-order finish can be staged rather than
/// raced for.
private final class SteppingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(start: Date) { current = start }

    func next() -> Date {
        lock.withLock {
            defer { current = current.addingTimeInterval(1) }
            return current
        }
    }

    func rewind(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(-seconds) }
    }
}

private func makeCoordinator(
    scanner: ScannerStub,
    access: any FolderAccessing = AccessSpy()
) -> TidyCoordinator {
    TidyCoordinator(
        scanner: scanner,
        mover: MoverSpy(),
        journal: JournalSpy(),
        access: access,
        protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
        appVersion: "1.0",
        now: { TestFixture.now }
    )
}

private func watched(
    _ folder: FolderReference,
    policy: WatchPolicy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600),
    rules: RuleSet = RuleSet(),
    options: TidyOptions = .standard
) -> WatchedFolder {
    WatchedFolder(folder: folder, policy: policy, rules: rules, options: options)
}

/// A rule set with exactly one rule, so a test can tell which one a refresh used
/// by where it says images belong.
private func rules(filingImagesInto subpath: String) -> RuleSet {
    RuleSet(
        custom: [
            TidyRule(
                id: RuleID("test.images"),
                name: "Images",
                destinationSubpath: subpath,
                condition: .conformsToType("public.image")
            )
        ],
        builtIn: []
    )
}

/// Refuses every folder, standing in for a grant that no longer resolves.
private struct LostAccessStub: FolderAccessing {
    let folderID: FolderID
    var error: FolderAccessError?

    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        throw error ?? FolderAccessError.accessLost(folderID)
    }
}

/// Opens folders until told to refuse them, and opens them again when told to
/// stop refusing — a disk unplugged and plugged back in, a grant lost and given
/// again.
final class SwitchableAccess: FolderAccessing, @unchecked Sendable {
    private let lock = NSLock()
    private var _refusal: FolderAccessError?

    var refusal: FolderAccessError? {
        get { lock.withLock { _refusal } }
        set { lock.withLock { _refusal = newValue } }
    }

    /// Thrown in place of a refusal: something that says nothing about the grant.
    private var _otherFailure: (any Error)?
    var otherFailure: (any Error)? {
        get { lock.withLock { _otherFailure } }
        set { lock.withLock { _otherFailure = newValue } }
    }

    /// Every open, in order: whether it was allowed to mount a volume.
    private var _mounting: [Bool] = []
    var mounting: [Bool] { lock.withLock { _mounting } }

    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        lock.withLock { _mounting.append(true) }
        return try await open(folders, perform: perform)
    }

    func withAccessIfMounted<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        lock.withLock { _mounting.append(false) }
        return try await open(folders, perform: perform)
    }

    private func open<T: Sendable>(
        _ folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        if let otherFailure { throw otherFailure }
        if let refusal { throw refusal }
        var urls: [FolderID: URL] = [:]
        for folder in folders { urls[folder.id] = folder.url }
        return try await perform(urls)
    }
}

/// Collects the folders reported as unreachable.
private actor AccessLossRecorder {
    private(set) var folderIDs: [FolderID] = []

    func record(_ id: FolderID) {
        folderIDs.append(id)
    }
}

private func file(_ name: String, addedHoursAgo hours: Double) -> FileCandidate {
    FileCandidate(
        relativePath: name,
        type: TestFixture.png,
        createdAt: TestFixture.now.addingTimeInterval(-hours * 3_600),
        addedAt: TestFixture.now.addingTimeInterval(-hours * 3_600)
    )
}

@Suite("FolderWatchService")
struct FolderWatchServiceTests {
    @Test("A watched folder reports what is ready and what is still waiting")
    func reportsReadyAndWaiting() async {
        let scanner = ScannerStub(candidates: [
            file("old.png", addedHoursAgo: 5),
            file("fresh.png", addedHoursAgo: 0.1)
        ])
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watched(folder)])

        let status = await service.status(for: folder.id)
        #expect(status?.readyCount == 1)
        #expect(status?.waitingCount == 1)
        #expect(status?.isReady == true)
    }

    @Test("Watching never moves anything — it only counts")
    func watchingMovesNothing() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let mover = MoverSpy()
        let coordinator = TidyCoordinator(
            scanner: scanner,
            mover: mover,
            journal: JournalSpy(),
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: coordinator,
            access: AccessSpy(),
            now: { TestFixture.now }
        )

        await service.setWatchedFolders([watched(TestFixture.folder())])

        #expect(mover.requests.isEmpty)
    }

    @Test("A change in the folder refreshes its status")
    func changeRefreshesStatus() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watched(folder)])

        #expect(await eventually { observer.activePathCount == 1 })
        observer.emitChange(at: folder.url.path)

        #expect(await eventually { await service.status(for: folder.id)?.readyCount == 1 })
    }

    @Test("A folder is watched where its grant says it is, not where it was last seen")
    func theWatchFollowsTheGrant() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder("/Users/tester/Downloads")
        let access = AccessSpy()
        // Renamed while the app was closed: the remembered path is the one thing
        // known to be wrong, and FSEvents accepts it without complaint — then
        // reports nothing for the rest of the process, with no rename event
        // coming to rebuild the watch because there is no root there to change.
        access.resolvedURLs = [folder.id: URL(filePath: "/Users/tester/Downloads Old")]
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub(), access: access),
            access: access,
            now: { TestFixture.now }
        )

        await service.setWatchedFolders([watched(folder)])

        #expect(await eventually { observer.watchedPaths == ["/Users/tester/Downloads Old"] })
    }

    /// Ordered by when each read began, not by the clock: a clock set back an
    /// hour made every later read look older than the last, and nothing was
    /// counted again until it caught up.
    @Test("A clock set back does not stop the folder being counted")
    func aClockSetBackStillCounts() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let observer = ObserverStub()
        let clock = SteppingClock(start: TestFixture.now)
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { clock.next() }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.activePathCount == 1 })
        let first = await service.status(for: folder.id)?.checkedAt

        clock.rewind(by: 3_600)
        observer.emitChange(at: folder.url.path)

        #expect(await eventually {
            guard let later = await service.status(for: folder.id)?.checkedAt, let first else { return false }
            return later < first
        })
    }

    @Test("A folder is only watched while its policy says so")
    func disabledFoldersAreNotWatched() async {
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub()),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watched(folder, policy: .disabled)])

        #expect(observer.watchedPaths.isEmpty)
        #expect(await service.status(for: folder.id) == nil)
    }

    @Test("Turning watching off tears the watch down and drops its status")
    func stopsWatchingWhenRemoved() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { await service.status(for: folder.id) != nil })

        await service.setWatchedFolders([watched(folder, policy: .disabled)])

        #expect(await service.status(for: folder.id) == nil)
        #expect(await service.currentStatuses().isEmpty)
    }

    @Test("Re-applying the same set does not start a second watch")
    func watchingIsIdempotent() async {
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub()),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.activePathCount == 1 })
        await service.setWatchedFolders([watched(folder)])

        #expect(observer.watchedPaths.count == 1)
    }

    @Test("A file the user rescued is not counted again")
    func learnedExceptionsAreNotCounted() async {
        let scanner = ScannerStub(candidates: [file("rescued.png", addedHoursAgo: 5)])
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600)
        policy.learnException("rescued.png")
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watched(folder, policy: policy)])

        #expect(await service.status(for: folder.id)?.readyCount == 0)
        #expect(await service.status(for: folder.id)?.waitingCount == 0)
    }

    @Test("Subscribers are told the current statuses immediately")
    func statusUpdatesStartWithTheCurrentState() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        await service.setWatchedFolders([watched(TestFixture.folder())])

        var iterator = await service.statusUpdates().makeAsyncIterator()
        let first = await iterator.next()

        #expect(first?.count == 1)
        #expect(first?.first?.readyCount == 1)
    }

    @Test("Stopping everything clears the statuses")
    func stopAll() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        await service.setWatchedFolders([watched(TestFixture.folder())])

        await service.stopAll()

        #expect(await service.currentStatuses().isEmpty)
    }

    @Test("A folder that is somewhere it cannot be tidied says so, and offers nothing")
    func refusedFolderSaysWhy() async {
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        // A watched folder thrown in the Trash: its bookmark follows it there,
        // and the protected-location guard refuses it.
        let trashed = TestFixture.folder("/Users/tester/.Trash/Downloads")

        await service.setWatchedFolders([watched(trashed)])

        let status = await service.status(for: trashed.id)
        #expect(status?.condition == .refused(.inTrash))
        #expect(status?.isReady == false)
    }
}

@Suite("FolderWatchService — learning from rescues")
struct WatchRescueTests {
    private func record(folderID: FolderID, source: String, destination: String) -> TidyRecord {
        TidyRecord(
            performedAt: TestFixture.now,
            sourceFolderID: folderID,
            destinationFolderID: folderID,
            sourceFolderName: "Downloads",
            entries: [
                TidyRecordEntry(
                    sourceRelativePath: source,
                    destinationRelativePath: destination,
                    strategy: .move
                )
            ],
            appVersion: "1.0"
        )
    }

    @Test("A file the user put back is reported so the lesson can be kept")
    func reportsRescuedFile() async {
        let folder = TestFixture.folder()
        let scanner = ScannerStub(candidates: [file("photo.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [
            record(folderID: folder.id, source: "photo.png", destination: "Images/photo.png")
        ])
        let coordinator = TidyCoordinator(
            scanner: scanner,
            mover: MoverSpy(),
            journal: journal,
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )

        let reported = RescueRecorder()
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: coordinator,
            access: AccessSpy(),
            now: { TestFixture.now },
            onFilesRescued: { id, paths in await reported.record(id, paths) }
        )

        await service.setWatchedFolders([watched(folder)])

        #expect(await eventually { await reported.paths == ["photo.png"] })
    }

    @Test("A lesson already learned is not reported again")
    func doesNotRepeatKnownExceptions() async {
        let folder = TestFixture.folder()
        let scanner = ScannerStub(candidates: [file("photo.png", addedHoursAgo: 5)])
        let journal = JournalSpy(records: [
            record(folderID: folder.id, source: "photo.png", destination: "Images/photo.png")
        ])
        let coordinator = TidyCoordinator(
            scanner: scanner,
            mover: MoverSpy(),
            journal: journal,
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )

        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600)
        policy.learnException("photo.png")

        let reported = RescueRecorder()
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: coordinator,
            access: AccessSpy(),
            now: { TestFixture.now },
            onFilesRescued: { id, paths in await reported.record(id, paths) }
        )

        await service.setWatchedFolders([watched(folder, policy: policy)])

        #expect(await reported.paths.isEmpty)
    }

    @Test("Nothing is reported when no past tidy explains the file")
    func nothingToLearn() async {
        let scanner = ScannerStub(candidates: [file("photo.png", addedHoursAgo: 5)])
        let reported = RescueRecorder()
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now },
            onFilesRescued: { id, paths in await reported.record(id, paths) }
        )

        await service.setWatchedFolders([watched(TestFixture.folder())])

        #expect(await reported.paths.isEmpty)
    }
}

private actor RescueRecorder {
    private(set) var paths: Set<String> = []
    private(set) var folderIDs: [FolderID] = []

    func record(_ id: FolderID, _ newPaths: Set<String>) {
        folderIDs.append(id)
        paths.formUnion(newPaths)
    }
}

@Suite("FolderWatchService — keeping up with settings")
struct WatchConfigurationTests {
    @Test("A refresh triggered by the folder uses the rules the user has now")
    func eventDrivenRefreshUsesTheCurrentRules() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watched(folder, rules: rules(filingImagesInto: "Old"))])
        #expect(await eventually { observer.activePathCount == 1 })
        await service.setWatchedFolders([watched(folder, rules: rules(filingImagesInto: "New"))])

        // Everything after this point is the folder's own doing, which is the
        // path that used to be answered with the rules the watch was born with.
        let readsBefore = scanner.requests.count
        observer.emitChange(at: folder.url.path)
        #expect(await eventually { scanner.requests.count > readsBefore })

        #expect(scanner.inventoryRequests.last?.directories == ["New"])
    }

    @Test("A refresh triggered by the folder uses the options the user has now")
    func eventDrivenRefreshUsesTheCurrentOptions() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.activePathCount == 1 })
        await service.setWatchedFolders([
            watched(folder, options: TidyOptions(includesSubfolders: true))
        ])

        let readsBefore = scanner.requests.count
        observer.emitChange(at: folder.url.path)
        #expect(await eventually { scanner.requests.count > readsBefore })

        #expect(scanner.requests.last?.options.includesSubfolders == true)
    }

    @Test("Re-applying a folder's settings does not tear its watch down")
    func reapplyingSettingsKeepsTheSameWatch() async {
        let scanner = ScannerStub(candidates: [file("photo.png", addedHoursAgo: 5)])
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.activePathCount == 1 })

        var learned = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600)
        learned.learnException("photo.png")
        await service.setWatchedFolders([watched(folder, policy: learned)])

        #expect(await service.status(for: folder.id)?.readyCount == 0)
        // A settings edit is not a reason to stop and restart a watch; only the
        // folder moving is.
        #expect(observer.watchedPaths == [folder.url.path])
    }
}

@Suite("FolderWatchService — a folder it can no longer reach")
struct WatchAccessLossTests {
    @Test("A folder that cannot be opened is recorded as lost, not passed over")
    func accessLossIsReportedAndRecorded() async {
        let folder = TestFixture.folder()
        let recorder = AccessLossRecorder()
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(
                scanner: ScannerStub(),
                access: LostAccessStub(folderID: folder.id)
            ),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await recorder.record($0) }
        )

        await service.setWatchedFolders([watched(folder)])

        // The interactive path records this so the chip can offer to re-open the
        // folder; the background path had been swallowing it whole.
        #expect(await recorder.folderIDs == [folder.id])
        #expect(await service.status(for: folder.id)?.condition == .accessLost)
    }

    @Test("A folder whose disk is out of reach is not flagged for a re-grant")
    func anUnreachableFolderIsNotLost() async {
        let folder = TestFixture.folder()
        let recorder = AccessLossRecorder()
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(
                scanner: ScannerStub(),
                access: LostAccessStub(folderID: folder.id, error: .unreachable(folder.id))
            ),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await recorder.record($0) }
        )

        await service.setWatchedFolders([watched(folder)])

        // The grant is fine and the disk will be back; flagging it would send
        // the user to re-open a folder that needs nothing of them.
        #expect(await recorder.folderIDs.isEmpty)
        #expect(await service.status(for: folder.id)?.condition == .outOfReach)
    }

    @Test("A folder nobody can read is not offered as one with work waiting")
    func aLostFolderOffersNothing() async {
        let folder = TestFixture.folder()
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let access = AccessSpy()
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: scanner, access: access),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        await service.setWatchedFolders([watched(folder)])
        #expect(await service.status(for: folder.id)?.isReady == true)

        // The same service, now unable to open the folder at all.
        let lost = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(
                scanner: scanner,
                access: LostAccessStub(folderID: folder.id)
            ),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        await lost.setWatchedFolders([watched(folder)])

        let status = await lost.status(for: folder.id)
        #expect(status?.condition == .accessLost)
        #expect(status?.isReady == false)
    }

    @Test("A folder refused for where it is, is not flagged for a re-grant")
    func aRefusedFolderIsNotLost() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let recorder = AccessLossRecorder()
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await recorder.record($0) }
        )
        // The home folder is refused by the protected-location guard, which says
        // nothing about whether the folder can be reached.
        let refused = TestFixture.folder("/Users/tester")

        await service.setWatchedFolders([watched(refused)])

        #expect(await service.status(for: refused.id)?.condition == .refused(.homeRoot))
        #expect(await recorder.folderIDs.isEmpty)
    }
}

@Suite("FolderWatchService — a watch that stopped being able to see")
struct WatchDisruptionTests {
    @Test("A folder that moved is watched again where it now is")
    func rootChangeRebuildsTheWatchAtTheNewPath() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let observer = ObserverStub()
        let access = AccessSpy()
        let folder = TestFixture.folder("/Users/tester/Downloads")
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner, access: access),
            access: access,
            now: { TestFixture.now }
        )

        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.activePathCount == 1 })

        // Renamed since: the bookmark still resolves, to the new location.
        access.resolvedURLs = [folder.id: URL(fileURLWithPath: "/Users/tester/Inbox")]
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])

        // Without this the stream stays pointed at a path the folder has left,
        // and reports nothing for the rest of the process.
        #expect(
            await eventually {
                observer.watchedPaths.contains("/Users/tester/Inbox")
            }
        )
    }

    @Test("A folder that cannot be found again is reported rather than watched in vain")
    func aWatchThatCannotBeRebuiltIsReported() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder()
        let recorder = AccessLossRecorder()
        let access = SwitchableAccess()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub()),
            access: access,
            now: { TestFixture.now },
            onAccessLost: { await recorder.record($0) }
        )

        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.activePathCount == 1 })

        // Deleted: the grant resolves to nothing at all.
        access.refusal = .accessLost(folder.id)
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])

        #expect(await eventually { await recorder.folderIDs == [folder.id] })
        #expect(await service.status(for: folder.id)?.condition == .accessLost)
    }

    /// The disk was ejected, not the grant revoked. Flagging it sent the user
    /// to re-open a folder that needed nothing but its disk back.
    @Test("An ejected disk leaves its folder out of reach, not lost")
    func anEjectedDiskIsOutOfReachNotLost() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder("/Volumes/Backup/Scans")
        let recorder = AccessLossRecorder()
        let access = SwitchableAccess()
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner, access: access),
            access: access,
            now: { TestFixture.now },
            onAccessLost: { await recorder.record($0) }
        )
        await service.setWatchedFolders([watched(folder)])
        #expect(await service.status(for: folder.id)?.readyCount == 1)
        // The watch registers from its own task, and an event sent before it
        // has is heard by nobody: the test then waited out its three seconds
        // for a change the service never saw.
        #expect(await eventually { observer.activePathCount == 1 })

        access.refusal = .unreachable(folder.id)
        let opensBefore = access.mounting.count
        observer.emitChange(at: folder.url.path, disruptions: [.volumeUnmounted])

        #expect(await eventually { await service.status(for: folder.id)?.condition == .outOfReach })
        let status = await service.status(for: folder.id)
        // The last counts stand, but nothing is offered from a disk that is away.
        #expect(status?.readyCount == 1)
        #expect(status?.isReady == false)
        #expect(await recorder.folderIDs.isEmpty)
        // Looked for without mounting: allowed to, finding the folder again
        // brought an ejected network share straight back.
        let since = access.mounting.dropFirst(opensBefore)
        #expect(!since.isEmpty)
        #expect(!since.contains(true))
    }

    @Test("A failure that says nothing about the grant parks the folder; it does not flag it lost")
    func unknownFailureIsNotLost() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder("/Users/tester/Downloads")
        let recorder = AccessLossRecorder()
        let access = SwitchableAccess()
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner, access: access),
            access: access,
            now: { TestFixture.now },
            onAccessLost: { await recorder.record($0) }
        )
        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.activePathCount == 1 })

        access.otherFailure = RecordStoreError.unreadable(URL(fileURLWithPath: "/tmp/state.json"))
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])

        #expect(await eventually { await service.status(for: folder.id)?.condition == .outOfReach })
        #expect(await recorder.folderIDs.isEmpty)
    }

    @Test("An ejected disk's folder is watched again once the disk is back and watching is re-applied")
    func aRemountedDiskIsWatchedAgain() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder("/Volumes/Backup/Scans")
        let access = SwitchableAccess()
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner, access: access),
            access: access,
            now: { TestFixture.now }
        )
        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.watchedPaths.count == 1 })
        access.refusal = .unreachable(folder.id)
        observer.emitChange(at: folder.url.path, disruptions: [.volumeUnmounted])
        #expect(await eventually { await service.status(for: folder.id)?.condition == .outOfReach })

        // The disk mounts, and the app re-applies what it watches.
        access.refusal = nil
        await service.setWatchedFolders([watched(folder)])

        #expect(await eventually { observer.watchedPaths.count == 2 })
        #expect(await service.status(for: folder.id)?.condition == .readable)
        #expect(await service.status(for: folder.id)?.isReady == true)
    }

    @Test("A folder whose disk is away at launch is out of reach, and is not watched in vain")
    func aFolderOutOfReachAtLaunchIsNotWatched() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder("/Volumes/Backup/Scans")
        let access = SwitchableAccess()
        access.refusal = .unreachable(folder.id)
        let recorder = AccessLossRecorder()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub(), access: access),
            access: access,
            now: { TestFixture.now },
            onAccessLost: { await recorder.record($0) }
        )

        await service.setWatchedFolders([watched(folder)])

        #expect(await eventually { await service.status(for: folder.id)?.condition == .outOfReach })
        #expect(observer.watchedPaths.isEmpty)
        #expect(await recorder.folderIDs.isEmpty)
    }

    @Test("A folder whose grant is gone at launch is reported, and is not watched in vain")
    func aFolderLostAtLaunchIsNotWatched() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder()
        let access = SwitchableAccess()
        access.refusal = .accessLost(folder.id)
        let recorder = AccessLossRecorder()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub(), access: access),
            access: access,
            now: { TestFixture.now },
            onAccessLost: { await recorder.record($0) }
        )

        await service.setWatchedFolders([watched(folder)])

        #expect(await eventually { await recorder.folderIDs.contains(folder.id) })
        #expect(await service.status(for: folder.id)?.condition == .accessLost)
        #expect(observer.watchedPaths.isEmpty)
    }

    @Test("Dropped events are answered by a re-read, not by rebuilding the watch")
    func droppedEventsOnlyProvokeAReRead() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.activePathCount == 1 })

        let readsBefore = scanner.requests.count
        observer.emitChange(at: folder.url.path, disruptions: [.eventsDropped])

        #expect(await eventually { scanner.requests.count > readsBefore })
        // A re-read recovers everything a dropped queue lost, so the watch itself
        // is left alone.
        #expect(observer.watchedPaths == [folder.url.path])
    }

    @Test("A folder whose watch could not be rebuilt is watched again once it is re-applied")
    func aWatchThatCouldNotBeRebuiltIsRetiredRatherThanLeftOnTheBooks() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder()
        let access = SwitchableAccess()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub(), access: access),
            access: access,
            now: { TestFixture.now }
        )

        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.watchedPaths.count == 1 })

        // The grant goes, so the watch cannot be pointed anywhere.
        access.refusal = .accessLost(folder.id)
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])
        #expect(await eventually { await service.status(for: folder.id)?.condition == .accessLost })
        access.refusal = nil

        // The user brings the disk back and re-grants the folder. A finished
        // task left in the slot read as "already covered", so the folder was
        // never watched again for the rest of the process — silence that looks
        // exactly like a folder where nothing happens.
        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.watchedPaths.count == 2 })
    }

    @Test("A watch the observer gives up on points itself at the folder again")
    func aFinishedStreamRestartsItsWatch() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub()),
            access: AccessSpy(),
            now: { TestFixture.now }
        )

        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.watchedPaths.count == 1 })

        // Nobody asked this watch to stop. Waiting for a later settings change
        // to notice would leave the folder unwatched in the meantime — and
        // whether that change even found the slot free was a race.
        observer.finish(path: folder.url.path)
        #expect(await eventually { observer.watchedPaths.count == 2 })
        #expect(await service.status(for: folder.id)?.condition == .readable)
    }

    @Test("A path the observer will not watch at all is reported rather than retried forever")
    func aWatchThatNeverHoldsGivesUpAndSaysSo() async {
        let observer = ObserverStub(finishesImmediately: true)
        let folder = TestFixture.folder()
        let recorder = AccessLossRecorder()
        // A clock that moves, as a real one does. The first read can finish
        // after the watch has already given up, and on a stopped clock it
        // looks no older than the loss, so it overwrote it in about one run
        // in thirty.
        let clock = SteppingClock(start: TestFixture.now)
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub()),
            access: AccessSpy(),
            now: { clock.next() },
            onAccessLost: { await recorder.record($0) }
        )

        await service.setWatchedFolders([watched(folder)])

        #expect(await eventually { await recorder.folderIDs == [folder.id] })
        #expect(await service.status(for: folder.id)?.condition == .accessLost)
        // The first watch plus a bounded run of retries, and then it stops.
        #expect(observer.watchedPaths.count == FolderWatchService.watchRestartLimit + 1)
    }

    @Test("Turning watching off while a watch is winding down leaves nothing running")
    func aRetiredWatchDoesNotReviveItself() async {
        let observer = ObserverStub()
        let folder = TestFixture.folder()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub()),
            access: AccessSpy(),
            now: { TestFixture.now }
        )

        await service.setWatchedFolders([watched(folder)])
        #expect(await eventually { observer.watchedPaths.count == 1 })

        // The rebuild resolves the grant, which suspends; watching is switched
        // off in that window. Reviving the watch afterwards would leave the app
        // reading a folder the user has just told it to leave alone.
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])
        await service.setWatchedFolders([])

        #expect(await eventually { await service.currentStatuses().isEmpty })
        #expect(await service.status(for: folder.id) == nil)
    }
}

@Suite("FolderWatchService — counting by today's filing")
struct WatchFilingTests {
    private func destination() -> FolderReference {
        TestFixture.folder("/Users/tester/Archive")
    }

    @Test("A dated destination's wrapper is worked out per read, not held from launch")
    func theDatedWrapperFollowsTheDay() {
        let watched = WatchedFolder(
            folder: TestFixture.folder(),
            policy: WatchPolicy(isEnabled: true),
            rules: RuleSet(),
            destination: destination(),
            hasDatedDestination: true
        )

        let today = watched.filingOptions(on: TestFixture.now)
        let tomorrow = watched.filingOptions(
            on: TestFixture.now.addingTimeInterval(24 * 60 * 60)
        )

        // An app left open overnight would otherwise go on counting against
        // yesterday's folder, which is exactly the trap the interactive path
        // recomputes its filing to avoid.
        #expect(today.destinationPrefix != tomorrow.destinationPrefix)
        #expect(today.destinationPrefix.hasPrefix("Sorted "))
    }

    @Test("An undated destination has no wrapper to go stale")
    func anUndatedDestinationHasNoWrapper() {
        let watched = WatchedFolder(
            folder: TestFixture.folder(),
            policy: WatchPolicy(isEnabled: true),
            rules: RuleSet(),
            destination: destination(),
            hasDatedDestination: false
        )

        #expect(watched.filingOptions(on: TestFixture.now).destinationPrefix.isEmpty)
    }

    @Test("Filing in place has no wrapper either, whatever the flag says")
    func filingInPlaceHasNoWrapper() {
        let watched = WatchedFolder(
            folder: TestFixture.folder(),
            policy: WatchPolicy(isEnabled: true),
            rules: RuleSet(),
            hasDatedDestination: true
        )

        // A dated folder inside the folder being tidied is the archive sweep,
        // which is a rule of its own.
        #expect(watched.filingOptions(on: TestFixture.now).destinationPrefix.isEmpty)
    }
}

@Suite("FolderWatchService — letting subscribers go")
struct WatchSubscriberTests {
    @Test("Stopping everything ends the status stream instead of leaving it open")
    func stopAllFinishesSubscribers() async {
        let scanner = ScannerStub(candidates: [file("old.png", addedHoursAgo: 5)])
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        await service.setWatchedFolders([watched(TestFixture.folder())])
        #expect(await service.currentStatuses().count == 1)

        // Subscribed here rather than inside the task: `statusUpdates()` only
        // registers when it runs, and a task that had not been scheduled by the
        // time `stopAll` swept the subscribers would go on to subscribe to a
        // service with nobody left to finish it — waiting forever on the very
        // thing this test exists to rule out.
        let updates = await service.statusUpdates()
        let drained = Task {
            var snapshots: [[WatchStatus]] = []
            for await statuses in updates {
                snapshots.append(statuses)
            }
            return snapshots
        }

        await service.stopAll()

        // Without the finish, a consumer sits in its `for await` for the rest of
        // the process, waiting on a service that will never speak again.
        let snapshots = await drained.value
        #expect(snapshots.last?.isEmpty == true)
    }
}

/// Holds a scan open until the test lets it go, so a settings change can land
/// while a refresh is in flight.
private final class GatedScanner: FolderScanning, @unchecked Sendable {
    let entered = AsyncStream<Void>.makeStream()
    let gate = AsyncStream<Void>.makeStream()

    func scan(_ request: ScanRequest) async throws -> ScanResult {
        entered.continuation.yield(())
        for await _ in gate.stream { break }
        return ScanResult(candidates: [TestFixture.file("old.png", type: TestFixture.png)])
    }

    func inventory(at root: URL, directories: [String]) async -> InventoryResult {
        InventoryResult(inventory: .empty)
    }
}

@Suite("FolderWatchService — a folder dropped mid-refresh")
struct FolderDroppedMidRefreshTests {
    @Test("Switching watching off while a refresh is in flight leaves no status behind")
    func refreshInFlightDoesNotResurrectStatus() async {
        let scanner = GatedScanner()
        let coordinator = TidyCoordinator(
            scanner: scanner,
            mover: MoverSpy(),
            journal: JournalSpy(),
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: coordinator,
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        let switchingOn = Task { await service.setWatchedFolders([watched(folder)]) }
        for await _ in scanner.entered.stream { break }

        await service.setWatchedFolders([])
        scanner.gate.continuation.finish()
        await switchingOn.value

        #expect(await service.currentStatuses().isEmpty)
    }
}
