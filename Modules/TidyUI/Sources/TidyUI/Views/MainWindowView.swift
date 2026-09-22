public import SwiftUI
internal import PurchaseCore
internal import PurchaseUI
internal import TidyDomain

/// The single window. Its three states are the whole product:
/// drop a folder, review the plan, read the receipt.
///
/// Everything a layout shares lives here — the title, the toolbar, the drop
/// target over the whole window, the history sheet — and the layout the user
/// picked draws the rest from the same view model.
public struct MainWindowView: View {
    @State private var viewModel: MainViewModel
    @State private var historyViewModel: HistoryViewModel
    @State private var isShowingHistory = false
    @AppStorage(MainWindowLayout.storageKey) private var layout = MainWindowLayout.default
    @Environment(\.purchaseState) private var purchases
    private let onLayoutChange: LayoutChange

    /// The layout, and whether the user has just picked it.
    public typealias LayoutChange = @MainActor (MainWindowLayout, _ isUserChoice: Bool) -> Void

    /// - Parameter onLayoutChange: told the layout when the window appears and
    ///   whenever the user picks another, so the window can make room for it.
    ///   The hosting view does not pass SwiftUI's sizes on to the window.
    public init(
        viewModel: MainViewModel,
        historyViewModel: HistoryViewModel,
        onLayoutChange: @escaping LayoutChange = { _, _ in }
    ) {
        self._viewModel = State(initialValue: viewModel)
        self._historyViewModel = State(initialValue: historyViewModel)
        self.onLayoutChange = onLayoutChange
    }

    public var body: some View {
        content
            .frame(minWidth: layout.minimumSize.width, minHeight: layout.minimumSize.height)
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem {
                    layoutMenu
                }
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
            .sheet(isPresented: isShowingUnlock) {
                UnlockView(viewModel: viewModel)
            }
            .onChange(of: purchases?.standing) {
                Task { await viewModel.storeDidChange() }
            }
            .onAppear { onLayoutChange(layout, false) }
            .onChange(of: layout) { _, chosen in onLayoutChange(chosen, true) }
    }

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .ledger: LedgerWindowContent(viewModel: viewModel)
        case .workbench: WorkbenchWindowContent(viewModel: viewModel)
        case .beforeAfter: BeforeAfterWindowContent(viewModel: viewModel)
        case .classic: ClassicWindowContent(viewModel: viewModel)
        }
    }

    private var isShowingUnlock: Binding<Bool> {
        Binding(
            get: { viewModel.isShowingUnlock },
            set: { if !$0 { viewModel.dismissUnlock() } }
        )
    }

    private var layoutMenu: some View {
        Menu {
            Picker(selection: $layout) {
                ForEach(MainWindowLayout.allCases) { option in
                    Label(option.title, systemImage: option.systemImage).tag(option)
                }
            } label: {
                Text(module: "Layout")
            }
            .pickerStyle(.inline)
        } label: {
            Label(module: "Layout", systemImage: layout.systemImage)
        }
        .help(localised("Layout"))
    }

    private var title: String {
        switch viewModel.state {
        case .drop, .failure:
            // The app's own name, which is not translated.
            "Tidy Folders"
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
