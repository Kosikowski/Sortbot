import SwiftUI

/// Before & After — Drop, while a folder is dragged over the window. The Now
/// slot takes the mint rim and the ghost folders on the right come up in
/// their real blue: the two halves of the idea answer each other.
public struct BeforeAfterDropTargetedState: View {
    public init() {}
    public var body: some View {
        BeforeAfterDropView(isTargeted: true)
    }
}

#Preview("Before & After — Drop, dragging over", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterDropTargetedState()
}

#Preview("Before & After — Drop, dragging over (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterDropTargetedState()
        .preferredColorScheme(.dark)
}
