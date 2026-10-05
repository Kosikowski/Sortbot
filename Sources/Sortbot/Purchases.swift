import Foundation
import os
import PurchaseCore
import TidyPersistence
import TidyUI

/// App policy over the store's facts: whether a tidy may run, and the free
/// tidies it uses up or gives back.
protocol TidyAccessGating: Sendable {
    func access() async -> TidyAccess
    /// Counts a finished tidy against the free ones.
    func useFreeTidy(_ recordID: UUID) async
    /// Gives back the free tidy a tidy used: it was undone in full, and so
    /// delivered nothing.
    func returnFreeTidy(_ recordID: UUID) async
}

/// Where the free tidies used so far are kept.
protocol FreeTidyStoring: Sendable {
    func freeTidiesUsed() async -> Set<UUID>
    func recordFreeTidy(_ recordID: UUID) async throws
    func returnFreeTidy(_ recordID: UUID) async throws
}

extension AppStateStore: FreeTidyStoring {
    func freeTidiesUsed() -> Set<UUID> {
        currentState().freeTidiesUsed
    }
}

/// The gate as it runs in the app: the unlock from the App Store, the count
/// from the app's own state.
struct StoreTidyAccessGate: TidyAccessGating {
    let store: PurchaseStore
    let freeTidies: any FreeTidyStoring

    func access() async -> TidyAccess {
        let isUnlocked = await isUnlocked()
        let used = await freeTidies.freeTidiesUsed().count
        return TidyAccess(isUnlocked: isUnlocked, freeTidiesUsed: used)
    }

    /// Waits for the store's first answer: until it has given one, "not
    /// bought" would be a guess, and the guess that shows a paying customer
    /// the paywall.
    @MainActor
    private func isUnlocked() async -> Bool {
        let standing = await store.knownStanding()
        return standing.access(to: TidyProducts.unlock, at: store.clock.now).isGranted ?? false
    }

    func useFreeTidy(_ recordID: UUID) async {
        do {
            try await freeTidies.recordFreeTidy(recordID)
        } catch {
            // The tidy happened either way. A count that failed to be written
            // gives a tidy away; failing the tidy over it would be worse.
            AppLog.purchases.error("A free tidy could not be counted")
        }
    }

    func returnFreeTidy(_ recordID: UUID) async {
        do {
            try await freeTidies.returnFreeTidy(recordID)
        } catch {
            AppLog.purchases.error("A free tidy could not be given back")
        }
    }
}

/// What the store package reports, into the unified log. Its events carry
/// product identifiers and type names only — nothing an account could be
/// recognised by — so they are public as they stand.
struct OSPurchaseLogger: PurchaseLogging {
    func log(_ event: PurchaseEvent) {
        AppLog.purchases.info("\(String(describing: event), privacy: .public)")
    }
}
