import Foundation
import Testing
@testable import TidyApplication
import TidyDomain

private func makeCoordinator(
    scanner: any FolderScanning,
    mover: MoverSpy = MoverSpy(),
    journal: JournalSpy = JournalSpy(),
    access: any FolderAccessing = AccessSpy()
) -> TidyCoordinator {
    TidyCoordinator(
        scanner: scanner,
        mover: mover,
        journal: journal,
        access: access,
        protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
        appVersion: "1.0",
        now: { TestFixture.now }
    )
}

private func watching(
    _ folder: FolderReference,
    policy: WatchPolicy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600),
    destination: FolderReference? = nil,
    hasDatedDestination: Bool = false
) -> WatchedFolder {
    WatchedFolder(
        folder: folder,
        policy: policy,
        rules: RuleSet(),
        destination: destination,
        hasDatedDestination: hasDatedDestination
    )
}

private func image(_ name: String, addedHoursAgo hours: Double, before moment: Date = TestFixture.now) -> FileCandidate {
    let added = moment.addingTimeInterval(-hours * 3_600)
    return FileCandidate(relativePath: name, type: TestFixture.png, createdAt: added, addedAt: added)
}

private func record(
    of folderID: FolderID,
    moving paths: [String: String],
    undone: Bool = false
) -> TidyRecord {
    TidyRecord(
        performedAt: TestFixture.now,
        sourceFolderID: folderID,
        destinationFolderID: folderID,
        sourceFolderName: "Downloads",
        entries: paths.sorted { $0.key < $1.key }.map {
            TidyRecordEntry(
                sourceRelativePath: $0.key,
                destinationRelativePath: $0.value,
                strategy: .move,
                isUndone: undone
            )
        },
        appVersion: "1.0"
    )
}

/// The folders the service said it had lost.
private actor LostFolders {
    private(set) var ids: [FolderID] = []

    func record(_ id: FolderID) {
        ids.append(id)
    }
}

/// What the service reported as rescued.
private actor RescueLog {
    private(set) var paths: [Set<String>] = []

    func record(_ rescued: Set<String>) {
        paths.append(rescued)
    }
}

/// A minute passes between every look at the clock.
private final class TickingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = TestFixture.now

    func next() -> Date {
        lock.withLock {
            defer { current = current.addingTimeInterval(60) }
            return current
        }
    }
}

/// Everything published to a subscriber, kept for the end of the test.
private final class SnapshotLog: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [[WatchStatus]] = []

    var all: [[WatchStatus]] { lock.withLock { snapshots } }

    func append(_ snapshot: [WatchStatus]) {
        lock.withLock { snapshots.append(snapshot) }
    }
}

@Suite("FolderWatchService — what a status says")
struct WatchStatusValueTests {
    @Test("A status is known by its folder")
    func statusIsIdentifiedByItsFolder() {
        let id = FolderID()
        let status = WatchStatus(
            folderID: id, displayName: "Downloads", readyCount: 0, waitingCount: 0,
            checkedAt: TestFixture.now
        )

        #expect(status.id == id)
    }

    @Test(
        "A folder is ready only when it can be read and something is past its grace period",
        arguments: [
            (0, WatchStatus.Condition.readable, false),
            (1, .readable, true),
            (1, .accessLost, false),
            (0, .accessLost, false),
            (1, .outOfReach, false),
            (1, .refused(.inTrash), false)
        ]
    )
    func readiness(readyCount: Int, condition: WatchStatus.Condition, isReady: Bool) {
        let status = WatchStatus(
            folderID: FolderID(), displayName: "Downloads", readyCount: readyCount,
            waitingCount: 3, checkedAt: TestFixture.now, condition: condition
        )

        #expect(status.isReady == isReady)
    }

    @Test("A folder found unreadable keeps the counts that were last true, and their moment")
    func anotherConditionKeepsTheCounts() {
        let status = WatchStatus(
            folderID: FolderID(), displayName: "Downloads", readyCount: 1, waitingCount: 3,
            checkedAt: TestFixture.now
        )

        let away = status.with(.outOfReach)

        #expect(away.readyCount == 1)
        #expect(away.waitingCount == 3)
        #expect(away.checkedAt == status.checkedAt)
        #expect(away.condition == .outOfReach)
        #expect(!away.isReady)
    }
}

@Suite("FolderWatchService — with only what it must be given")
struct WatchDefaultsTests {
    @Test("Without a clock or callbacks of its own, a folder is counted as of the moment it was read")
    func defaultsCountAgainstTheSystemClock() async throws {
        let folder = TestFixture.folder()
        let now = Date()
        // A file the user put back, so the default rescue callback is reached
        // and has to be harmless.
        let journal = JournalSpy(records: [record(of: folder.id, moving: ["photo.png": "Images/photo.png"])])
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(
                scanner: ScannerStub(candidates: [
                    image("photo.png", addedHoursAgo: 5, before: now),
                    image("other.png", addedHoursAgo: 5, before: now)
                ]),
                journal: journal
            ),
            access: AccessSpy()
        )

        let before = Date()
        await service.setWatchedFolders([watching(folder)])
        let after = Date()

        let status = try #require(await service.status(for: folder.id))
        #expect(status.checkedAt >= before && status.checkedAt <= after)
        // The file put back is left alone from the read that finds it.
        #expect(status.readyCount == 1)
    }
}

@Suite("FolderWatchService — a refresh called off or overtaken", .timeLimit(.minutes(1)))
struct WatchRefreshOvertakenTests {
    @Test("A refresh that is called off neither counts the folder nor calls it lost")
    func cancelledRefreshLeavesNoTrace() async {
        let scanner = ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
        let observer = ScriptedObserver()
        let lost = LostFolders()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await lost.record($0) }
        )
        let folder = TestFixture.folder()

        let applying = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await service.setWatchedFolders([watching(folder)])
        }
        await applying.value

        #expect(scanner.scanCount == 0)
        #expect(await service.status(for: folder.id) == nil)
        #expect(await lost.ids.isEmpty)

        // The watch was still set up, and the folder's next change is counted.
        #expect(await eventually { observer.openStreamCount == 1 })
        observer.emitChange(at: folder.url.path)
        #expect(await eventually { await service.status(for: folder.id)?.readyCount == 1 })
    }

    @Test("A folder dropped while its move is being re-read is not watched again")
    func droppedDuringTheReReadIsNotRebuilt() async {
        let scanner = ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
        let observer = ScriptedObserver()
        let lost = LostFolders()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await lost.record($0) }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })

        let hold = TestHold()
        scanner.hold = hold
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])
        observer.forget(path: folder.url.path)
        await hold.untilReached()

        await service.setWatchedFolders([])
        hold.release()

        #expect(await eventually { observer.terminations == 1 })
        #expect(observer.watchedPaths == [folder.url.path])
        #expect(await service.currentStatuses().isEmpty)
        #expect(await lost.ids.isEmpty)
    }

    @Test("A folder dropped while it is being found again is not watched again")
    func droppedWhileResolvingIsNotRebuilt() async {
        let observer = ScriptedObserver()
        let access = ScriptedAccess()
        let lost = LostFolders()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScriptableScanner()),
            access: access,
            now: { TestFixture.now },
            onAccessLost: { await lost.record($0) }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })

        let hold = TestHold()
        access.hold = hold
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])
        observer.forget(path: folder.url.path)
        await hold.untilReached()

        await service.setWatchedFolders([])
        hold.release()

        #expect(await eventually { observer.terminations == 1 })
        #expect(observer.watchedPaths == [folder.url.path])
        #expect(await service.currentStatuses().isEmpty)
        #expect(await lost.ids.isEmpty)
    }

    @Test("A folder watched again while its old watch was being rebuilt is watched once")
    func rewatchedWhileResolvingIsWatchedOnce() async {
        let scanner = ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
        let observer = ScriptedObserver()
        let access = ScriptedAccess()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: access,
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })

        let hold = TestHold()
        access.hold = hold
        observer.emitChange(at: folder.url.path, disruptions: [.rootChanged])
        observer.forget(path: folder.url.path)
        await hold.untilReached()

        // Switched off and on again while the old watch is still finding the
        // folder: the fresh watch owns the slot now, and the old one must not
        // start a second beside it when it gets there.
        await service.setWatchedFolders([])
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })
        hold.release()

        #expect(await eventually { observer.terminations == 1 })
        #expect(observer.watchedPaths.count == 2)

        let readsBefore = scanner.scanCount
        observer.emitChange(at: folder.url.path)
        #expect(await eventually { scanner.scanCount > readsBefore })
    }

    @Test("Stopping while a tidy holds the folder lets the watch go without reading it")
    func stoppingDuringATidy() async throws {
        let hold = TestHold()
        let scanner = ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
        let coordinator = makeCoordinator(
            scanner: scanner,
            mover: MoverSpy(script: .init(hold: hold))
        )
        let observer = ScriptedObserver()
        let service = FolderWatchService(
            observer: observer,
            coordinator: coordinator,
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        let tidying = Task { try await coordinator.execute(plan: plan, folder: folder) }
        await hold.untilReached()
        let readsBefore = scanner.scanCount

        observer.emitChange(at: folder.url.path)
        observer.forget(path: folder.url.path)
        await service.stopAll()
        hold.release()

        #expect(try await tidying.value.movedCount == 1)
        #expect(await eventually { observer.terminations == 1 })
        // Whether the refresh had queued behind the tidy or not yet begun, it
        // never read the folder: the watch was over before the tidy was.
        #expect(scanner.scanCount == readsBefore)
        #expect(await service.currentStatuses().isEmpty)
    }
}

/// How a grant can refuse, and whether the refusal means the folder is lost.
enum WatchAccessRefusal: CaseIterable, Sendable {
    case accessLost, notGranted, unreachable

    func error(for id: FolderID) -> FolderAccessError {
        switch self {
        case .accessLost: .accessLost(id)
        case .notGranted: .notGranted(id)
        case .unreachable: .unreachable(id)
        }
    }

    var meansLost: Bool { self != .unreachable }
}

@Suite("FolderWatchService — when a read goes wrong")
struct WatchReadFailureTests {
    @Test("Losing a folder keeps the counts that were last true, rather than zeroing them")
    func lossKeepsTheLastCounts() async throws {
        let folder = TestFixture.folder()
        let scanner = ScriptableScanner(candidates: [
            image("old.png", addedHoursAgo: 5),
            image("fresh.png", addedHoursAgo: 0.1)
        ])
        let coordinatorAccess = ScriptedAccess()
        let observer = ScriptedObserver()
        let lost = LostFolders()
        let clock = TickingClock()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner, access: coordinatorAccess),
            access: AccessSpy(),
            now: { clock.next() },
            onAccessLost: { await lost.record($0) }
        )
        await service.setWatchedFolders([watching(folder)])
        let before = try #require(await service.status(for: folder.id))
        #expect(await eventually { observer.openStreamCount == 1 })

        coordinatorAccess.failure = FolderAccessError.accessLost(folder.id)
        observer.emitChange(at: folder.url.path)

        #expect(await eventually { await service.status(for: folder.id)?.condition == .accessLost })
        let after = try #require(await service.status(for: folder.id))
        #expect(after.readyCount == before.readyCount)
        #expect(after.waitingCount == before.waitingCount)
        // Still the moment they were true, not the moment nobody could look.
        #expect(after.checkedAt == before.checkedAt)
        #expect(!after.isReady)
        #expect(await lost.ids == [folder.id])
    }

    @Test("A folder that can be read again stops being flagged as lost")
    func readableAgainClearsTheFlag() async throws {
        let folder = TestFixture.folder()
        let scanner = ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
        let coordinatorAccess = ScriptedAccess(failure: FolderAccessError.accessLost(folder.id))
        let observer = ScriptedObserver()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner, access: coordinatorAccess),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        await service.setWatchedFolders([watching(folder)])
        #expect(await service.status(for: folder.id)?.condition == .accessLost)
        #expect(await eventually { observer.openStreamCount == 1 })

        coordinatorAccess.failure = nil
        observer.emitChange(at: folder.url.path)

        #expect(await eventually { await service.status(for: folder.id)?.condition == .readable })
        #expect(await service.status(for: folder.id)?.isReady == true)
    }

    @Test("Only a grant that is gone flags the folder, not a disk that is away", arguments: WatchAccessRefusal.allCases)
    func whichRefusalsMeanLost(refusal: WatchAccessRefusal) async {
        let folder = TestFixture.folder()
        let lost = LostFolders()
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(
                scanner: ScriptableScanner(),
                access: ScriptedAccess(failure: refusal.error(for: folder.id))
            ),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await lost.record($0) }
        )

        await service.setWatchedFolders([watching(folder)])

        #expect(await lost.ids == (refusal.meansLost ? [folder.id] : []))
        #expect(await service.status(for: folder.id)?.condition == (refusal.meansLost ? .accessLost : .outOfReach))
    }

    @Test("A read that fails for another reason never replaces the count with a zero")
    func otherFailuresLeaveTheCountStanding() async throws {
        struct ScanBroke: Error {}
        let folder = TestFixture.folder()
        let scanner = ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
        let observer = ScriptedObserver()
        let lost = LostFolders()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await lost.record($0) }
        )
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })

        let log = SnapshotLog()
        let updates = await service.statusUpdates()
        let listening = Task {
            for await snapshot in updates { log.append(snapshot) }
        }

        scanner.failure = ScanBroke()
        observer.emitChange(at: folder.url.path)
        #expect(await eventually { scanner.scanCount == 2 })

        scanner.failure = nil
        scanner.candidates = [image("old.png", addedHoursAgo: 5), image("older.png", addedHoursAgo: 9)]
        observer.emitChange(at: folder.url.path)
        #expect(await eventually { await service.status(for: folder.id)?.readyCount == 2 })

        await service.stopAll()
        await listening.value

        let seen = log.all.flatMap { $0 }
        #expect(!seen.isEmpty)
        #expect(seen.allSatisfy { $0.readyCount > 0 && $0.condition == .readable })
        #expect(await lost.ids.isEmpty)
    }

    @Test("A folder whose watch gave up is still taken off the menu bar when unwatched")
    func aGivenUpWatchIsStillRemoved() async {
        let folder = TestFixture.folder()
        // The watch gives up while the first read is still out; on a stopped
        // clock that read looks no older than the loss and overwrites it.
        let clock = TickingClock()
        let service = FolderWatchService(
            observer: ScriptedObserver(holdsOpen: { _ in false }),
            coordinator: makeCoordinator(scanner: ScriptableScanner()),
            access: AccessSpy(),
            now: { clock.next() }
        )
        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { await service.status(for: folder.id)?.condition == .accessLost })

        await service.setWatchedFolders([])

        #expect(await service.status(for: folder.id) == nil)
        #expect(await service.currentStatuses().isEmpty)
    }

    @Test("A watch that worked before it broke earns a fresh run of retries")
    func anEventResetsTheRetries() async {
        // The first two streams fail at once, the third works until it
        // reports a change, and every one after that fails again.
        let observer = ScriptedObserver(holdsOpen: { $0 == 2 })
        let folder = TestFixture.folder()
        let lost = LostFolders()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScriptableScanner()),
            access: AccessSpy(),
            now: { TestFixture.now },
            onAccessLost: { await lost.record($0) }
        )

        await service.setWatchedFolders([watching(folder)])
        #expect(await eventually { observer.openStreamCount == 1 })
        observer.emitChange(at: folder.url.path)
        observer.finish(path: folder.url.path)

        #expect(await eventually { await lost.ids == [folder.id] })
        // Three streams to reach the one that worked, then a full run of
        // retries after it. Carrying the count over would have given up after
        // four.
        #expect(observer.watchedPaths.count == 3 + FolderWatchService.watchRestartLimit)
    }
}

@Suite("FolderWatchService — what is not a rescue")
struct WatchRescueBoundaryTests {
    private func service(
        folder: FolderReference,
        journal: JournalSpy,
        candidates: [FileCandidate],
        policy: WatchPolicy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600),
        rescues: RescueLog
    ) async -> FolderWatchService {
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(
                scanner: ScannerStub(candidates: candidates),
                journal: journal
            ),
            access: AccessSpy(),
            now: { TestFixture.now },
            onFilesRescued: { _, paths in await rescues.record(paths) }
        )
        await service.setWatchedFolders([watching(folder, policy: policy)])
        return service
    }

    @Test("A file back where another folder's tidy took it from says nothing about this one")
    func anotherFoldersTidyIsNoEvidence() async {
        let folder = TestFixture.folder()
        let journal = JournalSpy(records: [record(of: FolderID(), moving: ["photo.png": "Images/photo.png"])])
        let rescues = RescueLog()

        _ = await service(
            folder: folder, journal: journal,
            candidates: [image("photo.png", addedHoursAgo: 5)], rescues: rescues
        )

        #expect(await rescues.paths.isEmpty)
    }

    @Test("A file the app itself put back is not a rescue")
    func undoneMovesAreNotRescues() async {
        let folder = TestFixture.folder()
        let journal = JournalSpy(records: [
            record(of: folder.id, moving: ["photo.png": "Images/photo.png"], undone: true)
        ])
        let rescues = RescueLog()

        _ = await service(
            folder: folder, journal: journal,
            candidates: [image("photo.png", addedHoursAgo: 5)], rescues: rescues
        )

        #expect(await rescues.paths.isEmpty)
    }

    @Test("Only the rescues not already learned are passed on")
    func onlyNewLessonsAreReported() async {
        let folder = TestFixture.folder()
        let journal = JournalSpy(records: [
            record(of: folder.id, moving: ["a.png": "Images/a.png", "b.png": "Images/b.png"])
        ])
        var policy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600)
        policy.learnException("a.png")
        let rescues = RescueLog()

        _ = await service(
            folder: folder, journal: journal,
            candidates: [image("a.png", addedHoursAgo: 5), image("b.png", addedHoursAgo: 5)],
            policy: policy, rescues: rescues
        )

        #expect(await rescues.paths == [["b.png"]])
    }

    @Test("A history that cannot be read does not stop the folder being counted")
    func unreadableHistoryStillCounts() async {
        let folder = TestFixture.folder()
        let journal = JournalSpy(records: [record(of: folder.id, moving: ["photo.png": "Images/photo.png"])])
        journal.failsReading = true
        let rescues = RescueLog()

        let watchService = await service(
            folder: folder, journal: journal,
            candidates: [image("photo.png", addedHoursAgo: 5)], rescues: rescues
        )

        #expect(await watchService.status(for: folder.id)?.readyCount == 1)
        #expect(await rescues.paths.isEmpty)
    }
}

@Suite("FolderWatchService — several folders, and who hears about them", .timeLimit(.minutes(1)))
struct WatchSeveralFoldersTests {
    @Test("Each folder is counted on its own, and dropping one leaves the other's watch alone")
    func droppingOneLeavesTheOther() async {
        let scanner = ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
        let observer = ScriptedObserver()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let zebra = TestFixture.folder("/Users/tester/Zebra")
        let apples = TestFixture.folder("/Users/tester/Äpfel")

        await service.setWatchedFolders([watching(zebra), watching(apples)])
        #expect(await service.currentStatuses().map(\.displayName) == ["Äpfel", "Zebra"])
        #expect(await eventually { observer.openStreamCount == 2 })

        await service.setWatchedFolders([watching(apples)])

        #expect(await service.currentStatuses().map(\.displayName) == ["Äpfel"])
        #expect(observer.watchedPaths.count == 2)
        let readsBefore = scanner.scanCount
        observer.emitChange(at: apples.url.path)
        #expect(await eventually { scanner.scanCount > readsBefore })
    }

    @Test("A subscriber hears about a folder as soon as it has been counted")
    func subscribersHearNewCounts() async {
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(
                scanner: ScriptableScanner(candidates: [image("old.png", addedHoursAgo: 5)])
            ),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        var updates = await service.statusUpdates().makeAsyncIterator()
        #expect(await updates.next()?.isEmpty == true)

        await service.setWatchedFolders([watching(folder)])

        var counted: [WatchStatus] = []
        while let snapshot = await updates.next() {
            counted = snapshot
            if !snapshot.isEmpty { break }
        }
        #expect(counted.map(\.folderID) == [folder.id])
        #expect(counted.first?.readyCount == 1)
    }

    @Test("A watch that files elsewhere counts against today's folder in that destination")
    func countsAgainstTheDatedDestination() async throws {
        let scanner = ScannerStub(candidates: [image("old.png", addedHoursAgo: 5)])
        let service = FolderWatchService(
            observer: ScriptedObserver(),
            coordinator: makeCoordinator(scanner: scanner),
            access: AccessSpy(),
            now: { TestFixture.now }
        )
        let destination = TestFixture.folder("/Users/tester/Archive")
        let expectedPrefix = DestinationSetting.datedWrapperDirectory(on: TestFixture.now, calendar: .current)

        await service.setWatchedFolders([
            watching(TestFixture.folder(), destination: destination, hasDatedDestination: true)
        ])

        let inventoried = try #require(scanner.inventoryRequests.last)
        #expect(inventoried.root == destination.url)
        #expect(inventoried.directories == ["\(expectedPrefix)/Images"])
    }
}
