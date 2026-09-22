import Foundation
import Testing
@testable import TidyDomain

@Suite("TidyRecord")
struct TidyRecordTests {
    private func record(
        entries: [TidyRecordEntry],
        createdDirectories: [String] = []
    ) -> TidyRecord {
        TidyRecord(
            performedAt: Fixture.now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Downloads",
            entries: entries,
            createdDirectories: createdDirectories,
            appVersion: "1.0"
        )
    }

    private func entry(
        _ source: String,
        _ destination: String,
        strategy: MoveStrategy = .move,
        isUndone: Bool = false
    ) -> TidyRecordEntry {
        TidyRecordEntry(
            sourceRelativePath: source,
            destinationRelativePath: destination,
            strategy: strategy,
            isUndone: isUndone
        )
    }

    @Test("Undo operations invert every move that has not been restored, last move first")
    func undoOperationsInvertMoves() {
        let record = record(entries: [
            entry("photo.png", "Images/photo.png"),
            entry("clip.mp4", "Videos/clip.mp4")
        ])

        let operations = record.undoOperations()

        #expect(operations.map(\.sourceRelativePath) == ["Videos/clip.mp4", "Images/photo.png"])
        #expect(operations.map(\.destinationRelativePath) == ["clip.mp4", "photo.png"])
    }

    @Test("An entry renamed for a conflict is restored to its original name")
    func undoRestoresOriginalName() {
        let record = record(entries: [entry("photo.png", "Images/photo 2.png")])
        #expect(record.undoOperations().first?.destinationRelativePath == "photo.png")
    }

    @Test("Already restored entries are not undone twice")
    func undoSkipsRestoredEntries() {
        let record = record(entries: [
            entry("a.png", "Images/a.png", isUndone: true),
            entry("b.png", "Images/b.png")
        ])

        #expect(record.undoOperations().map(\.sourceRelativePath) == ["Images/b.png"])
    }

    @Test("Undo state tracks partial restoration as a first-class outcome")
    func undoState() {
        #expect(record(entries: [entry("a", "A/a")]).undoState == .notUndone)
        #expect(
            record(entries: [entry("a", "A/a", isUndone: true)]).undoState == .fullyUndone
        )
        #expect(
            record(entries: [entry("a", "A/a", isUndone: true), entry("b", "A/b")]).undoState
                == .partiallyUndone
        )
    }

    @Test("A fully undone record is no longer undoable")
    func isUndoable() {
        #expect(record(entries: [entry("a", "A/a")]).isUndoable)
        #expect(!record(entries: [entry("a", "A/a", isUndone: true)]).isUndoable)
    }

    @Test("Marking entries undone matches the restore that happened")
    func markUndone() {
        var record = record(entries: [
            entry("a.png", "Images/a.png"),
            entry("b.png", "Images/b.png")
        ])

        record.markUndone(by: [
            FileOperation(
                sourceRelativePath: "Images/a.png",
                destinationRelativePath: "a.png",
                resolution: .keepBoth
            )
        ])

        #expect(record.entries[0].isUndone)
        #expect(!record.entries[1].isUndone)
        #expect(record.undoState == .partiallyUndone)
    }

    /// A build that let two files replace each other wrote records naming one
    /// destination twice. Undoing one of them must not claim both came back.
    @Test("Two entries sharing a destination are marked one at a time")
    func sharedDestinationIsMarkedOnce() throws {
        var record = record(entries: [
            entry("a/report.pdf", "PDFs/report.pdf"),
            entry("b/report.pdf", "PDFs/report.pdf")
        ])

        let first = try #require(record.undoOperations().first)
        #expect(first.destinationRelativePath == "b/report.pdf")
        record.markUndone(by: [first])

        #expect(!record.entries[0].isUndone)
        #expect(record.entries[1].isUndone)
        #expect(record.undoState == .partiallyUndone)
    }

    @Test("A replaced file keeps the record open until it is back")
    func replacedItemKeepsRecordOpen() {
        var record = record(entries: [
            TidyRecordEntry(
                sourceRelativePath: "report.pdf",
                destinationRelativePath: "PDFs/report.pdf",
                strategy: .move,
                isUndone: true,
                replaced: ReplacedItem(trashedPath: "/Users/tester/.Trash/report.pdf")
            )
        ])

        #expect(record.undoState == .partiallyUndone)
        #expect(record.isUndoable)
        #expect(record.undoOperations().isEmpty)
        #expect(record.replacedItemsToRestore.map(\.destinationRelativePath) == ["PDFs/report.pdf"])

        record.markReplacedItemRestored(trashedPath: "/Users/tester/.Trash/report.pdf")

        #expect(record.undoState == .fullyUndone)
        #expect(!record.isUndoable)
    }

    @Test("A replaced file is not offered back while the file that replaced it is still there")
    func replacedItemWaitsForItsMove() {
        let record = record(entries: [
            TidyRecordEntry(
                sourceRelativePath: "report.pdf",
                destinationRelativePath: "PDFs/report.pdf",
                strategy: .move,
                replaced: ReplacedItem(trashedPath: "/Users/tester/.Trash/report.pdf")
            )
        ])

        #expect(record.replacedItemsToRestore.isEmpty)
        #expect(record.undoState == .notUndone)
    }

    @Test("Created directories are removed deepest first so parents empty out")
    func directoryRemovalOrder() {
        let record = record(
            entries: [],
            createdDirectories: ["Tidied", "Tidied/Images", "Tidied/Images/Raw"]
        )

        #expect(
            record.directoriesToRemoveOnUndo == ["Tidied/Images/Raw", "Tidied/Images", "Tidied"]
        )
    }

    @Test("Records round-trip through Codable so undo survives relaunch")
    func codableRoundTrip() throws {
        let original = record(
            entries: [entry("a.png", "Images/a.png", strategy: .copyThenDelete)],
            createdDirectories: ["Images"]
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TidyRecord.self, from: data)

        #expect(decoded == original)
    }

    /// The journal sets a file it cannot decode aside as damaged, so a key a
    /// later build adds must never be one an earlier journal is missing.
    @Test("A record written before its newer fields existed still decodes")
    func decodesOlderShape() throws {
        let folder = UUID().uuidString
        let json = """
        {"id":"\(UUID().uuidString)","performedAt":0,
         "sourceFolderID":{"rawValue":"\(folder)"},
         "entries":[{"sourceRelativePath":"a.png","destinationRelativePath":"Images/a.png"}]}
        """

        let decoded = try JSONDecoder().decode(TidyRecord.self, from: Data(json.utf8))

        #expect(decoded.destinationFolderID == decoded.sourceFolderID)
        #expect(decoded.createdDirectories.isEmpty)
        #expect(decoded.entries.first?.strategy == .move)
        #expect(decoded.entries.first?.isUndone == false)
        #expect(decoded.entries.first?.replaced == nil)
    }
}

@Suite("TidyRecord — empty records")
struct EmptyTidyRecordTests {
    @Test("A record with no entries has nothing left to undo")
    func emptyRecordIsFullyUndone() {
        let record = TidyRecord(
            performedAt: Date(timeIntervalSince1970: 0),
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Downloads",
            entries: [],
            appVersion: "1.0"
        )

        #expect(record.undoState == .fullyUndone)
        #expect(!record.isUndoable)
    }
}
