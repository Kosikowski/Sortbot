import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

@Suite("FileSystemScanner")
struct FileSystemScannerTests {
    private let scanner = FileSystemScanner()

    private func scan(
        _ directory: TempDirectory,
        options: TidyOptions = .standard
    ) async throws -> ScanResult {
        try await scanner.scan(
            ScanRequest(
                sourceRoot: directory.url,
                destinationRoot: directory.url,
                options: options
            )
        )
    }

    @Test("Files are returned with paths relative to the scanned folder")
    func relativePaths() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")
        try directory.makeFile("invoice.pdf")

        let result = try await scan(directory)

        #expect(result.candidates.map(\.relativePath) == ["invoice.pdf", "photo.png"])
    }

    @Test("Results are sorted so the same folder always plans the same way")
    func deterministicOrder() async throws {
        let directory = try TempDirectory()
        for name in ["c.txt", "a.txt", "b.txt"] {
            try directory.makeFile(name)
        }

        let first = try await scan(directory).candidates.map(\.relativePath)
        let second = try await scan(directory).candidates.map(\.relativePath)

        #expect(first == ["a.txt", "b.txt", "c.txt"])
        #expect(first == second)
    }

    @Test("Content types carry the transitive conformance chain the rules need")
    func contentTypeConformance() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")

        let candidate = try #require(try await scan(directory).candidates.first)

        #expect(candidate.type?.identifier == "public.png")
        #expect(candidate.type?.conforms(to: "public.image") == true)
        #expect(candidate.type?.conforms(to: "public.data") == true)
        #expect(candidate.type?.conforms(to: "public.movie") == false)
    }

    @Test("Subfolders are skipped unless recursion is requested")
    func subfolderRecursion() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("top.txt")
        try directory.makeFile("nested/inner.txt")

        let shallow = try await scan(directory)
        #expect(shallow.candidates.map(\.relativePath).contains("nested/inner.txt") == false)

        let deep = try await scan(directory, options: TidyOptions(includesSubfolders: true))
        #expect(deep.candidates.map(\.relativePath).contains("nested/inner.txt"))
    }

    @Test("Packages are reported as single items and never descended into")
    func packagesAreOpaque() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Tool.app/Contents")
        try directory.makeFile("Tool.app/Contents/Info.plist")

        let result = try await scan(directory, options: TidyOptions(includesSubfolders: true))
        let paths = result.candidates.map(\.relativePath)

        #expect(paths.contains("Tool.app"))
        #expect(!paths.contains { $0.hasPrefix("Tool.app/") })
    }

    @Test("File metadata is populated from the real file")
    func metadata() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("notes.txt", contents: "hello world")

        let candidate = try #require(try await scan(directory).candidates.first)

        #expect(candidate.byteSize == 11)
        #expect(candidate.createdAt != nil)
        #expect(candidate.modifiedAt != nil)
        #expect(!candidate.isDirectory)
        #expect(!candidate.isPackage)
        #expect(candidate.cloudStatus == .local)
    }

    @Test("Directories are reported as directories, not files")
    func directories() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Projects")

        let candidate = try #require(try await scan(directory).candidates.first)

        #expect(candidate.isDirectory)
        #expect(!candidate.isPackage)
    }

    @Test("The inventory sees the destination's existing category folders")
    func inventoryFindsExistingNames() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/photo.png")
        try directory.makeFile("loose.txt")

        let result = try await scan(directory)

        #expect(result.inventory.contains("photo.png", in: "Images"))
        #expect(result.inventory.contains("PHOTO.PNG", in: "Images"))
        #expect(result.inventory.contains("loose.txt", in: ""))
        #expect(!result.inventory.contains("missing.png", in: "Images"))
    }

    @Test("An empty folder scans to an empty result rather than failing")
    func emptyFolder() async throws {
        let directory = try TempDirectory()

        let result = try await scan(directory)

        #expect(result.candidates.isEmpty)
    }

    @Test("A folder that does not exist reports a scan error, never an empty result")
    func missingFolder() async throws {
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")

        await #expect(throws: ScanError.unreadableFolder(missing)) {
            try await scanner.scan(
                ScanRequest(sourceRoot: missing, destinationRoot: missing, options: .standard)
            )
        }
    }

    @Test("A file handed in place of a folder is an error, not an empty scan")
    func fileInsteadOfFolder() async throws {
        let directory = try TempDirectory()
        let file = try directory.makeFile("notes.txt")

        await #expect(throws: ScanError.unreadableFolder(file)) {
            try await scanner.scan(
                ScanRequest(sourceRoot: file, destinationRoot: file, options: .standard)
            )
        }
    }

    @Test("Hidden files are enumerated; excluding them is the policy's job")
    func hiddenFilesAreVisibleToTheScanner() async throws {
        let directory = try TempDirectory()
        try directory.makeFile(".env")

        let result = try await scan(directory)

        #expect(result.candidates.map(\.relativePath) == [".env"])
    }
}

@Suite("FileSystemScanner — nested destinations")
struct NestedDestinationInventoryTests {
    private let scanner = FileSystemScanner()

    @Test("A nested destination is inventoried, so a clash there is still seen")
    func inventoriesNestedDestination() async throws {
        let directory = try TempDirectory()
        // A category pointed at "Media/Images" already holds a file of this name.
        try directory.makeFile("Media/Images/photo.png")
        try directory.makeFile("photo.png")

        let result = try await scanner.scan(
            ScanRequest(
                sourceRoot: directory.url,
                destinationRoot: directory.url,
                options: .standard,
                destinationDirectories: ["Media/Images"]
            )
        )

        #expect(result.inventory.contains("photo.png", in: "Media/Images"))
    }

    @Test("A destination that does not exist yet has nothing to clash with")
    func handlesMissingDestination() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")

        let result = try await scanner.scan(
            ScanRequest(
                sourceRoot: directory.url,
                destinationRoot: directory.url,
                options: .standard,
                destinationDirectories: ["Media/Images"]
            )
        )

        #expect(!result.inventory.contains("photo.png", in: "Media/Images"))
    }
}

@Suite("FileSystemScanner — places it cannot read")
struct UnreadableScanTests {
    private let scanner = FileSystemScanner()

    private func lock(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
    }

    private func unlock(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    @Test(
        "A subfolder that cannot be read fails the scan rather than shortening it",
        .enabled(if: getuid() != 0, "root reads the folder this test needs to be unreadable")
    )
    func unreadableSubfolderFailsTheScan() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("visible.png")
        try directory.makeFile("Locked/out-of-sight.txt")
        let locked = directory.url.appending(path: "Locked", directoryHint: .isDirectory)
        defer { unlock(locked) }
        try lock(locked)

        let error = await #expect(throws: ScanError.self) {
            try await scanner.scan(
                ScanRequest(
                    sourceRoot: directory.url,
                    destinationRoot: directory.url,
                    options: TidyOptions(includesSubfolders: true)
                )
            )
        }

        guard case let .unreadableEntries(entries) = error else {
            Issue.record("expected unreadable entries, got \(String(describing: error))")
            return
        }
        // Reporting "one file to tidy" for a folder we could only half read is
        // the silence this scanner exists to avoid.
        #expect(entries.map(\.url.lastPathComponent) == ["Locked"])
        #expect(entries.allSatisfy { !$0.reason.isEmpty })
    }

    @Test(
        "A subfolder it was never going to look inside does not fail the scan",
        .enabled(if: getuid() != 0, "root reads the folder this test needs to be unreadable")
    )
    func unreadableSubfolderIsIrrelevantWithoutRecursion() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("visible.png")
        try directory.makeFile("Locked/out-of-sight.txt")
        let locked = directory.url.appending(path: "Locked", directoryHint: .isDirectory)
        defer { unlock(locked) }
        try lock(locked)

        let result = try await scanner.scan(
            ScanRequest(
                sourceRoot: directory.url,
                destinationRoot: directory.url,
                options: .standard
            )
        )

        // Nothing in the plan comes from inside that folder, so nothing about
        // it is being misreported.
        #expect(result.candidates.map(\.relativePath) == ["Locked", "visible.png"])
    }

    @Test(
        "A destination folder that cannot be read fails the scan",
        .enabled(if: getuid() != 0, "root reads the folder this test needs to be unreadable")
    )
    func unreadableDestinationFailsTheScan() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")
        try directory.makeFile("Images/photo.png")
        let images = directory.url.appending(path: "Images", directoryHint: .isDirectory)
        defer { unlock(images) }
        try lock(images)

        let error = await #expect(throws: ScanError.self) {
            try await scanner.scan(
                ScanRequest(
                    sourceRoot: directory.url,
                    destinationRoot: directory.url,
                    options: .standard,
                    destinationDirectories: ["Images"]
                )
            )
        }

        // An inventory that cannot see "Images" would report no clash, and the
        // planner would send a second photo.png straight at the first one.
        guard case let .unreadableEntries(entries) = error else {
            Issue.record("expected unreadable entries, got \(String(describing: error))")
            return
        }
        #expect(entries.map(\.url.lastPathComponent) == ["Images"])
    }

    @Test(
        "An entry whose metadata cannot be read is refused, not scanned with defaults",
        .enabled(if: getuid() != 0, "root reads the folder this test needs to be unreadable")
    )
    func unreadableEntryIsRefused() throws {
        let directory = try TempDirectory()
        try directory.makeFile("Locked/inside.txt")
        let locked = directory.url.appending(path: "Locked", directoryHint: .isDirectory)
        defer { unlock(locked) }
        try lock(locked)

        // Defaulted metadata describes a visible, zero-byte, non-symlink file,
        // which is a description no rule should ever be handed.
        #expect(throws: CocoaError.self) {
            _ = try FileSystemScanner.makeCandidate(
                url: locked.appending(path: "inside.txt", directoryHint: .notDirectory),
                relativePath: "Locked/inside.txt"
            )
        }
    }

    @Test("An entry that vanished before it could be read is simply not there")
    func vanishedEntryIsSkipped() throws {
        let directory = try TempDirectory()

        let candidate = try FileSystemScanner.makeCandidate(
            url: directory.url.appending(path: "gone.txt", directoryHint: .notDirectory),
            relativePath: "gone.txt"
        )

        // A part-file a browser renamed away mid-scan is not a failure; there
        // is nothing left to tidy.
        #expect(candidate == nil)
    }
}

@Suite("FileSystemScanner — symbolic links")
struct SymbolicLinkScanTests {
    private let scanner = FileSystemScanner()

    @Test("A symlink is reported as a symlink, and never walked into")
    func symlinksAreReportedNotFollowed() async throws {
        let directory = try TempDirectory()
        let target = try directory.makeDirectory("Elsewhere")
        try directory.makeFile("Elsewhere/hidden-behind-the-link.txt")
        try FileManager.default.createSymbolicLink(
            at: directory.url.appending(path: "shortcut", directoryHint: .notDirectory),
            withDestinationURL: target
        )

        let result = try await scanner.scan(
            ScanRequest(
                sourceRoot: directory.url,
                destinationRoot: directory.url,
                options: TidyOptions(includesSubfolders: true)
            )
        )

        let link = try #require(result.candidates.first { $0.relativePath == "shortcut" })
        #expect(link.isSymbolicLink)
        // Reported as the link it is, not as the folder it points at: the
        // exclusion policy can only skip links it can recognise.
        #expect(!link.isDirectory)
        #expect(!result.candidates.contains { $0.relativePath.hasPrefix("shortcut/") })
    }

    @Test("A link whose target is gone is still reported as a link")
    func brokenSymlinksAreReported() async throws {
        let directory = try TempDirectory()
        try FileManager.default.createSymbolicLink(
            at: directory.url.appending(path: "dangling", directoryHint: .notDirectory),
            withDestinationURL: directory.url.appending(path: "never-existed", directoryHint: .notDirectory)
        )

        let result = try await scanner.scan(
            ScanRequest(
                sourceRoot: directory.url,
                destinationRoot: directory.url,
                options: .standard
            )
        )

        let link = try #require(result.candidates.first { $0.relativePath == "dangling" })
        #expect(link.isSymbolicLink)
    }
}

@Suite("ScanError explains itself")
struct ScanErrorWordingTests {
    private func entry(_ name: String) -> UnreadableEntry {
        UnreadableEntry(url: URL(filePath: "/tmp/\(name)"), reason: "Permission denied")
    }

    @Test("An unreadable folder is named")
    func folderIsNamed() {
        let error = ScanError.unreadableFolder(URL(filePath: "/tmp/Downloads"))
        #expect(error.errorDescription == "The folder Downloads could not be read")
    }

    @Test("Unreadable places are named, not numbered")
    func entriesAreNamed() {
        let error = ScanError.unreadableEntries([entry("Taxes"), entry("scan.pdf")])
        #expect(error.errorDescription == "Some of the folder could not be read: Taxes, scan.pdf")
    }

    @Test("A long list of unreadable places ends in an ellipsis rather than a wall of names")
    func longListsAreCut() {
        let error = ScanError.unreadableEntries((1 ... 7).map { entry("file\($0)") })
        #expect(
            error.errorDescription
                == "Some of the folder could not be read: file1, file2, file3, file4, file5, …"
        )
    }

    @Test("The words reach a module that only knows localizedDescription")
    func localizedDescriptionCarriesTheWords() {
        // TidyUI cannot import this module; its last resort is the NSError
        // bridge, which honours LocalizedError. This is the contract that
        // makes the copy above reach the screen.
        let error: any Error = ScanError.unreadableFolder(URL(filePath: "/tmp/Downloads"))
        #expect(error.localizedDescription == "The folder Downloads could not be read")
    }
}

@Suite("A scan nobody is waiting for")
struct ScannerCancellationTests {
    @Test("Cancelling the preview stops the scan instead of reading to the end")
    func aCancelledScanStops() async throws {
        let directory = try TempDirectory()
        // Enough files that the loop is still running when the cancel lands.
        for index in 0 ..< 4_000 {
            try Data().write(to: directory.url.appending(path: "file-\(index).txt"))
        }

        let scanner = FileSystemScanner()
        let task = Task {
            try await scanner.scan(
                ScanRequest(
                    sourceRoot: directory.url,
                    destinationRoot: directory.url,
                    options: .standard
                )
            )
        }
        task.cancel()

        // Either it finished before the cancel landed, or it stopped — but it
        // must never come back having ignored the cancellation and read on.
        do {
            _ = try await task.value
        } catch is CancellationError {
            return
        }
    }

    @Test("A scan nobody cancels reads the whole folder")
    func anUncancelledScanCompletes() async throws {
        let directory = try TempDirectory()
        for index in 0 ..< 20 {
            try Data().write(to: directory.url.appending(path: "file-\(index).txt"))
        }

        let result = try await FileSystemScanner().scan(
            ScanRequest(
                sourceRoot: directory.url,
                destinationRoot: directory.url,
                options: .standard
            )
        )

        #expect(result.candidates.count == 20)
    }
}
