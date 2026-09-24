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

@Suite("TidyRecord — undoing it")
struct TidyRecordUndoTests {
    private let trashed = "/Users/tester/.Trash/report.pdf"

    private func record(_ entries: [TidyRecordEntry]) -> TidyRecord {
        TidyRecord(
            performedAt: Fixture.now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Downloads",
            entries: entries,
            appVersion: "1.0"
        )
    }

    private func entry(
        _ source: String,
        _ destination: String,
        isUndone: Bool = false,
        replaced: ReplacedItem? = nil
    ) -> TidyRecordEntry {
        TidyRecordEntry(
            sourceRelativePath: source,
            destinationRelativePath: destination,
            strategy: .move,
            isUndone: isUndone,
            replaced: replaced
        )
    }

    @Test("An undo never overwrites: a place taken since is left for the user")
    func undoOperationsAlwaysSkip() {
        let record = record([
            entry("a.png", "Images/a.png"),
            entry("b.png", "Images/b.png")
        ])

        #expect(record.undoOperations().allSatisfy { $0.resolution == .skip })
        #expect(record.undoOperations().allSatisfy { $0.expectedAtDestination == nil })
    }

    @Test("The file count is every file the tidy moved, undone or not")
    func fileCountCountsEveryEntry() {
        let record = record([
            entry("a.png", "Images/a.png", isUndone: true),
            entry("b.png", "Images/b.png")
        ])

        #expect(record.fileCount == 2)
    }

    @Test(
        "An entry is settled only once its file and anything it replaced are both back",
        arguments: [
            (false, ReplacedItem?.none, false),
            (true, ReplacedItem?.none, true),
            (true, ReplacedItem(trashedPath: "/t"), false),
            (true, ReplacedItem(trashedPath: "/t", isRestored: true), true),
            (false, ReplacedItem(trashedPath: "/t", isRestored: true), false)
        ]
    )
    func settledNeedsBothBack(isUndone: Bool, replaced: ReplacedItem?, settled: Bool) {
        #expect(entry("a", "A/a", isUndone: isUndone, replaced: replaced).isSettled == settled)
    }

    @Test("A move undone whose replaced file is still in the Trash leaves the record partly undone")
    func undoneMoveWithTrashedReplacementIsPartial() {
        let record = record([
            entry("report.pdf", "PDFs/report.pdf", isUndone: true, replaced: ReplacedItem(trashedPath: trashed)),
            entry("b.png", "Images/b.png")
        ])

        #expect(record.undoState == .partiallyUndone)
    }

    @Test("Undo marks nothing for an operation that restored no entry")
    func unmatchedOperationMarksNothing() {
        var record = record([entry("a.png", "Images/a.png")])
        let before = record

        record.markUndone(by: [
            FileOperation(sourceRelativePath: "Images/other.png", destinationRelativePath: "a.png", resolution: .skip),
            // The right destination the wrong way round is not the same move.
            FileOperation(sourceRelativePath: "a.png", destinationRelativePath: "Images/a.png", resolution: .skip)
        ])

        #expect(record == before)
    }

    @Test("Marking every undo operation leaves the record fully undone")
    func markingEveryOperationFinishesTheUndo() {
        var record = record([
            entry("a/report.pdf", "PDFs/report.pdf"),
            entry("b/report.pdf", "PDFs/report.pdf"),
            entry("photo.png", "Images/photo.png")
        ])

        record.markUndone(by: record.undoOperations())

        #expect(record.undoState == .fullyUndone)
        #expect(record.undoOperations().isEmpty)
    }

    @Test("Files a tidy replaced come back last move first, and only once")
    func replacedItemsComeBackInReverse() {
        var record = record([
            entry("a.pdf", "PDFs/a.pdf", isUndone: true, replaced: ReplacedItem(trashedPath: "/Trash/a.pdf")),
            entry("b.pdf", "PDFs/b.pdf", isUndone: true, replaced: ReplacedItem(trashedPath: "/Trash/b.pdf")),
            entry("c.pdf", "PDFs/c.pdf", isUndone: true)
        ])

        #expect(record.replacedItemsToRestore.map(\.item.trashedPath) == ["/Trash/b.pdf", "/Trash/a.pdf"])

        record.markReplacedItemRestored(trashedPath: "/Trash/b.pdf")

        #expect(record.replacedItemsToRestore.map(\.destinationRelativePath) == ["PDFs/a.pdf"])
    }

    @Test("Restoring a file the record never trashed changes nothing")
    func restoringAnUnknownTrashedFileIsANoOp() {
        var record = record([
            entry("report.pdf", "PDFs/report.pdf", isUndone: true, replaced: ReplacedItem(trashedPath: trashed))
        ])
        let before = record

        record.markReplacedItemRestored(trashedPath: "/Users/tester/.Trash/other.pdf")

        #expect(record == before)
    }

    @Test("Sibling folders are removed after their children, whatever order they were made in")
    func directoryRemovalDeepestFirst() {
        let record = TidyRecord(
            performedAt: Fixture.now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Downloads",
            entries: [],
            createdDirectories: ["Images", "Archive", "Archive/2026-08", "Images/Raw", "Archive/2026-09"],
            appVersion: "1.0"
        )

        let depths = record.directoriesToRemoveOnUndo.map { RelativePath.components(of: $0).count }

        #expect(depths == depths.sorted(by: >))
        #expect(Set(record.directoriesToRemoveOnUndo) == Set(record.createdDirectories))
    }
}

@Suite("TidyRecord — storage")
struct TidyRecordStorageTests {
    @Test("A folder's id is the UUID it was made from")
    func folderIDKeepsItsUUID() {
        let uuid = UUID()

        #expect(FolderID(rawValue: uuid).rawValue == uuid)
        #expect(FolderID(rawValue: uuid) == FolderID(rawValue: uuid))
        #expect(FolderID() != FolderID())
    }

    @Test("Everything undo needs survives a round trip, half-undone state included")
    func fullRecordRoundTrip() throws {
        let original = TidyRecord(
            performedAt: Fixture.now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: "Pobrane — Zdjęcia",
            entries: [
                TidyRecordEntry(
                    sourceRelativePath: "report.pdf",
                    destinationRelativePath: "PDFs/report.pdf",
                    strategy: .copyThenDelete,
                    isUndone: true,
                    replaced: ReplacedItem(trashedPath: "/Users/tester/.Trash/report.pdf")
                ),
                TidyRecordEntry(
                    sourceRelativePath: "Cafe\u{301}.png",
                    destinationRelativePath: "Images/Cafe\u{301} 2.png",
                    strategy: .move
                )
            ],
            createdDirectories: ["PDFs", "Images"],
            appVersion: "1.2 (45)"
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TidyRecord.self, from: data)

        #expect(decoded == original)
        #expect(decoded.undoState == .partiallyUndone)
        #expect(decoded.replacedItemsToRestore.count == 1)
    }

    /// Going back a version must not cost the user their history either: the
    /// older build meets keys it has never heard of.
    @Test("A record written by a newer build, with keys this one does not know, still decodes")
    func decodesNewerShape() throws {
        let folder = UUID().uuidString
        let json = """
        {"id":"\(UUID().uuidString)","performedAt":0,
         "sourceFolderID":{"rawValue":"\(folder)"},
         "destinationFolderID":{"rawValue":"\(folder)"},
         "sourceFolderName":"Downloads","appVersion":"9.0",
         "somethingNew":{"nested":[1,2,3]},
         "entries":[{"sourceRelativePath":"a.png","destinationRelativePath":"Images/a.png",
                     "strategy":"move","isUndone":false,"alsoNew":true}]}
        """

        let decoded = try JSONDecoder().decode(TidyRecord.self, from: Data(json.utf8))

        #expect(decoded.entries.map(\.destinationRelativePath) == ["Images/a.png"])
        #expect(decoded.appVersion == "9.0")
    }

    @Test("An older record with no name or version decodes with empty ones")
    func missingNameAndVersionDefaultToEmpty() throws {
        let json = """
        {"id":"\(UUID().uuidString)","performedAt":0,
         "sourceFolderID":{"rawValue":"\(UUID().uuidString)"},"entries":[]}
        """

        let decoded = try JSONDecoder().decode(TidyRecord.self, from: Data(json.utf8))

        #expect(decoded.sourceFolderName == "")
        #expect(decoded.appVersion == "")
        #expect(decoded.undoState == .fullyUndone)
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
