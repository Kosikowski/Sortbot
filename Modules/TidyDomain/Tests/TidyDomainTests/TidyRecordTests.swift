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

    @Test("Undo operations invert every move that has not been restored")
    func undoOperationsInvertMoves() {
        let record = record(entries: [
            entry("photo.png", "Images/photo.png"),
            entry("clip.mp4", "Videos/clip.mp4")
        ])

        let operations = record.undoOperations()

        #expect(operations.map(\.sourceRelativePath) == ["Images/photo.png", "Videos/clip.mp4"])
        #expect(operations.map(\.destinationRelativePath) == ["photo.png", "clip.mp4"])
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

    @Test("Marking entries undone matches on destination path")
    func markUndone() {
        var record = record(entries: [
            entry("a.png", "Images/a.png"),
            entry("b.png", "Images/b.png")
        ])

        record.markUndone(destinationRelativePaths: ["Images/a.png"])

        #expect(record.entries[0].isUndone)
        #expect(!record.entries[1].isUndone)
        #expect(record.undoState == .partiallyUndone)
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
