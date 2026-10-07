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
    /// Counts the times the History sheet has closed, for the task that
    /// catches the window up with what was done there.
    @State private var historyCloses = 0
    /// What Before & After has lit up and unfolded, held here so it outlives
    /// a switch to another layout and back.
    @State private var beforeAfterMemory = BeforeAfterMemory()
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
            // The whole window is the drop target — the window itself, in
            // AppKit (`FolderDropWindow`); the dashed card is only the
            // affordance that says so.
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
            // An undo made there can have put back the very tidy whose
            // receipt is under the sheet, and given a free tidy back, so the
            // window catches up once it closes, however it was closed.
            .sheet(isPresented: $isShowingHistory, onDismiss: { historyCloses += 1 }) {
                HistoryView(viewModel: historyViewModel) { isShowingHistory = false }
            }
            // A task of the window's own rather than one started from the
            // dismissal: it ends with the window, and a second close cancels
            // the first's and starts again. One that finishes late anyway is
            // harmless — the view model checks the screen before it changes it.
            .task(id: historyCloses) {
                guard historyCloses > 0 else { return }
                await viewModel.historyDidChange()
            }
            .sheet(isPresented: isShowingUnlock) {
                UnlockView(viewModel: viewModel)
            }
            // Asked here, once for every layout: Cancel and Esc on a plan the
            // person has made choices in. Esc in the question keeps the plan,
            // so a key pressed twice out of habit still throws nothing away.
            .confirmationDialog(
                localised("Discard your changes to this plan?"),
                isPresented: Binding(
                    get: { viewModel.isConfirmingCancel },
                    set: { if !$0 { viewModel.keepPlan() } }
                ),
                titleVisibility: .visible
            ) {
                Button(role: .destructive) {
                    viewModel.discardPlan()
                } label: {
                    Text(module: "Discard Changes")
                }
                Button(role: .cancel) {
                    viewModel.keepPlan()
                } label: {
                    Text(module: "Keep Plan")
                }
            } message: {
                Text(module: "The files you unticked, the name clashes you settled and the suggestions you took up will be lost. Nothing has been moved.")
            }
            .onChange(of: purchases?.standing) {
                Task { await viewModel.storeDidChange() }
            }
            .onChange(of: layout) { _, chosen in onLayoutChosen(chosen) }
            // Forgotten when the plan goes, whichever layout is showing, so
            // the next folder's plan does not open on this one's choices.
            .onChange(of: viewModel.isOnAPlan) { _, isOnAPlan in
                if !isOnAPlan { beforeAfterMemory.forget() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch layout {
        case .ledger: LedgerWindowContent(viewModel: viewModel)
        case .workbench: WorkbenchWindowContent(viewModel: viewModel)
        case .beforeAfter: BeforeAfterWindowContent(viewModel: viewModel, memory: beforeAfterMemory)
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
            "Sortbot"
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

extension MainViewModel {
    /// True while a plan is on screen or being carried out.
    ///
    /// What a layout remembers about the plan — what it unfolded, lit up or
    /// selected — is about the plan in hand until it has gone. Not while a
    /// tidy runs: one the gate turns back returns to the same plan, which
    /// came back with all of that forgotten.
    var isOnAPlan: Bool {
        switch state {
        case .preview, .tidying: true
        default: false
        }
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
