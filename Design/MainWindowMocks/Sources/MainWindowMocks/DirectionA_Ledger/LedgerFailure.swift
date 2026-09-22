import SwiftUI

/// Ledger — Failure. A refused folder, said inline in the drop card rather
/// than in an alert: what happened, why, that nothing changed, and the way
/// on. The card is still a drop target and the recent folders stay in reach.
public struct LedgerFailureState: View {
    public init() {}
    public var body: some View {
        LedgerDropView(isTargeted: false, failure: RefusedFolderCard())
    }
}

#Preview("Ledger — Failure", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerFailureState()
}

#Preview("Ledger — Failure (dark)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerFailureState()
        .preferredColorScheme(.dark)
}
