internal import SwiftUI
internal import TidyDomain

/// The window as it was before the three layouts were designed, kept as a
/// fourth so the new ones can be judged against it in the running app.
struct ClassicWindowContent: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        switch viewModel.state {
        case .drop:
            DropView(viewModel: viewModel)

        case let .scanning(folderName):
            ProgressStateView(title: localised("Reading \(folderName)…"))

        case .preview:
            PreviewView(viewModel: viewModel)

        case let .tidying(folderName):
            ProgressStateView(title: localised("Tidying \(folderName)…"))

        case let .done(folder, receipt):
            ReceiptView(folderName: folder.displayName, receipt: receipt, viewModel: viewModel)

        case let .undone(folder, restoredCount):
            UndoneView(folderName: folder.displayName, restoredCount: restoredCount, viewModel: viewModel)

        case let .failure(message):
            FailureView(message: message, viewModel: viewModel)
        }
    }
}

struct ProgressStateView: View {
    let title: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(title)
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
