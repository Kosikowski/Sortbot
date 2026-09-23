internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// Workbench: a sidebar of every destination folder plus a "Needs a look" queue
/// of the files where the app chose for the user, beside a table of the
/// selected folder's files.
///
/// One split view for every state, so the sidebar and the action bar stay put
/// while what is in them changes: folders before one is open, the plan's
/// contents while previewing, the receipt's afterwards.
struct WorkbenchWindowContent: View {
    @Bindable var viewModel: MainViewModel
    /// View state: which part of the plan the detail shows. Nil until the user
    /// picks, so each newly opened plan starts where its outline says to.
    @State private var selection: WorkbenchSelection?
    @State private var isChoosingFolder = false
    @State private var tidyTarget: WorkbenchTidyTarget?
    @State private var couldNotReveal = false

    init(viewModel: MainViewModel, selection: WorkbenchSelection? = nil) {
        self.viewModel = viewModel
        _selection = State(initialValue: selection)
    }

    var body: some View {
        WorkbenchSplit {
            sidebar
        } detail: {
            detail
                .overlay { dropOverlay }
        } bar: {
            bar
        }
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            // The open panel is itself the permission grant — no dialog of ours
            // needs to ask for access first.
            guard case let .success(url) = result else { return }
            Task { await viewModel.open(url: url, origin: .fileImporter) }
        }
        .onChange(of: previewedFolderID) { _, folder in
            // Forgotten when the plan goes, so the next one starts on its own
            // default rather than on whatever the last folder had selected. A
            // re-plan keeps the folder, and with it the selection.
            if folder == nil { selection = nil }
        }
        .onChange(of: isShowingReceipt) {
            couldNotReveal = false
        }
    }

    // MARK: Sidebar

    @ViewBuilder
    private var sidebar: some View {
        switch viewModel.state {
        case .drop, .failure:
            WorkbenchRecentsSidebar(viewModel: viewModel)
        case let .undone(folder, _):
            WorkbenchRecentsSidebar(
                viewModel: viewModel,
                current: folder,
                currentStatus: localised("Undone")
            )
        case let .scanning(folderName):
            WorkbenchScanningSidebar(folderName: folderName)
        case let .preview(folder, _, _, _):
            if let digest = viewModel.planDigest {
                WorkbenchPlanSidebar(
                    viewModel: viewModel,
                    folderName: folder.displayName,
                    digest: digest,
                    outline: WorkbenchOutline(digest: digest),
                    selection: resolvedSelection(in: digest)
                )
            }
        case let .tidying(folderName):
            WorkbenchTidyingSidebar(folderName: folderName, plan: viewModel.tidiedPlan)
        case let .done(folder, receipt):
            WorkbenchReceiptSidebar(
                viewModel: viewModel,
                folderName: folder.displayName,
                receipt: receipt,
                target: tidyTarget
            )
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        switch viewModel.state {
        case .drop:
            WorkbenchDropCard(isTargeted: viewModel.isDropTargeted) {
                WorkbenchDropPrompt(isTargeted: viewModel.isDropTargeted)
            }
        case let .failure(message):
            WorkbenchDropCard(isTargeted: viewModel.isDropTargeted) {
                if viewModel.isDropTargeted {
                    WorkbenchDropPrompt(isTargeted: true)
                } else {
                    WorkbenchRefusal(message: message)
                }
            }
        case let .scanning(folderName):
            WorkbenchScanningDetail(folderName: folderName)
        case .preview:
            if let digest = viewModel.planDigest {
                WorkbenchPlanDetail(
                    viewModel: viewModel,
                    digest: digest,
                    selection: WorkbenchOutline(digest: digest).resolve(selection)
                )
            }
        case let .tidying(folderName):
            WorkbenchTidyingDetail(
                folderName: folderName,
                plan: viewModel.tidiedPlan,
                destination: tidyTarget?.destination
            )
        case let .done(folder, receipt):
            WorkbenchReceiptDetail(
                viewModel: viewModel,
                folderName: folder.displayName,
                receipt: receipt,
                target: tidyTarget
            )
        case let .undone(folder, restoredCount):
            WorkbenchUndoneDetail(folderName: folder.displayName, restoredCount: restoredCount)
        }
    }

    /// Anything dragged over the window replaces what is on screen, so every
    /// state without a drop card of its own says so over the detail.
    @ViewBuilder
    private var dropOverlay: some View {
        if viewModel.isDropTargeted, !showsDropCard {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.mintWash)
                .strokeBorder(Theme.mintMark, lineWidth: 2)
                .overlay {
                    Label(module: "Release to see the plan", systemImage: "folder.badge.plus")
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.background, in: .capsule)
                }
                .padding(12)
                .allowsHitTesting(false)
        }
    }

    // MARK: Actions

    @ViewBuilder
    private var bar: some View {
        switch viewModel.state {
        case .drop:
            WorkbenchActionBar {
                Label(
                    module: "Everything happens on this Mac. Every tidy can be undone.",
                    systemImage: "lock"
                )
            } actions: {
                Button(module: "Choose Folder…") { isChoosingFolder = true }
                    .tidyButtonStyle(.primary)
            }
        case .failure:
            WorkbenchActionBar {
                // Back to the start and straight on to the open panel: a
                // cancelled panel leaves the drop target, not the refusal.
                Button(module: "Choose Another Folder") {
                    viewModel.startOver()
                    isChoosingFolder = true
                }
                .tidyButtonStyle(.primary)
            }
        case .scanning:
            WorkbenchActionBar {
                Text(module: "Nothing moves until you approve it.")
            } actions: {
                WorkbenchBusyButton(title: localised("Tidy"))
            }
        case .preview:
            previewBar
        case .tidying:
            WorkbenchActionBar {
                Label(
                    module: "Every move is written down, so it can be undone.",
                    systemImage: "list.bullet.clipboard"
                )
            } actions: {
                WorkbenchBusyButton(title: localised("Tidying…"))
            }
        case .done:
            receiptBar
        case .undone:
            WorkbenchActionBar {
                Text(module: "History shows this tidy as undone.")
            } actions: {
                Button {
                    Task { await viewModel.tidyAgain() }
                } label: {
                    Label(module: "Tidy Again", systemImage: "arrow.clockwise")
                }
                .tidyButtonStyle(.secondary)
                newTidyButton
            }
        }
    }

    private var previewBar: some View {
        WorkbenchActionBar {
            if let summary = viewModel.summary {
                Text(summary)
                    .monospacedDigit()
            }
        } actions: {
            Button(module: "Cancel") { viewModel.startOver() }
                .tidyButtonStyle(.secondary)
                .keyboardShortcut(.cancelAction)
            Button {
                // Noted before the tidy starts: the view model forgets where
                // the plan was filing the moment it does.
                tidyTarget = WorkbenchTidyTarget(destination: viewModel.destinationFolderName)
                Task { await viewModel.tidy() }
            } label: {
                Label(viewModel.primaryActionTitle, systemImage: "wand.and.sparkles")
                    .monospacedDigit()
            }
            .tidyButtonStyle(.primary)
            .disabled(!viewModel.canTidy)
            .keyboardShortcut(.return, modifiers: .command)
            .help(Text(verbatim: "\(viewModel.primaryActionTitle) (⌘↩)"))
        }
    }

    private var receiptBar: some View {
        WorkbenchActionBar {
            if couldNotReveal {
                Label(
                    module: "This folder can no longer be opened",
                    systemImage: "exclamationmark.triangle"
                )
            } else if viewModel.canUndoLastTidy {
                Text(module: "Reversible any time from History.")
            }
        } actions: {
            // Offered only when there is something on record to undo from. A
            // tidy whose journal write failed has nothing saying where the
            // files came from, so a button here could only fail.
            if viewModel.canUndoLastTidy {
                Button {
                    Task { await viewModel.undo() }
                } label: {
                    Label(module: "Undo", systemImage: "arrow.uturn.backward")
                }
                .tidyButtonStyle(.secondary)
                .disabled(viewModel.isUndoing)
                .keyboardShortcut("z", modifiers: .command)
            }
            Button(module: "Show in Finder") {
                Task { couldNotReveal = !(await viewModel.revealTidiedFolder()) }
            }
            .tidyButtonStyle(.secondary)
            newTidyButton
        }
    }

    private var newTidyButton: some View {
        Button {
            viewModel.startOver()
        } label: {
            Label(module: "New Tidy", systemImage: "wand.and.sparkles")
        }
        .tidyButtonStyle(.primary)
    }

    // MARK: State

    private func resolvedSelection(in digest: PlanDigest) -> Binding<WorkbenchSelection> {
        Binding(
            get: { WorkbenchOutline(digest: digest).resolve(selection) },
            set: { selection = $0 }
        )
    }

    /// The folder being previewed, or nil in any other state. Changes when a
    /// new plan arrives and not when this one is re-planned.
    private var previewedFolderID: FolderID? {
        guard case let .preview(folder, _, _, _) = viewModel.state else { return nil }
        return folder.id
    }

    private var isShowingReceipt: Bool {
        if case .done = viewModel.state { return true }
        return false
    }

    private var showsDropCard: Bool {
        switch viewModel.state {
        case .drop, .failure: true
        default: false
        }
    }
}
