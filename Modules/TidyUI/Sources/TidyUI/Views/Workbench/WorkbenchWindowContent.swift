internal import SwiftUI

/// Workbench: a sidebar of every destination folder plus a "Needs a look" queue
/// of the files where the app chose for the user, beside a table of the
/// selected folder's files.
///
/// Placeholder until the layout is built: shows the classic window.
struct WorkbenchWindowContent: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        ClassicWindowContent(viewModel: viewModel)
    }
}
