internal import SwiftUI

/// Ledger: today's single column done properly. Each group shows only the files
/// that need a decision and folds the rest behind a count; a summary with the
/// numbers that matter heads the plan, and a floating glass bar carries the one
/// action.
///
/// Placeholder until the layout is built: shows the classic window.
struct LedgerWindowContent: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        ClassicWindowContent(viewModel: viewModel)
    }
}
