import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

/// An undo puts back the file its tidy filed — and nothing that has since
/// taken that file's name.
@Suite("FileSystemMover — moving back only the file the tidy filed")
struct UndoFiledFileTests {
    private func undo(_ directory: TempDirectory, expecting filed: FiledFile?) async throws -> MoveOutcome {
        try await FileSystemMover().perform(
            MoveRequest(
                operations: [FileOperation(
                    sourceRelativePath: "Images/a.png",
                    destinationRelativePath: "a.png",
                    resolution: .skip,
                    expectedAtSource: filed
                )],
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )
    }

    @Test("A move records the file as it landed")
    func moveRecordsFiledFile() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("a.png", contents: "pixels")

        let outcome = try await FileSystemMover().perform(
            MoveRequest(
                operations: [FileOperation(sourceRelativePath: "a.png", destinationRelativePath: "Images/a.png", resolution: .keepBoth)],
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )

        let filed = try #require(outcome.completed.first?.filed)
        #expect(filed.identity != nil)
        #expect(filed.fingerprint?.size == 6)
    }

    @Test("The file the tidy left is put back")
    func sameFileGoesBack() async throws {
        let directory = try TempDirectory()
        let filedURL = try directory.makeFile("Images/a.png", contents: "pixels")
        let filed = FileSystemMover.filedFile(at: filedURL)

        let outcome = try await undo(directory, expecting: filed)

        #expect(outcome.completed.count == 1)
        #expect(directory.exists("a.png"))
    }

    @Test("A file saved over in place since is still the same file, and goes back")
    func editedInPlaceGoesBack() async throws {
        let directory = try TempDirectory()
        let filedURL = try directory.makeFile("Images/a.png", contents: "pixels")
        let filed = FileSystemMover.filedFile(at: filedURL)
        let handle = try FileHandle(forWritingTo: filedURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" and more".utf8))
        try handle.close()

        let outcome = try await undo(directory, expecting: filed)

        #expect(outcome.completed.count == 1)
    }

    @Test("Another file that has taken the name since is left where it is, and said to be another")
    func differentFileStays() async throws {
        let directory = try TempDirectory()
        let filedURL = try directory.makeFile("Images/a.png", contents: "pixels")
        let filed = FileSystemMover.filedFile(at: filedURL)
        // The filed one deleted; a later tidy files another a.png there.
        try FileManager.default.removeItem(at: filedURL)
        try directory.makeFile("Images/a.png", contents: "somebody else's, and longer")

        let outcome = try await undo(directory, expecting: filed)

        #expect(outcome.completed.isEmpty)
        #expect(outcome.failures.first?.reason == MoveError.notTheFiledFile(filedURL).description)
        #expect(try directory.contents(of: "Images/a.png") == "somebody else's, and longer")
        #expect(!directory.exists("a.png"))
    }

    @Test("A record from before files were recorded is undone unchecked, as it always was")
    func oldRecordUnchecked() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/a.png", contents: "anything")

        let outcome = try await undo(directory, expecting: nil)

        #expect(outcome.completed.count == 1)
    }

    @Test("Only a file gone from the Trash is gone for good")
    func goneIsOnlyTheTrashGone() {
        let url = URL(fileURLWithPath: "/tmp/x")
        #expect(MoveError.trashedFileGone(url).isGone)
        #expect(!MoveError.replacedFileInTrash(url).isGone)
        #expect(!MoveError.destinationOccupied(url).isGone)
    }
}
