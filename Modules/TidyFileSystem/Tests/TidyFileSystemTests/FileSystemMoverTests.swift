import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

@Suite("FileSystemMover")
struct FileSystemMoverTests {
    private let mover = FileSystemMover()

    private func perform(
        _ operations: [FileOperation],
        in directory: TempDirectory
    ) async throws -> MoveOutcome {
        try await mover.perform(
            MoveRequest(
                operations: operations,
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )
    }

    private func operation(
        _ source: String,
        _ destination: String,
        resolution: ConflictResolution = .keepBoth
    ) -> FileOperation {
        FileOperation(
            sourceRelativePath: source,
            destinationRelativePath: destination,
            resolution: resolution
        )
    }

    @Test("A file is moved into a category folder that the mover creates")
    func movesFileAndCreatesFolder() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "image-bytes")

        let outcome = try await perform(
            [operation("photo.png", "Images/photo.png")],
            in: directory
        )

        #expect(outcome.completed.count == 1)
        #expect(outcome.completed.first?.strategy == .move)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.createdDirectories == ["Images"])
        #expect(!directory.exists("photo.png"))
        #expect(directory.exists("Images/photo.png"))
        #expect(try directory.contents(of: "Images/photo.png") == "image-bytes")
    }

    @Test("Nested destinations record every folder level that was created")
    func nestedDirectoriesAreRecorded() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")

        let outcome = try await perform(
            [operation("photo.png", "Tidied/Media/Images/photo.png")],
            in: directory
        )

        #expect(outcome.createdDirectories == ["Tidied", "Tidied/Media", "Tidied/Media/Images"])
        #expect(directory.exists("Tidied/Media/Images/photo.png"))
    }

    @Test("An existing destination folder is not reported as created")
    func existingFolderIsNotClaimed() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Images")
        try directory.makeFile("photo.png")

        let outcome = try await perform(
            [operation("photo.png", "Images/photo.png")],
            in: directory
        )

        #expect(outcome.createdDirectories.isEmpty)
    }

    @Test("A failing file leaves the rest of the plan untouched")
    func failureIsIsolated() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("present.png")

        let outcome = try await perform(
            [
                operation("missing.png", "Images/missing.png"),
                operation("present.png", "Images/present.png")
            ],
            in: directory
        )

        #expect(outcome.completed.map(\.operation.sourceRelativePath) == ["present.png"])
        #expect(outcome.failures.map(\.operation.sourceRelativePath) == ["missing.png"])
        #expect(directory.exists("Images/present.png"))
    }

    @Test("A file that fails to move stays exactly where it was")
    func failedFileStaysPut() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "original")
        try directory.makeFile("Images/photo.png", contents: "existing")

        let outcome = try await perform(
            [operation("photo.png", "Images/photo.png")],
            in: directory
        )

        #expect(outcome.failures.count == 1)
        #expect(directory.exists("photo.png"))
        #expect(try directory.contents(of: "photo.png") == "original")
        #expect(try directory.contents(of: "Images/photo.png") == "existing")
    }

    @Test("Replace puts the new file in place and the old one in the Trash")
    func replaceResolution() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("photo.png", contents: "new")
        let existing = try directory.makeFile("Images/photo.png", contents: "old")
        // The plan always carries what the preview saw in the way.
        let seen = try #require(FileFingerprint(of: existing))

        let outcome = try await FileSystemMover(trash: trash.trash).perform(
            MoveRequest(
                operations: [FileOperation(
                    sourceRelativePath: "photo.png",
                    destinationRelativePath: "Images/photo.png",
                    resolution: .replace,
                    expectedAtDestination: seen
                )],
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )

        #expect(outcome.completed.count == 1)
        #expect(try directory.contents(of: "Images/photo.png") == "new")
        #expect(!directory.exists("photo.png"))
        #expect(try trash.trashedContents() == ["old"])
        let replaced = outcome.completed.first?.replacedItem
        #expect(
            replaced?.deletingLastPathComponent().standardizedFileURL
                == trash.directory.url.standardizedFileURL
        )
    }

    @Test("Keep-both renaming resolved by the planner is honoured verbatim")
    func keepBothUsesPlannedName() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "new")
        try directory.makeFile("Images/photo.png", contents: "old")

        let outcome = try await perform(
            [operation("photo.png", "Images/photo 2.png")],
            in: directory
        )

        #expect(outcome.completed.count == 1)
        #expect(try directory.contents(of: "Images/photo.png") == "old")
        #expect(try directory.contents(of: "Images/photo 2.png") == "new")
    }

    @Test("Packages move as a single item with their contents intact")
    func movesPackages() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Tool.app/Contents/Info.plist", contents: "plist")

        let outcome = try await perform([operation("Tool.app", "Apps/Tool.app")], in: directory)

        #expect(outcome.completed.count == 1)
        #expect(directory.exists("Apps/Tool.app/Contents/Info.plist"))
        #expect(!directory.exists("Tool.app"))
    }

    @Test("Moves are reversible: applying the inverse restores the original tree")
    func movesAreReversible() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "a")
        try directory.makeFile("notes.txt", contents: "b")
        let before = try directory.names()

        let outcome = try await perform(
            [
                operation("photo.png", "Images/photo.png"),
                operation("notes.txt", "Documents/notes.txt")
            ],
            in: directory
        )

        let inverse = outcome.completed.map {
            operation(
                $0.operation.destinationRelativePath,
                $0.operation.sourceRelativePath
            )
        }
        _ = try await perform(inverse, in: directory)
        await mover.removeEmptyDirectories(["Images", "Documents"], under: directory.url)

        #expect(try directory.names() == before)
        #expect(try directory.contents(of: "photo.png") == "a")
        #expect(try directory.contents(of: "notes.txt") == "b")
    }

    // MARK: Empty directory cleanup

    @Test("Only empty directories are removed")
    func removesOnlyEmptyDirectories() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Empty")
        try directory.makeFile("Occupied/user-file.txt")

        await mover.removeEmptyDirectories(["Empty", "Occupied"], under: directory.url)

        #expect(!directory.exists("Empty"))
        #expect(directory.exists("Occupied"))
    }

    @Test("A folder the user has since filled is never removed")
    func keepsFolderTheUserAddedTo() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/photo.png")
        try directory.makeFile("Images/user-added.png")

        await mover.removeEmptyDirectories(["Images"], under: directory.url)

        #expect(directory.exists("Images/user-added.png"))
    }

    @Test("Nested empty folders are removed deepest first")
    func removesNestedDirectories() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Tidied/Images")

        await mover.removeEmptyDirectories(["Tidied/Images", "Tidied"], under: directory.url)

        #expect(!directory.exists("Tidied"))
    }

    @Test("Removing a directory that is already gone is not an error")
    func toleratesMissingDirectories() async throws {
        let directory = try TempDirectory()

        await mover.removeEmptyDirectories(["NeverExisted"], under: directory.url)

        #expect(!directory.exists("NeverExisted"))
    }

    @Test("An empty operation list is a no-op")
    func emptyPlan() async throws {
        let directory = try TempDirectory()

        let outcome = try await perform([], in: directory)

        #expect(outcome.completed.isEmpty)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.createdDirectories.isEmpty)
    }
}

@Suite("CloudFileMaterializer")
struct CloudFileMaterializerTests {
    private let materializer = CloudFileMaterializer(pollInterval: .milliseconds(10))

    @Test("Ordinary local files count as already downloaded")
    func localFilesAreAlreadyDownloaded() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("a.png")
        try directory.makeFile("b.png")

        let downloaded = await materializer.materialize(
            ["a.png", "b.png"],
            under: directory.url,
            timeout: .seconds(1)
        )

        #expect(downloaded == ["a.png", "b.png"])
    }

    @Test("A file that cannot be downloaded is reported as not downloaded, not assumed")
    func missingFileIsNotReportedAsDownloaded() async throws {
        let directory = try TempDirectory()

        let downloaded = await materializer.materialize(
            ["missing.png"],
            under: directory.url,
            timeout: .milliseconds(200)
        )

        #expect(downloaded.isEmpty)
    }

    @Test("An empty request returns immediately")
    func emptyRequest() async throws {
        let directory = try TempDirectory()

        let downloaded = await materializer.materialize(
            [],
            under: directory.url,
            timeout: .seconds(1)
        )

        #expect(downloaded.isEmpty)
    }
}

@Suite("FileSystemMover — created directory reporting")
struct CreatedDirectoryReportingTests {
    private let mover = FileSystemMover()

    private func perform(_ source: String, _ destination: String, in directory: TempDirectory) async throws -> MoveOutcome {
        try await mover.perform(
            MoveRequest(
                operations: [FileOperation(
                    sourceRelativePath: source,
                    destinationRelativePath: destination,
                    resolution: .keepBoth
                )],
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )
    }

    @Test("A folder that already existed is never reported as created")
    func doesNotClaimExistingParent() async throws {
        let directory = try TempDirectory()
        // The user already has an (empty) "Tidied" folder of their own.
        try directory.makeDirectory("Tidied")
        try directory.makeFile("photo.png")

        let outcome = try await perform("photo.png", "Tidied/Images/photo.png", in: directory)

        // Only "Tidied/Images" was ours to create — undo must not delete "Tidied".
        #expect(outcome.createdDirectories == ["Tidied/Images"])
    }

    @Test("Undo cannot remove a pre-existing folder the tidy merely used")
    func undoLeavesPreExistingFolder() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Tidied")
        try directory.makeFile("photo.png")
        let outcome = try await perform("photo.png", "Tidied/Images/photo.png", in: directory)

        // Put the file back, then clean up exactly what the tidy created.
        _ = try await perform("Tidied/Images/photo.png", "photo.png", in: directory)
        await mover.removeEmptyDirectories(outcome.createdDirectories.reversed(), under: directory.url)

        #expect(directory.exists("Tidied"))
        #expect(!directory.exists("Tidied/Images"))
    }

    @Test("Every level of a genuinely new chain is reported, parents first")
    func reportsWholeNewChain() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")

        let outcome = try await perform("photo.png", "A/B/C/photo.png", in: directory)

        #expect(outcome.createdDirectories == ["A", "A/B", "A/B/C"])
    }
}

@Suite("FileSystemMover — cross-volume copy")
struct CrossVolumeCopyTests {
    private let mover = FileSystemMover()

    /// `copyVerifyDelete` is exercised directly: reaching it through `perform`
    /// needs two volumes, and a mounted disk image is a far less reliable
    /// fixture than the branch it would be testing.
    @Test("A verified copy removes the original only after the bytes have landed")
    func copiesThenDeletes() throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "image-bytes")

        try FileSystemMover.copyVerifyDelete(
            from: directory.url.appending(path: "photo.png", directoryHint: .notDirectory),
            to: directory.url.appending(path: "copied.png", directoryHint: .notDirectory),
            fileManager: FileManager()
        )

        #expect(!directory.exists("photo.png"))
        #expect(try directory.contents(of: "copied.png") == "image-bytes")
    }

    /// A Finder-locked original copies fine and then refuses to be removed. The
    /// move is reported as failed, so the copy must not stay behind.
    @Test("A locked original leaves no copy at the destination")
    func lockedOriginalLeavesNoCopy() throws {
        let directory = try TempDirectory()
        let source = try directory.makeFile("photo.png", contents: "image-bytes")
        let copy = directory.url.appending(path: "copied.png", directoryHint: .notDirectory)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: source.path)
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: source.path)
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: copy.path)
        }

        #expect(throws: (any Error).self) {
            try FileSystemMover.copyVerifyDelete(from: source, to: copy, fileManager: FileManager())
        }

        #expect(directory.exists("photo.png"))
        #expect(!directory.exists("copied.png"))
    }

    @Test(
        "A copy that fails part-way leaves nothing behind at the destination",
        .enabled(if: getuid() != 0, "root can read the file the failure depends on")
    )
    func cleansUpAfterAFailedCopy() throws {
        let directory = try TempDirectory()
        try directory.makeFile("Bundle/first.txt", contents: "a")
        let unreadable = try directory.makeFile("Bundle/second.txt", contents: "b")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: unreadable.path
        )
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o644],
                ofItemAtPath: unreadable.path
            )
        }

        #expect(throws: (any Error).self) {
            try FileSystemMover.copyVerifyDelete(
                from: directory.url.appending(path: "Bundle", directoryHint: .isDirectory),
                to: directory.url.appending(path: "Copied", directoryHint: .isDirectory),
                fileManager: FileManager()
            )
        }

        // Half a folder at the destination is worse than none: it looks like
        // the move succeeded and it is not what the user asked for.
        #expect(!directory.exists("Copied"))
        // The original is untouched — nothing is deleted before it is verified.
        #expect(try directory.contents(of: "Bundle/first.txt") == "a")
    }
}

@Suite("FileSystemMover — replacing a file")
struct ReplacingTests {
    private func replace(
        in directory: TempDirectory,
        trash: @escaping FileSystemMover.Trash,
        expecting fingerprint: FileFingerprint? = nil
    ) async throws -> MoveOutcome {
        try await FileSystemMover(trash: trash).perform(
            MoveRequest(
                operations: [FileOperation(
                    sourceRelativePath: "photo.png",
                    destinationRelativePath: "Images/photo.png",
                    resolution: .replace,
                    expectedAtDestination: fingerprint
                )],
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )
    }

    @Test("A file that cannot go to the Trash is not replaced, and nothing moves")
    func refusesWithoutATrash() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "new")
        try directory.makeFile("Images/photo.png", contents: "old")

        let outcome = try await replace(in: directory, trash: TestTrash.refusing)

        #expect(outcome.completed.isEmpty)
        #expect(outcome.failures.count == 1)
        #expect(try directory.contents(of: "photo.png") == "new")
        #expect(try directory.contents(of: "Images/photo.png") == "old")
    }

    @Test("Only the file the preview showed is replaced")
    func refusesAFileThatChanged() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("photo.png", contents: "new")
        let existing = try directory.makeFile("Images/photo.png", contents: "old")
        let seen = try #require(FileFingerprint(of: existing))
        // Saved over while the preview sat on screen.
        try Data("rewritten since".utf8).write(to: existing)

        let outcome = try await replace(in: directory, trash: trash.trash, expecting: seen)

        #expect(outcome.completed.isEmpty)
        #expect(try directory.contents(of: "Images/photo.png") == "rewritten since")
        #expect(try directory.contents(of: "photo.png") == "new")
        #expect(try trash.trashedContents().isEmpty)
    }

    @Test("The file the preview showed is replaced when it is still the same")
    func replacesTheSameFile() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("photo.png", contents: "new")
        let existing = try directory.makeFile("Images/photo.png", contents: "old")
        let seen = try #require(FileFingerprint(of: existing))

        let outcome = try await replace(in: directory, trash: trash.trash, expecting: seen)

        #expect(outcome.completed.count == 1)
        #expect(try directory.contents(of: "Images/photo.png") == "new")
        #expect(try trash.trashedContents() == ["old"])
    }

    @Test("A replace whose move fails brings the file it displaced back")
    func putsTheDisplacedFileBack() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        // No source: the move after the displacement fails.
        try directory.makeFile("Images/photo.png", contents: "old")

        let outcome = try await replace(in: directory, trash: trash.trash)

        #expect(outcome.failures.count == 1)
        #expect(try directory.contents(of: "Images/photo.png") == "old")
        #expect(try trash.trashedContents().isEmpty)
    }

    @Test("A replaced file is put back from the Trash")
    func restoresFromTheTrash() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        let original = try directory.makeFile("Images/photo.png", contents: "old")
        let trashed = try trash.trash(original)

        try await FileSystemMover().restoreReplaced(
            trashedPath: trashed.path,
            to: "Images/photo.png",
            under: directory.url
        )

        #expect(try directory.contents(of: "Images/photo.png") == "old")
    }

    @Test("A replaced file that has left the Trash is reported as gone")
    func reportsAnEmptiedTrash() async throws {
        let directory = try TempDirectory()

        await #expect(throws: MoveError.trashedFileGone(
            directory.url.appending(path: "Images/photo.png", directoryHint: .notDirectory)
        )) {
            try await FileSystemMover().restoreReplaced(
                trashedPath: directory.url.appending(path: "nowhere.png").path,
                to: "Images/photo.png",
                under: directory.url
            )
        }
    }

    @Test("A replaced file is not put back over something now in its place")
    func neverRestoresOverAnotherFile() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        let original = try directory.makeFile("Images/photo.png", contents: "old")
        let trashed = try trash.trash(original)
        try directory.makeFile("Images/photo.png", contents: "newer")

        await #expect(throws: (any Error).self) {
            try await FileSystemMover().restoreReplaced(
                trashedPath: trashed.path,
                to: "Images/photo.png",
                under: directory.url
            )
        }
        #expect(try directory.contents(of: "Images/photo.png") == "newer")
        #expect(try trash.trashedContents() == ["old"])
    }
}

@Suite("FileSystemMover — empty directory cleanup is not a delete")
struct EmptyDirectoryRemovalTests {
    private let mover = FileSystemMover()

    @Test("A folder holding a file is left alone, and so is everything in it")
    func neverDeletesContents() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/user-dropped.png", contents: "theirs")

        await mover.removeEmptyDirectories(["Images"], under: directory.url)

        // The removal cannot recurse, so a file that arrives between planning
        // the cleanup and running it cannot be deleted along with the folder.
        #expect(try directory.contents(of: "Images/user-dropped.png") == "theirs")
    }

    @Test("A folder holding only a subfolder is left alone")
    func leavesNestedDirectories() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Images/Raw")

        await mover.removeEmptyDirectories(["Images"], under: directory.url)

        #expect(directory.exists("Images/Raw"))
    }

    @Test("A symlink to an empty folder is not a folder this app created")
    func leavesSymbolicLinks() async throws {
        let directory = try TempDirectory()
        let target = try directory.makeDirectory("Elsewhere")
        try FileManager.default.createSymbolicLink(
            at: directory.url.appending(path: "Images", directoryHint: .isDirectory),
            withDestinationURL: target
        )

        await mover.removeEmptyDirectories(["Images"], under: directory.url)

        // Following the link and finding it empty is not permission to delete
        // the link the user made.
        #expect(directory.exists("Images"))
    }

    @Test("An empty folder this app created is still removed")
    func removesEmptyDirectory() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Images")

        await mover.removeEmptyDirectories(["Images"], under: directory.url)

        #expect(!directory.exists("Images"))
    }
}
