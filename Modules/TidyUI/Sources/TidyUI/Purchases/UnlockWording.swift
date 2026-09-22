internal import PurchaseCore

/// What the unlock says about how a purchase or restore went.
///
/// Worded per outcome, as the store package asks: a cancellation is something
/// the person chose and wants no words about; a failure happened to them and
/// needs saying.
enum UnlockWording {
    /// Nil when there is nothing to say.
    static func notice(for completion: PurchaseCompletion) -> String? {
        switch completion {
        case .pending:
            localised("Waiting for approval.")
        case .notCounted:
            localised("This purchase doesn’t unlock Tidy Folders for this Apple Account.")
        case .cancelled, .owned, .trialRunning, .trialUsed, .subscribed, .offerNotApplied,
             .planChangeScheduled, .nonRenewing:
            nil
        }
    }

    static func sentence(for error: PurchaseError) -> String {
        switch error {
        case .unverified:
            // Never a cancellation: the person may have been charged.
            localised("The purchase couldn’t be verified. Try Restore Purchases, and contact support if you were charged.")
        case .revoked:
            localised("The App Store has taken this purchase back, so nothing is unlocked.")
        case .productUnavailable, .notAvailableInStorefront, .unsupported:
            localised("The unlock isn’t available at the moment.")
        case .purchaseNotAllowed:
            localised("Purchases are switched off on this Mac.")
        case .network:
            localised("The App Store couldn’t be reached. Try again in a moment.")
        case .alreadyInProgress:
            localised("A purchase is already under way.")
        case .system, .invalidConfirmation, .offerRefused, .offerNotSigned, .unknown:
            localised("Something went wrong with the App Store. Try again.")
        }
    }
}
