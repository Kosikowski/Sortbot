internal import SwiftUI

/// Before & After: the folder as it is now, one small tile per file, beside the
/// tidy tree it will become; selecting a folder lights its files up on the
/// left.
///
/// Placeholder until the layout is built: shows the classic window.
struct BeforeAfterWindowContent: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        ClassicWindowContent(viewModel: viewModel)
    }
}
