#if DEBUG
import Foundation
import PurchaseCore
import PurchaseTestKit
import Testing
import TidyUI
@testable import TidyFolder

/// A count that stays put, so the store's answer is the only thing that moves.
private actor FixedFreeTidies: FreeTidyStoring {
    private let used: Set<UUID>

    init(used count: Int) {
        used = Set((0..<count).map { _ in UUID() })
    }

    func freeTidiesUsed() -> Set<UUID> { used }
    func recordFreeTidy(_ recordID: UUID) {}
    func returnFreeTidy(_ recordID: UUID) {}
}

@MainActor
private final class Flag {
    var isSet = false
}

/// The gate against a simulated store: the few lines that decide whether a
/// paying customer is shown the paywall.
@MainActor
@Suite("StoreTidyAccessGate — the store's answer, never a guess")
struct StoreTidyAccessGateTests {
    private func makeGate(
        usedFreeTidies: Int = TidyAccess.freeTidies,
        arrange: (SimulatedStoreFront) -> Void = { _ in }
    ) -> (StoreTidyAccessGate, SimulatedStoreFront, PurchaseStore) {
        let front = SimulatedStoreFront(catalogue: TidyProducts.catalogue)
        arrange(front)
        let store = PurchaseStore(catalogue: TidyProducts.catalogue, front: front)
        let gate = StoreTidyAccessGate(
            store: store,
            freeTidies: FixedFreeTidies(used: usedFreeTidies)
        )
        return (gate, front, store)
    }

    @Test("An owner with every free tidy used is unlocked")
    func ownerIsUnlocked() async {
        let (gate, _, _) = makeGate { $0.seed(TidyProducts.unlock) }
        #expect(await gate.access() == .unlocked)
    }

    @Test("Unlocked by a family member's purchase is unlocked")
    func familySharingUnlocks() async {
        let (gate, _, _) = makeGate {
            $0.seed(TidyProducts.unlock, ownership: .familyShared)
        }
        #expect(await gate.access() == .unlocked)
    }

    @Test("Not bought, the free tidies decide", arguments: [0, 3, 5])
    func notBoughtCounts(used: Int) async {
        let (gate, _, _) = makeGate(usedFreeTidies: used)
        let expected = TidyAccess(isUnlocked: false, freeTidiesUsed: used)
        #expect(await gate.access() == expected)
    }

    /// Answering "not bought" before the store has answered would show a
    /// paying customer the paywall.
    @Test("A store that has not answered is waited for, not taken as not bought")
    func waitsForTheFirstAnswer() async {
        let (gate, front, _) = makeGate { front in
            front.seed(TidyProducts.unlock)
            front.ownershipGate.close()
        }
        let answered = Flag()
        let asking = Task {
            let access = await gate.access()
            answered.isSet = true
            return access
        }
        for _ in 0..<50 { await Task.yield() }
        #expect(!answered.isSet)

        front.ownershipGate.open()

        #expect(await asking.value == .unlocked)
    }

    @Test("A refund puts the free tidies back in charge")
    func refundFallsBackToTheCount() async {
        let (gate, front, store) = makeGate { $0.seed(TidyProducts.unlock) }
        #expect(await gate.access() == .unlocked)

        front.revoke(TidyProducts.unlock)
        await store.refresh()

        #expect(await gate.access() == .exhausted)
    }
}
#endif
