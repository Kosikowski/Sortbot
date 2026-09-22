import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

/// In tests there is no sandbox, so access is a pass-through — the scope
/// discipline itself is covered by the coordinator's own suite.
private struct DirectFolderAccess: FolderAccessing {
    func withAccess<T: Sendable>(
        to folders: [FolderReference],
        perform: sending ([FolderID: URL]) async throws -> T
    ) async throws -> T {
        var urls: [FolderID: URL] = [:]
        for folder in folders { urls[folder.id] = folder.url }
        return try await perform(urls)
    }
}

private final class InMemoryJournal: JournalStoring, @unchecked Sendable {
    func hasLostItsHistory() async -> Bool { false }

    private let lock = NSLock()
    private var records: [TidyRecord] = []
    private var intents: [TidyIntent] = []

    func allRecords() async throws -> [TidyRecord] { lock.withLock { records } }

    func unfinalisedIntents() async throws -> [TidyIntent] { lock.withLock { intents } }

    func beginIntent(_ intent: TidyIntent) async throws {
        lock.withLock {
            intents.removeAll { $0.id == intent.id }
            intents.append(intent)
        }
    }

    func append(_ record: TidyRecord) async throws {
        lock.withLock {
            records.append(record)
            intents.removeAll { $0.id == record.id }
        }
    }

    func replace(_ record: TidyRecord) async throws {
        lock.withLock {
            guard let index = records.firstIndex(where: { $0.id == record.id }) else { return }
            records[index] = record
        }
    }

    func deleteAll() async throws {
        lock.withLock {
            records.removeAll()
            intents.removeAll()
        }
    }
}

/// The whole product, end to end, against a real folder on disk: scan a mess,
/// plan it, move the files, then put every one of them back.
@Suite("End-to-end tidy")
struct EndToEndTidyTests {
    private func makeCoordinator(journal: InMemoryJournal) -> TidyCoordinator {
        TidyCoordinator(
            scanner: FileSystemScanner(),
            mover: FileSystemMover(),
            journal: journal,
            access: DirectFolderAccess(),
            protectedLocations: ProtectedLocationPolicy(
                homeDirectoryPath: FileManager.default.homeDirectoryForCurrentUser.path
            ),
            appVersion: "1.0"
        )
    }

    private func makeMessyFolder() throws -> TempDirectory {
        let directory = try TempDirectory()
        try directory.makeFile("holiday.jpg", contents: "jpeg")
        try directory.makeFile("Screenshot 2026-09-02 at 10.15.00.png", contents: "png")
        try directory.makeFile("invoice.pdf", contents: "pdf")
        try directory.makeFile("budget.csv", contents: "csv")
        try directory.makeFile("Engine.swift", contents: "swift")
        try directory.makeFile("notes.txt", contents: "text")
        try directory.makeFile("archive.zip", contents: "zip")
        try directory.makeFile("mystery.xyzzy", contents: "unknown")
        return directory
    }

    @Test("A folder holding an Xcode project is warned about, and still tidied")
    func warnsAboutAProjectFolderWithoutRefusingIt() async throws {
        let directory = try makeMessyFolder()
        // A real package on disk, the way Xcode leaves one.
        let project = try directory.makeDirectory("TidyFolder.xcodeproj")
        try Data("<project>".utf8).write(to: project.appending(path: "project.pbxproj"))

        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let folder = FolderReference(id: FolderID(), url: directory.url)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())

        #expect(plan.cautions == [.holdsAProject(name: "TidyFolder.xcodeproj")])

        // Soft: the tidy still runs, and the project is left where it is.
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        #expect(receipt.movedCount == 7)
        #expect(directory.exists("TidyFolder.xcodeproj/project.pbxproj"))
    }

    @Test("A messy folder is sorted into the right category folders")
    func tidiesRealFolder() async throws {
        let directory = try makeMessyFolder()
        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let folder = FolderReference(id: FolderID(), url: directory.url)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(receipt.movedCount == 7)
        #expect(!receipt.hasFailures)

        #expect(directory.exists("Images/holiday.jpg"))
        #expect(directory.exists("Screenshots/Screenshot 2026-09-02 at 10.15.00.png"))
        #expect(directory.exists("PDFs/invoice.pdf"))
        #expect(directory.exists("Spreadsheets/budget.csv"))
        #expect(directory.exists("Code/Engine.swift"))
        #expect(directory.exists("Documents/notes.txt"))
        #expect(directory.exists("Archives/archive.zip"))

        // The unmatched file is never touched — it is reported, not moved.
        #expect(directory.exists("mystery.xyzzy"))
        #expect(plan.unsorted.map(\.name) == ["mystery.xyzzy"])
    }

    @Test("Undo restores the folder to exactly its original contents")
    func undoRestoresEverything() async throws {
        let directory = try makeMessyFolder()
        let journal = InMemoryJournal()
        let coordinator = makeCoordinator(journal: journal)
        let folder = FolderReference(id: FolderID(), url: directory.url)
        let before = try directory.names()

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let receipt = try await coordinator.execute(plan: plan, folder: folder)
        let undo = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(undo.state == .fullyUndone)
        #expect(undo.restoredCount == 7)
        #expect(try directory.names() == before)
        #expect(try directory.contents(of: "holiday.jpg") == "jpeg")
        #expect(try directory.contents(of: "Engine.swift") == "swift")
    }

    @Test("Only the selected part of the plan is carried out")
    func honoursDeselection() async throws {
        let directory = try makeMessyFolder()
        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let folder = FolderReference(id: FolderID(), url: directory.url)

        var plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        plan.setSelected(false, groupID: RuleID("builtin.images"))
        _ = try await coordinator.execute(plan: plan, folder: folder)

        #expect(directory.exists("holiday.jpg"))
        #expect(!directory.exists("Images/holiday.jpg"))
        #expect(directory.exists("PDFs/invoice.pdf"))
    }

    @Test("A name already taken at the destination is kept alongside, never lost")
    func resolvesConflictsWithoutLosingData() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("report.pdf", contents: "new")
        try directory.makeFile("PDFs/report.pdf", contents: "existing")
        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let folder = FolderReference(id: FolderID(), url: directory.url)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        _ = try await coordinator.execute(plan: plan, folder: folder)

        #expect(try directory.contents(of: "PDFs/report.pdf") == "existing")
        #expect(try directory.contents(of: "PDFs/report 2.pdf") == "new")
    }

    @Test("Re-tidying a folder that is already tidy moves nothing")
    func secondTidyIsANoOp() async throws {
        let directory = try makeMessyFolder()
        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let folder = FolderReference(id: FolderID(), url: directory.url)

        let first = try await coordinator.preview(folder: folder, rules: RuleSet())
        _ = try await coordinator.execute(plan: first, folder: folder)

        let second = try await coordinator.preview(folder: folder, rules: RuleSet())

        #expect(second.movingCount == 0)
        #expect(second.operations().isEmpty)
    }

    @Test("The plan that ran is exactly the plan that was previewed")
    func executionMatchesPreview() async throws {
        let directory = try makeMessyFolder()
        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let folder = FolderReference(id: FolderID(), url: directory.url)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        let previewed = Set(plan.operations().map(\.destinationRelativePath))
        _ = try await coordinator.execute(plan: plan, folder: folder)

        for destination in previewed {
            #expect(directory.exists(destination))
        }
    }

    @Test("A protected folder is refused before anything is read")
    func refusesProtectedFolder() async throws {
        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folder = FolderReference(id: FolderID(), url: home)

        await #expect(throws: TidyError.folderRefused(.homeRoot)) {
            try await coordinator.preview(folder: folder, rules: RuleSet())
        }
    }
}


/// The same product, against two real folders on disk: read one, file into the
/// other, then put everything back.
@Suite("End-to-end tidy into another folder")
struct EndToEndAlternateDestinationTests {
    private func makeCoordinator(journal: InMemoryJournal) -> TidyCoordinator {
        TidyCoordinator(
            scanner: FileSystemScanner(),
            mover: FileSystemMover(),
            journal: journal,
            access: DirectFolderAccess(),
            protectedLocations: ProtectedLocationPolicy(
                homeDirectoryPath: FileManager.default.homeDirectoryForCurrentUser.path
            ),
            appVersion: "1.0"
        )
    }

    @Test("Files are filed into the other folder, under this tidy's dated wrapper")
    func filesIntoADatedWrapper() async throws {
        let source = try TempDirectory()
        try source.makeFile("holiday.jpg", contents: "jpeg")
        try source.makeFile("invoice.pdf", contents: "pdf")
        let archive = try TempDirectory()

        let wrapper = DestinationSetting.folder(id: FolderID(), isDated: true)
            .wrapperDirectory(on: Date())
        var options = TidyOptions.standard
        options.destinationPrefix = wrapper

        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let folder = FolderReference(id: FolderID(), url: source.url)
        let destination = FolderReference(id: FolderID(), url: archive.url)

        let plan = try await coordinator.preview(
            folder: folder,
            destination: destination,
            rules: RuleSet(),
            options: options
        )
        let receipt = try await coordinator.execute(
            plan: plan,
            folder: folder,
            destination: destination,
            options: options
        )

        #expect(receipt.movedCount == 2)
        #expect(!receipt.hasFailures)

        // Landed in the other folder, under the wrapper, in their categories.
        #expect(archive.exists("\(wrapper)/Images/holiday.jpg"))
        #expect(archive.exists("\(wrapper)/PDFs/invoice.pdf"))
        // And genuinely left the folder they came from.
        #expect(!source.exists("holiday.jpg"))
        #expect(!source.exists("invoice.pdf"))
        #expect(!source.exists("Images/holiday.jpg"))
    }

    @Test("Undoing a cross-folder tidy brings every file back")
    func undoRestoresAcrossFolders() async throws {
        let source = try TempDirectory()
        try source.makeFile("holiday.jpg", contents: "jpeg")
        try source.makeFile("invoice.pdf", contents: "pdf")
        let archive = try TempDirectory()

        let journal = InMemoryJournal()
        let coordinator = makeCoordinator(journal: journal)
        let folder = FolderReference(id: FolderID(), url: source.url)
        let destination = FolderReference(id: FolderID(), url: archive.url)

        let plan = try await coordinator.preview(
            folder: folder,
            destination: destination,
            rules: RuleSet()
        )
        let receipt = try await coordinator.execute(
            plan: plan,
            folder: folder,
            destination: destination
        )

        let undo = try await coordinator.undo(
            recordID: receipt.recordID,
            folder: folder,
            destination: destination
        )

        #expect(undo.state == .fullyUndone)
        #expect(source.exists("holiday.jpg"))
        #expect(source.exists("invoice.pdf"))
        // The folders the tidy created at the destination are cleaned up too.
        #expect(!archive.exists("Images"))
        #expect(!archive.exists("PDFs"))
    }

    @Test("A file already in a matching subfolder is moved, not left behind")
    func nothingIsMistakenForAlreadyPlaced() async throws {
        let source = try TempDirectory()
        _ = try source.makeDirectory("Images")
        try source.makeFile("Images/holiday.jpg", contents: "jpeg")
        let archive = try TempDirectory()

        let coordinator = makeCoordinator(journal: InMemoryJournal())
        let folder = FolderReference(id: FolderID(), url: source.url)
        let destination = FolderReference(id: FolderID(), url: archive.url)
        let options = TidyOptions(includesSubfolders: true)

        let plan = try await coordinator.preview(
            folder: folder,
            destination: destination,
            rules: RuleSet(),
            options: options
        )
        let receipt = try await coordinator.execute(
            plan: plan,
            folder: folder,
            destination: destination,
            options: options
        )

        #expect(receipt.movedCount == 1)
        #expect(archive.exists("Images/holiday.jpg"))
        #expect(!source.exists("Images/holiday.jpg"))
    }
}

/// Clashes against real files: where a plan meets a file already at the
/// destination, or two of its own files want one name.
@Suite("End-to-end tidy — clashes")
struct EndToEndClashTests {
    private func makeCoordinator(trash: TestTrash) -> TidyCoordinator {
        TidyCoordinator(
            scanner: FileSystemScanner(),
            mover: FileSystemMover(trash: trash.trash),
            journal: InMemoryJournal(),
            access: DirectFolderAccess(),
            protectedLocations: ProtectedLocationPolicy(
                homeDirectoryPath: FileManager.default.homeDirectoryForCurrentUser.path
            ),
            appVersion: "1.0"
        )
    }

    @Test("Two files that want one name both survive a Replace default, and undo puts each back")
    func planCollisionUnderReplace() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("a/report.pdf", contents: "from a")
        try directory.makeFile("b/report.pdf", contents: "from b")
        let coordinator = makeCoordinator(trash: trash)
        let folder = FolderReference(id: FolderID(), url: directory.url)
        let options = TidyOptions(includesSubfolders: true, defaultConflictResolution: .replace)

        let plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        let receipt = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(receipt.movedCount == 2)
        #expect(!receipt.hasFailures)
        let filed = try directory.names(in: "PDFs").map { try directory.contents(of: "PDFs/\($0)") }
        #expect(Set(filed) == ["from a", "from b"])
        #expect(try trash.trashedContents().isEmpty)

        let undo = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(undo.state == .fullyUndone)
        #expect(try directory.contents(of: "a/report.pdf") == "from a")
        #expect(try directory.contents(of: "b/report.pdf") == "from b")
    }

    @Test("Replace chosen in the preview replaces, and undo brings the replaced file back")
    func replaceChosenInThePreview() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("report.pdf", contents: "new")
        try directory.makeFile("PDFs/report.pdf", contents: "old")
        let coordinator = makeCoordinator(trash: trash)
        let folder = FolderReference(id: FolderID(), url: directory.url)

        var plan = try await coordinator.preview(folder: folder, rules: RuleSet())
        plan.setResolution(.replace, entryID: "report.pdf")
        let receipt = try await coordinator.execute(plan: plan, folder: folder)

        #expect(try directory.names(in: "PDFs") == ["report.pdf"])
        #expect(try directory.contents(of: "PDFs/report.pdf") == "new")
        #expect(try trash.trashedContents() == ["old"])

        let undo = try await coordinator.undo(recordID: receipt.recordID, folder: folder)

        #expect(undo.state == .fullyUndone)
        #expect(try directory.contents(of: "report.pdf") == "new")
        #expect(try directory.contents(of: "PDFs/report.pdf") == "old")
        #expect(try trash.trashedContents().isEmpty)
    }

    @Test("Keep Both chosen in the preview under a Replace default keeps both")
    func keepBothChosenInThePreview() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("report.pdf", contents: "new")
        try directory.makeFile("PDFs/report.pdf", contents: "old")
        let coordinator = makeCoordinator(trash: trash)
        let folder = FolderReference(id: FolderID(), url: directory.url)
        let options = TidyOptions(defaultConflictResolution: .replace)

        var plan = try await coordinator.preview(folder: folder, rules: RuleSet(), options: options)
        plan.setResolution(.keepBoth, entryID: "report.pdf")
        let receipt = try await coordinator.execute(plan: plan, folder: folder, options: options)

        #expect(!receipt.hasFailures)
        #expect(try directory.contents(of: "PDFs/report.pdf") == "old")
        #expect(try directory.contents(of: "PDFs/report 2.pdf") == "new")
    }

    @Test("A file already in a category folder spelt in another case stays as it is")
    func categoryFolderInAnotherCase() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("pdfs/report.pdf", contents: "r")
        let coordinator = makeCoordinator(trash: try TestTrash())
        let folder = FolderReference(id: FolderID(), url: directory.url)
        let options = TidyOptions(includesSubfolders: true)

        for _ in 1...2 {
            let plan = try await coordinator.preview(
                folder: folder,
                rules: RuleSet(),
                options: options
            )
            #expect(plan.operations().isEmpty)
            _ = try await coordinator.execute(plan: plan, folder: folder, options: options)
        }

        #expect(try directory.names(in: "pdfs") == ["report.pdf"])
    }
}
