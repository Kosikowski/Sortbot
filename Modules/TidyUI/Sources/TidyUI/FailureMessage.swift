internal import Foundation
internal import TidyApplication
internal import TidyDomain

/// Turns an error into the sentence the user reads.
///
/// One place, because the same condition reaches people through every screen
/// that can fail: a folder grant that has gone stale must read the same under
/// the drop target as it does in the settings window, and a screen wording its
/// own would drift from the rest at the first change.
///
/// `localizedDescription` is the last resort, and it is only kind when the
/// error came from Cocoa. A Swift error carrying no copy of its own arrives as
/// "The operation couldn't be completed. (Module.SomeError error 1.)" — which
/// is why every condition the app can foresee is named here instead.
///
/// Public because the launch alert is one of those screens: a composition root
/// that cannot build itself has to say why, and wording it separately is how
/// two accounts of one condition start to drift.
public enum FailureMessage {
    public static func text(for error: any Error) -> String {
        switch error {
        case let TidyError.folderRefused(reason):
            describe(reason)
        case TidyError.recordNotFound:
            localised("That tidy is no longer in the history, so it can't be undone.")
        // The record names a folder the app has no live grant for. Said as a
        // folder problem, because that is what it is to the person reading it:
        // the tidy is still on record, and re-opening the folder restores it.
        case TidyError.undoFolderUnavailable:
            localised(
                "That tidy can't be undone until Tidy Folders can reach both folders again. Open them once to restore access."
            )
        // Records written by a newer build. The user's files are untouched; it
        // is TidyFolder's own account of them this version cannot read.
        case RecordStoreError.unsupportedSchema:
            localised(
                "These records were written by a newer version of Tidy Folders, so this one can't read them. Update Tidy Folders to carry on."
            )
        case let RecordStoreError.damagedFileNotPreserved(url):
            localised(
                "Tidy Folders could not read \(url.lastPathComponent), and could not move it aside either. Move it somewhere safe by hand and Tidy Folders will start again."
            )
        // A grant that will not resolve and a grant that was revoked are one
        // thing to the person looking at the screen: the folder is out of
        // reach, and re-opening it is what puts it back.
        case FolderAccessError.accessLost, FolderAccessFailure.unresolved:
            localised(
                "Tidy Folders has lost access to that folder. Open it again to restore access."
            )
        // Not a grant problem, so not sent to re-open the folder: the disk is
        // what is missing, and plugging it back in is all it takes.
        case FolderAccessError.unreachable, FolderGrantError.unreachable:
            localised(
                "Tidy Folders can't reach that folder right now. If it's on an external or network disk, connect it and try again."
            )
        case FolderGrantError.notKept:
            localised("Tidy Folders couldn't keep access to that folder. Try choosing it again.")
        // The window offers the unlock before a tidy gets this far; this is
        // for the rare tidy that reaches the last gate anyway.
        case TidyAccessError.unlockRequired:
            localised("Unlock Tidy Folders to tidy more folders. Previews, undo and history stay free.")
        case FolderAccessError.notGranted:
            localised(
                "Tidy Folders doesn't have access to that folder. Open it once to grant access."
            )
        default:
            (error as NSError).localizedDescription
        }
    }

    private static func describe(_ reason: ProtectedLocationReason) -> String {
        switch reason {
        case .homeRoot:
            localised(
                "Tidy Folders can't tidy your home folder — choose a folder inside it, like Downloads."
            )
        case .volumeRoot:
            localised("Tidy Folders can't tidy the root of a disk — choose a folder on it instead.")
        case .systemLocation, .libraryFolder:
            localised(
                "Tidy Folders can't tidy system folders, which macOS needs to stay as they are."
            )
        case .insideAPackage:
            localised("That item is an app or a library bundle, not a folder to tidy.")
        }
    }
}
