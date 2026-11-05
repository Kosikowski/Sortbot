import Foundation
import Testing
import TidyApplication
import TidyDomain

@Suite("TidyCoordinator")
struct TidyCoordinatorTests {
    private func makeCoordinator(
        scanner: ScannerStub = ScannerStub(),
        mover: MoverSpy = MoverSpy(),
        journal: JournalSpy = JournalSpy(),
        access: AccessSpy = AccessSpy(),
        materializer: MaterializerStub? = nil
    ) -> TidyCoordinator {
        TidyCoordinator(
            scanner: scanner,
            mover: mover,
            journal: journal,
            access: access,
            materializer: materializer,
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
    }

    // MARK: Preview

    @Test("Preview turns a scan into a plan without moving anything")
    func previewProducesPlan() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png),
            TestFixture.file("invoice.pdf", type: TestFixture.pdf)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)

        let plan = try await coordinator.preview(folder: TestFixture.folder(), rules: RuleSet())

        #expect(plan.movingCount == 2)
        #expect(plan.groups.map(\.title) == ["Images", "PDFs"])
        #expect(mover.requests.isEmpty)
    }

    @Test("Preview refuses protected folders before scanning")
    func previewRefusesProtectedFolder() async throws {
        let scanner = ScannerStub()
        let coordinator = makeCoordinator(scanner: scanner)

        await #expect(throws: TidyError.folderRefused(.homeRoot)) {
            try await coordinator.preview(
                folder: TestFixture.folder("/Users/tester"),
                rules: RuleSet()
            )
        }
        #expect(scanner.requests.isEmpty)
    }

    @Test("A folder on a read-only drive is refused before anything is read")
    func previewRefusesReadOnlyDrive() async throws {
        let scanner = ScannerStub()
        scanner.readOnlyPaths = ["/Volumes/Installer/Stuff"]
        let coordinator = makeCoordinator(scanner: scanner)

        await #expect(throws: TidyError.folderRefused(.readOnlyVolume)) {
            try await coordinator.preview(
                folder: TestFixture.folder("/Volumes/Installer/Stuff"),
                rules: RuleSet()
            )
        }
        #expect(scanner.requests.isEmpty)
    }

    @Test("Preview scans the source and inventories the destination")
    func previewPassesRoots() async throws {
        let scanner = ScannerStub()
        let coordinator = makeCoordinator(scanner: scanner)
        let source = TestFixture.folder("/Users/tester/Downloads")
        let destination = TestFixture.folder("/Users/tester/Sorted")

        _ = try await coordinator.preview(
            folder: source,
            destination: destination,
            rules: RuleSet()
        )

        // The scan reads the source; the destination is only ever inventoried,
        // and only once the files are classified — a dated rule's folder
        // depends on the files themselves, so a scan could not know it.
        #expect(scanner.requests.first?.sourceRoot == source.url)
        #expect(scanner.inventoryRequests.first?.root == destination.url)
    }

    // MARK: Execute

    @Test("Execute performs exactly the previewed operations")
    func executePerformsPlannedOperations() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(mover.requests.count == 1)
        #expect(
            mover.requests[0].operations.map(\.destinationRelativePath) == ["Images/photo.png"]
        )
        #expect(receipt.movedCount == 1)
        #expect(receipt.folderCount == 1)
        #expect(!receipt.hasFailures)
    }

    @Test("Deselected entries are never handed to the mover")
    func executeHonoursSelection() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png),
            TestFixture.file("b.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()

        var plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        plan.setSelected(false, entryID: "a.png")
        _ = try await coordinator.execute(plan: plan, folder: folder)

        #expect(mover.requests[0].operations.map(\.sourceRelativePath) == ["b.png"])
    }

    @Test("A failed move is reported and does not stop the others")
    func executeReportsFailures() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png),
            TestFixture.file("b.png", type: TestFixture.png)
        ])
        let mover = MoverSpy(script: .init(failingSources: ["a.png"]))
        let journal = JournalSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, journal: journal)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(receipt.movedCount == 1)
        #expect(receipt.failures.map(\.operation.sourceRelativePath) == ["a.png"])

        // Only the files that actually moved are journalled — undo must never
        // try to restore something that never left.
        let record = try #require(try await journal.allRecords().first)
        #expect(record.entries.map(\.sourceRelativePath) == ["b.png"])
    }

    @Test("Execute journals the tidy with relative paths and the created folders")
    func executeWritesJournal() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let journal = JournalSpy()
        let coordinator = makeCoordinator(scanner: scanner, journal: journal)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        let record = try #require(try await journal.allRecords().first)
        #expect(record.id == receipt.recordID)
        #expect(record.sourceFolderID == folder.id)
        #expect(record.sourceFolderName == "Downloads")
        #expect(record.appVersion == "1.0")
        #expect(record.performedAt == TestFixture.now)
        #expect(record.entries.map(\.destinationRelativePath) == ["Images/photo.png"])
        #expect(record.createdDirectories == ["Images"])
    }

    @Test("An empty plan still completes cleanly")
    func executeEmptyPlan() async throws {
        let coordinator = makeCoordinator()
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(receipt.movedCount == 0)
        #expect(!receipt.hasFailures)
    }

    // MARK: Emptied folders

    @Test("Folders the tidy emptied are cleaned up when the option is on")
    func removesEmptiedSourceFolders() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("old/a.png", type: TestFixture.png),
            TestFixture.file("old/nested/b.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()
        let options = TidyOptions(includesSubfolders: true, removesEmptiedFolders: true)

        let plan = try await coordinator.preview(
            folder: folder,
            rules: RuleSet(),
            options: options
        )
        _ = try await coordinator.execute(plan: plan, folder: folder, options: options)

        // Deepest first, so a parent is considered only once its children are gone.
        #expect(mover.removedDirectories == [["old/nested", "old"]])
    }

    @Test("Nothing is removed when the cleanup option is off")
    func leavesFoldersWhenOptionOff() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("old/a.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()
        let options = TidyOptions(includesSubfolders: true)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        _ = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(mover.removedDirectories.isEmpty)
    }

    @Test("Top-level files leave no folder to clean up")
    func noCleanupForTopLevelFiles() async throws {
        let scanner = ScannerStub(candidates: [TestFixture.file("a.png", type: TestFixture.png)])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()
        let options = TidyOptions(removesEmptiedFolders: true)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        _ = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(mover.removedDirectories.isEmpty)
    }

    // MARK: Cloud files

    @Test("Files are downloaded before being moved when the user asked for that")
    func downloadsBeforeMoving() async throws {
        let scanner = ScannerStub(candidates: [
            FileCandidate(
                relativePath: "cloud.png",
                type: TestFixture.png,
                createdAt: TestFixture.now,
                cloudStatus: .dataless
            )
        ])
        let mover = MoverSpy()
        let materializer = MaterializerStub()
        let coordinator = makeCoordinator(
            scanner: scanner,
            mover: mover,
            materializer: materializer
        )
        let folder = TestFixture.folder()
        let options = TidyOptions(datalessPolicy: .download)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        let receipt = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(materializer.requests == [["cloud.png"]])
        #expect(receipt.movedCount == 1)
    }

    @Test("A file that never downloads is not moved as a placeholder")
    func doesNotMoveUndownloadedPlaceholders() async throws {
        let scanner = ScannerStub(candidates: [
            FileCandidate(
                relativePath: "cloud.png",
                type: TestFixture.png,
                createdAt: TestFixture.now,
                cloudStatus: .dataless
            ),
            TestFixture.file("local.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(
            scanner: scanner,
            mover: mover,
            materializer: MaterializerStub(succeeding: [])
        )
        let folder = TestFixture.folder()
        let options = TidyOptions(datalessPolicy: .download)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        let receipt = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(mover.requests[0].operations.map(\.sourceRelativePath) == ["local.png"])
        #expect(receipt.movedCount == 1)
    }

    @Test("Nothing is downloaded when the policy is to skip cloud files")
    func skipPolicyDoesNotDownload() async throws {
        let scanner = ScannerStub(candidates: [
            FileCandidate(
                relativePath: "cloud.png",
                type: TestFixture.png,
                createdAt: TestFixture.now,
                cloudStatus: .dataless
            )
        ])
        let materializer = MaterializerStub()
        let coordinator = makeCoordinator(scanner: scanner, materializer: materializer)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        _ = try await coordinator.execute(plan: plan, folder: folder)

        #expect(materializer.requests.isEmpty)
    }

    // MARK: Undo

    @Test("Undo restores files to their original locations")
    func undoRestoresFiles() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let journal = JournalSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, journal: journal)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        let undo = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        let undoRequest = try #require(mover.requests.last)
        #expect(undoRequest.operations.map(\.sourceRelativePath) == ["Images/photo.png"])
        #expect(undoRequest.operations.map(\.destinationRelativePath) == ["photo.png"])
        #expect(undo.restoredCount == 1)
        #expect(undo.state == .fullyUndone)
    }

    @Test("A fully undone tidy removes the folders it created")
    func undoRemovesCreatedDirectories() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        _ = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(mover.removedDirectories == [["Images"]])
    }

    @Test("A partial undo leaves the record undoable")
    func partialUndo() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png),
            TestFixture.file("b.png", type: TestFixture.png)
        ])
        let journal = JournalSpy()
        let coordinator = makeCoordinator(
            scanner: scanner,
            mover: MoverSpy(),
            journal: journal
        )
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        // The second undo attempt fails for one of the two files.
        let failingCoordinator = TidyCoordinator(
            scanner: scanner,
            mover: MoverSpy(script: .init(failingSources: ["Images/a.png"])),
            journal: journal,
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
        let undo = try await failingCoordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(undo.state == .partiallyUndone)
        #expect(undo.restoredCount == 1)
        #expect(undo.failures.count == 1)

        let record = try #require(try await journal.allRecords().first)
        #expect(record.isUndoable)
    }

    /// `rmdir` refuses a folder a file is still in, so a folder the undo did
    /// empty is not kept for the sake of one that failed.
    @Test("A partial undo still clears away the folders it emptied")
    func partialUndoStillRemovesEmptiedFolders() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png),
            TestFixture.file("b.pdf", type: TestFixture.pdf)
        ])
        let journal = JournalSpy()
        let folder = TestFixture.folder()
        let tidying = makeCoordinator(scanner: scanner, journal: journal)
        let plan = try await tidying.preview(folder: folder, rules: RuleSet())
        let receipt = try await tidying.execute(plan: plan, folder: folder)

        let mover = MoverSpy(script: .init(failingSources: ["Images/a.png"]))
        let undo = try await makeCoordinator(scanner: scanner, mover: mover, journal: journal)
            .undo(recordID: receipt.recordID, folder: folder)

        #expect(undo.state == .partiallyUndone)
        #expect(mover.removedDirectories.map(Set.init) == [["Images", "PDFs"]])
    }

    @Test("Undo runs the tidy backwards, last move first")
    func undoRunsBackwards() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png),
            TestFixture.file("b.pdf", type: TestFixture.pdf)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        _ = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        let tidied = try #require(mover.requests.first).operations.map(\.sourceRelativePath)
        let undone = try #require(mover.requests.last).operations.map(\.destinationRelativePath)
        #expect(undone == tidied.reversed())
    }

    @Test("A file a tidy replaced is recorded, and undo brings it back")
    func undoRestoresReplacedFile() async throws {
        let scanner = ScannerStub(
            candidates: [TestFixture.file("photo.png", type: TestFixture.png)]
        )
        let trashed = URL(fileURLWithPath: "/Users/tester/.Trash/photo.png")
        let mover = MoverSpy(script: .init(replacedItems: ["Images/photo.png": trashed]))
        let journal = JournalSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, journal: journal)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        let recorded = try #require(try await journal.allRecords().first)
        #expect(recorded.entries.first?.replaced?.trashedPath == trashed.path)

        let undo = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(mover.restoredReplaced.map(\.trashedPath) == [trashed.path])
        #expect(mover.restoredReplaced.map(\.relativePath) == ["Images/photo.png"])
        #expect(undo.restoredCount == 2)
        #expect(undo.state == .fullyUndone)
    }

    @Test("A replaced file that cannot come back is reported, and the tidy stays undoable")
    func replacedFileThatCannotComeBack() async throws {
        let scanner = ScannerStub(
            candidates: [TestFixture.file("photo.png", type: TestFixture.png)]
        )
        let trashed = URL(fileURLWithPath: "/Users/tester/.Trash/photo.png")
        let mover = MoverSpy(
            script: .init(
                replacedItems: ["Images/photo.png": trashed],
                unrestorableTrashedPaths: [trashed.path]
            )
        )
        let journal = JournalSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, journal: journal)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        let undo = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(undo.state == .partiallyUndone)
        #expect(undo.failures.map(\.operation.sourceRelativePath) == ["Images/photo.png"])
        let record = try #require(try await journal.allRecords().first)
        #expect(record.isUndoable)
    }

    @Test("Undoing an unknown record is an explicit error")
    func undoUnknownRecord() async throws {
        let coordinator = makeCoordinator()
        let missing = UUID()

        await #expect(throws: TidyError.recordNotFound(missing)) {
            try await coordinator.undo(recordID: missing, folder: TestFixture.folder())
        }
    }

    // MARK: History

    @Test("History is newest first")
    func historyOrdering() async throws {
        let older = TidyRecord(
            performedAt: TestFixture.now.addingTimeInterval(-3_600),
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Old",
            entries: [],
            appVersion: "1.0"
        )
        let newer = TidyRecord(
            performedAt: TestFixture.now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "New",
            entries: [],
            appVersion: "1.0"
        )
        let coordinator = makeCoordinator(journal: JournalSpy(records: [older, newer]))

        #expect(try await coordinator.history().map(\.sourceFolderName) == ["New", "Old"])
    }

    @Test("Clearing history empties the journal")
    func clearHistory() async throws {
        let journal = JournalSpy(records: [
            TidyRecord(
                performedAt: TestFixture.now,
                sourceFolderID: FolderID(),
                destinationFolderID: FolderID(),
                sourceFolderName: "Downloads",
                entries: [],
                appVersion: "1.0"
            )
        ])
        let coordinator = makeCoordinator(journal: journal)

        try await coordinator.clearHistory()

        #expect(try await journal.allRecords().isEmpty)
    }

    // MARK: Sandbox scope discipline

    @Test("Every file operation runs inside exactly one folder-wide access scope")
    func accessIsScopedOncePerOperation() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png),
            TestFixture.file("b.png", type: TestFixture.png),
            TestFixture.file("c.png", type: TestFixture.png)
        ])
        let access = AccessSpy()
        let coordinator = makeCoordinator(scanner: scanner, access: access)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        _ = try await coordinator.execute(plan: plan, folder: folder)

        // One grant for the preview and one for the execution — never per file.
        #expect(access.totalGrants == 2)
        #expect(access.maximumConcurrent == 1)
        #expect(access.isBalanced)
    }
}

@Suite("TidyCoordinator — grants and serialisation")
struct TidyCoordinatorGrantTests {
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

    @Test("Moves target where the grant resolves, not the remembered path")
    func usesResolvedRootForDestination() async throws {
        // The folder was renamed since it was remembered: the bookmark resolves
        // to the new location, the stored path still names the old one.
        let folder = TestFixture.folder("/Users/tester/Downloads")
        let access = AccessSpy()
        access.resolvedURLs = [folder.id: URL(fileURLWithPath: "/Users/tester/Inbox")]
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, access: access)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        _ = try await coordinator.execute(plan: plan, folder: folder)

        let request = try #require(mover.requests.first)
        #expect(request.sourceRoot.path == "/Users/tester/Inbox")
        // The destination must follow the source, or every move aims outside
        // the open grant.
        #expect(request.destinationRoot.path == "/Users/tester/Inbox")
    }

    @Test("Emptied-folder cleanup runs against the resolved root")
    func cleanupUsesResolvedRoot() async throws {
        let folder = TestFixture.folder("/Users/tester/Downloads")
        let access = AccessSpy()
        access.resolvedURLs = [folder.id: URL(fileURLWithPath: "/Users/tester/Inbox")]
        let scanner = ScannerStub(candidates: [
            TestFixture.file("old/a.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, access: access)
        let options = TidyOptions(includesSubfolders: true, removesEmptiedFolders: true)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        _ = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(mover.removalRoots.map(\.path) == ["/Users/tester/Inbox"])
    }

    @Test("Undo removes the folders it created, inside the grant")
    func undoCleansUpInsideGrant() async throws {
        let folder = TestFixture.folder()
        let access = AccessSpy()
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(scanner: scanner, mover: mover, access: access)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        _ = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(mover.removedDirectories == [["Images"]])
        // Every access opened was balanced, including the one undo used.
        #expect(access.isBalanced)
    }

    @Test("A failed journal write reports an unrecorded tidy, not a failed one")
    func journalFailureDoesNotFakeAFailedTidy() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let journal = JournalSpy()
        journal.failsAppend = true
        let coordinator = makeCoordinator(scanner: scanner, journal: journal)
        let folder = TestFixture.folder()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        // The file really moved, so saying "the tidy failed" would be a lie.
        #expect(receipt.movedCount == 1)
        #expect(!receipt.isRecorded)
    }

    @Test("Two tidies of one folder do not interleave")
    func operationsOnAFolderSerialise() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png)
        ])
        let mover = MoverSpy(script: .init(delay: .milliseconds(60)))
        let coordinator = makeCoordinator(scanner: scanner, mover: mover)
        let folder = TestFixture.folder()
        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        async let first = coordinator.execute(plan: plan, folder: folder)
        async let second = coordinator.execute(plan: plan, folder: folder)
        _ = try await (first, second)

        // An actor alone would let these overlap across their awaits.
        #expect(mover.maximumConcurrentPerforms == 1)
    }
}

@Suite("TidyCoordinator — filing into another folder")
struct AlternateDestinationTests {
    private func makeCoordinator(
        scanner: ScannerStub,
        mover: MoverSpy = MoverSpy()
    ) -> TidyCoordinator {
        TidyCoordinator(
            scanner: scanner,
            mover: mover,
            journal: JournalSpy(),
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
    }

    @Test("A file already in a matching subfolder still moves when the destination is elsewhere")
    func alreadyInPlaceDoesNotApplyAcrossFolders() async throws {
        // "Images/a.png" under the source names a different folder from
        // "Images/" under the destination. Reading them as the same place left
        // the file behind while the rest of its category moved.
        let scanner = ScannerStub(candidates: [
            TestFixture.file("Images/a.png", type: TestFixture.png)
        ])
        let coordinator = makeCoordinator(scanner: scanner)
        let source = TestFixture.folder("/Users/tester/Downloads")
        let destination = TestFixture.folder("/Users/tester/Archive")

        let plan = try await coordinator.preview(
            folder: source,
            destination: destination,
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true)
        )

        #expect(plan.movingEntries.count == 1)
        #expect(plan.skipped.isEmpty)
    }

    @Test("The same file is left alone when the tidy files into its own folder")
    func alreadyInPlaceStillAppliesInPlace() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("Images/a.png", type: TestFixture.png)
        ])
        let coordinator = makeCoordinator(scanner: scanner)
        let folder = TestFixture.folder("/Users/tester/Downloads")

        let plan = try await coordinator.preview(
            folder: folder,
            rules: RuleSet(),
            options: TidyOptions(includesSubfolders: true)
        )

        #expect(plan.movingEntries.isEmpty)
        #expect(plan.skipped.map(\.reason) == [.alreadyInPlace])
    }

    @Test("A protected folder is refused as a destination, not only as a source")
    func protectedDestinationIsRefused() async {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png)
        ])
        let coordinator = makeCoordinator(scanner: scanner)

        await #expect(throws: TidyError.self) {
            _ = try await coordinator.preview(
                folder: TestFixture.folder("/Users/tester/Downloads"),
                destination: TestFixture.folder("/Users/tester"),
                rules: RuleSet()
            )
        }
    }
}

@Suite("TidyCoordinator — shared destinations")
struct SharedDestinationTests {
    @Test("Two folders tidied into one destination do not write it at once")
    func sharedDestinationSerialises() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("a.png", type: TestFixture.png)
        ])
        let mover = MoverSpy(script: .init(delay: .milliseconds(60)))
        let coordinator = TidyCoordinator(
            scanner: scanner,
            mover: mover,
            journal: JournalSpy(),
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
        let sourceA = TestFixture.folder("/Users/tester/A")
        let sourceB = TestFixture.folder("/Users/tester/B")
        let shared = TestFixture.folder("/Users/tester/Sorted")

        let planA = try await coordinator.preview(
            folder: sourceA, destination: shared, rules: RuleSet()
        )
        let planB = try await coordinator.preview(
            folder: sourceB, destination: shared, rules: RuleSet()
        )

        async let first = coordinator.execute(plan: planA, folder: sourceA, destination: shared)
        async let second = coordinator.execute(plan: planB, folder: sourceB, destination: shared)
        _ = try await (first, second)

        // Different sources, but the destination they share must be written by
        // one operation at a time.
        #expect(mover.maximumConcurrentPerforms == 1)
    }

    private func makeCoordinator(mover: MoverSpy, scanner: ScannerStub) -> TidyCoordinator {
        TidyCoordinator(
            scanner: scanner,
            mover: mover,
            journal: JournalSpy(),
            access: AccessSpy(),
            protectedLocations: ProtectedLocationPolicy(homeDirectoryPath: "/Users/tester"),
            appVersion: "1.0",
            now: { TestFixture.now }
        )
    }

    @Test("A tidy into another folder is undone by reading that folder")
    func undoReadsTheDestinationFolder() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(mover: mover, scanner: scanner)
        let source = TestFixture.folder("/Users/tester/Downloads")
        let destination = TestFixture.folder("/Users/tester/Sorted")

        let plan = try await coordinator.preview(
            folder: source, destination: destination, rules: RuleSet()
        )
        let receipt = try await coordinator.execute(
            plan: plan, folder: source, destination: destination
        )
        _ = try await coordinator.undo(
            recordID: receipt.recordID, folder: source, destination: destination
        )

        let undone = try #require(mover.requests.last)
        // The file is in the folder it was filed into, so that is the folder the
        // undo reads. Against the source root it would look for "Images/photo.png"
        // in Downloads, where it has never been.
        #expect(undone.sourceRoot.path == "/Users/tester/Sorted")
        #expect(undone.destinationRoot.path == "/Users/tester/Downloads")
        #expect(undone.operations.map(\.sourceRelativePath) == ["Images/photo.png"])
        #expect(undone.operations.map(\.destinationRelativePath) == ["photo.png"])
    }

    @Test("The folder a cross-folder tidy created is removed from the right root")
    func undoCleansUpUnderTheDestinationRoot() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(mover: mover, scanner: scanner)
        let source = TestFixture.folder("/Users/tester/Downloads")
        let destination = TestFixture.folder("/Users/tester/Sorted")

        let plan = try await coordinator.preview(
            folder: source, destination: destination, rules: RuleSet()
        )
        let receipt = try await coordinator.execute(
            plan: plan, folder: source, destination: destination
        )
        _ = try await coordinator.undo(
            recordID: receipt.recordID, folder: source, destination: destination
        )

        #expect(mover.removedDirectories == [["Images"]])
        // "Images" was created in the folder the files went to, which is the only
        // place it can be found again.
        #expect(mover.removalRoots.map(\.path) == ["/Users/tester/Sorted"])
    }

    @Test("A cross-folder tidy is not undone against the source root alone")
    func undoWithoutTheDestinationIsRefused() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(mover: mover, scanner: scanner)
        let source = TestFixture.folder("/Users/tester/Downloads")
        let destination = TestFixture.folder("/Users/tester/Sorted")

        let plan = try await coordinator.preview(
            folder: source, destination: destination, rules: RuleSet()
        )
        let receipt = try await coordinator.execute(
            plan: plan, folder: source, destination: destination
        )

        await #expect(throws: TidyError.undoFolderUnavailable(destination.id)) {
            _ = try await coordinator.undo(recordID: receipt.recordID, folder: source)
        }
        // Refused, not approximated: the tidy's own move is still the only one.
        #expect(mover.requests.count == 1)
    }

    @Test("Which reference is which is decided by the record, not by the order")
    func referencesAreMatchedByIdentity() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(mover: mover, scanner: scanner)
        let source = TestFixture.folder("/Users/tester/Downloads")
        let destination = TestFixture.folder("/Users/tester/Sorted")

        let plan = try await coordinator.preview(
            folder: source, destination: destination, rules: RuleSet()
        )
        let receipt = try await coordinator.execute(
            plan: plan, folder: source, destination: destination
        )
        // Handed over the wrong way round. Trusting the labels would restore
        // every file into the folder it was filed into.
        _ = try await coordinator.undo(
            recordID: receipt.recordID, folder: destination, destination: source
        )

        let undone = try #require(mover.requests.last)
        #expect(undone.sourceRoot.path == "/Users/tester/Sorted")
        #expect(undone.destinationRoot.path == "/Users/tester/Downloads")
    }

    @Test("A tidy that stayed in one folder is undone against that one folder")
    func sameFolderUndoIsUnchanged() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy()
        let coordinator = makeCoordinator(mover: mover, scanner: scanner)
        let folder = TestFixture.folder("/Users/tester/Downloads")

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        // No destination given, which is every record written before a tidy
        // could target a second folder.
        _ = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        let undone = try #require(mover.requests.last)
        #expect(undone.sourceRoot.path == "/Users/tester/Downloads")
        #expect(undone.destinationRoot.path == "/Users/tester/Downloads")
        #expect(mover.removalRoots.map(\.path) == ["/Users/tester/Downloads"])
    }

    @Test("Both folders are held for the length of an undo")
    func undoHoldsBothFolders() async throws {
        let scanner = ScannerStub(candidates: [
            TestFixture.file("photo.png", type: TestFixture.png)
        ])
        let mover = MoverSpy(script: .init(delay: .milliseconds(80)))
        let coordinator = makeCoordinator(mover: mover, scanner: scanner)
        let source = TestFixture.folder("/Users/tester/Downloads")
        let shared = TestFixture.folder("/Users/tester/Sorted")
        let other = TestFixture.folder("/Users/tester/Desktop")

        let plan = try await coordinator.preview(
            folder: source, destination: shared, rules: RuleSet()
        )
        let receipt = try await coordinator.execute(
            plan: plan, folder: source, destination: shared
        )
        let otherPlan = try await coordinator.preview(
            folder: other, destination: shared, rules: RuleSet()
        )

        async let undoing = coordinator.undo(
            recordID: receipt.recordID, folder: source, destination: shared
        )
        async let tidying = coordinator.execute(
            plan: otherPlan, folder: other, destination: shared
        )
        _ = try await (undoing, tidying)

        // The undo writes the shared folder just as a tidy does, so a tidy into
        // it must not be running at the same time.
        #expect(mover.maximumConcurrentPerforms == 1)
    }
}
