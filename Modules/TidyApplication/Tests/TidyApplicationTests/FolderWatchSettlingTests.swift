import Foundation
import Testing
@testable import TidyApplication
import TidyDomain

/// A clock the test sets by hand.
final class SettableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = TestFixture.now) { current = start }

    var now: Date {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    func advance(byHours hours: Double) {
        lock.withLock { current = current.addingTimeInterval(hours * 3_600) }
    }
}

/// Sleeps until the test says the time has come, so a wake-up set for three
/// days from now can be tested in a millisecond — and says what it was asked
/// to wait for, and which waits were called off.
final class ManualSleeper: @unchecked Sendable {
    /// Whether a wait that is called off carries on until `elapse()`, as one
    /// that has already woken does — so a wake-up can be made to fire after
    /// what it was set for has gone.
    private let ignoresCancellation: Bool
    private let lock = NSLock()

    init(ignoresCancellation: Bool = false) {
        self.ignoresCancellation = ignoresCancellation
    }
    private var waiting: [UUID: CheckedContinuation<Void, any Error>] = [:]
    private var _requested: [Duration] = []
    private var _cancelled = 0

    var requested: [Duration] { lock.withLock { _requested } }
    var pendingCount: Int { lock.withLock { waiting.count } }
    var cancelledCount: Int { lock.withLock { _cancelled } }

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let alreadyCancelled = lock.withLock {
                    _requested.append(duration)
                    if Task.isCancelled { return true }
                    waiting[id] = continuation
                    return false
                }
                if alreadyCancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            guard !ignoresCancellation else { return }
            let continuation = lock.withLock {
                let removed = waiting.removeValue(forKey: id)
                if removed != nil { _cancelled += 1 }
                return removed
            }
            continuation?.resume(throwing: CancellationError())
        }
    }

    /// Lets every wait that is still pending finish, as if its time had come.
    func elapse() {
        let due = lock.withLock {
            defer { waiting.removeAll() }
            return Array(waiting.values)
        }
        for continuation in due { continuation.resume() }
    }
}

private func makeCoordinator(
    scanner: any FolderScanning,
    journal: JournalSpy = JournalSpy(),
    access: any FolderAccessing = AccessSpy()
) -> TidyCoordinator {
    TidyCoordinator(
        scanner: scanner,
        mover: MoverSpy(),
        journal: journal,
        access: access,
        protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
        appVersion: "1.0",
        now: { TestFixture.now }
    )
}

private func image(_ name: String, addedHoursAgo hours: Double, before moment: Date = TestFixture.now) -> FileCandidate {
    let added = moment.addingTimeInterval(-hours * 3_600)
    return FileCandidate(relativePath: name, type: TestFixture.png, createdAt: added, addedAt: added)
}

private func watching(
    _ folder: FolderReference,
    graceHours: Int = 1,
    movedBack: Set<String> = [],
    destination: FolderReference? = nil
) -> WatchedFolder {
    WatchedFolder(
        folder: folder,
        policy: WatchPolicy(isEnabled: true, gracePeriodSeconds: graceHours * 3_600, learnedExceptions: movedBack),
        rules: RuleSet(),
        destination: destination
    )
}

@Suite("FolderWatchService — files settling with nothing else happening", .timeLimit(.minutes(1)))
struct WatchSettlingTests {
    private func service(
        scanner: ScriptableScanner,
        clock: SettableClock,
        sleeper: ManualSleeper,
        observer: ScriptedObserver = ScriptedObserver(),
        access: any FolderAccessing = AccessSpy()
    ) -> FolderWatchService {
        FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner, access: access),
            access: access,
            now: { clock.now },
            sleep: { try await sleeper.sleep($0) }
        )
    }

    /// The bug: counts were only ever worked out again when the folder
    /// changed, and time passing is not a change. A quiet folder said "1 file
    /// still settling" for as long as nothing else happened in it.
    @Test("A file that settles is counted as ready without anything else happening in the folder")
    func aSettledFileBecomesReadyByItself() async throws {
        let clock = SettableClock()
        let sleeper = ManualSleeper()
        let scanner = ScriptableScanner(candidates: [image("fresh.png", addedHoursAgo: 0.5)])
        let service = service(scanner: scanner, clock: clock, sleeper: sleeper)
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watching(folder)])
        let before = try #require(await service.status(for: folder.id))
        #expect(before.readyCount == 0)
        #expect(before.waitingCount == 1)
        #expect(await eventually { sleeper.pendingCount == 1 })
        // Half an hour to go, and a moment's slack so the read lands after it.
        #expect(sleeper.requested == [.seconds(1_800) + FolderWatchService.settleSlack])

        clock.advance(byHours: 0.6)
        sleeper.elapse()

        #expect(await eventually { await service.status(for: folder.id)?.readyCount == 1 })
        let after = try #require(await service.status(for: folder.id))
        #expect(after.waitingCount == 0)
        #expect(await service.hasSettleTimer(for: folder.id) == false)
    }

    @Test("The wake-up is for the next file to settle, and the one after is set when it fires")
    func wakesForEachFileInTurn() async {
        let clock = SettableClock()
        let sleeper = ManualSleeper()
        let scanner = ScriptableScanner(candidates: [
            image("a.png", addedHoursAgo: 0.75),
            image("b.png", addedHoursAgo: 0.25)
        ])
        let service = service(scanner: scanner, clock: clock, sleeper: sleeper)
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { sleeper.pendingCount == 1 })
        #expect(sleeper.requested.last == .seconds(900) + FolderWatchService.settleSlack)

        clock.advance(byHours: 0.3)
        sleeper.elapse()

        #expect(await eventually { await service.status(for: folder.id)?.readyCount == 1 })
        #expect(await eventually { sleeper.pendingCount == 1 })
        // b.png arrived a quarter of an hour ago and settles three quarters
        // after that; the clock now stands eighteen minutes on.
        #expect(sleeper.requested.last == .seconds(2_700 - 1_080) + FolderWatchService.settleSlack)
    }

    @Test("A folder with nothing settling sets no wake-up at all")
    func nothingSettlingSetsNoTimer() async {
        let sleeper = ManualSleeper()
        let service = service(
            scanner: ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)]),
            clock: SettableClock(),
            sleeper: sleeper
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watching(folder)])

        #expect(await service.hasSettleTimer(for: folder.id) == false)
        #expect(sleeper.requested.isEmpty)
    }

    @Test("A file whose arrival is unknown is waited on, but never woken for")
    func unknownArrivalSetsNoTimer() async {
        let sleeper = ManualSleeper()
        let mystery = FileCandidate(relativePath: "mystery.png", type: TestFixture.png)
        let service = service(scanner: ScriptableScanner(candidates: [mystery]), clock: SettableClock(), sleeper: sleeper)
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watching(folder)])

        #expect(await service.status(for: folder.id)?.waitingCount == 1)
        #expect(await service.hasSettleTimer(for: folder.id) == false)
    }

    @Test("A fresh read replaces the wake-up rather than adding a second")
    func aNewReadReplacesTheTimer() async {
        let sleeper = ManualSleeper()
        let observer = ScriptedObserver()
        let scanner = ScriptableScanner(candidates: [image("fresh.png", addedHoursAgo: 0.5)])
        let service = service(scanner: scanner, clock: SettableClock(), sleeper: sleeper, observer: observer)
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { sleeper.pendingCount == 1 })
        #expect(await eventually { observer.openStreamCount == 1 })

        scanner.candidates = [image("fresh.png", addedHoursAgo: 0.5), image("newer.png", addedHoursAgo: 0.9)]
        observer.emitChange(at: folder.url.path)

        #expect(await eventually { sleeper.cancelledCount == 1 })
        #expect(await eventually { sleeper.pendingCount == 1 })
        #expect(sleeper.requested.last == .seconds(360) + FolderWatchService.settleSlack)
    }

    @Test("Turning watching off calls off the wake-up")
    func unwatchingCancelsTheTimer() async {
        let sleeper = ManualSleeper()
        let service = service(
            scanner: ScriptableScanner(candidates: [image("fresh.png", addedHoursAgo: 0.5)]),
            clock: SettableClock(),
            sleeper: sleeper
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { sleeper.pendingCount == 1 })

        await service.setWatchedFolders([])

        #expect(await eventually { sleeper.cancelledCount == 1 })
        #expect(await service.hasSettleTimer(for: folder.id) == false)
        #expect(await service.status(for: folder.id) == nil)
    }

    @Test("Stopping calls off every wake-up")
    func stoppingCancelsTheTimers() async {
        let sleeper = ManualSleeper()
        let service = service(
            scanner: ScriptableScanner(candidates: [image("fresh.png", addedHoursAgo: 0.5)]),
            clock: SettableClock(),
            sleeper: sleeper
        )
        await service.setWatchedFolders([watching(TestFixture.folder()), watching(TestFixture.folder("/Users/tester/Desktop"))])
        #expect(await eventually { sleeper.pendingCount == 2 })

        await service.stopAll()

        #expect(await eventually { sleeper.cancelledCount == 2 })
    }

    @Test("A folder that can no longer be read is not woken for")
    func anUnreadableFolderLosesItsTimer() async {
        let sleeper = ManualSleeper()
        let observer = ScriptedObserver()
        let access = ScriptedAccess()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(
                scanner: ScriptableScanner(candidates: [image("fresh.png", addedHoursAgo: 0.5)]),
                access: access
            ),
            access: AccessSpy(),
            now: { TestFixture.now },
            sleep: { try await sleeper.sleep($0) }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { sleeper.pendingCount == 1 })
        #expect(await eventually { observer.openStreamCount == 1 })

        access.failure = FolderAccessError.unreachable(folder.id)
        observer.emitChange(at: folder.url.path)

        #expect(await eventually { await service.status(for: folder.id)?.condition == .outOfReach })
        #expect(await eventually { sleeper.cancelledCount == 1 })
        #expect(await service.hasSettleTimer(for: folder.id) == false)
    }

    @Test("A wake-up for a folder dropped while it slept reads nothing")
    func aTimerFiringAfterTheFolderWentReadsNothing() async {
        // A wait that is not stopped by being called off, so the wake-up
        // really does fire after its folder has gone.
        let sleeper = ManualSleeper(ignoresCancellation: true)
        let scanner = ScriptableScanner(candidates: [image("fresh.png", addedHoursAgo: 0.5)])
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now },
            sleep: { try await sleeper.sleep($0) }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { sleeper.pendingCount == 1 })

        await service.setWatchedFolders([])
        #expect(sleeper.pendingCount == 1)
        let readsBefore = scanner.scanCount
        sleeper.elapse()

        try? await Task.sleep(for: .milliseconds(50))
        #expect(scanner.scanCount == readsBefore)
        #expect(await service.status(for: folder.id) == nil)
    }
}

@Suite("FolderWatchService — settings applied in the order they were made", .timeLimit(.minutes(1)))
struct WatchConfigurationOrderTests {
    /// The bug: each settings change re-applied watching from a task of its
    /// own, and the two tasks reached the service in whatever order they were
    /// scheduled — so switching a folder off a moment after switching it on
    /// could leave it watched.
    @Test("A configuration asked for later is applied later, and reads the settings when its turn comes")
    func laterConfigurationsWin() async {
        let observer = ScriptedObserver()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        let hold = TestHold()
        let reads = ReadOrder()

        let first = Task {
            await service.setWatchedFolders(reading: {
                await reads.note("first")
                await hold.pass()
                return [watching(folder)]
            })
        }
        await hold.untilReached()
        let second = Task {
            await service.setWatchedFolders(reading: {
                await reads.note("second")
                return []
            })
        }
        // The second waits its turn rather than overtaking the first.
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await reads.order == ["first"])

        hold.release()
        await first.value
        await second.value

        #expect(await reads.order == ["first", "second"])
        #expect(await service.status(for: folder.id) == nil)
        // Whatever watch the first started has been let go again.
        #expect(await eventually { observer.terminations == observer.watchedPaths.count })
    }

    @Test("Nothing is watched again once the service has stopped, whatever was still queued")
    func stoppedServiceIgnoresLateConfigurations() async {
        let observer = ScriptedObserver()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScriptableScanner()),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let hold = TestHold()
        let queued = Task {
            await service.setWatchedFolders(reading: {
                await hold.pass()
                return [watching(TestFixture.folder())]
            })
        }
        await hold.untilReached()

        await service.stopAll()
        hold.release()
        await queued.value

        #expect(await service.currentStatuses().isEmpty)
        #expect(observer.watchedPaths.isEmpty)
    }
}

private actor ReadOrder {
    private(set) var order: [String] = []

    func note(_ name: String) {
        order.append(name)
    }
}

@Suite("FolderWatchService — following a folder that moves", .timeLimit(.minutes(1)))
struct WatchRenameTests {
    @Test("A folder renamed while watched is shown under its new name")
    func renamedFolderIsShownByItsNewName() async {
        let observer = ScriptedObserver()
        let access = AccessSpy()
        let folder = TestFixture.folder("/Users/tester/Downloads")
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)]), access: access),
            access: access,
            now: { TestFixture.now }
        )
        await service.setWatchedFolders([watching(folder)])
        #expect(await service.status(for: folder.id)?.displayName == "Downloads")
        #expect(await eventually { observer.openStreamCount == 1 })

        access.resolvedURLs = [folder.id: URL(fileURLWithPath: "/Users/tester/Inbox")]
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])

        #expect(await eventually { observer.watchedPaths.contains("/Users/tester/Inbox") })
        observer.emitChange(at: "/Users/tester/Inbox")
        #expect(await eventually { await service.status(for: folder.id)?.displayName == "Inbox" })
    }
}

@Suite("FolderWatchService — files moved back, learnt once", .timeLimit(.minutes(1)))
struct WatchMovedBackTests {
    private func record(_ folder: FolderID, _ source: String, _ destination: String) -> TidyRecord {
        TidyRecord(
            performedAt: TestFixture.now,
            sourceFolderID: folder,
            destinationFolderID: folder,
            sourceFolderName: "Downloads",
            entries: [TidyRecordEntry(sourceRelativePath: source, destinationRelativePath: destination, strategy: .move)],
            appVersion: "1.0"
        )
    }

    @Test("A file moved back is counted as neither ready nor waiting from the read that finds it")
    func movedBackIsNotCounted() async throws {
        let folder = TestFixture.folder()
        let journal = JournalSpy(records: [record(folder.id, "photo.png", "Images/photo.png")])
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(scanner: ScriptableScanner(candidates: [image("photo.png", addedHoursAgo: 5)]), journal: journal),
            access: AccessSpy(),
            now: { TestFixture.now }
        )

        await service.setWatchedFolders([watching(folder)])

        let status = try #require(await service.status(for: folder.id))
        #expect(status.readyCount == 0)
        #expect(status.waitingCount == 0)
    }

    /// The settings round trip that puts the lesson into the folder's policy
    /// arrives in its own time; until it did, every read reported the same
    /// files again and rewrote the settings for nothing.
    @Test("A file moved back is reported once, even before the settings catch up")
    func reportedOnce() async {
        let folder = TestFixture.folder()
        let journal = JournalSpy(records: [record(folder.id, "photo.png", "Images/photo.png")])
        let observer = ScriptedObserver()
        let reports = ReportCount()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScriptableScanner(candidates: [image("photo.png", addedHoursAgo: 5)]), journal: journal),
            access: AccessSpy(),
            now: { TestFixture.now },
            onFilesRescued: { _, _ in await reports.add() }
        )
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })

        observer.emitChange(at: folder.url.path)
        observer.emitChange(at: folder.url.path)
        try? await Task.sleep(for: .milliseconds(100))

        #expect(await reports.count == 1)
    }

    @Test("A newcomer sharing a filed file's name is counted, not taken for one moved back")
    func newcomerWithAFiledNameIsCounted() async throws {
        let folder = TestFixture.folder()
        let journal = JournalSpy(records: [record(folder.id, "invoice.pdf", "Documents/invoice.pdf")])
        let inventory = DestinationInventory(namesByDirectory: ["Documents": ["invoice.pdf"]])
        let reports = ReportCount()
        let newcomer = FileCandidate(
            relativePath: "invoice.pdf",
            type: TestFixture.pdf,
            createdAt: TestFixture.now.addingTimeInterval(-2 * 86_400),
            addedAt: TestFixture.now.addingTimeInterval(-2 * 86_400)
        )
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(scanner: ScannerStub(candidates: [newcomer], inventory: inventory), journal: journal),
            access: AccessSpy(),
            now: { TestFixture.now },
            onFilesRescued: { _, _ in await reports.add() }
        )

        await service.setWatchedFolders([watching(folder)])

        #expect(await reports.count == 0)
        #expect(try #require(await service.status(for: folder.id)).readyCount == 1)
    }
}

private actor ReportCount {
    private(set) var count = 0

    func add() {
        count += 1
    }
}

@Suite("FolderWatchService — reads that land out of order", .timeLimit(.minutes(1)))
struct WatchObservationOrderTests {
    /// The older of two reads lands last. It is held after its look at the
    /// folder — while it passes on a file found moved back — and a second read
    /// that began later finishes first; the older answer must not stand.
    @Test("A read that began earlier and lands later does not replace the newer count")
    func olderReadLandingLastIsDiscarded() async throws {
        let folder = TestFixture.folder()
        let journal = JournalSpy(records: [TidyRecord(
            performedAt: TestFixture.now,
            sourceFolderID: folder.id,
            destinationFolderID: folder.id,
            sourceFolderName: "Downloads",
            entries: [TidyRecordEntry(sourceRelativePath: "back.png", destinationRelativePath: "Images/back.png", strategy: .move)],
            appVersion: "1.0"
        )])
        let scanner = ScriptableScanner(candidates: [image("back.png", addedHoursAgo: 5), image("a.png", addedHoursAgo: 5)])
        let rescue = TestHold()
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(scanner: scanner, journal: journal),
            access: AccessSpy(),
            now: { TestFixture.now },
            onFilesRescued: { _, _ in await rescue.pass() }
        )

        let older = Task { await service.setWatchedFolders([watching(folder)]) }
        await rescue.untilReached()

        // The folder has changed since; a newer read sees it.
        scanner.candidates = [
            image("back.png", addedHoursAgo: 5),
            image("a.png", addedHoursAgo: 5),
            image("b.png", addedHoursAgo: 5),
            image("c.png", addedHoursAgo: 5)
        ]
        await service.setWatchedFolders([watching(folder, movedBack: ["back.png"])])
        #expect(await service.status(for: folder.id)?.readyCount == 3)

        rescue.release()
        await older.value

        #expect(await service.status(for: folder.id)?.readyCount == 3)
    }
}

@Suite("FolderWatchService — a destination that cannot be used", .timeLimit(.minutes(1)))
struct WatchDestinationTests {
    private let archive = TestFixture.folder("/Users/tester/Archive")

    /// Refuses one folder and opens every other.
    private struct RefusesOne: FolderAccessing {
        let refused: FolderID
        let error: FolderAccessError

        func withAccess<T: Sendable>(
            to folders: [FolderReference],
            perform: sending ([FolderID: URL]) async throws -> T
        ) async throws -> T {
            if folders.contains(where: { $0.id == refused }) { throw error }
            return try await perform(Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.url) }))
        }
    }

    private func service(access: any FolderAccessing, lost: LostRecorder) -> FolderWatchService {
        FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(scanner: ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)]), access: access),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await lost.record($0) }
        )
    }

    /// The bug: the watched folder was flagged lost when the one it files into
    /// had gone — and resolving the watched folder fine on the next read
    /// cleared the flag, only for the archive to set it again, round and round.
    @Test("A destination that has gone is flagged, and the folder filing into it is not")
    func lostDestinationFlagsTheDestination() async throws {
        let folder = TestFixture.folder()
        let lost = LostRecorder()
        let service = service(access: RefusesOne(refused: archive.id, error: .accessLost(archive.id)), lost: lost)

        await service.setWatchedFolders([watching(folder, destination: archive)])

        let status = try #require(await service.status(for: folder.id))
        #expect(status.condition == .destinationUnavailable)
        #expect(!status.isReady)
        #expect(await lost.ids == [archive.id])
    }

    @Test("A destination whose disk is away is not flagged at all")
    func unreachableDestinationFlagsNothing() async {
        let folder = TestFixture.folder()
        let lost = LostRecorder()
        let service = service(access: RefusesOne(refused: archive.id, error: .unreachable(archive.id)), lost: lost)

        await service.setWatchedFolders([watching(folder, destination: archive)])

        #expect(await service.status(for: folder.id)?.condition == .destinationUnavailable)
        #expect(await lost.ids.isEmpty)
    }

    @Test("A destination in the Trash makes the folder filing into it say so, and flags nothing")
    func trashedDestination() async {
        let folder = TestFixture.folder()
        let lost = LostRecorder()
        let trashed = TestFixture.folder("/Users/tester/.Trash/Archive")
        let service = service(access: AccessSpy(), lost: lost)

        await service.setWatchedFolders([watching(folder, destination: trashed)])

        #expect(await service.status(for: folder.id)?.condition == .destinationUnavailable)
        #expect(await lost.ids.isEmpty)
    }

    @Test("A folder that has gone is still flagged itself, when it is the one that has gone")
    func lostSourceIsStillTheSource() async {
        let folder = TestFixture.folder()
        let lost = LostRecorder()
        let service = service(access: RefusesOne(refused: folder.id, error: .accessLost(folder.id)), lost: lost)

        await service.setWatchedFolders([watching(folder, destination: archive)])

        #expect(await service.status(for: folder.id)?.condition == .accessLost)
        #expect(await lost.ids == [folder.id])
    }
}

private actor LostRecorder {
    private(set) var ids: [FolderID] = []

    func record(_ id: FolderID) {
        ids.append(id)
    }
}

@Suite("FolderWatchService — a wake-up whose read fails", .timeLimit(.minutes(1)))
struct WatchSettleRetryTests {
    private struct ScanBroke: Error {}

    /// The wake-up is taken off the books before its read; a read that then
    /// failed set no new one, and the folder waited for its next change.
    @Test("A wake-up whose read fails tries again a minute later")
    func failedWakeUpRetries() async {
        let clock = SettableClock()
        let sleeper = ManualSleeper()
        let scanner = ScriptableScanner(candidates: [image("fresh.png", addedHoursAgo: 0.5)])
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { clock.now },
            sleep: { try await sleeper.sleep($0) }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { sleeper.pendingCount == 1 })

        scanner.failure = ScanBroke()
        clock.advance(byHours: 0.6)
        sleeper.elapse()

        #expect(await eventually { sleeper.pendingCount == 1 })
        #expect(sleeper.requested.last == FolderWatchService.retryAfterFailedRead)
        #expect(await service.status(for: folder.id)?.waitingCount == 1)

        scanner.failure = nil
        sleeper.elapse()

        #expect(await eventually { await service.status(for: folder.id)?.readyCount == 1 })
        #expect(await service.hasSettleTimer(for: folder.id) == false)
    }

    @Test("A failed read with nothing settling sets no retry")
    func failedReadWithNothingSettlingWaits() async {
        let sleeper = ManualSleeper()
        let observer = ScriptedObserver()
        let scanner = ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now },
            sleep: { try await sleeper.sleep($0) }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })

        scanner.failure = ScanBroke()
        observer.emitChange(at: folder.url.path)
        #expect(await eventually { scanner.scanCount == 2 })

        try? await Task.sleep(for: .milliseconds(50))
        #expect(sleeper.requested.isEmpty)
        #expect(await service.hasSettleTimer(for: folder.id) == false)
    }
}
