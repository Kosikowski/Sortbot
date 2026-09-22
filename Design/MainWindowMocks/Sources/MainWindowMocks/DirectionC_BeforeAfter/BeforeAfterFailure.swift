import SwiftUI

/// Before & After — Failure. The refusal sits in the Now slot, where the
/// folder would have appeared; the slot is still a drop target and the
/// granted folders are right under it.
public struct BeforeAfterFailureState: View {
    public init() {}
    public var body: some View {
        BeforeAfterDropView(isTargeted: false, failure: RefusedFolderCard())
    }
}

#Preview("Before & After — Failure", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterFailureState()
}

#Preview("Before & After — Failure (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterFailureState()
        .preferredColorScheme(.dark)
}
