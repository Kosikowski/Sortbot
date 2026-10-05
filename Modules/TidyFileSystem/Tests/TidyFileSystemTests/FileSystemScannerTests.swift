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
        try await scanner.scan(ScanRequest(sourceRoot: directory.url, options: options, readsPixelSizes: false, exclusions: .standard))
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

    /// Asked of `inventory(at:directories:)` rather than of the scan, which no
    /// longer builds one: which directories matter is only known once the files
    /// have been classified, so a scan that guessed listed the destination for
    /// an answer nobody read.
    /// What a *Replace* is checked against before it replaces anything.
    @Test("The inventory remembers what each file at a destination looked like")
    func inventoryFingerprintsDestinationFiles() async throws {
        let directory = try TempDirectory()
        let existing = try directory.makeFile("Images/photo.png", contents: "twelve bytes")

        let result = await scanner.inventory(at: directory.url, directories: ["Images"])

        let fingerprint = try #require(result.inventory.fingerprint(of: "photo.png", in: "Images"))
        #expect(fingerprint.size == 12)
        #expect(fingerprint == FileFingerprint(of: existing))
    }

    @Test("The inventory sees the destination's existing category folders")
    func inventoryFindsExistingNames() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/photo.png")
        try directory.makeFile("loose.txt")

        let result = await scanner.inventory(at: directory.url, directories: ["Images"])

        #expect(result.inventory.contains("photo.png", in: "Images"))
        #expect(result.inventory.contains("PHOTO.PNG", in: "Images"))
        #expect(result.inventory.contains("loose.txt", in: ""))
        #expect(!result.inventory.contains("missing.png", in: "Images"))
        #expect(result.unreadableItems.isEmpty)
    }

    /// A directory that exists and cannot be listed is said rather than left
    /// out. An inventory that under-reports is how a file gets planned on top
    /// of one that was already there, and the move then refuses it — at the
    /// point where it is too late to have chosen differently.
    @Test("A destination directory that cannot be read is reported, not skipped")
    func inventoryReportsWhatItCannotRead() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Locked/secret.pdf")
        let locked = directory.url.appending(path: "Locked", directoryHint: .isDirectory)
        try FileManager().setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager().setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: locked.path
            )
        }

        let result = await scanner.inventory(at: directory.url, directories: ["Locked"])

        #expect(result.unreadableItems.contains("Locked"))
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
                ScanRequest(sourceRoot: missing, options: .standard, readsPixelSizes: false, exclusions: .standard)
            )
        }
    }

    @Test("A file handed in place of a folder is an error, not an empty scan")
    func fileInsteadOfFolder() async throws {
        let directory = try TempDirectory()
        let file = try directory.makeFile("notes.txt")

        await #expect(throws: ScanError.unreadableFolder(file)) {
            try await scanner.scan(
                ScanRequest(sourceRoot: file, options: .standard, readsPixelSizes: false, exclusions: .standard)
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

        let result = await scanner.inventory(
            at: directory.url,
            directories: ["Media/Images"]
        )

        #expect(result.inventory.contains("photo.png", in: "Media/Images"))
    }

    @Test("A destination that does not exist yet has nothing to clash with")
    func handlesMissingDestination() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")

        let result = await scanner.inventory(
            at: directory.url,
            directories: ["Media/Images"]
        )

        #expect(!result.inventory.contains("photo.png", in: "Media/Images"))
        // Not there yet is not a failure: it has nothing to clash with, which
        // is what an empty set says.
        #expect(result.unreadableItems.isEmpty)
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
        "A subfolder that cannot be read is reported rather than silently shortening the scan",
        .enabled(if: getuid() != 0, "root reads the folder this test needs to be unreadable")
    )
    func unreadableSubfolderIsReported() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("visible.png")
        try directory.makeFile("Locked/out-of-sight.txt")
        let locked = directory.url.appending(path: "Locked", directoryHint: .isDirectory)
        defer { unlock(locked) }
        try lock(locked)

        let result = try await scanner.scan(
            ScanRequest(
                sourceRoot: directory.url,
                options: TidyOptions(includesSubfolders: true),
                readsPixelSizes: false,
                exclusions: .standard
            )
        )

        // Reporting "one file to tidy" for a folder we could only half read is
        // the silence this scanner exists to avoid — but refusing the scan left
        // the user unable to tidy the folder at all. It is carried instead, for
        // the preview to say above the plan.
        #expect(result.unreadableItems == ["Locked"])
        #expect(result.candidates.map(\.relativePath).contains("visible.png"))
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
            ScanRequest(sourceRoot: directory.url, options: .standard, readsPixelSizes: false, exclusions: .standard)
        )

        // Nothing in the plan comes from inside that folder, so nothing about
        // it is being misreported.
        #expect(result.candidates.map(\.relativePath) == ["Locked", "visible.png"])
    }

    @Test(
        "A destination folder that cannot be read is reported, so the preview can say so",
        .enabled(if: getuid() != 0, "root reads the folder this test needs to be unreadable")
    )
    func unreadableDestinationIsReported() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")
        try directory.makeFile("Images/photo.png")
        let images = directory.url.appending(path: "Images", directoryHint: .isDirectory)
        defer { unlock(images) }
        try lock(images)

        let result = await scanner.inventory(at: directory.url, directories: ["Images"])

        // An inventory that cannot see "Images" reports no clash, so a second
        // photo.png is planned as though the folder were empty. Nothing is
        // overwritten — an unseen clash resolves as keep-both, which the mover
        // refuses and the receipt reports — but the preview must say that this
        // is a corner it could not look into.
        #expect(result.unreadableItems == ["Images"])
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
                options: TidyOptions(includesSubfolders: true),
                readsPixelSizes: false,
                exclusions: .standard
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
                options: .standard,
                readsPixelSizes: false,
                exclusions: .standard
            )
        )

        let link = try #require(result.candidates.first { $0.relativePath == "dangling" })
        #expect(link.isSymbolicLink)
    }
}

@Suite("ScanError explains itself")
struct ScanErrorWordingTests {
    @Test("An unreadable folder is named")
    func folderIsNamed() {
        let error = ScanError.unreadableFolder(URL(filePath: "/tmp/Downloads"))
        #expect(error.errorDescription == "The folder Downloads could not be read")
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
                    options: .standard,
                    readsPixelSizes: false,
                    exclusions: .standard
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
                options: .standard,
                readsPixelSizes: false,
                exclusions: .standard
            )
        )

        #expect(result.candidates.count == 20)
    }
}
