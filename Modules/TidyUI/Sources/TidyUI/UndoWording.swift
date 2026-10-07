internal import Foundation
public import TidyApplication
internal import TidyDomain

/// How every screen says what an undo did.
///
/// One place, because there were two accounts of the same undo: History said
/// "3 could not be put back", while the receipt it was started from said the
/// folder was "back to how it was" whatever had happened — and an undo that
/// put back nothing at all read "Restored 0 files … back to how it was".
public enum UndoWording {
    /// The line that leads: everything restored, some of it, or none.
    public static func headline(_ receipt: UndoReceipt) -> String {
        switch receipt.state {
        case .fullyUndone:
            let files = localised("\(receipt.restoredCount) files")
            return localised("Restored \(files)")
        case .partiallyUndone:
            return localised("Restored \(receipt.restoredCount) of \(receipt.attemptedCount) files")
        case .notUndone:
            return localised("Nothing could be restored")
        }
    }

    /// What it means for the folder.
    ///
    /// "Back to how it was" is said only when it is true. Anything less says
    /// how many files are still where the tidy left them, which is where the
    /// person will have to go and look.
    public static func detail(folderName: String, _ receipt: UndoReceipt) -> String {
        switch receipt.state {
        case .fullyUndone:
            return localised("“\(folderName)” is back to how it was.")
        case .partiallyUndone, .notUndone:
            return localised("\(receipt.failures.count) files stayed where they are.")
        }
    }

    /// Whether the folder is wholly back.
    public static func isComplete(_ receipt: UndoReceipt) -> Bool {
        receipt.state == .fullyUndone
    }

    /// One line for each of the first few files that did not come back: its
    /// name and why. The reasons are the mover's own, which say where a file
    /// is when it is somewhere the person can reach — "Use Put Back in the
    /// Finder" — and that is exactly what they need at this moment.
    public static func failureLines(_ receipt: UndoReceipt, limit: Int = 5) -> [String] {
        var lines = receipt.failures.prefix(max(0, limit)).map { failure in
            let name = RelativePath.lastComponent(of: failure.operation.destinationRelativePath)
            return localised("\(name): \(failure.reason)")
        }
        let more = receipt.failures.count - lines.count
        if more > 0 {
            lines.append(localised("and \(more) more"))
        }
        return lines
    }

    /// Said when the files came back but the history could not be told, so
    /// History may still offer an undo that has already happened.
    public static func unrecordedNote(_ receipt: UndoReceipt) -> String? {
        guard !receipt.isRecorded else { return nil }
        return localised(
            "The files were put back, but the history could not be updated, so it may still offer to undo this tidy."
        )
    }

    /// The whole account in one message, for a place with room for one.
    public static func message(_ receipt: UndoReceipt) -> String {
        var parts = [headline(receipt) + "."]
        if !isComplete(receipt) {
            parts.append(localised("\(receipt.failures.count) files stayed where they are."))
            parts.append(contentsOf: failureLines(receipt, limit: 3))
        }
        if let note = unrecordedNote(receipt) {
            parts.append(note)
        }
        return parts.joined(separator: "\n")
    }
}
