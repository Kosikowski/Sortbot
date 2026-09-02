import Foundation
import Testing
import TidyApplication
import TidyDomain

/// Lets a test push folder changes on demand, instead of waiting on the real
/// file system.
private final class ObserverStub: FolderChangeObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [String: AsyncStream<FolderChange>.Continuation] = [:]
    private(set) var watchedPaths: [String] = []

    func changes(forPath path: String) -> AsyncStream<FolderChange> {
        AsyncStream { continuation in
            lock.withLock {
                watchedPaths.append(path)
                continuations[path] = continuation
            }
        }
    }

    var activePathCount: Int {
        lock.withLock { continuations.count }
    }

    func emitChange(at path: String) {
        let continuation = lock.withLock { continuations[path] }
        continuation?.yield(FolderChange(watchedPath: path, observedAt: Date()))
    }

    func finish(path: String) {
        let continuation = lock.withLock { continuations.removeValue(forKey: path) }
        continuation?.finish()
    }
}

private func makeCoordinator(scanner: ScannerStub) -> TidyCoordinator {
    TidyCoordinator(
        scanner: scanner,
        mover: MoverSpy(),
        journal: JournalSpy(),
        access: AccessSpy(),
        protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
        appVersion: "1.0",
        now: { TestFixture.now }
    )
}

private func watched(
    _ folder: FolderReference,
    policy: WatchPolicy = WatchPolicy(isEnabled: true, gracePeriodSeconds: 3_600)
) -> WatchedFolder {
    WatchedFolder(folder: folder, policy: policy, rules: RuleSet())
}

private func file(_ name: String, addedHoursAgo hours: Double) -> FileCandidate {
    FileCandidate(
        relativePath: name,
        type: TestFixture.png,
        createdAt: TestFixture.now.addingTimeInterval(-hours * 3_600),
        addedAt: TestFixture.now.addingTimeInterval(-hours * 3_600)
    )
}

/// Polls the service rather than sleeping a fixed time, so the tests stay quick
/// and do not depend on a scheduler being prompt.
private func eventually(
    timeout: Duration = .seconds(3),
    _ condition: @Sendable () async -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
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
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()

        await service.setWatchedFolders([watched(folder)])

        let status = await service.status(for: folder.id)
        #expect(status?.readyCount == 1)
        #expect(status?.waitingCount == 1)
        #expect(status?.hasSomethingToDo == true)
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
            now: { TestFixture.now }
        )
        let folder = TestFixture.folder()
        await service.setWatchedFolders([watched(folder)])

        #expect(await eventually { observer.activePathCount == 1 })
        observer.emitChange(at: folder.url.path)

        #expect(await eventually { await service.status(for: folder.id)?.readyCount == 1 })
    }

    @Test("A folder is only watched while its policy says so")
    func disabledFoldersAreNotWatched() async {
        let observer = ObserverStub()
        let service = FolderWatchService(
            observer: observer,
            coordinator: makeCoordinator(scanner: ScannerStub()),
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
            now: { TestFixture.now }
        )
        await service.setWatchedFolders([watched(TestFixture.folder())])

        await service.stopAll()

        #expect(await service.currentStatuses().isEmpty)
    }

    @Test("A folder that cannot be read is skipped rather than crashing the watch")
    func unreadableFolderIsSkipped() async {
        let service = FolderWatchService(
            observer: ObserverStub(),
            coordinator: makeCoordinator(scanner: ScannerStub()),
            now: { TestFixture.now }
        )
        // The home folder is refused by the protected-location guard, so the
        // preview throws and the status is simply never recorded.
        let refused = TestFixture.folder("/Users/tester")

        await service.setWatchedFolders([watched(refused)])

        #expect(await service.status(for: refused.id) == nil)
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
