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
    /// View state: which part of the plan the detail shows. Nil while no plan
    /// is on screen, so each newly opened plan starts where its outline says
    /// to; from then on, whatever the detail is showing.
    @State private var selection: WorkbenchSelection?
    @State private var isChoosingFolder = false
    @State private var couldNotReveal = false

    init(viewModel: MainViewModel, selection: WorkbenchSelection? = nil) {
        self.viewModel = viewModel
        _selection = State(initialValue: selection)
    }

    var body: some View {
        // Read once a drawing: each read builds the digest again, and the
        // sidebar, the detail and the pin below all need the same one.
        let digest = viewModel.planDigest
        let outline = digest.map(WorkbenchOutline.init)
        let shown = outline?.resolve(selection)
        WorkbenchSplit {
            sidebar(digest: digest, outline: outline, shown: shown)
        } detail: {
            detail(digest: digest, shown: shown)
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
        .onChange(of: viewModel.isOnAPlan) { _, isOnAPlan in
            // Forgotten when the plan goes, so the next one starts on its own
            // default rather than on whatever the last folder had selected. A
            // re-plan keeps the plan on screen, and with it the selection, as
            // does a tidy the gate turns back to it.
            if !isOnAPlan { selection = nil }
        }
        .onChange(of: isShowingReceipt) {
            couldNotReveal = false
        }
        .onChange(of: shown, initial: true) { previous, shown in
            // What is on screen is kept as the selection. A fallback worked
            // out afresh on every drawing moved with the plan: a folder that
            // vanished left the selection naming it, and the detail jumped
            // from the first folder to the queue the moment one file came to
            // need a look — under the reader's eyes.
            if let shown, shown != selection { selection = shown }
            // Picks are made in the part on screen, and go when it does:
            // kept, files picked in one folder were taken into a rule made
            // from another, unseen.
            if previous != shown { viewModel.clearPicks() }
        }
    }

    // MARK: Sidebar

    @ViewBuilder
    private func sidebar(
        digest: PlanDigest?,
        outline: WorkbenchOutline?,
        shown: WorkbenchSelection?
    ) -> some View {
        switch viewModel.state {
        case .drop, .failure:
            WorkbenchRecentsSidebar(viewModel: viewModel)
        case let .undone(folder, receipt):
            WorkbenchRecentsSidebar(
                viewModel: viewModel,
                current: folder,
                currentStatus: UndoStatus.word(for: receipt)
            )
        case let .scanning(folderName):
            WorkbenchScanningSidebar(folderName: folderName)
        case let .preview(folder, _, _, _):
            if let digest, let outline, let shown {
                WorkbenchPlanSidebar(
                    viewModel: viewModel,
                    folderName: folder.displayName,
                    digest: digest,
                    outline: outline,
                    selection: Binding(get: { shown }, set: { selection = $0 })
                )
            }
        case let .tidying(folderName):
            WorkbenchTidyingSidebar(folderName: folderName, plan: viewModel.tidiedPlan)
        case let .done(folder, receipt):
            WorkbenchReceiptSidebar(
                viewModel: viewModel,
                folderName: folder.displayName,
                receipt: receipt
            )
        }
    }

    // MARK: Detail

    @ViewBuilder
    private func detail(digest: PlanDigest?, shown: WorkbenchSelection?) -> some View {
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
            if let digest, let shown {
                WorkbenchPlanDetail(viewModel: viewModel, digest: digest, selection: shown)
            }
        case let .tidying(folderName):
            WorkbenchTidyingDetail(
                folderName: folderName,
                plan: viewModel.tidiedPlan,
                destination: viewModel.destinationFolderName,
                notice: viewModel.notice,
                dismissNotice: { viewModel.dismissNotice() }
            )
        case let .done(folder, receipt):
            WorkbenchReceiptDetail(
                viewModel: viewModel,
                folderName: folder.displayName,
                receipt: receipt
            )
        case let .undone(folder, receipt):
            WorkbenchUndoneDetail(
                folderName: folder.displayName,
                receipt: receipt,
                notice: viewModel.notice,
                dismissNotice: { viewModel.dismissNotice() }
            )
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
                // Esc too: nothing has been decided yet, so there is nothing
                // to lose by it.
                Button(module: "Cancel") { viewModel.startOver() }
                    .tidyButtonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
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
        case let .done(_, receipt):
            receiptBar(receipt)
        case let .undone(_, receipt):
            WorkbenchActionBar {
                // What History will say about this tidy now: said only when
                // it is on record, and as much of it as came back.
                if receipt.isRecorded {
                    switch receipt.state {
                    case .fullyUndone:
                        Text(module: "History shows this tidy as undone.")
                    case .partiallyUndone:
                        Text(module: "History shows this tidy as partly undone.")
                    case .notUndone:
                        EmptyView()
                    }
                }
            } actions: {
                Button {
                    Task { await viewModel.tidyAgain() }
                } label: {
                    Label(module: "Tidy Again", systemImage: "arrow.clockwise")
                }
                .tidyButtonStyle(.secondary)
                .disabled(viewModel.isUndoing)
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
            // Esc too, which asks first when the plan holds the person's
            // choices: see `MainViewModel.cancelPlan()`.
            Button(module: "Cancel") { viewModel.cancelPlan() }
                .tidyButtonStyle(.secondary)
                .keyboardShortcut(.cancelAction)
            Button {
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

    private func receiptBar(_ receipt: TidyReceipt) -> some View {
        let offersUndo = ReceiptWording.offersUndo(receipt, canUndoLastTidy: viewModel.canUndoLastTidy)
        return WorkbenchActionBar {
            if couldNotReveal {
                Label(
                    module: "This folder can no longer be opened",
                    systemImage: "exclamationmark.triangle"
                )
            } else if viewModel.lastTidyWasUndoneElsewhere {
                // Why the Undo has gone: History put this tidy back while
                // its receipt was on screen.
                Label(module: "This tidy was undone from History", systemImage: "clock.arrow.circlepath")
            } else if offersUndo {
                Text(module: "Reversible any time from History.")
            }
        } actions: {
            // Offered only when there is something on record to undo from, and
            // something moved to undo. A tidy whose journal write failed has
            // nothing saying where the files came from, so a button here
            // could only fail.
            if offersUndo {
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
        // The window cannot leave while an undo is moving files, so the
        // button does not pretend it can.
        .disabled(viewModel.isUndoing)
    }

    // MARK: State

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
