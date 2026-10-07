import Foundation
import Testing
@testable import TidyDomain

@Suite("A filed file, and a replaced one gone from the Trash")
struct FiledFileTests {
    private let fingerprint = FileFingerprint(size: 10, modifiedAt: Date(timeIntervalSince1970: 1_800_000_000))

    @Test("A file is the one filed when its identity or its size and date still match")
    func matching() {
        let filed = FiledFile(identity: "vol:1", fingerprint: fingerprint)

        #expect(filed.matches(FiledFile(identity: "vol:1", fingerprint: nil)))
        #expect(filed.matches(FiledFile(identity: "vol:9", fingerprint: fingerprint)))
        #expect(!filed.matches(FiledFile(identity: "vol:9", fingerprint: FileFingerprint(size: 11, modifiedAt: .now))))
        #expect(!filed.matches(FiledFile(identity: nil, fingerprint: nil)))
    }

    @Test("A file saved safely since — new identity, new date — is still the one filed by when it was made")
    func creationDateMatches() {
        let made = Date(timeIntervalSince1970: 1_700_000_000.25)
        let filed = FiledFile(identity: "vol:1", fingerprint: fingerprint, createdAt: made)
        let saved = FiledFile(identity: "vol:2", fingerprint: FileFingerprint(size: 99, modifiedAt: .now), createdAt: made)
        let another = FiledFile(identity: "vol:3", fingerprint: FileFingerprint(size: 99, modifiedAt: .now), createdAt: .now)

        #expect(filed.matches(saved))
        #expect(!filed.matches(another))
        // A volume that keeps no creation date matches nothing by it.
        #expect(!filed.matches(FiledFile(identity: "vol:3", fingerprint: nil, createdAt: nil)))
        #expect(!FiledFile(identity: "vol:1", fingerprint: nil, createdAt: nil)
            .matches(FiledFile(identity: "vol:2", fingerprint: nil, createdAt: nil)))
    }

    @Test("A creation date alone is enough to check by")
    func creationDateAlone() {
        let made = Date(timeIntervalSince1970: 1_700_000_000)
        let filed = FiledFile(identity: nil, fingerprint: nil, createdAt: made)

        #expect(filed.matches(FiledFile(identity: "x", fingerprint: nil, createdAt: made)))
        #expect(!filed.matches(FiledFile(identity: "x", fingerprint: nil, createdAt: made.addingTimeInterval(1))))
    }

    @Test("A filed file written before creation dates were kept reads with none")
    func oldFiledFileDecodes() throws {
        let filed = try JSONDecoder().decode(FiledFile.self, from: Data(#"{"identity": "vol:1"}"#.utf8))
        #expect(filed.createdAt == nil)
        #expect(filed.matches(FiledFile(identity: "vol:1", fingerprint: nil)))
    }

    @Test("Nothing recorded checks nothing")
    func nothingRecorded() {
        #expect(FiledFile(identity: nil, fingerprint: nil).matches(FiledFile(identity: "x", fingerprint: nil)))
    }

    @Test("An undo's move carries the file its tidy recorded")
    func undoCarriesFiledFile() {
        let filed = FiledFile(identity: "vol:1", fingerprint: fingerprint)
        let record = TidyRecord(
            performedAt: .now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Downloads",
            entries: [TidyRecordEntry(sourceRelativePath: "a.png", destinationRelativePath: "Images/a.png", strategy: .move, filed: filed)],
            appVersion: "1.0"
        )
        #expect(record.undoOperations().first?.expectedAtSource == filed)
    }

    @Test("A replaced item written before gone-ness was kept reads as neither restored nor gone")
    func oldReplacedItemDecodes() throws {
        let item = try JSONDecoder().decode(ReplacedItem.self, from: Data(#"{"trashedPath": "/x", "isRestored": false}"#.utf8))
        #expect(!item.isGone)
        #expect(!item.isSettled)
    }

    @Test("A replaced file gone from the Trash settles its entry, and with it the tidy")
    func goneSettles() {
        var record = TidyRecord(
            performedAt: .now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Downloads",
            entries: [TidyRecordEntry(
                sourceRelativePath: "a.png",
                destinationRelativePath: "Images/a.png",
                strategy: .move,
                isUndone: true,
                replaced: ReplacedItem(trashedPath: "/Users/me/.Trash/a.png")
            )],
            appVersion: "1.0"
        )
        #expect(record.isUndoable)
        #expect(record.replacedItemsToRestore.count == 1)

        record.markReplacedItemGone(trashedPath: "/Users/me/.Trash/a.png")

        #expect(!record.isUndoable)
        #expect(record.undoState == .fullyUndone)
        #expect(record.replacedItemsToRestore.isEmpty)
    }

    @Test("A journal entry written before files were recorded reads with none")
    func oldEntryDecodes() throws {
        let entry = try JSONDecoder().decode(
            TidyRecordEntry.self,
            from: Data(#"{"sourceRelativePath": "a", "destinationRelativePath": "b/a", "strategy": "move"}"#.utf8)
        )
        #expect(entry.filed == nil)
        #expect(!entry.isLeft)
    }
}

/// An entry an undo had to leave: its filed file gone from where the tidy put
/// it, or another file in its place. No undo can do better, so none tries.
@Suite("A tidy with a file an undo had to leave")
struct LeftEntryTests {
    private func entry(_ name: String, isUndone: Bool = false, replaced: ReplacedItem? = nil) -> TidyRecordEntry {
        TidyRecordEntry(
            sourceRelativePath: name,
            destinationRelativePath: "Docs/\(name)",
            strategy: .move,
            isUndone: isUndone,
            replaced: replaced
        )
    }

    private func record(_ entries: [TidyRecordEntry]) -> TidyRecord {
        TidyRecord(
            performedAt: .now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Downloads",
            entries: entries,
            appVersion: "1.0"
        )
    }

    /// The undo operation for an entry, as the mover would hand it back.
    private func operation(_ name: String) -> FileOperation {
        FileOperation(sourceRelativePath: "Docs/\(name)", destinationRelativePath: name, resolution: .skip)
    }

    @Test("A file left is never tried again, and the rest still are")
    func leftIsNotRetried() {
        var tidy = record([entry("a.pdf"), entry("b.pdf")])

        tidy.markLeft(by: [operation("a.pdf")])

        #expect(tidy.undoOperations().map(\.destinationRelativePath) == ["b.pdf"])
        #expect(tidy.isUndoable)
        #expect(tidy.undoState == .notUndone)
    }

    @Test("Once every file is back or left, the tidy offers no undo, and is not called undone")
    func settledButNotUndone() {
        var tidy = record([entry("a.pdf"), entry("b.pdf")])

        tidy.markUndone(by: [operation("b.pdf")])
        tidy.markLeft(by: [operation("a.pdf")])

        #expect(!tidy.isUndoable)
        #expect(tidy.undoState == .partiallyUndone)
        #expect(tidy.undoOperations().isEmpty)
    }

    @Test("A tidy whose every file was left is settled with nothing back, so not undone")
    func everythingLeft() {
        var tidy = record([entry("a.pdf")])

        tidy.markLeft(by: [operation("a.pdf")])

        #expect(!tidy.isUndoable)
        #expect(tidy.undoState == .notUndone)
    }

    @Test("Marking a file left twice, or one already back, changes nothing")
    func markingLeftIsIdempotent() {
        var tidy = record([entry("a.pdf", isUndone: true), entry("b.pdf")])

        tidy.markLeft(by: [operation("a.pdf"), operation("b.pdf"), operation("b.pdf"), operation("c.pdf")])

        #expect(tidy.entries.map(\.isUndone) == [true, false])
        #expect(tidy.entries.map(\.isLeft) == [false, true])
    }

    @Test("A file it replaced is still offered back once the file that replaced it is left")
    func replacedStillRestored() {
        var tidy = record([entry("a.pdf", replaced: ReplacedItem(trashedPath: "/Users/me/.Trash/a.pdf"))])

        tidy.markLeft(by: [operation("a.pdf")])

        #expect(tidy.replacedItemsToRestore.map(\.item.trashedPath) == ["/Users/me/.Trash/a.pdf"])
        #expect(tidy.isUndoable)

        tidy.markReplacedItemRestored(trashedPath: "/Users/me/.Trash/a.pdf")

        #expect(!tidy.isUndoable)
    }

    @Test("Being left is kept in the journal")
    func leftRoundTrips() throws {
        var tidy = record([entry("a.pdf")])
        tidy.markLeft(by: [operation("a.pdf")])

        let decoded = try JSONDecoder().decode(TidyRecord.self, from: JSONEncoder().encode(tidy))

        #expect(decoded.entries.first?.isLeft == true)
        #expect(!decoded.isUndoable)
    }
}
