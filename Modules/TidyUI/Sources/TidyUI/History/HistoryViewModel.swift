public import Foundation
public import Observation
internal import TidyApplication
public import TidyDomain

/// One past tidy, as the history list shows it.
public struct HistoryEntry: Identifiable, Sendable, Hashable {
    public let id: UUID
    public let folderName: String
    public let performedAt: Date
    public let fileCount: Int
    public let undoState: UndoState
    public let isUndoable: Bool

    public init(record: TidyRecord) {
        self.id = record.id
        self.folderName = record.sourceFolderName
        self.performedAt = record.performedAt
        self.fileCount = record.fileCount
        self.undoState = record.undoState
        self.isUndoable = record.isUndoable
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

    private var records: [TidyRecord] = []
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

        do {
            records = try await workflow.history()
            entries = records.map(HistoryEntry.init)
        } catch {
            message = localised(
                "The history could not be read: \(FailureMessage.text(for: error))"
            )
        }
    }

    public func undo(id: UUID) async {
        guard undoingID == nil, let record = records.first(where: { $0.id == id }) else { return }
        undoingID = id
        message = nil
        defer { undoingID = nil }

        do {
            let receipt = try await workflow.undo(record: record)
            message = Self.describe(receipt)
        } catch {
            message = localised(
                "That tidy could not be undone: \(FailureMessage.text(for: error))"
            )
        }
        await load()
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
