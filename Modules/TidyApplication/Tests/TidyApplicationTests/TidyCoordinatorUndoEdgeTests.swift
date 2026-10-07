import Foundation
import Testing
import TidyApplication
import TidyDomain

private func makeCoordinator(
    scanner: any FolderScanning = ScannerStub(),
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

private func twoImages() -> ScannerStub {
    ScannerStub(candidates: [
        TestFixture.file("a.png", type: TestFixture.png),
        TestFixture.file("b.png", type: TestFixture.png)
    ])
}

/// Tidies the scanner's files into `folder`, writing the record to `journal`.
private func tidy(
    _ folder: FolderReference,
    scanner: ScannerStub = twoImages(),
    mover: MoverSpy = MoverSpy(),
    journal: JournalSpy
) async throws -> TidyReceipt {
    let coordinator = makeCoordinator(scanner: scanner, mover: mover, journal: journal)
    let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
    return try await coordinator.execute(plan: plan, folder: folder)
}

private func record(in folder: FolderReference) -> TidyRecord {
    TidyRecord(
        performedAt: TestFixture.now,
        sourceFolderID: folder.id,
        destinationFolderID: folder.id,
        sourceFolderName: folder.displayName,
        entries: [
            TidyRecordEntry(
                sourceRelativePath: "a.png",
                destinationRelativePath: "Images/a.png",
                strategy: .move
            )
        ],
        createdDirectories: ["Images"],
        appVersion: "1.0"
    )
}

@Suite("TidyCoordinator — undoing more than once")
struct RepeatedUndoTests {
    @Test("Undoing a tidy a second time moves nothing")
    func secondUndoMovesNothing() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let receipt = try await tidy(folder, journal: journal)
        let mover = MoverSpy()
        let coordinator = makeCoordinator(mover: mover, journal: journal)

        let first = try await coordinator.undo(recordID: receipt.recordID, folder: folder)
        let second = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(first.restoredCount == 2)
        #expect(second.restoredCount == 0)
        #expect(second.failures.isEmpty)
        #expect(second.state == .fullyUndone)
        // Asked again, the files are already home; moving them "back" again
        // would only fail, file by file, against their own places.
        #expect(mover.requests.last?.operations.isEmpty == true)
    }

    @Test("Undo never writes over whatever now stands in a file's old place")
    func undoSkipsRatherThanReplaces() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let receipt = try await tidy(folder, journal: journal)
        let mover = MoverSpy()

        _ = try await makeCoordinator(mover: mover, journal: journal)
            .undo(recordID: receipt.recordID, folder: folder)

        // A new file of the same name may have arrived since. Keeping both
        // would restore a folder that never existed; replacing would lose it.
        let operations = try #require(mover.requests.first).operations
        #expect(operations.count == 2)
        #expect(operations.allSatisfy { $0.resolution == .skip })
    }

    @Test("Retrying a partial undo attempts only the files still out")
    func retryAttemptsOnlyWhatIsLeft() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let receipt = try await tidy(folder, journal: journal)

        let partial = try await makeCoordinator(
            mover: MoverSpy(script: .init(failingSources: ["Images/a.png"])),
            journal: journal
        ).undo(recordID: receipt.recordID, folder: folder)
        #expect(partial.state == .partiallyUndone)

        let mover = MoverSpy()
        let retry = try await makeCoordinator(mover: mover, journal: journal)
            .undo(recordID: receipt.recordID, folder: folder)

        #expect(mover.requests.map { $0.operations.map(\.sourceRelativePath) } == [["Images/a.png"]])
        #expect(retry.restoredCount == 1)
        #expect(retry.state == .fullyUndone)
        #expect(try await journal.allRecords().first?.isUndoable == false)
    }

    @Test("A file an undo can never take back is not tried again, and the tidy stops offering an undo")
    func finalFailureSettles() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let receipt = try await tidy(folder, journal: journal)

        let first = try await makeCoordinator(
            mover: MoverSpy(script: .init(finalSources: ["Images/a.png"])),
            journal: journal
        ).undo(recordID: receipt.recordID, folder: folder)

        // Said, once, with the rest put back.
        #expect(first.restoredCount == 1)
        #expect(first.failures.map(\.reason) == ["scripted final failure"])
        #expect(first.state == .partiallyUndone)
        let stored = try #require(try await journal.allRecords().first)
        #expect(!stored.isUndoable)
        #expect(stored.entries.first { $0.sourceRelativePath == "a.png" }?.isLeft == true)

        let mover = MoverSpy()
        let again = try await makeCoordinator(mover: mover, journal: journal)
            .undo(recordID: receipt.recordID, folder: folder)

        #expect(mover.requests.last?.operations.isEmpty == true)
        #expect(again.failures.isEmpty)
    }

    @Test("A failure that may pass is tried again, as before")
    func passingFailureIsRetried() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let receipt = try await tidy(folder, journal: journal)

        _ = try await makeCoordinator(
            mover: MoverSpy(script: .init(failingSources: ["Images/a.png"])),
            journal: journal
        ).undo(recordID: receipt.recordID, folder: folder)

        let stored = try #require(try await journal.allRecords().first)
        #expect(stored.isUndoable)
        #expect(stored.entries.allSatisfy { !$0.isLeft })
    }

    @Test("An undo asks the mover to move files back as an undo")
    func undoSaysItIsAnUndo() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let tidyMover = MoverSpy()
        let receipt = try await tidy(folder, mover: tidyMover, journal: journal)
        let mover = MoverSpy()

        _ = try await makeCoordinator(mover: mover, journal: journal).undo(recordID: receipt.recordID, folder: folder)

        #expect(tidyMover.requests.map(\.isUndo) == [false])
        #expect(mover.requests.map(\.isUndo) == [true])
    }

    @Test("A replaced file waits until the file that took its place has gone back")
    func replacedFileWaitsForItsPlace() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let trashed = URL(fileURLWithPath: "/Users/tester/.Trash/photo.png")
        let receipt = try await tidy(
            folder,
            scanner: ScannerStub(candidates: [TestFixture.file("photo.png", type: TestFixture.png)]),
            mover: MoverSpy(script: .init(replacedItems: ["Images/photo.png": trashed])),
            journal: journal
        )

        let stuck = MoverSpy(script: .init(failingSources: ["Images/photo.png"]))
        let blocked = try await makeCoordinator(mover: stuck, journal: journal)
            .undo(recordID: receipt.recordID, folder: folder)

        // Its place is still taken by the file that replaced it, so bringing
        // it out of the Trash now would have nowhere to go.
        #expect(stuck.restoredReplaced.isEmpty)
        #expect(blocked.restoredCount == 0)
        #expect(blocked.state == .notUndone)

        let mover = MoverSpy()
        let retry = try await makeCoordinator(mover: mover, journal: journal)
            .undo(recordID: receipt.recordID, folder: folder)

        #expect(mover.restoredReplaced.map(\.trashedPath) == [trashed.path])
        #expect(retry.restoredCount == 2)
        #expect(retry.state == .fullyUndone)
    }

    @Test("A replaced file that failed to come back is tried again, without moving the other twice")
    func replacedFileIsRetriedAlone() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let trashed = URL(fileURLWithPath: "/Users/tester/.Trash/photo.png")
        let receipt = try await tidy(
            folder,
            scanner: ScannerStub(candidates: [TestFixture.file("photo.png", type: TestFixture.png)]),
            mover: MoverSpy(script: .init(replacedItems: ["Images/photo.png": trashed])),
            journal: journal
        )
        _ = try await makeCoordinator(
            mover: MoverSpy(script: .init(unrestorableTrashedPaths: [trashed.path])),
            journal: journal
        ).undo(recordID: receipt.recordID, folder: folder)

        let mover = MoverSpy()
        let retry = try await makeCoordinator(mover: mover, journal: journal)
            .undo(recordID: receipt.recordID, folder: folder)

        #expect(mover.requests.last?.operations.isEmpty == true)
        #expect(mover.restoredReplaced.map(\.relativePath) == ["Images/photo.png"])
        #expect(retry.restoredCount == 1)
        #expect(retry.state == .fullyUndone)
    }

    @Test("A folder that is not the tidy's own cannot undo it")
    func undoRefusesAForeignFolder() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let receipt = try await tidy(folder, journal: journal)
        let mover = MoverSpy()
        let coordinator = makeCoordinator(mover: mover, journal: journal)

        await #expect(throws: TidyError.undoFolderUnavailable(folder.id)) {
            _ = try await coordinator.undo(
                recordID: receipt.recordID,
                folder: TestFixture.folder("/Users/tester/Desktop")
            )
        }
        #expect(mover.requests.isEmpty)
        #expect(try await journal.allRecords().first?.undoState == .notUndone)
    }

    @Test("A tidy that stayed in one folder ignores a second folder handed to its undo")
    func sameFolderUndoIgnoresASecondFolder() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder("/Users/tester/Downloads")
        let receipt = try await tidy(folder, journal: journal)
        let mover = MoverSpy()

        let undo = try await makeCoordinator(mover: mover, journal: journal).undo(
            recordID: receipt.recordID,
            folder: folder,
            destination: TestFixture.folder("/Users/tester/Elsewhere")
        )

        #expect(undo.state == .fullyUndone)
        let request = try #require(mover.requests.first)
        #expect(request.sourceRoot.path == "/Users/tester/Downloads")
        #expect(request.destinationRoot.path == "/Users/tester/Downloads")
    }

    @Test("A refused grant leaves the tidy exactly as undoable as it was")
    func refusedGrantLeavesTheRecordAlone() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let receipt = try await tidy(folder, journal: journal)
        let mover = MoverSpy()
        let access = ScriptedAccess(failure: FolderAccessError.accessLost(folder.id))

        await #expect(throws: FolderAccessError.accessLost(folder.id)) {
            _ = try await makeCoordinator(mover: mover, journal: journal, access: access)
                .undo(recordID: receipt.recordID, folder: folder)
        }

        #expect(mover.requests.isEmpty)
        let record = try #require(try await journal.allRecords().first)
        #expect(record.undoState == .notUndone)
        #expect(record.isUndoable)
    }
}

@Suite("TidyCoordinator — an undo that had to wait", .timeLimit(.minutes(1)))
struct QueuedUndoTests {
    @Test("An undo queued behind another undo of the same tidy restores nothing twice")
    func queuedUndoReadsTheRecordAgain() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let receipt = try await tidy(folder, journal: journal)
        let hold = TestHold()
        let mover = MoverSpy(script: .init(hold: hold))
        let coordinator = makeCoordinator(mover: mover, journal: journal)

        let first = Task { try await coordinator.undo(recordID: receipt.recordID, folder: folder) }
        await hold.untilReached()
        let readsSoFar = journal.readCount
        let second = Task { try await coordinator.undo(recordID: receipt.recordID, folder: folder) }
        // The second has read the record as it stood before the first finished.
        #expect(await eventually { journal.readCount > readsSoFar })
        hold.release()

        #expect(try await first.value.restoredCount == 2)
        let late = try await second.value
        #expect(late.restoredCount == 0)
        #expect(late.state == .fullyUndone)
        #expect(mover.requests.last?.operations.isEmpty == true)
    }

    @Test("A tidy whose record was cleared while its undo waited is reported as not found")
    func recordClearedWhileQueued() async throws {
        let folder = TestFixture.folder()
        let recorded = record(in: folder)
        let journal = JournalSpy(records: [recorded])
        let hold = TestHold()
        let scanner = ScriptableScanner()
        scanner.hold = hold
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, journal: journal)

        // A preview holds the folder, so the undo has to queue for it.
        let previewing = Task { try await coordinator.preview(folder: folder, rules: RuleSet()) }
        await hold.untilReached()
        let undoing = Task { try await coordinator.undo(recordID: recorded.id, folder: folder) }
        #expect(await eventually { journal.readCount >= 1 })

        try await coordinator.clearHistory()
        hold.release()
        _ = try await previewing.value

        await #expect(throws: TidyError.recordNotFound(recorded.id)) {
            _ = try await undoing.value
        }
        #expect(mover.requests.isEmpty)
    }
}

@Suite("TidyCoordinator — waiting for more than one folder", .timeLimit(.minutes(1)))
struct MultiFolderQueueTests {
    private func folder(_ suffix: String, _ path: String) throws -> FolderReference {
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000\(suffix)"))
        return FolderReference(id: FolderID(rawValue: id), url: URL(fileURLWithPath: path))
    }

    @Test("A caller that gives up waiting for its second folder lets go of the first")
    func abandonedAcquisitionReleasesWhatItHeld() async throws {
        // Folders are taken in the order of their ids, so a tidy of the first
        // into the second holds the first while it waits for the second.
        let first = try folder("1", "/Users/tester/Downloads")
        let second = try folder("2", "/Users/tester/Sorted")
        let hold = TestHold()
        let scanner = ScriptableScanner()
        scanner.hold = hold
        let coordinator = makeCoordinator(scanner: scanner)

        let holdingSecond = Task { try await coordinator.preview(folder: second, rules: RuleSet()) }
        await hold.untilReached()

        let tidying = Task {
            try await coordinator.execute(plan: TidyPlan(), folder: first, destination: second)
        }
        // A preview is not work in flight, so this turns true only once the
        // tidy has started — and it takes the first folder in the same breath.
        #expect(await eventually { await coordinator.isWorkInFlight })
        tidying.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tidying.value }

        let reachedFirst = TestFlag()
        let previewingFirst = Task {
            _ = try await coordinator.preview(folder: first, rules: RuleSet())
            reachedFirst.set()
        }
        // Still waiting on the second folder would be harmless; still holding
        // the first would lock it for the rest of the process.
        #expect(await eventually { reachedFirst.isSet })

        hold.release()
        _ = try await holdingSecond.value
        try await previewingFirst.value
        #expect(await coordinator.isWorkInFlight == false)
    }

    @Test("Everyone waiting for the work to finish is let go when it does")
    func everyWaiterIsReleased() async throws {
        let hold = TestHold()
        let coordinator = makeCoordinator(
            scanner: ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)]),
            mover: MoverSpy(script: .init(hold: hold))
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        let tidying = Task { try await coordinator.execute(plan: plan, folder: folder) }
        await hold.untilReached()
        let waiters = (0 ..< 2).map { _ in
            Task { await coordinator.waitUntilWorkCompletes() }
        }
        #expect(await coordinator.isWorkInFlight)

        hold.release()
        for waiter in waiters { await waiter.value }

        #expect(await coordinator.isWorkInFlight == false)
        #expect(try await tidying.value.isRecorded)
    }
}

@Suite("TidyCoordinator — a replaced file the Trash no longer holds")
struct GoneFromTheTrashTests {
    @Test("A replaced file emptied out of the Trash settles the tidy, and says so once")
    func goneSettles() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let trashed = URL(fileURLWithPath: "/Users/tester/.Trash/photo.png")
        let receipt = try await tidy(
            folder,
            scanner: ScannerStub(candidates: [TestFixture.file("photo.png", type: TestFixture.png)]),
            mover: MoverSpy(script: .init(replacedItems: ["Images/photo.png": trashed])),
            journal: journal
        )

        let undo = try await makeCoordinator(
            mover: MoverSpy(script: .init(goneTrashedPaths: [trashed.path])),
            journal: journal
        ).undo(recordID: receipt.recordID, folder: folder)

        // Said: the person needs to know it is not coming back.
        #expect(undo.failures.count == 1)
        // And settled: nothing is left that another undo could do.
        let record = try #require(try await journal.allRecords().first)
        #expect(!record.isUndoable)
        #expect(record.undoState == .fullyUndone)
    }

    @Test("A replaced file the sandbox would not let out is still offered for another try")
    func blockedStaysOpen() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let trashed = URL(fileURLWithPath: "/Users/tester/.Trash/photo.png")
        let receipt = try await tidy(
            folder,
            scanner: ScannerStub(candidates: [TestFixture.file("photo.png", type: TestFixture.png)]),
            mover: MoverSpy(script: .init(replacedItems: ["Images/photo.png": trashed])),
            journal: journal
        )

        _ = try await makeCoordinator(
            mover: MoverSpy(script: .init(unrestorableTrashedPaths: [trashed.path])),
            journal: journal
        ).undo(recordID: receipt.recordID, folder: folder)

        #expect(try #require(try await journal.allRecords().first).isUndoable)
    }
}

@Suite("TidyCoordinator — what a tidy records about the files it filed")
struct FiledFileRecordTests {
    @Test("Each move's record carries the file as it landed, and undo asks for that file back")
    func recordCarriesFiledFile() async throws {
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let filed = FiledFile(identity: "vol:42", fingerprint: nil)
        let mover = MoverSpy(script: .init(filed: ["Images/a.png": filed]))
        let receipt = try await tidy(folder, mover: mover, journal: journal)

        let record = try #require(try await journal.allRecords().first { $0.id == receipt.recordID })
        #expect(record.entries.first { $0.sourceRelativePath == "a.png" }?.filed == filed)

        let undoMover = MoverSpy()
        _ = try await makeCoordinator(mover: undoMover, journal: journal).undo(recordID: receipt.recordID, folder: folder)
        let back = try #require(undoMover.requests.last?.operations.first { $0.sourceRelativePath == "Images/a.png" })
        #expect(back.expectedAtSource == filed)
    }
}

@Suite("TidyCoordinator — a tidy that is running is not an interrupted one")
struct RunningTidyTests {
    @Test("While a tidy runs, its intent is not listed as unfinished; once it ends badly, it is")
    func runningIsNotUnfinished() async throws {
        let journal = JournalSpy()
        let hold = TestHold()
        let coordinator = makeCoordinator(
            scanner: twoImages(),
            mover: MoverSpy(script: .init(isInterrupted: true, hold: hold)),
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        let running = Task { try await coordinator.execute(plan: plan, folder: folder) }
        await hold.untilReached()

        #expect(try await journal.unfinalisedIntents().count == 1)
        #expect(try await coordinator.unfinishedTidies().isEmpty)

        hold.release()
        _ = try? await running.value
        #expect(try await coordinator.unfinishedTidies().count == 1)
    }
}
