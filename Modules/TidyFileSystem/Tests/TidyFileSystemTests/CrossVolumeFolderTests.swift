import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

/// A folder of twelve files and one nested folder, as a package or a folder
/// moved with "Move folders" on would be.
private func makePackage(in directory: TempDirectory) throws -> URL {
    for index in 0 ..< 12 {
        try directory.makeFile("Pkg.pkg/f\(index).txt", contents: "file \(index)")
    }
    try directory.makeFile("Pkg.pkg/sub/inner.txt", contents: "inner")
    return directory.url.appending(path: "Pkg.pkg", directoryHint: .isDirectory)
}

private func names(in folder: URL) throws -> Set<String> {
    let base = folder.standardizedFileURL.path
    let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [])
    var found: Set<String> = []
    while let item = items?.nextObject() as? URL {
        found.insert(String(item.standardizedFileURL.path.dropFirst(base.count + 1)))
    }
    return found
}

private let everything: Set<String> = Set((0 ..< 12).map { "f\($0).txt" } + ["sub", "sub/inner.txt"])

/// `copyVerifyDelete` directly, as `CrossVolumeCopyTests` does: reaching it
/// through `perform` needs a second volume.
@Suite("FileSystemMover — a folder moved between volumes")
struct CrossVolumeFolderTests {
    @Test("A folder with a locked file deep inside is left alone, and nothing is copied")
    func lockedFileInside() throws {
        let directory = try TempDirectory()
        let source = try makePackage(in: directory)
        let locked = source.appending(path: "sub/inner.txt")
        let copy = directory.url.appending(path: "Moved.pkg", directoryHint: .isDirectory)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path) }

        #expect(throws: MoveError.originalNotRemovable(source, blocker: "inner.txt")) {
            try FileSystemMover.copyVerifyDelete(from: source, to: copy, fileManager: FileManager())
        }

        #expect(try names(in: source) == everything)
        #expect(!directory.exists("Moved.pkg"))
    }

    @Test(
        "A folder with a read-only folder inside is left alone, and nothing is copied",
        .enabled(if: getuid() != 0, "root can write into a read-only folder")
    )
    func readOnlyFolderInside() throws {
        let directory = try TempDirectory()
        let source = try makePackage(in: directory)
        let readOnly = source.appending(path: "sub", directoryHint: .isDirectory)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.path) }
        let copy = directory.url.appending(path: "Moved.pkg", directoryHint: .isDirectory)

        #expect(throws: MoveError.originalNotRemovable(source, blocker: "sub")) {
            try FileSystemMover.copyVerifyDelete(from: source, to: copy, fileManager: FileManager())
        }

        #expect(try names(in: source) == everything)
        #expect(!directory.exists("Moved.pkg"))
    }

    @Test("An original that fails part-way through removal is made whole from the copy, and the copy goes")
    func partialRemovalIsUndone() throws {
        let directory = try TempDirectory()
        let source = try makePackage(in: directory)
        let copy = directory.url.appending(path: "Moved.pkg", directoryHint: .isDirectory)
        struct Stopped: Error, Equatable {}

        #expect(throws: Stopped()) {
            try FileSystemMover.copyVerifyDelete(
                from: source,
                to: copy,
                fileManager: FileManager(),
                removeOriginal: { folder in
                    // What `removeItem` does when it meets something it cannot
                    // delete: some of the contents are already gone.
                    for index in 0 ..< 6 {
                        try FileManager.default.removeItem(at: folder.appending(path: "f\(index).txt"))
                    }
                    try FileManager.default.removeItem(at: folder.appending(path: "sub"))
                    throw Stopped()
                }
            )
        }

        #expect(try names(in: source) == everything)
        for index in 0 ..< 12 {
            #expect(try directory.contents(of: "Pkg.pkg/f\(index).txt") == "file \(index)")
        }
        #expect(try directory.contents(of: "Pkg.pkg/sub/inner.txt") == "inner")
        #expect(!directory.exists("Moved.pkg"))
    }

    @Test(
        "An original that cannot be made whole again keeps the complete copy, and names both places",
        .enabled(if: getuid() != 0, "root can write into a read-only folder")
    )
    func copyKeptWhenOriginalCannotBeRestored() throws {
        let directory = try TempDirectory()
        let source = try makePackage(in: directory)
        let copy = directory.url.appending(path: "Moved.pkg", directoryHint: .isDirectory)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.path) }

        #expect(throws: MoveError.originalPartlyRemoved(original: source, copy: copy)) {
            try FileSystemMover.copyVerifyDelete(
                from: source,
                to: copy,
                fileManager: FileManager(),
                removeOriginal: { folder in
                    for index in 0 ..< 6 {
                        try FileManager.default.removeItem(at: folder.appending(path: "f\(index).txt"))
                    }
                    // Nothing can be put back into it now.
                    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
                    throw CocoaError(.fileWriteNoPermission)
                }
            )
        }

        // Every file is somewhere: all of them in the copy.
        #expect(try names(in: copy) == everything)
        #expect(try directory.contents(of: "Moved.pkg/f0.txt") == "file 0")
    }

    @Test("A single file whose removal fails leaves no copy behind")
    func singleFileRemovalFails() throws {
        let directory = try TempDirectory()
        let source = try directory.makeFile("photo.png", contents: "bytes")
        let copy = directory.url.appending(path: "copied.png", directoryHint: .notDirectory)
        struct Stopped: Error, Equatable {}

        #expect(throws: Stopped()) {
            try FileSystemMover.copyVerifyDelete(
                from: source, to: copy, fileManager: FileManager(),
                removeOriginal: { _ in throw Stopped() }
            )
        }
        #expect(try directory.contents(of: "photo.png") == "bytes")
        #expect(!directory.exists("copied.png"))
    }

    @Test("A folder that moves arrives whole, with the dates it was created on")
    func folderArrivesWithCreationDates() throws {
        let directory = try TempDirectory()
        let source = try makePackage(in: directory)
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        for path in ["", "f0.txt", "sub/inner.txt"] {
            var item = source.appending(path: path)
            var values = URLResourceValues()
            values.creationDate = old
            try item.setResourceValues(values)
        }
        let copy = directory.url.appending(path: "Moved.pkg", directoryHint: .isDirectory)

        try FileSystemMover.copyVerifyDelete(from: source, to: copy, fileManager: FileManager())

        #expect(!directory.exists("Pkg.pkg"))
        #expect(try names(in: copy) == everything)
        for path in ["", "f0.txt", "sub/inner.txt"] {
            let created = try copy.appending(path: path).resourceValues(forKeys: [.creationDateKey]).creationDate
            #expect(created == old, "creation date lost for \(path)")
        }
    }

    @Test("A folder's summary counts every item inside it, hidden ones too, and the bytes of its files")
    func summaryCountsEverything() throws {
        let directory = try TempDirectory()
        try directory.makeFile("Box/a.txt", contents: "12345")
        try directory.makeFile("Box/.hidden", contents: "123")
        try directory.makeFile("Box/inner/b.txt", contents: "1")

        let summary = try FileSystemMover.summary(of: directory.url.appending(path: "Box", directoryHint: .isDirectory))

        // The folder, two files, one folder and the file inside it.
        #expect(summary == FileSystemMover.Summary(items: 5, bytes: 9))
    }
}

@Suite("FileSystemMover — whether a file can leave before anything is touched")
struct LeavingTests {
    private func operation(_ resolution: ConflictResolution, expecting: FileFingerprint? = nil) -> FileOperation {
        FileOperation(
            sourceRelativePath: "photo.png",
            destinationRelativePath: "Images/photo.png",
            resolution: resolution,
            expectedAtDestination: expecting
        )
    }

    @Test("A Replace whose source has gone sends nothing to the Trash")
    func goneSourceTrashesNothing() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        let existing = try directory.makeFile("Images/photo.png", contents: "old")
        let seen = try #require(FileFingerprint(of: existing))

        let outcome = try await FileSystemMover(trash: trash.trash).perform(
            MoveRequest(operations: [operation(.replace, expecting: seen)], sourceRoot: directory.url, destinationRoot: directory.url)
        )

        #expect(outcome.completed.isEmpty)
        #expect(outcome.failures.first?.reason == MoveError.sourceGone(
            directory.url.appending(path: "photo.png", directoryHint: .notDirectory)
        ).description)
        #expect(try trash.trashedContents().isEmpty)
        #expect(try directory.contents(of: "Images/photo.png") == "old")
    }

    @Test("A Replace whose source is locked sends nothing to the Trash")
    func lockedSourceTrashesNothing() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        let source = try directory.makeFile("photo.png", contents: "new")
        let existing = try directory.makeFile("Images/photo.png", contents: "old")
        let seen = try #require(FileFingerprint(of: existing))
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: source.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: source.path) }

        let outcome = try await FileSystemMover(trash: trash.trash).perform(
            MoveRequest(operations: [operation(.replace, expecting: seen)], sourceRoot: directory.url, destinationRoot: directory.url)
        )

        #expect(outcome.completed.isEmpty)
        #expect(try trash.trashedContents().isEmpty)
        #expect(try directory.contents(of: "Images/photo.png") == "old")
        #expect(try directory.contents(of: "photo.png") == "new")
    }

    @Test("A Replace that carries no picture of the file in the way replaces nothing")
    func replaceWithoutFingerprint() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("photo.png", contents: "new")
        try directory.makeFile("Images/photo.png", contents: "old")

        let outcome = try await FileSystemMover(trash: trash.trash).perform(
            MoveRequest(operations: [operation(.replace)], sourceRoot: directory.url, destinationRoot: directory.url)
        )

        #expect(outcome.completed.isEmpty)
        #expect(try trash.trashedContents().isEmpty)
        #expect(try directory.contents(of: "Images/photo.png") == "old")
    }

    @Test("A folder level made before a deeper one failed is still recorded, so undo can remove it")
    func partialChainIsRecorded() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png")
        // A component no volume will take: the chain fails at its second level.
        let tooLong = String(repeating: "x", count: 300)

        let outcome = try await FileSystemMover().perform(
            MoveRequest(
                operations: [FileOperation(
                    sourceRelativePath: "photo.png",
                    destinationRelativePath: "Made/\(tooLong)/photo.png",
                    resolution: .keepBoth
                )],
                sourceRoot: directory.url,
                destinationRoot: directory.url
            )
        )

        #expect(outcome.failures.count == 1)
        #expect(directory.exists("Made"))
        #expect(outcome.createdDirectories == ["Made"])
    }
}

@Suite("FileSystemMover — folders an undo empties")
struct EmptiedFolderTests {
    @Test("A folder holding only the Finder's .DS_Store is removed")
    func finderMetadataOnly() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/.DS_Store", contents: "finder")

        await FileSystemMover().removeEmptyDirectories(["Images"], under: directory.url)

        #expect(!directory.exists("Images"))
    }

    @Test("A folder holding a .DS_Store and anything else is kept, .DS_Store and all")
    func finderMetadataAndMore() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/.DS_Store", contents: "finder")
        try directory.makeFile("Images/mine.png", contents: "user's")

        await FileSystemMover().removeEmptyDirectories(["Images"], under: directory.url)

        #expect(directory.exists("Images/mine.png"))
        #expect(directory.exists("Images/.DS_Store"))
    }

    @Test("A folder holding some other single hidden file is kept")
    func otherHiddenFileKept() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/.localized", contents: "")

        await FileSystemMover().removeEmptyDirectories(["Images"], under: directory.url)

        #expect(directory.exists("Images/.localized"))
    }
}
