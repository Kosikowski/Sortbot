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
        // Said as the folder filed into, which is the setting to change — not
        // as the folder being tidied, which is fine. The same words when the
        // folder is chosen in Settings and when a tidy finds it refused.
        case let TidyError.destinationRefused(reason):
            describeDestination(reason)
        case let TidyError.notAFolder(name):
            localised("“\(name)” is a file, not a folder. Drop a folder to tidy what is in it.")
        case TidyError.recordNotFound:
            localised("That tidy is no longer in the history, so it can't be undone.")
        // The record names a folder the app has no live grant for. Said as a
        // folder problem, because that is what it is to the person reading it:
        // the tidy is still on record, and re-opening the folder restores it.
        case TidyError.undoFolderUnavailable:
            localised(
                "That tidy can't be undone until Sortbot can reach both folders again. Open them once to restore access."
            )
        // Records written by a newer build. The user's files are untouched; it
        // is Sortbot's own account of them this version cannot read.
        case RecordStoreError.unsupportedSchema:
            localised(
                "These records were written by a newer version of Sortbot, so this one can't read them. Update Sortbot to carry on."
            )
        // Not damage, and nothing was moved aside: the file is there and will
        // be read again on the next try.
        case RecordStoreError.unreadable:
            localised(
                "Sortbot couldn't read its own settings or history just now. Nothing was changed; try again in a moment."
            )
        // A write from a window that had not caught up: someone else deleted
        // the rule, or forgot the folder, while it was open.
        case SettingsWriteError.ruleNoLongerExists:
            localised("That rule is no longer in the list — it was deleted in another window — so the change went nowhere.")
        case SettingsWriteError.folderNoLongerRemembered:
            localised("Sortbot no longer remembers that folder, so the change went nowhere.")
        case let RecordStoreError.damagedFileNotPreserved(url):
            localised(
                "Sortbot could not read \(url.lastPathComponent), and could not move it aside either. Move it somewhere safe by hand and Sortbot will start again."
            )
        // A grant that will not resolve and a grant that was revoked are one
        // thing to the person looking at the screen: the folder is out of
        // reach, and re-opening it is what puts it back.
        case FolderAccessError.accessLost, FolderAccessFailure.unresolved:
            localised(
                "Sortbot has lost access to that folder. Open it again to restore access."
            )
        // Not a grant problem, so not sent to re-open the folder: the disk is
        // what is missing, and plugging it back in is all it takes.
        case FolderAccessError.unreachable, FolderGrantError.unreachable:
            localised(
                "Sortbot can't reach that folder right now. If it's on an external or network disk, connect it and try again."
            )
        case FolderGrantError.notKept:
            localised("Sortbot couldn't keep access to that folder. Try choosing it again.")
        // The window offers the unlock before a tidy gets this far; this is
        // for the rare tidy that reaches the last gate anyway.
        case TidyAccessError.unlockRequired:
            localised("Unlock Sortbot to tidy more folders. Previews, undo and history stay free.")
        case FolderAccessError.notGranted:
            localised(
                "Sortbot doesn't have access to that folder. Open it once to grant access."
            )
        default:
            (error as NSError).localizedDescription
        }
    }

    /// Why a folder cannot be filed into, said about filing into it.
    private static func describeDestination(_ reason: ProtectedLocationReason) -> String {
        switch reason {
        case .homeRoot:
            localised("Sortbot can't file into your home folder — choose a folder inside it, like Documents.")
        case .volumeRoot:
            localised("Sortbot can't file into the root of a disk — choose a folder on it instead.")
        case .systemLocation, .libraryFolder:
            localised("Sortbot can't file into system folders, which macOS needs to stay as they are.")
        case .insideAPackage:
            localised("That item is an app or a library bundle, not a folder to file into.")
        case .inTrash:
            localised(
                "The folder this one files into is in the Trash. Put it back, or choose another in Settings."
            )
        }
    }

    private static func describe(_ reason: ProtectedLocationReason) -> String {
        switch reason {
        case .homeRoot:
            localised(
                "Sortbot can't tidy your home folder — choose a folder inside it, like Downloads."
            )
        case .volumeRoot:
            localised("Sortbot can't tidy the root of a disk — choose a folder on it instead.")
        case .systemLocation, .libraryFolder:
            localised(
                "Sortbot can't tidy system folders, which macOS needs to stay as they are."
            )
        case .insideAPackage:
            localised("That item is an app or a library bundle, not a folder to tidy.")
        // Usually a remembered folder thrown away since: its bookmark followed
        // it into the Trash. Said as where it is, because putting it back is
        // what the person can do about it.
        case .inTrash:
            localised("That folder is in the Trash. Put it back first: Sortbot won’t tidy the Trash or file anything into it.")
        }
    }
}
