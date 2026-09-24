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
    private let onLayoutChosen: LayoutChoice

    /// A layout the user has just picked.
    public typealias LayoutChoice = @MainActor (MainWindowLayout) -> Void

    /// - Parameter onLayoutChosen: told whenever the user picks another
    ///   layout, so the window can grow to the size it was designed at.
    public init(
        viewModel: MainViewModel,
        historyViewModel: HistoryViewModel,
        onLayoutChosen: @escaping LayoutChoice = { _ in }
    ) {
        self._viewModel = State(initialValue: viewModel)
        self._historyViewModel = State(initialValue: historyViewModel)
        self.onLayoutChosen = onLayoutChosen
    }

    public var body: some View {
        content
            .frame(
                minWidth: MainWindowLayout.minimumSize.width,
                minHeight: MainWindowLayout.minimumSize.height
            )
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
                    .accessibilityIdentifier("toolbar.history")
                }
                ToolbarItem {
                    // SettingsLink is the supported way in; the old
                    // showSettingsWindow: selector is private and unreliable.
                    SettingsLink {
                        Label(module: "Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("toolbar.settings")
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
            // A rule made from files in the plan, over the plan: saving it
            // re-plans, so the files move into its group before the person
            // has looked away.
            .sheet(item: Binding(
                get: { viewModel.ruleEditor },
                set: { viewModel.ruleEditor = $0 }
            )) { editor in
                RuleEditorView(viewModel: editor) { viewModel.ruleEditor = nil }
            }
            .sheet(isPresented: $isShowingHistory) {
                HistoryView(viewModel: historyViewModel) { isShowingHistory = false }
            }
            .sheet(isPresented: isShowingUnlock) {
                UnlockView(viewModel: viewModel)
            }
            .onChange(of: purchases?.standing) {
                Task { await viewModel.storeDidChange() }
            }
            .onChange(of: layout) { _, chosen in onLayoutChosen(chosen) }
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
#Preview("Scanning", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.scanning)
}

#Preview("Tidying", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.tidying)
}

#Preview("Failure", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.failure)
}
#endif
