import SwiftUI

/// Workbench — Drop, while a folder is dragged over the window. The whole
/// window accepts the drop; the detail's card turns solid mint and says what
/// releasing will do.
public struct WorkbenchDropTargetedState: View {
    public init() {}
    public var body: some View {
        WorkbenchDropView(isTargeted: true)
    }
}

#Preview("Workbench — Drop, dragging over", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchDropTargetedState()
}

#Preview("Workbench — Drop, dragging over (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchDropTargetedState()
        .preferredColorScheme(.dark)
}
