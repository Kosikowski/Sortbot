import Foundation
import Testing
import TidyApplication
import TidyDomain
@testable import TidyUI

private final class HistoryWorkflowStub: TidyWorkflowProviding, @unchecked Sendable {
    enum Failure: Error { case scripted }

    private let lock = NSLock()
    var records: [TidyRecord]
    /// Tidies that never wrote their record, as a relaunch would find them.
    var intents: [TidyIntent] = []
    var historyError: (any Error)?
    var undoError: (any Error)?
    var undoReceipt: UndoReceipt?
    /// Records removed by an undo, so a reload reflects a real change.
    var removesRecordOnUndo = false

    private(set) var undoneRecords: [UUID] = []
    private(set) var clearCount = 0

    /// Holds `undo` open so a test can attempt a second one while the first is
    /// genuinely still running.
    private var undoGateStream: AsyncStream<Void>?
    private var undoGate: AsyncStream<Void>.Continuation?
    private var startedUndos = 0

    var undoStarted: Int { lock.withLock { startedUndos } }

    func holdUndo() {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        undoGateStream = stream
        undoGate = continuation
    }

    func releaseUndo() {
        undoGate?.finish()
    }

    init(records: [TidyRecord] = []) {
        self.records = records
    }

    func openFolder(at url: URL, origin: FolderOrigin) async throws -> FolderPreview {
        throw Failure.scripted
    }

    func openRecentFolder(id: FolderID) async throws -> FolderPreview { throw Failure.scripted }
    func execute(
        plan: TidyPlan,
        folder: FolderReference,
        filing: PreviewedFiling
    ) async throws -> TidyReceipt {
        throw Failure.scripted
    }
    func canSuggestCategories() async -> Bool { true }

    func suggestions(
        for plan: TidyPlan,
        folder: FolderReference
    ) async -> [CategorySuggestion] { [] }

    func reopenFolder(
        id: FolderID,
        acceptingSuggestions accepted: [String: String]
    ) async throws -> FolderPreview {
        FolderPreview(folder: FolderReference(id: id, url: URL(filePath: "/tmp")), plan: TidyPlan())
    }

    func recentFolders() async -> [RecentFolder] { [] }

    func undo(recordID: UUID) async throws -> UndoReceipt {
        lock.withLock { startedUndos += 1 }
        if let undoGateStream {
            for await _ in undoGateStream { break }
        }
        if let undoError { throw undoError }

        let restored = lock.withLock { () -> Int in
            undoneRecords.append(recordID)
            let count = records.first { $0.id == recordID }?.fileCount ?? 0
            if removesRecordOnUndo {
                records.removeAll { $0.id == recordID }
            }
            return count
        }
        return undoReceipt ?? UndoReceipt(
            recordID: recordID,
            restoredCount: restored,
            failures: [],
            state: .fullyUndone
        )
    }

    func history() async throws -> [TidyRecord] {
        if let historyError { throw historyError }
        return lock.withLock { records }
    }

    func unfinishedTidies() async throws -> [TidyIntent] {
        if let historyError { throw historyError }
        return lock.withLock { intents }
    }

    /// Stands in for a journal file that could not be read at all.
    var lostHistory = false

    func historyWasLost() async -> Bool { lock.withLock { lostHistory } }

    func clearHistory() async throws {
        lock.withLock {
            clearCount += 1
            records.removeAll()
        }
    }


    private(set) var revealedFolders: [FolderID] = []

    var revealSucceeds = true


    func showInFinder(folderID: FolderID) async -> Bool {

        lock.withLock { revealedFolders.append(folderID) }

        return revealSucceeds

    }


    func neverMove(relativePath: String) async throws {}
    func tidyAccess() async -> TidyAccess { .unlocked }

}

private enum Sample {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func record(
        folder: String = "Downloads",
        files: Int = 3,
        undoneFiles: Int = 0
    ) -> TidyRecord {
        let entries = (0 ..< files).map { index in
            TidyRecordEntry(
                sourceRelativePath: "file\(index).png",
                destinationRelativePath: "Images/file\(index).png",
                strategy: .move,
                isUndone: index < undoneFiles
            )
        }
        return TidyRecord(
            performedAt: now,
            sourceFolderID: FolderID(),
            destinationFolderID: FolderID(),
            sourceFolderName: folder,
            entries: entries,
            appVersion: "1.0"
        )
    }

    static func intent(
        folder: String = "Downloads",
        files: Int = 4,
        startedAt: Date = now
    ) -> TidyIntent {
        let folderID = FolderID()
        return TidyIntent(
            startedAt: startedAt,
            sourceFolderID: folderID,
            destinationFolderID: folderID,
            sourceFolderName: folder,
            plannedMoves: (0 ..< files).map {
                PlannedMove(
                    sourceRelativePath: "file\($0).png",
                    destinationRelativePath: "Images/file\($0).png"
                )
            },
            appVersion: "1.0"
        )
    }
}

@MainActor
@Suite("HistoryViewModel")
struct HistoryViewModelTests {
    @Test("An empty journal shows the empty state rather than an error")
    func emptyHistory() async {
        let viewModel = HistoryViewModel(workflow: HistoryWorkflowStub())

        await viewModel.load()

        #expect(viewModel.isEmpty)
        #expect(viewModel.entries.isEmpty)
        #expect(viewModel.message == nil)
    }

    @Test("A tidy the app was interrupted in the middle of is listed, and cannot be undone")
    func unfinishedTidyIsListed() async {
        let stub = HistoryWorkflowStub()
        stub.intents = [Sample.intent(folder: "Downloads", files: 4)]
        let viewModel = HistoryViewModel(workflow: stub)

        await viewModel.load()

        #expect(viewModel.entries.count == 1)
        let entry = viewModel.entries.first
        #expect(entry?.isUnfinished == true)
        #expect(entry?.folderName == "Downloads")
        // What it set out to move — the only number anyone can stand behind.
        #expect(entry?.fileCount == 4)
        // Undo needs to know what moved, and that is what was never written.
        #expect(entry?.isUndoable == false)
    }

    @Test("An unfinished tidy sits in the list by when it started, not on top")
    func unfinishedTidyIsOrderedByTime() async {
        let older = Sample.now.addingTimeInterval(-3_600)
        let stub = HistoryWorkflowStub(records: [Sample.record(folder: "Desktop")])
        stub.intents = [Sample.intent(folder: "Downloads", startedAt: older)]
        let viewModel = HistoryViewModel(workflow: stub)

        await viewModel.load()

        #expect(viewModel.entries.map(\.folderName) == ["Desktop", "Downloads"])
    }

    @Test("Records keep their order when an unfinished tidy shares their moment")
    func mergeIsStableOnATie() async {
        let stub = HistoryWorkflowStub(records: [
            Sample.record(folder: "Downloads"),
            Sample.record(folder: "Desktop")
        ])
        // Same instant as both records: the finished tidies stay where they are
        // and the interrupted one follows them, rather than the list shuffling.
        stub.intents = [Sample.intent(folder: "Documents")]
        let viewModel = HistoryViewModel(workflow: stub)

        await viewModel.load()

        #expect(viewModel.entries.map(\.folderName) == ["Downloads", "Desktop", "Documents"])
    }

    @Test("A row opens its folder in the Finder")
    func showsInFinder() async {
        let record = Sample.record()
        let stub = HistoryWorkflowStub(records: [record])
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.showInFinder(id: record.id)

        #expect(stub.revealedFolders == [record.sourceFolderID])
        #expect(viewModel.message == nil)
    }

    @Test("An interrupted tidy can be opened too — it is the only recourse left")
    func showsInFinderForAnUnfinishedTidy() async {
        let intent = Sample.intent()
        let stub = HistoryWorkflowStub()
        stub.intents = [intent]
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.showInFinder(id: intent.id)

        #expect(stub.revealedFolders == [intent.sourceFolderID])
    }

    @Test("A folder that can no longer be opened says so rather than doing nothing")
    func revealFailureIsReported() async {
        let record = Sample.record()
        let stub = HistoryWorkflowStub(records: [record])
        stub.revealSucceeds = false
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.showInFinder(id: record.id)

        #expect(viewModel.message != nil)
    }

    @Test("Past tidies are listed with their folder and file count")
    func listsRecords() async {
        let stub = HistoryWorkflowStub(records: [
            Sample.record(folder: "Downloads", files: 3),
            Sample.record(folder: "Desktop", files: 7)
        ])
        let viewModel = HistoryViewModel(workflow: stub)

        await viewModel.load()

        #expect(viewModel.entries.map(\.folderName) == ["Downloads", "Desktop"])
        #expect(viewModel.entries.map(\.fileCount) == [3, 7])
        #expect(!viewModel.isEmpty)
    }

    @Test("Undo state is carried through to the row")
    func undoStateIsVisible() async {
        let stub = HistoryWorkflowStub(records: [
            Sample.record(files: 3, undoneFiles: 0),
            Sample.record(files: 3, undoneFiles: 1),
            Sample.record(files: 3, undoneFiles: 3)
        ])
        let viewModel = HistoryViewModel(workflow: stub)

        await viewModel.load()

        #expect(viewModel.entries.map(\.undoState) == [.notUndone, .partiallyUndone, .fullyUndone])
        #expect(viewModel.entries.map(\.isUndoable) == [true, true, false])
    }

    @Test("Undoing a tidy reports how many files came back")
    func undoReportsRestoredCount() async {
        let record = Sample.record(files: 4)
        let stub = HistoryWorkflowStub(records: [record])
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.undo(id: record.id)

        #expect(stub.undoneRecords == [record.id])
        #expect(viewModel.message == "Restored 4 files.")
    }

    @Test("A partial undo says plainly what did not come back")
    func partialUndoIsHonest() async {
        let record = Sample.record(files: 3)
        let stub = HistoryWorkflowStub(records: [record])
        stub.undoReceipt = UndoReceipt(
            recordID: record.id,
            restoredCount: 2,
            failures: [
                MoveFailure(
                    operation: FileOperation(
                        sourceRelativePath: "Images/file0.png",
                        destinationRelativePath: "file0.png",
                        resolution: .keepBoth
                    ),
                    reason: "missing"
                )
            ],
            state: .partiallyUndone
        )
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.undo(id: record.id)

        // Said as the receipt says it, file by file: the count that came
        // back, out of how many, and the one that stayed, with its reason.
        #expect(viewModel.message?.contains("Restored 2 of 3 files") == true)
        #expect(viewModel.message?.contains("1 file stayed where it is.") == true)
        #expect(viewModel.message?.contains("file0.png: missing") == true)
    }

    @Test("An undo that restores nothing does not claim success")
    func failedUndoIsHonest() async {
        let record = Sample.record(files: 2)
        let stub = HistoryWorkflowStub(records: [record])
        stub.undoReceipt = UndoReceipt(
            recordID: record.id,
            restoredCount: 0,
            failures: [],
            state: .notUndone
        )
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.undo(id: record.id)

        #expect(viewModel.message?.contains("Nothing could be restored") == true)
    }

    @Test("A single restored file is described in the singular")
    func singularCopy() async {
        let record = Sample.record(files: 1)
        let stub = HistoryWorkflowStub(records: [record])
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.undo(id: record.id)

        #expect(viewModel.message == "Restored 1 file.")
    }

    @Test("The list refreshes after an undo so the row shows its new state")
    func reloadsAfterUndo() async {
        let record = Sample.record()
        let stub = HistoryWorkflowStub(records: [record])
        stub.removesRecordOnUndo = true
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.undo(id: record.id)

        #expect(viewModel.entries.isEmpty)
    }

    @Test("A failing undo is surfaced, not swallowed")
    func undoFailureIsReported() async {
        let record = Sample.record()
        let stub = HistoryWorkflowStub(records: [record])
        stub.undoError = HistoryWorkflowStub.Failure.scripted
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.undo(id: record.id)

        #expect(viewModel.message != nil)
    }

    @Test("Undoing an unknown record does nothing")
    func undoUnknownRecord() async {
        let stub = HistoryWorkflowStub(records: [Sample.record()])
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.undo(id: UUID())

        #expect(stub.undoneRecords.isEmpty)
    }

    @Test("A history that could not be read says so, rather than looking like a first run")
    func aLostHistoryIsAnnounced() async {
        let stub = HistoryWorkflowStub(records: [])
        stub.lostHistory = true
        let viewModel = HistoryViewModel(workflow: stub)

        await viewModel.load()

        // An empty list and a destroyed one are the same shape. Only one of
        // them means the tidies the user remembers can no longer be undone.
        #expect(viewModel.historyWasLost)
        #expect(viewModel.isEmpty)
    }

    @Test("A history that is merely empty makes no such claim")
    func anEmptyHistoryIsNotALoss() async {
        let viewModel = HistoryViewModel(workflow: HistoryWorkflowStub(records: []))

        await viewModel.load()

        #expect(!viewModel.historyWasLost)
        #expect(viewModel.isEmpty)
    }

    @Test("A journal that reads fine after a loss stops claiming one")
    func theClaimFollowsTheJournal() async {
        let stub = HistoryWorkflowStub(records: [])
        stub.lostHistory = true
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()
        #expect(viewModel.historyWasLost)

        stub.lostHistory = false
        await viewModel.load()

        #expect(!viewModel.historyWasLost)
    }

    @Test("Clearing the history empties the list")
    func clearHistory() async {
        let stub = HistoryWorkflowStub(records: [Sample.record(), Sample.record()])
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.clearHistory()

        #expect(stub.clearCount == 1)
        #expect(viewModel.entries.isEmpty)
        #expect(viewModel.isEmpty)
    }

    @Test("A failure loading the history is shown")
    func loadFailureIsReported() async {
        let stub = HistoryWorkflowStub()
        stub.historyError = HistoryWorkflowStub.Failure.scripted
        let viewModel = HistoryViewModel(workflow: stub)

        await viewModel.load()

        #expect(viewModel.message != nil)
    }

    @Test("A message can be dismissed")
    func dismissMessage() async {
        let record = Sample.record()
        let stub = HistoryWorkflowStub(records: [record])
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()
        await viewModel.undo(id: record.id)
        #expect(viewModel.message != nil)

        viewModel.dismissMessage()

        #expect(viewModel.message == nil)
    }
}

/// Undo is offered per row, and the rows stay clickable while one is running.
/// The guard is what stops two undos of the same journal overlapping.
@MainActor
@Suite("Only one undo at a time")
struct HistoryUndoReentrancyTests {
    @Test("A second undo while one is in flight is refused")
    func secondUndoIsRefused() async {
        let first = Sample.record(folder: "Downloads")
        let second = Sample.record(folder: "Desktop")
        let stub = HistoryWorkflowStub(records: [first, second])
        stub.holdUndo()
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        let undoing = Task { await viewModel.undo(id: first.id) }
        while stub.undoStarted == 0 { await Task.yield() }

        await viewModel.undo(id: second.id)

        #expect(viewModel.undoingID == first.id)
        #expect(stub.undoStarted == 1)

        stub.releaseUndo()
        await undoing.value

        #expect(stub.undoneRecords == [first.id])
        #expect(viewModel.undoingID == nil)
    }

    @Test("Once the first undo is done, the next one is allowed")
    func undoIsAllowedAgainAfterwards() async {
        let first = Sample.record(folder: "Downloads")
        let second = Sample.record(folder: "Desktop")
        let stub = HistoryWorkflowStub(records: [first, second])
        let viewModel = HistoryViewModel(workflow: stub)
        await viewModel.load()

        await viewModel.undo(id: first.id)
        await viewModel.undo(id: second.id)

        #expect(stub.undoneRecords == [first.id, second.id])
        #expect(viewModel.undoingID == nil)
    }
}
