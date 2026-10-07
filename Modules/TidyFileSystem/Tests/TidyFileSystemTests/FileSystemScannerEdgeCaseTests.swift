import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

private func scanFolder(_ root: URL, recursive: Bool = false) async throws -> ScanResult {
    try await FileSystemScanner().scan(
        ScanRequest(sourceRoot: root, options: TidyOptions(includesSubfolders: recursive), readsPixelSizes: false, exclusions: .standard)
    )
}

@Suite("FileSystemScanner — how deep it reads")
struct ScannerDepthTests {
    @Test("A recursive scan lists each subfolder as well as what it holds, at any depth")
    func recursiveScanListsFoldersAndContents() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("top.txt")
        try directory.makeFile("a/b/c/deep.txt")
        try directory.makeDirectory("empty")

        let result = try await scanFolder(directory.url, recursive: true)

        #expect(result.candidates.map(\.relativePath) == [
            "a", "a/b", "a/b/c", "a/b/c/deep.txt", "empty", "top.txt",
        ])
        #expect(result.candidates.filter(\.isDirectory).map(\.relativePath) == ["a", "a/b", "a/b/c", "empty"])
    }

    @Test("A package inside a subfolder is one item, however deep the scan goes")
    func nestedPackageIsOpaque() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Apps/Tool.app/Contents/Info.plist")
        try directory.makeFile("Apps/Old.bundle/Contents/Resources/data.bin")

        let paths = try await scanFolder(directory.url, recursive: true).candidates.map(\.relativePath)

        #expect(paths == ["Apps", "Apps/Old.bundle", "Apps/Tool.app"])
    }

    @Test("A shallow scan lists subfolders and packages by name and nothing inside them")
    func shallowScanStopsAtTheFirstLevel() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Folder/inside.txt")
        try directory.makeFile("Tool.app/Contents/Info.plist")

        let candidates = try await scanFolder(directory.url).candidates

        #expect(candidates.map(\.relativePath) == ["Folder", "Tool.app"])
        #expect(candidates.first { $0.relativePath == "Tool.app" }?.isPackage == true)
    }
}

@Suite("FileSystemScanner — however the folder is spelled")
struct ScannerRootSpellingTests {
    @Test(
        "Paths come out relative to the folder, whichever way its path was written",
        arguments: ["plain", "trailing slash", "dot dot", "dot", "canonical"]
    )
    func rootSpellings(spelling: String) async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Root/photo.png")
        try directory.makeFile("Root/Sub/nested.txt")
        let root = directory.url.appending(path: "Root", directoryHint: .isDirectory)
        let canonical = try #require(try root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let spelled = switch spelling {
        case "trailing slash": URL(fileURLWithPath: root.path + "/")
        case "dot dot": URL(fileURLWithPath: directory.url.path + "/Root/Sub/../../Root")
        case "dot": URL(fileURLWithPath: directory.url.path + "/./Root")
        case "canonical": URL(fileURLWithPath: canonical)
        default: root
        }

        let result = try await scanFolder(spelled, recursive: true)

        #expect(result.candidates.map(\.relativePath) == ["Sub", "Sub/nested.txt", "photo.png"])
        #expect(result.unreadableItems.isEmpty)
    }

    @Test("A folder named in composed form is read when the disk holds it decomposed")
    func composedRootForDecomposedFolder() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Cafe\u{301}/menu.txt")

        let result = try await scanFolder(directory.url.appending(path: "Caf\u{E9}", directoryHint: .isDirectory))

        #expect(result.candidates.map(\.relativePath) == ["menu.txt"])
        #expect(result.unreadableItems.isEmpty)
    }

    @Test("A name comes back spelled exactly as it is stored, composed or decomposed")
    func namesKeepTheirStoredSpelling() async throws {
        let directory = try TempDirectory()
        let decomposed = "e\u{301}te\u{301}.txt"
        let composed = "Z\u{17C}\u{F3}\u{142}w.txt"
        // Straight through the system call: Foundation decomposes a name on its
        // way to the disk, and this has to be a name stored composed.
        for name in [decomposed, composed] {
            let descriptor = open(directory.url.path + "/" + name, O_CREAT | O_WRONLY, 0o644)
            #expect(descriptor >= 0)
            close(descriptor)
        }

        let paths = try await scanFolder(directory.url).candidates.map(\.relativePath)

        // `String ==` would call either spelling equal to the other; a rule or
        // an undo that names the file has to name the one that is there.
        #expect(Set(paths.map { Array($0.unicodeScalars) }) == [Array(decomposed.unicodeScalars), Array(composed.unicodeScalars)])
    }

    @Test("A name of the longest length the volume allows is read")
    func longestNameIsRead() async throws {
        let directory = try TempDirectory()
        let name = String(repeating: "a", count: 251) + ".txt"
        try directory.makeFile(name, contents: "long")

        let candidate = try #require(try await scanFolder(directory.url).candidates.first)

        #expect(candidate.relativePath == name)
        #expect(candidate.byteSize == 4)
    }
}

@Suite("FileSystemScanner — what it reads about each file")
struct ScannerMetadataTests {
    @Test("A file hidden by its flag is hidden, as is a dot file, and nothing else")
    func hiddenFlagAndDotFiles() async throws {
        let directory = try TempDirectory()
        try directory.makeFile(".env")
        let flagged = try directory.makeFile("flagged.txt")
        try directory.makeFile("visible.txt")
        var values = URLResourceValues()
        values.isHidden = true
        var flaggedURL = flagged
        try flaggedURL.setResourceValues(values)

        let hidden = try await scanFolder(directory.url).candidates.filter(\.isHidden).map(\.relativePath)

        #expect(hidden == [".env", "flagged.txt"])
    }

    @Test("A Finder alias is read as an alias, not as what it points at")
    func aliasIsAnAlias() async throws {
        let directory = try TempDirectory()
        let target = try directory.makeFile("Elsewhere/report.pdf")
        let data = try target.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(data, to: directory.url.appending(path: "report alias"))

        let alias = try #require(try await scanFolder(directory.url).candidates.first { $0.relativePath == "report alias" })

        #expect(alias.type?.identifier == "com.apple.alias-file")
        #expect(alias.type?.conforms(to: "com.adobe.pdf") == false)
        #expect(!alias.isSymbolicLink)
    }

    @Test("A link to a file is a link, and is not given the file's size or kind")
    func linkToAFileIsALink() async throws {
        let directory = try TempDirectory()
        let target = try directory.makeFile("Elsewhere/big.pdf", contents: String(repeating: "x", count: 5_000))
        try FileManager.default.createSymbolicLink(at: directory.url.appending(path: "big link.pdf"), withDestinationURL: target)

        let link = try #require(try await scanFolder(directory.url).candidates.first { $0.relativePath == "big link.pdf" })

        #expect(link.isSymbolicLink)
        #expect(link.byteSize < 5_000)
        #expect(link.type?.conforms(to: "com.adobe.pdf") != true)
    }

    @Test("A file with no extension has a kind all the same")
    func extensionlessFileHasAType() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("README")

        let candidate = try #require(try await scanFolder(directory.url).candidates.first)

        #expect(candidate.type?.conforms(to: "public.data") == true)
    }
}

@Suite("FileSystemScanner — the inventory at its edges")
struct InventoryEdgeTests {
    private let scanner = FileSystemScanner()

    @Test("A file where a category folder should be is reported as a place it could not look into")
    func fileWhereAFolderShouldBe() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images", contents: "not a folder")

        let result = await scanner.inventory(at: directory.url, directories: ["Images"])

        #expect(result.unreadableItems == ["Images"])
        #expect(result.inventory.contains("Images", in: ""))
    }

    @Test("A destination that does not exist at all has nothing to clash with")
    func missingDestinationRoot() async throws {
        let directory = try TempDirectory()

        let result = await scanner.inventory(
            at: directory.url.appending(path: "Not Yet", directoryHint: .isDirectory),
            directories: ["Images"]
        )

        #expect(result.unreadableItems.isEmpty)
        #expect(!result.inventory.contains("photo.png", in: "Images"))
    }

    @Test("A package at the destination is not looked inside")
    func packagesAreNotInventoried() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Tool.app/Contents/Info.plist")
        try directory.makeFile("Images/photo.png")

        let result = await scanner.inventory(at: directory.url, directories: [])

        #expect(result.inventory.contains("Tool.app", in: ""))
        #expect(!result.inventory.contains("Contents", in: "Tool.app"))
        #expect(result.inventory.contains("photo.png", in: "Images"))
    }

    @Test(
        "A folder no rule aims at is filled in when it can be, and not reported when it cannot",
        .enabled(if: getuid() != 0, "root reads the folder this test needs to be unreadable")
    )
    func unaimedUnreadableFolderIsNotReported() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Private/secret.txt")
        let locked = directory.url.appending(path: "Private", directoryHint: .isDirectory)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let result = await scanner.inventory(at: directory.url, directories: ["Images"])

        #expect(result.unreadableItems.isEmpty)
        #expect(result.inventory.contains("Private", in: ""))
    }

    @Test("A name stored decomposed clashes with the same name composed, in any case")
    func decomposedNamesClash() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Documents/Cafe\u{301} Menu.pdf")

        let result = await scanner.inventory(at: directory.url, directories: ["Documents"])

        #expect(result.inventory.contains("Caf\u{E9} Menu.pdf", in: "Documents"))
        #expect(result.inventory.contains("CAF\u{C9} MENU.PDF", in: "documents"))
    }

    @Test("A directory asked for twice is listed once and answers the same")
    func duplicateDirectoriesAreListedOnce() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Media/Images/photo.png")

        let result = await scanner.inventory(at: directory.url, directories: ["Media/Images", "Media/Images", ""])

        #expect(result.inventory.contains("photo.png", in: "Media/Images"))
        #expect(result.inventory.contains("Media", in: ""))
        #expect(result.unreadableItems.isEmpty)
    }

    @Test("Hidden files at the destination are clashes too")
    func hiddenFilesAreInventoried() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Documents/.notes")

        let result = await scanner.inventory(at: directory.url, directories: ["Documents"])

        #expect(result.inventory.contains(".notes", in: "Documents"))
    }
}

@Suite("FileSystemScanner — folders it lists but does not enter")
struct ScannerSkippedFolderTests {
    private func scan(
        _ root: URL,
        exclusions: ExclusionPolicy = .standard,
        skipping: Set<String> = []
    ) async throws -> [String] {
        try await FileSystemScanner().scan(
            ScanRequest(
                sourceRoot: root,
                options: TidyOptions(includesSubfolders: true),
                readsPixelSizes: false,
                exclusions: exclusions,
                skippedSubtrees: skipping
            )
        ).candidates.map(\.relativePath)
    }

    @Test("A hidden folder is listed, so the plan can say it is left alone, and not entered")
    func hiddenFolderNotEntered() async throws {
        let directory = try TempDirectory()
        try directory.makeFile(".git/objects/ab/cdef")
        try directory.makeFile(".git/config")
        try directory.makeFile("photo.png")

        let paths = try await scan(directory.url)

        #expect(paths == [".git", "photo.png"])
    }

    @Test("With hidden files tidied, a hidden folder is entered like any other")
    func hiddenFolderEnteredWhenAsked() async throws {
        let directory = try TempDirectory()
        try directory.makeFile(".git/config")

        let paths = try await scan(directory.url, exclusions: ExclusionPolicy(skipsHiddenFiles: false))

        #expect(paths == [".git", ".git/config"])
    }

    @Test("A folder left out by a name pattern is listed and not entered")
    func patternFolderNotEntered() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("site/node_modules/pkg/logo.png")
        try directory.makeFile("site/hero.png")

        let paths = try await scan(directory.url, exclusions: ExclusionPolicy(ignoredNameGlobs: ["node_modules"]))

        #expect(paths == ["site", "site/hero.png", "site/node_modules"])
    }

    @Test("A folder the request names to skip is neither listed nor entered")
    func skippedSubtreeNotListed() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Sorted/Images/a.png")
        try directory.makeFile("b.png")

        let paths = try await scan(directory.url, skipping: ["Sorted"])

        #expect(paths == ["b.png"])
    }
}
