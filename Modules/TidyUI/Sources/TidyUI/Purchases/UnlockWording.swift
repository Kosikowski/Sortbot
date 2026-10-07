internal import PurchaseCore

/// What the unlock says about how a purchase or restore went.
///
/// Worded per outcome, as the store package asks: a cancellation is something
/// the person chose and wants no words about; a failure happened to them and
/// needs saying.
enum UnlockWording {
    /// Nil when there is nothing to say.
    ///
    /// A purchase waiting for approval says nothing here. The store keeps it
    /// among its pending approvals for exactly as long as that is true, and
    /// the views say "Waiting for approval." from there (`isAwaitingApproval`):
    /// said here as well, the unlock sheet showed it twice, and went on
    /// showing this copy after the approval came.
    static func notice(for completion: PurchaseCompletion) -> String? {
        switch completion {
        case .notCounted:
            localised("This purchase doesn’t unlock Sortbot for this Apple Account.")
        case .pending, .cancelled, .owned, .trialRunning, .trialUsed, .subscribed, .offerNotApplied,
             .planChangeScheduled, .nonRenewing:
            nil
        }
    }

    /// Whether the unlock has been asked for and is waiting on someone's
    /// approval (Ask to Buy), as the store knows it now.
    @MainActor
    static func isAwaitingApproval(_ purchases: (any PurchaseStateProviding)?) -> Bool {
        purchases?.pendingApprovals.contains(TidyProducts.unlock) == true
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
