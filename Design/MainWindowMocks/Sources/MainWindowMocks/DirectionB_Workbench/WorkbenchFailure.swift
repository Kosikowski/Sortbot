import SwiftUI

/// Workbench — Failure. The refusal is said in the detail, where the plan
/// would have been; the sidebar still offers every granted folder, and the
/// forward action becomes "Choose Another Folder".
public struct WorkbenchFailureState: View {
    public init() {}
    public var body: some View {
        WorkbenchDropView(isTargeted: false, failure: RefusedFolderCard(showsButton: false))
    }
}

#Preview("Workbench — Failure", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchFailureState()
}

#Preview("Workbench — Failure (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchFailureState()
        .preferredColorScheme(.dark)
}
