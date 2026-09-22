public import SwiftUI
internal import TidyDomain

/// The single window. Its three states are the whole product:
/// drop a folder, review the plan, read the receipt.
public struct MainWindowView: View {
    @State private var viewModel: MainViewModel
    @State private var historyViewModel: HistoryViewModel
    @State private var isShowingHistory = false

    public init(viewModel: MainViewModel, historyViewModel: HistoryViewModel) {
        self._viewModel = State(initialValue: viewModel)
        self._historyViewModel = State(initialValue: historyViewModel)
    }

    public var body: some View {
        content
            .frame(minWidth: 560, minHeight: 460)
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem {
                    Button {
                        isShowingHistory = true
                    } label: {
                        Label(module: "History", systemImage: "clock.arrow.circlepath")
                    }
                }
                ToolbarItem {
                    // SettingsLink is the supported way in; the old
                    // showSettingsWindow: selector is private and unreliable.
                    SettingsLink {
                        Label(module: "Settings", systemImage: "gearshape")
                    }
                }
            }
            // The whole window is the drop target; the dashed card is only the
            // affordance that says so.
            .dropDestination(for: URL.self) { urls, _ in
                guard !urls.isEmpty else { return false }
                Task { await viewModel.open(urls: urls, origin: .drop) }
                return true
            } isTargeted: { isTargeted in
                viewModel.setDropTargeted(isTargeted)
            }
            .task { await viewModel.refreshRecentFolders() }
            .sheet(isPresented: $isShowingHistory) {
                HistoryView(viewModel: historyViewModel) { isShowingHistory = false }
            }
    }

    @ViewBuilder
    private var content: some View {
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

    private var title: String {
        switch viewModel.state {
        case .drop, .failure:
            // The app's own name, which is not translated.
            "TidyFolder"
        case let .scanning(folderName), let .tidying(folderName):
            folderName
        case let .preview(folder, _, _, _):
            folder.displayName
        case let .done(folder, _), let .undone(folder, _):
            folder.displayName
        }
    }

    private var subtitle: String {
        guard case let .preview(_, plan, _, _) = viewModel.state else { return "" }
        return localised("\(plan.candidateCount) items")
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

#if DEBUG
#Preview("Scanning", traits: .fixedLayout(width: 640, height: 520)) {
    MainWindowPreview(.scanning)
}

#Preview("Tidying", traits: .fixedLayout(width: 640, height: 520)) {
    MainWindowPreview(.tidying)
}

#Preview("Failure", traits: .fixedLayout(width: 640, height: 520)) {
    MainWindowPreview(.failure)
}
#endif
