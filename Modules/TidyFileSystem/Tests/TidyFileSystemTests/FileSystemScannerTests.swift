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
