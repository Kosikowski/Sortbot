import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

private func undo(
    _ directory: TempDirectory,
    expecting filed: FiledFile?,
    isUndo: Bool = true
) async throws -> MoveOutcome {
    try await FileSystemMover().perform(
        MoveRequest(
            operations: [FileOperation(
                sourceRelativePath: "Images/a.pdf",
                destinationRelativePath: "a.pdf",
                resolution: .skip,
                expectedAtSource: filed
            )],
            sourceRoot: directory.url,
            destinationRoot: directory.url,
            isUndo: isUndo
        )
    )
}

/// Saves `contents` over `url` the way Preview, TextEdit and Pages do: written
/// beside it, then swapped in.
private func safeSave(_ contents: String, over url: URL) throws {
    let fileManager = FileManager()
    let scratch = try fileManager.url(
        for: .itemReplacementDirectory,
        in: .userDomainMask,
        appropriateFor: url,
        create: true
    )
    defer { try? fileManager.removeItem(at: scratch) }
    let written = scratch.appending(path: url.lastPathComponent, directoryHint: .notDirectory)
    try Data(contents.utf8).write(to: written)
    _ = try fileManager.replaceItemAt(url, withItemAt: written)
}

/// What an undo makes of the file its tidy filed when that file has changed,
/// gone, or been replaced, and which of those it can never get past.
@Suite("FileSystemMover — a filed file an undo cannot take back")
struct UndoLeftFileTests {
    @Test("A document saved safely since, by an app that writes beside it and swaps, is still the filed one")
    func safeSavedDocumentGoesBack() async throws {
        let directory = try TempDirectory()
        let filedURL = try directory.makeFile("Images/a.pdf", contents: "draft")
        let filed = FileSystemMover.filedFile(at: filedURL)
        try await Task.sleep(for: .milliseconds(20))

        try safeSave("annotated, and longer", over: filedURL)
        // A new identity and a new date: only the creation date survives.
        let now = FileSystemMover.filedFile(at: URL(fileURLWithPath: filedURL.path))
        #expect(now.identity != filed.identity)
        #expect(now.fingerprint != filed.fingerprint)
        #expect(now.createdAt == filed.createdAt)

        let outcome = try await undo(directory, expecting: filed)

        #expect(outcome.failures.isEmpty)
        #expect(try directory.contents(of: "a.pdf") == "annotated, and longer")
    }

    @Test("A filed file gone since is said to be gone from where the tidy put it, and no undo can do better")
    func filedFileGone() async throws {
        let directory = try TempDirectory()
        let filedURL = try directory.makeFile("Images/a.pdf", contents: "draft")
        let filed = FileSystemMover.filedFile(at: filedURL)
        try FileManager.default.removeItem(at: filedURL)

        let outcome = try await undo(directory, expecting: filed)

        let failure = try #require(outcome.failures.first)
        #expect(failure.reason == MoveError.filedFileGone(filedURL).description)
        #expect(failure.reason.contains("a.pdf"))
        #expect(failure.isFinal)
    }

    @Test("Another file in the filed one's place is final too")
    func anotherFileIsFinal() async throws {
        let directory = try TempDirectory()
        let filedURL = try directory.makeFile("Images/a.pdf", contents: "draft")
        let filed = FileSystemMover.filedFile(at: filedURL)
        try FileManager.default.removeItem(at: filedURL)
        try await Task.sleep(for: .milliseconds(20))
        try directory.makeFile("Images/a.pdf", contents: "somebody else's, and longer")

        let outcome = try await undo(directory, expecting: filed)

        let failure = try #require(outcome.failures.first)
        #expect(failure.reason == MoveError.notTheFiledFile(filedURL).description)
        #expect(failure.isFinal)
        #expect(try directory.contents(of: "Images/a.pdf") == "somebody else's, and longer")
    }

    @Test("A tidy whose file has gone says so in the preview's terms")
    func tidySourceGone() async throws {
        let directory = try TempDirectory()

        let outcome = try await undo(directory, expecting: nil, isUndo: false)

        let failure = try #require(outcome.failures.first)
        #expect(failure.reason == MoveError.sourceGone(
            directory.url.appending(path: "Images/a.pdf", directoryHint: .notDirectory)
        ).description)
        #expect(failure.isFinal)
    }

    @Test("A place taken is not final: freed, the next undo can use it")
    func occupiedIsNotFinal() async throws {
        let directory = try TempDirectory()
        let filedURL = try directory.makeFile("Images/a.pdf", contents: "draft")
        let filed = FileSystemMover.filedFile(at: filedURL)
        try directory.makeFile("a.pdf", contents: "arrived since")

        let outcome = try await undo(directory, expecting: filed)

        #expect(outcome.failures.count == 1)
        #expect(outcome.failures.first?.isFinal == false)
    }

    @Test("Only a file that is not there, or not the one, is final")
    func finalErrors() {
        let url = URL(fileURLWithPath: "/tmp/a.pdf")
        #expect(MoveError.sourceGone(url).isFinal)
        #expect(MoveError.filedFileGone(url).isFinal)
        #expect(MoveError.notTheFiledFile(url).isFinal)
        #expect(!MoveError.destinationOccupied(url).isFinal)
        #expect(!MoveError.originalNotRemovable(url, blocker: "a.pdf").isFinal)
        #expect(!MoveError.trashedFileGone(url).isFinal)
    }
}

@Suite("FileSystemMover — a replaced file and the place it goes back to")
struct ReplacedFilePlaceTests {
    @Test("A replaced file whose folder has gone is still in the Trash, not gone from it")
    func folderGoneIsNotTrashGone() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        let original = try directory.makeFile("Images/photo.png", contents: "old")
        let trashed = try trash.trash(original)
        try FileManager.default.removeItem(at: directory.url.appending(path: "Images", directoryHint: .isDirectory))

        await #expect(throws: MoveError.replacedFileInTrash(
            directory.url.appending(path: "Images/photo.png", directoryHint: .notDirectory)
        )) {
            try await FileSystemMover().restoreReplaced(
                trashedPath: trashed.path,
                to: "Images/photo.png",
                under: directory.url
            )
        }
        #expect(try trash.trashedContents() == ["old"])
    }

    @Test("A Replace whose move fails with something left in the place says that, and that the replaced file is in the Trash")
    func replaceLeavesSomethingInPlace() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("photo.png", contents: "new")
        let destination = try directory.makeFile("Images/photo.png", contents: "old")
        let send = trash.trash
        // The place is taken again the moment it is free — whatever a failed
        // move leaves there stands in for it.
        let mover = FileSystemMover(trash: { url in
            let trashed = try send(url)
            try Data("arrived".utf8).write(to: destination)
            return trashed
        })

        let outcome = try await mover.perform(
            MoveRequest(
                operations: [FileOperation(
                    sourceRelativePath: "photo.png",
                    destinationRelativePath: "Images/photo.png",
                    resolution: .replace,
                    expectedAtDestination: FileFingerprint(of: destination)
                )],
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )

        let reason = try #require(outcome.failures.first?.reason)
        #expect(reason.contains("Trash"))
        #expect(reason != MoveError.replaceFailedAfterTrashing(destination).description)
        #expect(try directory.contents(of: "Images/photo.png") == "arrived")
        #expect(try directory.contents(of: "photo.png") == "new")
        #expect(try trash.trashedContents() == ["old"])
    }

    @Test("A copy that finds the place taken after the look clears nothing away")
    func copyIntoATakenPlace() throws {
        let directory = try TempDirectory()
        let source = try directory.makeFile("photo.png", contents: "new")
        let destination = try directory.makeFile("Elsewhere/photo.png", contents: "arrived")

        #expect(throws: MoveError.destinationOccupied(destination)) {
            try FileSystemMover.copyVerifyDelete(from: source, to: destination, fileManager: FileManager())
        }
        #expect(try directory.contents(of: "Elsewhere/photo.png") == "arrived")
        #expect(try directory.contents(of: "photo.png") == "new")
    }
}
