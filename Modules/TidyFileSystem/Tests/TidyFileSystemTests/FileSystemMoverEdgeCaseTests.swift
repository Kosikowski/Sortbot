import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyFileSystem

private func moveOperation(
    _ source: String,
    _ destination: String,
    resolution: ConflictResolution = .keepBoth
) -> FileOperation {
    FileOperation(sourceRelativePath: source, destinationRelativePath: destination, resolution: resolution)
}

private func performMoves(
    _ operations: [FileOperation],
    in directory: TempDirectory,
    mover: FileSystemMover = FileSystemMover()
) async throws -> MoveOutcome {
    try await mover.perform(
        MoveRequest(operations: operations, sourceRoot: directory.url, destinationRoot: directory.url)
    )
}

private func setLocked(_ isLocked: Bool, _ url: URL) {
    try? FileManager.default.setAttributes([.immutable: isLocked], ofItemAtPath: url.path)
}

private func setPermissions(_ permissions: Int, _ url: URL) {
    try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
}

@Suite("FileSystemMover — names the volume folds together")
struct MoverNameFoldingTests {
    @Test(
        "A name taken in another case is taken, and neither file is touched",
        arguments: [ConflictResolution.keepBoth, .skip]
    )
    func caseInsensitiveClash(resolution: ConflictResolution) async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Report.pdf", contents: "incoming")
        try directory.makeFile("Documents/report.pdf", contents: "already there")

        let outcome = try await performMoves(
            [moveOperation("Report.pdf", "Documents/Report.pdf", resolution: resolution)],
            in: directory
        )

        #expect(outcome.completed.isEmpty)
        #expect(outcome.failures.first?.reason == MoveError.destinationOccupied(
            directory.url.appending(path: "Documents/Report.pdf", directoryHint: .notDirectory)
        ).description)
        #expect(try directory.contents(of: "Report.pdf") == "incoming")
        #expect(try directory.names(in: "Documents") == ["report.pdf"])
        #expect(try directory.contents(of: "Documents/report.pdf") == "already there")
    }

    @Test("Replacing a name taken in another case trashes that file and keeps the incoming spelling")
    func caseInsensitiveReplace() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        try directory.makeFile("Report.pdf", contents: "incoming")
        let existing = try directory.makeFile("Documents/report.pdf", contents: "already there")
        let seen = try #require(FileFingerprint(of: existing))

        let outcome = try await performMoves(
            [FileOperation(
                sourceRelativePath: "Report.pdf",
                destinationRelativePath: "Documents/Report.pdf",
                resolution: .replace,
                expectedAtDestination: seen
            )],
            in: directory,
            mover: FileSystemMover(trash: trash.trash)
        )

        #expect(outcome.completed.count == 1)
        #expect(try directory.names(in: "Documents") == ["Report.pdf"])
        #expect(try directory.contents(of: "Documents/Report.pdf") == "incoming")
        #expect(try trash.trashedContents() == ["already there"])
    }

    @Test("A file stored decomposed is found, and moved, under its composed spelling")
    func composedNameFindsDecomposedFile() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Cafe\u{301}.txt", contents: "menu")

        let outcome = try await performMoves(
            [moveOperation("Caf\u{E9}.txt", "Documents/Caf\u{E9}.txt")],
            in: directory
        )

        #expect(outcome.failures.isEmpty)
        #expect(try directory.contents(of: "Documents/Cafe\u{301}.txt") == "menu")
        #expect(!directory.exists("Caf\u{E9}.txt"))
    }

    @Test("A composed name clashes with the same name stored decomposed")
    func composedAndDecomposedClash() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Caf\u{E9}.txt", contents: "incoming")
        try directory.makeFile("Documents/Cafe\u{301}.txt", contents: "already there")

        let outcome = try await performMoves(
            [moveOperation("Caf\u{E9}.txt", "Documents/Caf\u{E9}.txt")],
            in: directory
        )

        #expect(outcome.completed.isEmpty)
        #expect(try directory.contents(of: "Documents/Cafe\u{301}.txt") == "already there")
        #expect(try directory.contents(of: "Caf\u{E9}.txt") == "incoming")
    }

    @Test("Two moves in one plan aimed at one name: the first lands, the second stays put")
    func secondMoveToTheSameNameIsRefused() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("a/photo.png", contents: "first")
        try directory.makeFile("b/Photo.png", contents: "second")

        let outcome = try await performMoves(
            [
                moveOperation("a/photo.png", "Images/photo.png"),
                moveOperation("b/Photo.png", "Images/photo.png"),
            ],
            in: directory
        )

        #expect(outcome.completed.map(\.operation.sourceRelativePath) == ["a/photo.png"])
        #expect(outcome.failures.map(\.operation.sourceRelativePath) == ["b/Photo.png"])
        #expect(try directory.contents(of: "Images/photo.png") == "first")
        #expect(try directory.contents(of: "b/Photo.png") == "second")
    }
}

@Suite("FileSystemMover — when the place a file is going is wrong")
struct MoverBlockedDestinationTests {
    @Test("A file where a category folder should be fails that move alone")
    func fileInPlaceOfAFolder() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "image")
        try directory.makeFile("Images", contents: "not a folder")
        try directory.makeFile("notes.txt", contents: "text")

        let outcome = try await performMoves(
            [
                moveOperation("photo.png", "Images/photo.png"),
                moveOperation("notes.txt", "Documents/notes.txt"),
            ],
            in: directory
        )

        #expect(outcome.failures.map(\.operation.sourceRelativePath) == ["photo.png"])
        #expect(outcome.completed.map(\.operation.sourceRelativePath) == ["notes.txt"])
        #expect(outcome.createdDirectories == ["Documents"])
        #expect(try directory.contents(of: "photo.png") == "image")
        #expect(try directory.contents(of: "Images") == "not a folder")
    }

    @Test("A folder made for a file that then could not move is still reported, so undo can clear it")
    func folderMadeForAFailedMoveIsReported() async throws {
        let directory = try TempDirectory()

        let outcome = try await performMoves([moveOperation("vanished.png", "Images/vanished.png")], in: directory)

        #expect(outcome.failures.count == 1)
        #expect(outcome.createdDirectories == ["Images"])
    }

    @Test(
        "A category folder it may not write into leaves the file where it was",
        .enabled(if: getuid() != 0, "root writes into the folder this test needs to be read-only")
    )
    func readOnlyDestinationFolder() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "image")
        let images = try directory.makeDirectory("Images")
        setPermissions(0o555, images)
        defer { setPermissions(0o755, images) }

        let outcome = try await performMoves([moveOperation("photo.png", "Images/photo.png")], in: directory)

        #expect(outcome.completed.isEmpty)
        #expect(outcome.failures.first?.reason.isEmpty == false)
        #expect(try directory.contents(of: "photo.png") == "image")
        #expect(try directory.names(in: "Images").isEmpty)
    }

    @Test("A source folder it may not take files out of leaves the file where it was",
          .enabled(if: getuid() != 0, "root writes into the folder this test needs to be read-only"))
    func readOnlySourceFolder() async throws {
        let directory = try TempDirectory()
        let inbox = try directory.makeDirectory("Inbox")
        try directory.makeFile("Inbox/photo.png", contents: "image")
        setPermissions(0o555, inbox)
        defer { setPermissions(0o755, inbox) }

        let outcome = try await performMoves([moveOperation("Inbox/photo.png", "Images/photo.png")], in: directory)

        #expect(outcome.completed.isEmpty)
        #expect(try directory.contents(of: "Inbox/photo.png") == "image")
        #expect(!directory.exists("Images/photo.png"))
    }

    @Test("An undo whose original place is taken leaves the file where the tidy put it")
    func undoIntoAnOccupiedPlace() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Images/photo.png", contents: "tidied")
        try directory.makeFile("photo.png", contents: "a new file of the same name")

        let outcome = try await performMoves(
            [moveOperation("Images/photo.png", "photo.png", resolution: .skip)],
            in: directory
        )

        #expect(outcome.completed.isEmpty)
        #expect(try directory.contents(of: "Images/photo.png") == "tidied")
        #expect(try directory.contents(of: "photo.png") == "a new file of the same name")
    }
}

@Suite("FileSystemMover — unusual names")
struct MoverUnusualNameTests {
    @Test(
        "A file of any legal name moves with its contents",
        arguments: [
            "colon:name.txt",
            "line\nbreak.txt",
            " leading space.txt",
            "trailing dot.",
            ".hidden",
            "no-extension",
            "emoji 📄.txt",
            "日本語の書類.pdf",
            "back\\slash.txt",
            "percent %20 and ?query#frag.txt",
        ]
    )
    func oddNamesMove(name: String) async throws {
        let directory = try TempDirectory()
        try directory.makeFile(name, contents: "contents")

        let outcome = try await performMoves([moveOperation(name, "Sorted/\(name)")], in: directory)

        #expect(outcome.failures.isEmpty)
        #expect(try directory.contents(of: "Sorted/\(name)") == "contents")
        #expect(!directory.exists(name))
    }

    @Test(
        "A name of 255 bytes moves; one of 256 fails alone and the file stays put",
        arguments: [
            (String(repeating: "a", count: 251) + ".txt", true),
            (String(repeating: "\u{E4}", count: 125) + "a.txt", true),
            (String(repeating: "a", count: 252) + ".txt", false),
            (String(repeating: "\u{E4}", count: 126) + ".txt", false),
        ]
    )
    func nameLengthLimit(name: String, fits: Bool) async throws {
        let directory = try TempDirectory()
        try directory.makeFile("short.txt", contents: "contents")

        let outcome = try await performMoves([moveOperation("short.txt", "Sorted/\(name)")], in: directory)

        #expect(outcome.completed.count == (fits ? 1 : 0))
        #expect(directory.exists("short.txt") == !fits)
        if fits {
            #expect(try directory.contents(of: "Sorted/\(name)") == "contents")
        } else {
            // Said as too long, not as Foundation's "invalid file name".
            #expect(outcome.failures.first?.reason == MoveError.nameTooLong(
                directory.url.appending(path: "short.txt", directoryHint: .notDirectory)
            ).description)
        }
    }

    @Test("Folders too deep for the disk fail that file alone, said as too long, and it stays put")
    func pathTooLong() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("photo.png", contents: "image")
        try directory.makeFile("other.png", contents: "other")
        // Six folders of 200 characters are past the 1,024 bytes a path may
        // be, though every name in it is well inside the 255 one may be.
        let deep = (1 ... 6).map { String(repeating: "\($0)", count: 200) }.joined(separator: "/")

        let outcome = try await performMoves(
            [moveOperation("photo.png", "\(deep)/photo.png"), moveOperation("other.png", "Images/other.png")],
            in: directory
        )

        #expect(outcome.completed.map(\.operation.sourceRelativePath) == ["other.png"])
        #expect(outcome.failures.map(\.operation.sourceRelativePath) == ["photo.png"])
        #expect(outcome.failures.first?.reason == MoveError.nameTooLong(
            directory.url.appending(path: "photo.png", directoryHint: .notDirectory)
        ).description)
        #expect(try directory.contents(of: "photo.png") == "image")
        #expect(try directory.contents(of: "Images/other.png") == "other")
    }

    @Test("Too long is found however deep in the error the system says it")
    func nameTooLongIsFoundUnderneath() {
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENAMETOOLONG))
        let wrapped = NSError(
            domain: NSCocoaErrorDomain,
            code: CocoaError.fileWriteInvalidFileName.rawValue,
            userInfo: [NSUnderlyingErrorKey: posix]
        )
        let twice = NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: wrapped])

        #expect(FileSystemMover.isNameTooLong(posix))
        #expect(FileSystemMover.isNameTooLong(wrapped))
        #expect(FileSystemMover.isNameTooLong(twice))
        #expect(FileSystemMover.isNameTooLong(POSIXError(.ENAMETOOLONG)))
        // An invalid name for any other reason is not called too long.
        #expect(!FileSystemMover.isNameTooLong(NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteInvalidFileName.rawValue)))
        #expect(!FileSystemMover.isNameTooLong(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))))
    }
}

@Suite("FileSystemMover — links, aliases and folders")
struct MoverLinkTests {
    @Test("A link to a file moves as the link, and the file it points at stays where it is")
    func linkToAFileMovesAsALink() async throws {
        let directory = try TempDirectory()
        let target = try directory.makeFile("Elsewhere/report.pdf", contents: "report")
        try FileManager.default.createSymbolicLink(
            at: directory.url.appending(path: "report link"),
            withDestinationURL: target
        )

        let outcome = try await performMoves([moveOperation("report link", "Links/report link")], in: directory)

        #expect(outcome.failures.isEmpty)
        let moved = directory.url.appending(path: "Links/report link").path
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: moved) == target.path)
        #expect(try directory.contents(of: "Elsewhere/report.pdf") == "report")
    }

    @Test("A link to a folder moves as the link, not the folder and all it holds")
    func linkToAFolderMovesAsALink() async throws {
        let directory = try TempDirectory()
        let target = try directory.makeDirectory("Projects")
        try directory.makeFile("Projects/plan.txt", contents: "plan")
        try FileManager.default.createSymbolicLink(
            at: directory.url.appending(path: "Projects link"),
            withDestinationURL: target
        )

        let outcome = try await performMoves([moveOperation("Projects link", "Links/Projects link")], in: directory)

        #expect(outcome.failures.isEmpty)
        let moved = directory.url.appending(path: "Links/Projects link").path
        #expect(try FileManager.default.attributesOfItem(atPath: moved)[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(try directory.contents(of: "Projects/plan.txt") == "plan")
    }

    @Test("A link whose target is gone moves as the link it is")
    func danglingLinkMoves() async throws {
        let directory = try TempDirectory()
        let nowhere = directory.url.appending(path: "never-existed")
        try FileManager.default.createSymbolicLink(at: directory.url.appending(path: "dangling"), withDestinationURL: nowhere)

        let outcome = try await performMoves([moveOperation("dangling", "Links/dangling")], in: directory)

        #expect(outcome.failures.isEmpty)
        let moved = directory.url.appending(path: "Links/dangling").path
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: moved) == nowhere.path)
    }

    @Test("A Finder alias moved elsewhere still opens what it pointed at")
    func aliasStillResolves() async throws {
        let directory = try TempDirectory()
        let target = try directory.makeFile("Elsewhere/report.pdf", contents: "report")
        let alias = directory.url.appending(path: "report alias")
        let data = try target.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(data, to: alias)

        let outcome = try await performMoves([moveOperation("report alias", "Aliases/report alias")], in: directory)

        #expect(outcome.failures.isEmpty)
        let resolved = try URL(resolvingAliasFileAt: directory.url.appending(path: "Aliases/report alias"))
        #expect(resolved.standardizedFileURL.resolvingSymlinksInPath() == target.standardizedFileURL.resolvingSymlinksInPath())
    }

    @Test("An empty folder moves as a folder, and is not counted among the folders the tidy made")
    func emptyFolderMoves() async throws {
        let directory = try TempDirectory()
        try directory.makeDirectory("Empty")

        let outcome = try await performMoves([moveOperation("Empty", "Folders/Empty")], in: directory)

        #expect(outcome.failures.isEmpty)
        #expect(outcome.createdDirectories == ["Folders"])
        #expect(try directory.names(in: "Folders/Empty").isEmpty)
        #expect(!directory.exists("Empty"))
    }

    @Test("A folder moves whole, hidden files and nested folders included")
    func folderMovesWhole() async throws {
        let directory = try TempDirectory()
        try directory.makeFile("Project/.git/HEAD", contents: "ref")
        try directory.makeFile("Project/src/main.swift", contents: "code")

        let outcome = try await performMoves([moveOperation("Project", "Folders/Project")], in: directory)

        #expect(outcome.failures.isEmpty)
        #expect(try directory.contents(of: "Folders/Project/.git/HEAD") == "ref")
        #expect(try directory.contents(of: "Folders/Project/src/main.swift") == "code")
    }
}

@Suite("FileSystemMover — what travels with a file")
struct MoverMetadataTests {
    private static let attributeName = "com.mateuszkosikowski.Sortbot.test"

    private func tag(_ url: URL, _ tags: [String]) throws {
        try (url as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }

    private func tags(of url: URL) throws -> [String] {
        try url.resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []
    }

    private func setAttribute(_ value: String, on url: URL) throws {
        let bytes = Array(value.utf8)
        let result = url.withUnsafeFileSystemRepresentation { path in
            setxattr(path, Self.attributeName, bytes, bytes.count, 0, 0)
        }
        #expect(result == 0)
    }

    private func attribute(of url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { path -> String? in
            var buffer = [UInt8](repeating: 0, count: 256)
            let length = getxattr(path, Self.attributeName, &buffer, buffer.count, 0, 0)
            guard length >= 0 else { return nil }
            return String(decoding: buffer.prefix(length), as: UTF8.self)
        }
    }

    @Test("Finder tags and extended attributes travel with a file moved on one volume")
    func sameVolumeMoveKeepsMetadata() async throws {
        let directory = try TempDirectory()
        let file = try directory.makeFile("photo.png")
        try tag(file, ["Red", "Holiday"])
        try setAttribute("kept", on: file)
        let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate

        _ = try await performMoves([moveOperation("photo.png", "Images/photo.png")], in: directory)

        let moved = directory.url.appending(path: "Images/photo.png")
        #expect(Set(try tags(of: moved)) == ["Red", "Holiday"])
        #expect(attribute(of: moved) == "kept")
        #expect(try moved.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == modified)
    }

    @Test("Finder tags and extended attributes survive the copy a move across volumes makes")
    func crossVolumeCopyKeepsMetadata() throws {
        let directory = try TempDirectory()
        let file = try directory.makeFile("photo.png", contents: "image")
        try tag(file, ["Blue"])
        try setAttribute("kept", on: file)
        let copy = directory.url.appending(path: "copied.png", directoryHint: .notDirectory)

        try FileSystemMover.copyVerifyDelete(from: file, to: copy, fileManager: FileManager())

        #expect(try tags(of: copy) == ["Blue"])
        #expect(attribute(of: copy) == "kept")
        #expect(!directory.exists("photo.png"))
    }

    @Test("A package crosses volumes whole, and its original goes only once it has")
    func crossVolumePackageCopy() throws {
        let directory = try TempDirectory()
        try directory.makeFile("Tool.app/Contents/Info.plist", contents: "plist")
        try directory.makeFile("Tool.app/Contents/MacOS/Tool", contents: "binary")
        try directory.makeDirectory("Apps")

        try FileSystemMover.copyVerifyDelete(
            from: directory.url.appending(path: "Tool.app", directoryHint: .isDirectory),
            to: directory.url.appending(path: "Apps/Tool.app", directoryHint: .isDirectory),
            fileManager: FileManager()
        )

        #expect(try directory.contents(of: "Apps/Tool.app/Contents/MacOS/Tool") == "binary")
        #expect(try directory.contents(of: "Apps/Tool.app/Contents/Info.plist") == "plist")
        #expect(!directory.exists("Tool.app"))
    }
}

@Suite("FileSystemMover — a replace that cannot be undone quietly")
struct MoverReplaceRecoveryTests {
    @Test("A replace that fails and cannot bring the displaced file back says it is in the Trash")
    func displacedFileThatCannotComeBack() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        let source = try directory.makeFile("photo.png", contents: "new")
        let existing = try directory.makeFile("Images/photo.png", contents: "old")
        let seen = try #require(FileFingerprint(of: existing))
        let trashRoot = trash.directory.url
        // A Trash that keeps what it is given: a file locked on its way in
        // cannot be moved back out. And the source goes in the moment between
        // being checked and being moved — the one way left for the move after
        // the displacement to fail, now that a missing or locked source is
        // found before anything goes to the Trash.
        let keepingTrash: FileSystemMover.Trash = { url in
            let trashed = trashRoot.appending(path: url.lastPathComponent, directoryHint: .notDirectory)
            try FileManager().moveItem(at: url, to: trashed)
            try FileManager().setAttributes([.immutable: true], ofItemAtPath: trashed.path)
            try FileManager().removeItem(at: source)
            return trashed
        }
        let trashed = trashRoot.appending(path: "photo.png")
        defer { setLocked(false, trashed) }

        let outcome = try await performMoves(
            [FileOperation(
                sourceRelativePath: "photo.png",
                destinationRelativePath: "Images/photo.png",
                resolution: .replace,
                expectedAtDestination: seen
            )],
            in: directory,
            mover: FileSystemMover(trash: keepingTrash)
        )

        let destination = directory.url.appending(path: "Images/photo.png", directoryHint: .notDirectory)
        #expect(outcome.failures.first?.reason == MoveError.replaceFailedAfterTrashing(destination).description)
        #expect(try trash.trashedContents() == ["old"])
    }

    @Test(
        "A replaced file that cannot be put back into its folder is said to be in the Trash",
        .enabled(if: getuid() != 0, "root writes into the folder this test needs to be read-only")
    )
    func restoreIntoAReadOnlyFolder() async throws {
        let directory = try TempDirectory()
        let trash = try TestTrash()
        let original = try directory.makeFile("Images/photo.png", contents: "old")
        let trashed = try trash.trash(original)
        let images = directory.url.appending(path: "Images", directoryHint: .isDirectory)
        setPermissions(0o555, images)
        defer { setPermissions(0o755, images) }

        let destination = directory.url.appending(path: "Images/photo.png", directoryHint: .notDirectory)
        await #expect(throws: MoveError.replacedFileInTrash(destination)) {
            try await FileSystemMover().restoreReplaced(trashedPath: trashed.path, to: "Images/photo.png", under: directory.url)
        }
        #expect(try trash.trashedContents() == ["old"])
    }
}

@Suite("MoveError explains itself")
struct MoveErrorWordingTests {
    private static let url = URL(fileURLWithPath: "/Users/tester/Downloads/Images/holiday photo.png")

    @Test(
        "Every failure names the file it is about, however it is reached",
        arguments: [
            MoveError.destinationOccupied(url),
            .copyVerificationFailed(url),
            .changedSincePreview(url),
            .replacedFileNotTrashed(url),
            .replaceFailedAfterTrashing(url),
            .replacedFileInTrash(url),
            .trashedFileGone(url),
            .partialCopyStranded(url),
            .copyLeftBehind(url),
        ]
    )
    func namesTheFile(error: MoveError) {
        #expect(error.description.contains("holiday photo.png"))
        #expect(!error.description.contains("/Users/tester"))
        #expect(error.errorDescription == error.description)
        #expect((error as any Error).localizedDescription == error.description)
    }

    @Test("Each failure is worded differently from every other")
    func wordingsAreDistinct() {
        let url = Self.url
        let all: [MoveError] = [
            .destinationOccupied(url), .copyVerificationFailed(url), .changedSincePreview(url),
            .replacedFileNotTrashed(url), .replaceFailedAfterTrashing(url), .replacedFileInTrash(url),
            .trashedFileGone(url), .partialCopyStranded(url), .copyLeftBehind(url),
        ]

        #expect(Set(all.map(\.description)).count == all.count)
    }
}
