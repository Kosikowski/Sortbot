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
enum FailureMessage {
    static func text(for error: any Error) -> String {
        switch error {
        case let TidyError.folderRefused(reason):
            describe(reason)
        case TidyError.recordNotFound:
            localised("That tidy is no longer in the history, so it can't be undone.")
        // A grant that will not resolve and a grant that was revoked are one
        // thing to the person looking at the screen: the folder is out of
        // reach, and re-opening it is what puts it back.
        case FolderAccessError.accessLost, FolderAccessFailure.unresolved:
            localised(
                "TidyFolder has lost access to that folder. Open it again to restore access."
            )
        case FolderAccessError.notGranted:
            localised(
                "TidyFolder doesn't have access to that folder. Open it once to grant access."
            )
        default:
            (error as NSError).localizedDescription
        }
    }

    private static func describe(_ reason: ProtectedLocationReason) -> String {
        switch reason {
        case .homeRoot:
            localised(
                "TidyFolder can't tidy your home folder — choose a folder inside it, like Downloads."
            )
        case .volumeRoot:
            localised("TidyFolder can't tidy the root of a disk — choose a folder on it instead.")
        case .systemLocation, .libraryFolder:
            localised(
                "TidyFolder can't tidy system folders, which macOS needs to stay as they are."
            )
        case .insideAPackage:
            localised("That item is an app or a library bundle, not a folder to tidy.")
        }
    }
}
