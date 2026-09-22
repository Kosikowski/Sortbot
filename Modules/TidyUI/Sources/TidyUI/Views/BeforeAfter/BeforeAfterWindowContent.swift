internal import SwiftUI

/// Before & After: the folder as it is now, one small tile per file, beside the
/// tidy tree it will become; selecting a folder lights its files up on the
/// left.
///
/// Every state tells the same story in the same two panes, so nothing jumps
/// between them: the drop slot becomes the folder, the ghost tree becomes the
/// plan, the plan becomes the receipt.
struct BeforeAfterWindowContent: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        Group {
            switch viewModel.state {
            case .drop:
                BeforeAfterDropView(viewModel: viewModel)

            case let .failure(message):
                BeforeAfterDropView(viewModel: viewModel, failure: message)

            case let .scanning(folderName):
                BeforeAfterScanningView(folderName: folderName)

            case .preview:
                BeforeAfterPreviewView(viewModel: viewModel)

            case let .tidying(folderName):
                BeforeAfterTidyingView(folderName: folderName, plan: viewModel.tidiedPlan)

            case let .done(folder, receipt):
                BeforeAfterDoneView(folder: folder, receipt: receipt, viewModel: viewModel)

            case let .undone(folder, restoredCount):
                BeforeAfterUndoneView(
                    folder: folder,
                    restoredCount: restoredCount,
                    viewModel: viewModel
                )
            }
        }
        // Ink mint for links, checkboxes and selection; the one prominent
        // button carries its own, deeper fill.
        .tint(Theme.mint)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
