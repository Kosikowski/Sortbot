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

    @Test("Replace overwrites the file already at the destination")
    func replaceResolution() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "new")
        try directory.makeFile("Images/photo.png", contents: "old")

        let outcome = try await perform(
            [operation("photo.png", "Images/photo.png", resolution: .replace)],
            in: directory
        )

        #expect(outcome.completed.count == 1)
        #expect(try directory.contents(of: "Images/photo.png") == "new")
        #expect(!directory.exists("photo.png"))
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
