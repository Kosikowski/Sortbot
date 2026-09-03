public import Foundation
public import Observation
public import TidyApplication
public import TidyDomain

/// One past tidy, as the history list shows it.
public struct HistoryEntry: Identifiable, Sendable, Hashable {
    public let id: UUID
    public let folderName: String
    public let performedAt: Date
    public let fileCount: Int
    public let undoState: UndoState
    public let isUndoable: Bool
    /// True for a tidy the app was in the middle of when it stopped.
    ///
    /// Some, all or none of what it set out to move actually moved, and nothing
    /// on disk says which — so it cannot be undone, and the row says what
    /// happened rather than quietly leaving the tidy out of the list.
    public let isUnfinished: Bool
    /// The folder the tidy read, so a row can offer to open it.
    public let folderID: FolderID

    public init(record: TidyRecord) {
        self.id = record.id
        self.folderName = record.sourceFolderName
        self.performedAt = record.performedAt
        self.fileCount = record.fileCount
        self.undoState = record.undoState
        self.isUndoable = record.isUndoable
        self.isUnfinished = false
        self.folderID = record.sourceFolderID
    }

    /// A tidy that wrote down what it was about to do and never came back to
    /// say what it did.
    public init(intent: TidyIntent) {
        self.id = intent.id
        self.folderName = intent.sourceFolderName
        self.performedAt = intent.startedAt
        // What it set out to move, which is the most that can honestly be said.
        self.fileCount = intent.plannedMoves.count
        self.undoState = .notUndone
        self.isUndoable = false
        self.isUnfinished = true
        self.folderID = intent.sourceFolderID
    }
}

@MainActor
@Observable
public final class HistoryViewModel {
    public private(set) var entries: [HistoryEntry] = []
    public private(set) var isLoading = false
    public private(set) var message: String?
    /// The tidy currently being undone, so its row can show progress while the
    /// rest of the list stays usable.
    public private(set) var undoingID: UUID?
    /// True when the journal on disk could not be read.
    ///
    /// Separate from `message`, which is dismissible and about the last thing
    /// the user did. This is a standing fact about the list itself: an empty
    /// history and a destroyed one look identical, and only one of them means
    /// the tidies the user remembers can no longer be undone.
    public private(set) var historyWasLost = false

    private let workflow: any TidyWorkflowProviding

    public init(workflow: any TidyWorkflowProviding) {
        self.workflow = workflow
    }

    public var isEmpty: Bool {
        !isLoading && entries.isEmpty
    }

    /// Reloads the list. Deliberately leaves `message` alone on success: the
    /// reload that follows an undo would otherwise wipe the very result the user
    /// needs to read.
    public func load() async {
        isLoading = true
        defer { isLoading = false }

        historyWasLost = await workflow.historyWasLost()

        do {
            // Interleaved by time rather than pinned to the top: an unfinished
            // tidy from a fortnight ago is not news, and one from a moment ago
            // belongs exactly where the tidy the user just ran would be.
            entries = Self.merged(
                records: try await workflow.history().map(HistoryEntry.init),
                unfinished: try await workflow.unfinishedTidies().map(HistoryEntry.init(intent:))
            )
        } catch {
            message = localised(
                "The history could not be read: \(FailureMessage.text(for: error))"
            )
        }
    }

    /// Puts one tidy back.
    ///
    /// Guarded on the entry rather than on a separate copy of the records: an
    /// interrupted tidy appears in this list with no record behind it, and it is
    /// `isUndoable` that says which rows can be acted on — the same fact the row
    /// itself renders.
    public func undo(id: UUID) async {
        guard undoingID == nil,
              let entry = entries.first(where: { $0.id == id }),
              entry.isUndoable
        else { return }
        undoingID = id
        message = nil
        defer { undoingID = nil }

        do {
            let receipt = try await workflow.undo(recordID: id)
            message = Self.describe(receipt)
        } catch {
            message = localised(
                "That tidy could not be undone: \(FailureMessage.text(for: error))"
            )
        }
        await load()
    }

    /// Opens the folder in the Finder, which is how a person checks what a tidy
    /// actually did — and the only recourse for one that was interrupted.
    public func showInFinder(id: UUID) async {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        message = nil

        guard await workflow.showInFinder(folderID: entry.folderID) else {
            message = localised(
                "That folder can no longer be opened. Open it in TidyFolder once to restore access."
            )
            return
        }
    }

    public func clearHistory() async {
        message = nil
        do {
            try await workflow.clearHistory()
        } catch {
            message = localised(
                "The history could not be cleared: \(FailureMessage.text(for: error))"
            )
        }
        await load()
    }

    public func dismissMessage() {
        message = nil
    }

    /// Interleaves the two lists, which each already run newest-first, without
    /// disturbing the order within either.
    ///
    /// A merge rather than a re-sort of the two together: `sorted` is not
    /// promised to be stable, so two tidies sharing a timestamp could swap
    /// places between one reload and the next — a list that reshuffles under the
    /// reader for no reason they can see.
    static func merged(
        records: [HistoryEntry],
        unfinished: [HistoryEntry]
    ) -> [HistoryEntry] {
        var merged: [HistoryEntry] = []
        merged.reserveCapacity(records.count + unfinished.count)

        var recorded = 0
        var interrupted = 0
        while recorded < records.count, interrupted < unfinished.count {
            // A tie goes to the recorded tidy: it is the one that finished.
            if unfinished[interrupted].performedAt > records[recorded].performedAt {
                merged.append(unfinished[interrupted])
                interrupted += 1
            } else {
                merged.append(records[recorded])
                recorded += 1
            }
        }
        merged.append(contentsOf: records[recorded...])
        merged.append(contentsOf: unfinished[interrupted...])
        return merged
    }

    private static func describe(_ receipt: UndoReceipt) -> String {
        let files = localised("\(receipt.restoredCount) files")

        switch receipt.state {
        case .fullyUndone:
            return localised("Restored \(files).")
        case .partiallyUndone:
            // Say plainly what did not come back rather than claiming success.
            let failed = receipt.failures.count
            return localised(
                "Restored \(files); \(failed) could not be put back and stayed where they are."
            )
        case .notUndone:
            return localised(
                "Nothing could be restored — the files are no longer where they were left."
            )
        }
    }
}
