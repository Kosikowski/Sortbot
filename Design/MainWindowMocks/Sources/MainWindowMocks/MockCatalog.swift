import SwiftUI

/// One mock at its real window size, for the render tests. The `#Preview`
/// blocks next to each view are what a person opens; this list is what the
/// tests walk so every mock is looked at in both appearances.
public struct MockScreen: Identifiable, Sendable {
    /// Also the PNG file name stem: direction, state number, state name.
    public let id: String
    public let size: CGSize
    public let make: @MainActor @Sendable () -> AnyView

    init<V: View>(_ id: String, _ size: CGSize, _ view: @escaping @MainActor @Sendable () -> V) {
        self.id = id
        self.size = size
        self.make = { AnyView(view()) }
    }
}

public enum MockCatalog {
    public static let all: [MockScreen] = ledger + workbench + beforeAfter

    static let ledger: [MockScreen] = {
        let size = MockWindowSize.ledger
        return [
            MockScreen("A-Ledger-1-Drop", size) { LedgerDropState() },
            MockScreen("A-Ledger-2-DropTargeted", size) { LedgerDropTargetedState() },
            MockScreen("A-Ledger-3-Scanning", size) { LedgerScanningState() },
            MockScreen("A-Ledger-4-Preview", size) { LedgerPreviewState() },
            MockScreen("A-Ledger-4-Preview-polish", size) { LedgerPreviewState().polish() },
            MockScreen("A-Ledger-4-Preview-images-unfolded", size) { LedgerPreviewState(expandedGroups: ["images"]) },
            MockScreen("A-Ledger-5-Tidying", size) { LedgerTidyingState() },
            MockScreen("A-Ledger-6-Done", size) { LedgerDoneState() },
            MockScreen("A-Ledger-6-Done-polish", size) { LedgerDoneState().polish() },
            MockScreen("A-Ledger-7-Undone", size) { LedgerUndoneState() },
            MockScreen("A-Ledger-8-Failure", size) { LedgerFailureState() },
        ]
    }()

    static let workbench: [MockScreen] = {
        let size = MockWindowSize.workbench
        return [
            MockScreen("B-Workbench-1-Drop", size) { WorkbenchDropState() },
            MockScreen("B-Workbench-2-DropTargeted", size) { WorkbenchDropTargetedState() },
            MockScreen("B-Workbench-3-Scanning", size) { WorkbenchScanningState() },
            MockScreen("B-Workbench-4-Preview", size) { WorkbenchPreviewState() },
            MockScreen("B-Workbench-4-Preview-polish", size) { WorkbenchPreviewState().polish() },
            MockScreen("B-Workbench-4-Preview-images", size) { WorkbenchPreviewState.imagesSelected() },
            MockScreen("B-Workbench-4-Preview-screenshots", size) { WorkbenchPreviewState.screenshotsSelected() },
            MockScreen("B-Workbench-5-Tidying", size) { WorkbenchTidyingState() },
            MockScreen("B-Workbench-6-Done", size) { WorkbenchDoneState() },
            MockScreen("B-Workbench-6-Done-polish", size) { WorkbenchDoneState().polish() },
            MockScreen("B-Workbench-7-Undone", size) { WorkbenchUndoneState() },
            MockScreen("B-Workbench-8-Failure", size) { WorkbenchFailureState() },
        ]
    }()

    static let beforeAfter: [MockScreen] = {
        let size = MockWindowSize.beforeAfter
        return [
            MockScreen("C-BeforeAfter-1-Drop", size) { BeforeAfterDropState() },
            MockScreen("C-BeforeAfter-2-DropTargeted", size) { BeforeAfterDropTargetedState() },
            MockScreen("C-BeforeAfter-3-Scanning", size) { BeforeAfterScanningState() },
            MockScreen("C-BeforeAfter-4-Preview", size) { BeforeAfterPreviewState() },
            MockScreen("C-BeforeAfter-4-Preview-polish", size) { BeforeAfterPreviewState().polish() },
            MockScreen("C-BeforeAfter-4-Preview-images-unfolded", size) { BeforeAfterPreviewState.imagesUnfolded() },
            MockScreen("C-BeforeAfter-5-Tidying", size) { BeforeAfterTidyingState() },
            MockScreen("C-BeforeAfter-6-Done", size) { BeforeAfterDoneState() },
            MockScreen("C-BeforeAfter-6-Done-polish", size) { BeforeAfterDoneState().polish() },
            MockScreen("C-BeforeAfter-7-Undone", size) { BeforeAfterUndoneState() },
            MockScreen("C-BeforeAfter-8-Failure", size) { BeforeAfterFailureState() },
        ]
    }()
}
