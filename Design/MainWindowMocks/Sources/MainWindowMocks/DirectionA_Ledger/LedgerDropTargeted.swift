import SwiftUI

/// Ledger — Drop, while a folder is dragged over the window. The whole window
/// is the target; the card only says so: its dashes join into a solid mint
/// rim, the sheets drop toward the folder, and the words change to what
/// releasing will do. The folder's name is not shown — reading the dragged
/// URL before the drop is accepted would void the sandbox grant.
public struct LedgerDropTargetedState: View {
    public init() {}
    public var body: some View {
        LedgerDropView(isTargeted: true)
    }
}

#Preview("Ledger — Drop, dragging over", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerDropTargetedState()
}

#Preview("Ledger — Drop, dragging over (dark)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerDropTargetedState()
        .preferredColorScheme(.dark)
}
