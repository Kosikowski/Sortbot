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
            ProgressStateView(title: localised("Reading \(folderName)…")) {
                Button(module: "Cancel") { viewModel.startOver() }
                    .buttonStyle(.glass)
                    // Esc too: nothing has been decided yet, so there is
                    // nothing to lose by it.
                    .keyboardShortcut(.cancelAction)
            }

        case .preview:
            PreviewView(viewModel: viewModel)

        case let .tidying(folderName):
            ProgressStateView(
                title: localised("Tidying \(folderName)…"),
                notice: viewModel.notice,
                dismissNotice: { viewModel.dismissNotice() }
            )

        case let .done(folder, receipt):
            ReceiptView(folderName: folder.displayName, receipt: receipt, viewModel: viewModel)

        case let .undone(folder, receipt):
            UndoneView(folderName: folder.displayName, receipt: receipt, viewModel: viewModel)

        case let .failure(message):
            FailureView(message: message, viewModel: viewModel)
        }
    }
}

struct ProgressStateView<Actions: View>: View {
    let title: String
    /// Said while the files move — a folder dropped meanwhile was not opened,
    /// and why — and cleared by pressing it.
    var notice: String?
    var dismissNotice: () -> Void = {}
    /// What can be done while it runs: cancel a read; nothing for a tidy.
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(title)
                .font(.body)
                .foregroundStyle(.secondary)
            if let notice {
                NoticeLine(text: notice, dismiss: dismissNotice)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            actions
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension ProgressStateView where Actions == EmptyView {
    init(title: String, notice: String? = nil, dismissNotice: @escaping () -> Void = {}) {
        self.init(title: title, notice: notice, dismissNotice: dismissNotice) { EmptyView() }
    }
}
