import Foundation
import Testing
import TidyApplication
import TidyDomain

private func makeCoordinator(
    scanner: any FolderScanning = ScannerStub(),
    mover: MoverSpy = MoverSpy(),
    journal: JournalSpy = JournalSpy(),
    access: any FolderAccessing = AccessSpy(),
    materializer: MaterializerStub? = nil,
    now: @escaping @Sendable () -> Date = { TestFixture.now }
) -> TidyCoordinator {
    TidyCoordinator(
        scanner: scanner,
        mover: mover,
        journal: journal,
        access: access,
        materializer: materializer,
        protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
        appVersion: "1.0",
        now: now
    )
}

private func cloudFile(_ path: String, status: CloudStatus = .dataless) -> FileCandidate {
    FileCandidate(
        relativePath: path,
        type: TestFixture.png,
        createdAt: TestFixture.now,
        cloudStatus: status
    )
}

/// Hands out the instants it is given, one per call, then keeps the last.
private final class ScriptedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instants: [Date]

    init(_ instants: [Date]) {
        self.instants = instants
    }

    func next() -> Date {
        lock.withLock {
            instants.count > 1 ? instants.removeFirst() : instants[0]
        }
    }
}

@Suite("TidyCoordinator — a tidy that only partly happens")
struct PartialTidyTests {
    @Test("A tidy in which every move failed is still written down, with nothing to undo")
    func everyMoveFailing() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png),
            TestFixture.file("b.pdf", type: TestFixture.pdf)
        ])
        let journal = JournalSpy()
        let mover = MoverSpy(script: .init(failingSources: ["a.png", "b.pdf"]))
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, journal: journal)
        let folder = TestFixture.folder()
        let options = TidyOptions(removesEmptiedFolders: true)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        let receipt = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(receipt.movedCount == 0)
        #expect(receipt.folderCount == 0)
        #expect(Set(receipt.failures.map(\.operation.sourceRelativePath)) == ["a.png", "b.pdf"])
        // The record is what retires the intent: without it the next launch
        // would report a tidy that may have half happened, when nothing did.
        #expect(receipt.isRecorded)
        #expect(try await coordinator.unfinishedTidies().isEmpty)
        let record = try #require(try await journal.allRecords().first)
        #expect(record.entries.isEmpty)
        #expect(record.createdDirectories.isEmpty)
        #expect(!record.isUndoable)
        #expect(mover.removedDirectories.isEmpty)
    }

    @Test("Only the folders a move actually emptied are offered for removal")
    func onlyEmptiedFoldersAreCleanedUp() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("stuck/a.png", type: TestFixture.png),
            TestFixture.file("gone/b.png", type: TestFixture.png)
        ])
        let mover = MoverSpy(script: .init(failingSources: ["stuck/a.png"]))
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()
        let options = TidyOptions(includesSubfolders: true, removesEmptiedFolders: true)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        _ = try await coordinator.execute(plan: plan, folder: folder, options: options)

        // "stuck" still holds the file that failed, and is not asked about.
        #expect(mover.removedDirectories == [["gone"]])
    }

    @Test("The receipt counts each folder once, and only for files that arrived")
    func folderCountFollowsWhatMoved() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png),
            TestFixture.file("b.png", type: TestFixture.png),
            TestFixture.file("c.pdf", type: TestFixture.pdf)
        ])
        let mover = MoverSpy(script: .init(failingSources: ["c.pdf"]))
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        #expect(plan.destinationFolderCount == 2)
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(receipt.movedCount == 2)
        #expect(receipt.folderCount == 1)
    }

    @Test("A tidy already moving files finishes and is written down when its caller gives up")
    func cancellingMidMoveStillRecords() async throws {
        let hold = TestHold()
        let journal = JournalSpy()
        let mover = MoverSpy(script: .init(hold: hold))
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)]),
            mover: mover,
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        let tidying = Task { try await coordinator.execute(plan: plan, folder: folder) }
        await hold.untilReached()
        tidying.cancel()
        hold.release()

        // The files are already on their way. Walking off now would leave them
        // moved with nothing on record saying where.
        let receipt = try await tidying.value
        #expect(receipt.movedCount == 1)
        #expect(receipt.isRecorded)
        #expect(try await journal.allRecords().map(\.id) == [receipt.recordID])
        #expect(try await coordinator.unfinishedTidies().isEmpty)
        #expect(await coordinator.isWorkInFlight == false)
    }

    @Test("A tidy into another folder names both folders, before and after")
    func crossFolderTidyIsWrittenDownWithBothFolders() async throws {
        let journal = JournalSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)]),
            journal: journal
        )
        let source = TestFixture.folder("/Users/tester/Downloads")
        let destination = TestFixture.folder("/Users/tester/Sorted")
        let plan = try await coordinator.preview(
            folder: source, destination: destination, rules: RuleSet()
        )

        journal.failsAppend = true
        _ = try await coordinator.execute(plan: plan, folder: source, destination: destination)
        let intent = try #require(try await coordinator.unfinishedTidies().first)
        #expect(intent.sourceFolderID == source.id)
        #expect(intent.destinationFolderID == destination.id)
        #expect(intent.sourceFolderName == "Downloads")

        journal.failsAppend = false
        let receipt = try await coordinator.execute(
            plan: plan, folder: source, destination: destination
        )
        let record = try #require(
            try await journal.allRecords().first { $0.id == receipt.recordID }
        )
        #expect(record.sourceFolderID == source.id)
        #expect(record.destinationFolderID == destination.id)
        #expect(record.sourceFolderName == "Downloads")
    }

    @Test("A tidy's time is taken from the coordinator's clock, start to finish")
    func durationIsMeasuredOnTheClock() async throws {
        let scanner = ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)])
        let folder = TestFixture.folder()
        let plan = try await makeCoordinator(scanner: scanner).preview(folder: folder, rules: RuleSet())

        let journal = JournalSpy()
        let started = TestFixture.now
        let clock = ScriptedClock([started, started.addingTimeInterval(2.5)])
        let receipt = try await makeCoordinator(journal: journal, now: { clock.next() })
            .execute(plan: plan, folder: folder)

        #expect(receipt.duration == 2.5)
        #expect(try await journal.allRecords().first?.performedAt == started)
    }

    @Test("Without a clock of its own, a tidy is stamped with the moment it ran")
    func theDefaultClockIsTheSystemClock() async throws {
        let scanner = ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)])
        let journal = JournalSpy()
        let coordinator = TidyCoordinator(
            scanner: scanner,
            mover: MoverSpy(),
            journal: journal,
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0"
        )
        let folder = TestFixture.folder()

        let before = Date()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        let after = Date()

        let performedAt = try #require(try await journal.allRecords().first?.performedAt)
        #expect(performedAt >= before && performedAt <= after)
        #expect(receipt.duration >= 0)
    }
}

@Suite("TidyCoordinator — files still in the cloud")
struct CloudTidyTests {
    @Test("Files that never download are reported with a reason, and never promised in the intent")
    func someDownloadsFail() async throws {
        let scanner = ScannerStub(candidates: [
            cloudFile("arrives.png"),
            cloudFile("stays.png"),
            TestFixture.file("local.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let journal = JournalSpy()
        let materializer = MaterializerStub(succeeding: ["arrives.png"])
        let coordinator = makeCoordinator(
            scanner: scanner, mover: mover, journal: journal, materializer: materializer
        )
        let folder = TestFixture.folder()
        let options = TidyOptions(datalessPolicy: .download)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        journal.failsAppend = true
        let receipt = try await coordinator.execute(plan: plan, folder: folder, options: options)

        // Only what is in the cloud is asked for; the local file needs nothing.
        #expect(materializer.requests == [["arrives.png", "stays.png"]])
        #expect(
            Set(try #require(mover.requests.first).operations.map(\.sourceRelativePath))
                == ["arrives.png", "local.png"]
        )
        #expect(receipt.movedCount == 2)
        let failure = try #require(receipt.failures.first)
        #expect(receipt.failures.count == 1)
        #expect(failure.operation.sourceRelativePath == "stays.png")
        #expect(failure.reason == "Could not be downloaded from the cloud, so it was left where it is")

        // The intent is what the tidy set out to do, and it never set out to
        // move a file it could not bring down.
        let intent = try #require(try await coordinator.unfinishedTidies().first)
        #expect(Set(intent.plannedMoves.map(\.sourceRelativePath)) == ["arrives.png", "local.png"])
    }

    @Test("A file still downloading is brought down first, like a placeholder")
    func aDownloadingFileIsMaterialised() async throws {
        let materializer = MaterializerStub()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [cloudFile("busy.png", status: .downloading)]),
            materializer: materializer
        )
        let folder = TestFixture.folder()
        let options = TidyOptions(datalessPolicy: .download)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        let receipt = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(materializer.requests == [["busy.png"]])
        #expect(receipt.movedCount == 1)
    }

    @Test("Nothing is downloaded when nothing in the plan is in the cloud")
    func localFilesAskNothingOfTheCloud() async throws {
        let materializer = MaterializerStub()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)]),
            materializer: materializer
        )
        let folder = TestFixture.folder()
        let options = TidyOptions(datalessPolicy: .download)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        let receipt = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(materializer.requests.isEmpty)
        #expect(receipt.movedCount == 1)
    }

    @Test("A deselected cloud file is not downloaded")
    func deselectedCloudFilesStayInTheCloud() async throws {
        let materializer = MaterializerStub()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [cloudFile("wanted.png"), cloudFile("unwanted.png")]),
            materializer: materializer
        )
        let folder = TestFixture.folder()
        let options = TidyOptions(datalessPolicy: .download)

        var plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        plan.setSelected(false, entryID: "unwanted.png")
        _ = try await coordinator.execute(plan: plan, folder: folder, options: options)

        // Downloading it would fill the disk with a file the user said to leave.
        #expect(materializer.requests == [["wanted.png"]])
    }
}

@Suite("TidyCoordinator — the last check before anything moves")
struct ExecuteGuardTests {
    @Test("A destination chosen after the preview is still judged before anything moves")
    func protectedDestinationIsRefusedAtTheTidy() async throws {
        let mover = MoverSpy()
        let journal = JournalSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)]),
            mover: mover,
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        // Refused as the destination, which is what is wrong with it — not
        // as the folder being tidied, which is fine.
        await #expect(throws: TidyError.destinationRefused(.homeRoot)) {
            _ = try await coordinator.execute(
                plan: plan, folder: folder, destination: TestFixture.folder("/Users/tester")
            )
        }
        #expect(mover.requests.isEmpty)
        #expect(try await coordinator.unfinishedTidies().isEmpty)
        #expect(try await journal.allRecords().isEmpty)
    }

    @Test("A folder that now resolves somewhere protected is refused at the tidy too")
    func protectedSourceIsRefusedAtTheTidy() async throws {
        let access = AccessSpy()
        let mover = MoverSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)]),
            mover: mover,
            access: access
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        // Between the preview and the tidy, the bookmark came to resolve to
        // the home folder itself.
        access.resolvedURLs = [folder.id: URL(fileURLWithPath: "/Users/tester")]

        await #expect(throws: TidyError.folderRefused(.homeRoot)) {
            _ = try await coordinator.execute(plan: plan, folder: folder)
        }
        #expect(mover.requests.isEmpty)
        #expect(try await coordinator.unfinishedTidies().isEmpty)
    }

    @Test("A grant that resolves to nothing stops a preview before it reads anything")
    func unresolvedGrantStopsThePreview() async throws {
        let scanner = ScriptableScanner()
        let access = ScriptedAccess()
        access.omitsURLs = true
        let coordinator = makeCoordinator(scanner: scanner, access: access)
        let folder = TestFixture.folder()

        await #expect(throws: FolderAccessFailure.unresolved(folder.id)) {
            _ = try await coordinator.preview(folder: folder, rules: RuleSet())
        }
        #expect(scanner.scanCount == 0)
        #expect(access.isBalanced)
    }

    @Test("A refused grant stops a tidy before it is written down, and frees the folder")
    func refusedGrantStopsTheTidy() async throws {
        let access = ScriptedAccess()
        let mover = MoverSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)]),
            mover: mover,
            access: access
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        access.failure = FolderAccessError.accessLost(folder.id)
        await #expect(throws: FolderAccessError.accessLost(folder.id)) {
            _ = try await coordinator.execute(plan: plan, folder: folder)
        }

        #expect(mover.requests.isEmpty)
        #expect(try await coordinator.unfinishedTidies().isEmpty)
        #expect(await coordinator.isWorkInFlight == false)

        // Re-granted: the folder must not still be held by the tidy that failed.
        access.failure = nil
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        #expect(receipt.movedCount == 1)
    }

    @Test("A scan that fails lets go of the folder and its grant")
    func failedScanReleasesTheFolder() async throws {
        struct ScanFailed: Error {}
        let scanner = ScriptableScanner(candidates: [TestFixture.file("a.png", type: TestFixture.png)])
        scanner.failure = ScanFailed()
        let access = ScriptedAccess()
        let coordinator = makeCoordinator(scanner: scanner, access: access)
        let folder = TestFixture.folder()

        await #expect(throws: ScanFailed.self) {
            _ = try await coordinator.preview(folder: folder, rules: RuleSet())
        }
        #expect(access.isBalanced)

        scanner.failure = nil
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        #expect(plan.movingCount == 1)
    }

    @Test(
        "A refused grant stops a preview before it reads anything",
        arguments: [
            FolderAccessError.accessLost(FolderID()),
            .notGranted(FolderID()),
            .unreachable(FolderID())
        ]
    )
    func refusedGrantStopsThePreview(refusal: FolderAccessError) async {
        let scanner = ScriptableScanner()
        let coordinator = makeCoordinator(scanner: scanner, access: ScriptedAccess(failure: refusal))

        // Passed on as it is: which of these it was decides whether the user
        // is asked to grant the folder again or only to plug its disk back in.
        await #expect(throws: refusal) {
            _ = try await coordinator.preview(folder: TestFixture.folder(), rules: RuleSet())
        }
        #expect(scanner.scanCount == 0)
    }
}

@Suite("TidyCoordinator — a plan and the folder it came from", .timeLimit(.minutes(1)))
struct PlanAndFolderTests {
    @Test("A tidy moves what was previewed without reading the folder again")
    func aTidyTrustsItsPlan() async throws {
        let scanner = ScriptableScanner(candidates: [TestFixture.file("a.png", type: TestFixture.png)])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        // The folder changes after the preview. What moves is what the user
        // was shown and agreed to; a file that has since gone is the mover's
        // to report, not a reason to plan again behind the user's back.
        scanner.candidates = [TestFixture.file("b.pdf", type: TestFixture.pdf)]
        _ = try await coordinator.execute(plan: plan, folder: folder)

        #expect(scanner.scanCount == 1)
        #expect(mover.requests.first?.operations.map(\.sourceRelativePath) == ["a.png"])
    }

    @Test("A folder named as its own destination does not wait on itself")
    func ownDestinationDoesNotDeadlock() async throws {
        let journal = JournalSpy()
        let mover = MoverSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)]),
            mover: mover,
            journal: journal
        )
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, destination: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder, destination: folder)
        let undo = try await coordinator.undo(
            recordID: receipt.recordID, folder: folder, destination: folder
        )

        #expect(receipt.movedCount == 1)
        #expect(undo.state == .fullyUndone)
        #expect(try await journal.allRecords().first?.destinationFolderID == folder.id)
    }
}
