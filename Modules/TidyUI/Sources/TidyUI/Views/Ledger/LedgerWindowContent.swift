internal import SwiftUI

/// Ledger: today's single column done properly. Each group shows only the files
/// that need a decision and folds the rest behind a count; a summary with the
/// numbers that matter heads the plan, and a floating glass bar carries the one
/// action.
///
/// Scanning and Tidying keep the Preview's shape, and a refusal is said inside
/// the drop card, so the window changes content from state to state rather
/// than changing layout.
struct LedgerWindowContent: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        Group {
            switch viewModel.state {
            case .drop, .failure:
                // One view for both, so a refusal replaces the hero in place
                // and the drop target and recent folders never go away.
                LedgerDropView(viewModel: viewModel)

            case let .scanning(folderName):
                LedgerScanningView(folderName: folderName) { viewModel.startOver() }

            case .preview:
                LedgerPreviewView(viewModel: viewModel)

            case let .tidying(folderName):
                // The plan that was approved is kept by the model before the
                // move starts, so the screen can say what is being moved.
                LedgerTidyingView(
                    folderName: folderName,
                    plan: viewModel.tidiedPlan,
                    notice: viewModel.notice,
                    dismissNotice: { viewModel.dismissNotice() }
                )

            case let .done(folder, receipt):
                LedgerReceiptView(
                    folderName: folder.displayName,
                    receipt: receipt,
                    viewModel: viewModel
                )

            case let .undone(folder, receipt):
                LedgerUndoneView(
                    folderName: folder.displayName,
                    receipt: receipt,
                    viewModel: viewModel
                )
            }
        }
        // Ink mint, not the brand mint: it is text and checkboxes here, and the
        // brand mint is too light to read on white.
        .tint(Theme.mint)
    }
}
