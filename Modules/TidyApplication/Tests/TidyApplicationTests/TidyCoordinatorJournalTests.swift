import Foundation
import Testing
import TidyApplication
import TidyDomain

private func makeCoordinator(
    scanner: ScannerStub = ScannerStub(),
    mover: MoverSpy = MoverSpy(),
    journal: JournalSpy = JournalSpy(),
    access: AccessSpy = AccessSpy()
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

private let onePNG = [TestFixture.file("photo.png", type: TestFixture.png)]

@Suite("TidyCoordinator — writing a tidy down before it happens")
struct WriteAheadJournalTests {
    @Test("The tidy is written down before the first file moves")
    func intentPrecedesTheFirstMove() async throws {
        let log = ActionLog()
        let journal = JournalSpy(log: log)
        let mover = MoverSpy(log: log)
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            mover: mover,
            journal: journal
        )
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        _ = try await coordinator.execute(plan: plan, folder: folder)

        // The order is the whole point: a record written only afterwards leaves
        // a window in which the files have moved and nothing says so.
        #expect(log.entries == ["intent", "move", "record"])
    }

    @Test("A finished tidy retires the intent that preceded it")
    func finishedTidyRetiresItsIntent() async throws {
        let journal = JournalSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            journal: journal
        )
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(try await coordinator.unfinishedTidies().isEmpty)
        #expect(try await journal.allRecords().map(\.id) == [receipt.recordID])
    }

    @Test("A tidy stopped in the middle leaves an intent nobody finalised")
    func interruptedTidyIsStillOnRecord() async throws {
        let journal = JournalSpy()
        let mover = MoverSpy(script: .init(isInterrupted: true))
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            mover: mover,
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        await #expect(throws: MoveInterrupted.self) {
            _ = try await coordinator.execute(plan: plan, folder: folder)
        }

        // The files have moved and no record says where. The intent is the only
        // thing left that knows a tidy was under way, so it has to survive.
        let unfinished = try await coordinator.unfinishedTidies()
        #expect(unfinished.count == 1)
        #expect(unfinished.first?.sourceFolderID == folder.id)
        #expect(unfinished.first?.sourceFolderName == "Downloads")
        #expect(unfinished.first?.plannedMoves == [
            PlannedMove(
                sourceRelativePath: "photo.png",
                destinationRelativePath: "Images/photo.png"
            )
        ])
        #expect(try await journal.allRecords().isEmpty)
    }

    @Test("An unfinalised intent is still there on the next launch")
    func unfinalisedIntentOutlivesTheCoordinator() async throws {
        let journal = JournalSpy()
        let mover = MoverSpy(script: .init(isInterrupted: true))
        let folder = TestFixture.folder()

        let interrupted = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            mover: mover,
            journal: journal
        )
        let plan = try await interrupted.preview(folder: folder, rules: RuleSet())
        await #expect(throws: MoveInterrupted.self) {
            _ = try await interrupted.execute(plan: plan, folder: folder)
        }

        // A fresh coordinator over the same journal — which is what a relaunch
        // amounts to — still finds it.
        let relaunched = makeCoordinator(journal: journal)
        #expect(try await relaunched.unfinishedTidies().count == 1)
    }

    @Test("A tidy that cannot be written down first does not move anything")
    func refusesToMoveWhatItCannotWriteDown() async throws {
        let journal = JournalSpy()
        journal.failsBeginIntent = true
        let mover = MoverSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            mover: mover,
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        await #expect(throws: JournalFailure.self) {
            _ = try await coordinator.execute(plan: plan, folder: folder)
        }

        // Nothing has moved yet, so refusing costs only the tidy. Going on would
        // manufacture the very state the intent exists to prevent.
        #expect(mover.requests.isEmpty)
    }

    @Test("A failed record leaves the intent standing, so the loss is visible")
    func failedRecordLeavesTheIntent() async throws {
        let journal = JournalSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        journal.failsAppend = true
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(!receipt.isRecorded)
        #expect(try await coordinator.unfinishedTidies().count == 1)
        // Tried twice, not once and not for ever.
        #expect(journal.appendAttempts == 2)
    }

    @Test("A record the journal refuses once is written on the second try")
    func recordRetriedOnce() async throws {
        let journal = JournalSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        journal.appendFailuresLeft = 1
        let started = ContinuousClock.now
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(receipt.isRecorded)
        // Not at once: what got in the way is given a moment to pass.
        #expect(ContinuousClock.now - started >= .milliseconds(100))
        #expect(journal.appendAttempts == 2)
        #expect(try await journal.allRecords().map(\.id) == [receipt.recordID])
        #expect(try await coordinator.unfinishedTidies().isEmpty)
    }
}

@Suite("TidyCoordinator — an undo the journal cannot write down")
struct UndoJournalFailureTests {
    @Test("Files put back are reported as put back, even when the journal will not take it")
    func undoUnrecorded() async throws {
        let journal = JournalSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        journal.failsReplace = true
        let undo = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(undo.restoredCount == 1)
        #expect(undo.state == .fullyUndone)
        #expect(!undo.isRecorded)
        #expect(journal.replaceAttempts == 2)
    }

    @Test("An undo the journal refuses once is written on the second try")
    func undoRetriedOnce() async throws {
        let journal = JournalSpy()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        journal.replaceFailuresLeft = 1
        let undo = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(undo.isRecorded)
        let record = try #require(try await journal.allRecords().first)
        #expect(record.undoState == .fullyUndone)
        #expect(!record.isUndoable)
    }
}

@Suite("TidyCoordinator — holding the process open")
struct WorkInFlightTests {
    @Test("A tidy in flight is reported, and waiting on it returns once it is done")
    func reportsAndWaitsForWorkInFlight() async throws {
        let mover = MoverSpy(script: .init(delay: .milliseconds(120)))
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            mover: mover
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        #expect(await coordinator.isWorkInFlight == false)

        let running = Task { try await coordinator.execute(plan: plan, folder: folder) }
        #expect(await eventually { await coordinator.isWorkInFlight })

        await coordinator.waitUntilWorkCompletes()

        // Waiting has to outlast the journal write, not just the move: the gap
        // between them is exactly what quitting must not fall into.
        #expect(await coordinator.isWorkInFlight == false)
        let receipt = try await running.value
        #expect(receipt.isRecorded)
    }

    @Test("A tidy that starts while the journal is being read for unfinished ones is not one of them")
    func tidyStartedDuringTheReadIsRunning() async throws {
        let journal = JournalSpy()
        let reading = TestHold()
        journal.intentsReadHold = reading
        let moving = TestHold()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            mover: MoverSpy(script: .init(hold: moving)),
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        let asking = Task { try await coordinator.unfinishedTidies() }
        await reading.untilReached()
        let tidying = Task { try await coordinator.execute(plan: plan, folder: folder) }
        await moving.untilReached()
        reading.release()

        // Its intent is in what the read found, and it is running, not stopped.
        #expect(try await asking.value.isEmpty)
        moving.release()
        _ = try await tidying.value
    }

    @Test("A preview is not work worth holding the process open for")
    func previewIsNotCountedAsWorkInFlight() async throws {
        let coordinator = makeCoordinator(scanner: ScannerStub(candidates: onePNG))
        let folder = TestFixture.folder()

        _ = try await coordinator.preview(folder: folder, rules: RuleSet())

        // Nothing has moved, so there is nothing a quit could strand.
        #expect(await coordinator.isWorkInFlight == false)
    }

    @Test("Waiting on an idle coordinator returns at once")
    func waitingOnAnIdleCoordinatorReturns() async {
        let coordinator = makeCoordinator()

        await coordinator.waitUntilWorkCompletes()

        #expect(await coordinator.isWorkInFlight == false)
    }
}

@Suite("TidyCoordinator — a queued caller that gives up")
struct QueuedCancellationTests {
    @Test("A queued tidy that is cancelled stops instead of running late")
    func cancelledQueuedTidyNeverRuns() async throws {
        let mover = MoverSpy(script: .init(delay: .seconds(1)))
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            mover: mover
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        // Holds the folder for a second, so the second call is genuinely queued.
        let holder = Task { try await coordinator.execute(plan: plan, folder: folder) }
        #expect(await eventually { mover.requests.count == 1 })

        let queued = Task { try await coordinator.execute(plan: plan, folder: folder) }
        queued.cancel()

        let started = ContinuousClock.now
        await #expect(throws: CancellationError.self) { _ = try await queued.value }
        let waited = ContinuousClock.now - started

        // Promptly: it did not sit out the second the holder is still spending.
        #expect(waited < .milliseconds(500))
        // And without running: the holder's move is the only one there is.
        #expect(mover.requests.count == 1)

        _ = try await holder.value
        #expect(mover.requests.count == 1)
    }

    @Test("A caller that gives up hands its turn to whoever is behind it")
    func abandonedTurnReachesTheNextCaller() async throws {
        let mover = MoverSpy(script: .init(delay: .milliseconds(150)))
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: onePNG),
            mover: mover
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        let holder = Task { try await coordinator.execute(plan: plan, folder: folder) }
        #expect(await eventually { mover.requests.count == 1 })

        let abandoned = Task { try await coordinator.execute(plan: plan, folder: folder) }
        let patient = Task { try await coordinator.execute(plan: plan, folder: folder) }
        abandoned.cancel()

        await #expect(throws: CancellationError.self) { _ = try await abandoned.value }
        _ = try await holder.value

        // The waiter behind the one that gave up must still be woken, or it
        // sleeps for the rest of the process against a folder nobody holds.
        _ = try await patient.value
        #expect(mover.requests.count == 2)
    }
}
