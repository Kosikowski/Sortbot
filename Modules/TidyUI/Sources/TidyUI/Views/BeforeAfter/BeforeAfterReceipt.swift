internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// Before & After — the receipt, which is the picture itself: the left is the
/// folder as it is now, the moved files' places empty and what stayed still
/// there; the right is where everything went, ticked, with any file that could
/// not move named and explained.
struct BeforeAfterDoneView: View {
    let folder: FolderReference
    let receipt: TidyReceipt
    @Bindable var viewModel: MainViewModel
    /// Set when Show in Finder found the folder gone, so the button is not
    /// left to have done nothing.
    @State private var couldNotReveal = false

    var body: some View {
        let plan = viewModel.tidiedPlan ?? TidyPlan()
        let field = BeforeAfterTileField.done(plan: plan, failures: receipt.failures)
        let folders = viewModel.tidiedFolders
        let filedCount = folders.map(\.count).reduce(0, +)
        let folderCount = Self.folderCount(folders)
        let stayedCount = field.outlinedCount - field.flaggedCount
        let legend: [(swatch: BeforeAfterLegend.Swatch, text: String)] = [
            (.ghost, localised("\(field.ghostCount) moved out")),
            (.outlined, localised("\(stayedCount) stayed"))
        ] + (field.flaggedCount > 0
            ? [(.flag, localised("\(field.flaggedCount) couldn’t move"))]
            : [])

        VStack(alignment: .leading, spacing: 12) {
            header
            if let notice = viewModel.notice {
                // A folder handed over while the files moved, and why it was
                // not opened: the receipt is where it is still read.
                BeforeAfterNoticeBar(text: notice) { viewModel.dismissNotice() }
                    .padding(.horizontal, 16)
            }
            if viewModel.lastTidyWasUndoneElsewhere {
                // Why the Undo has gone: History put this tidy back while its
                // receipt was on screen.
                Label(module: "This sort was undone from History", systemImage: "clock.arrow.circlepath")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
            if couldNotReveal {
                BeforeAfterCautionBanner(
                    text: localised("That folder can no longer be opened. Open it in Sortbot once to restore access.")
                )
                .padding(.horizontal, 16)
            }
            BeforeAfterPanes {
                VStack(alignment: .leading, spacing: 10) {
                    BeforeAfterPaneHeader(
                        title: localised("\(folder.displayName) now"),
                        detail: localised("\(field.outlinedCount) items left")
                    )
                    if !field.tiles.isEmpty {
                        BeforeAfterTileFieldView(
                            field: field,
                            summary: legend.map(\.text).joined(separator: ", ")
                        )
                        BeforeAfterLegend(items: legend)
                    }
                }
            } after: {
                VStack(alignment: .leading, spacing: 8) {
                    BeforeAfterPaneHeader(
                        // The folder the tree below is in, when the tidy
                        // filed into one other than the folder it read.
                        title: viewModel.destinationFolderName.map(ReceiptWording.destination)
                            ?? localised("Where everything went"),
                        detail: localised("\(filedCount) files in \(folderCount) folders")
                    )
                    // Said plainly, beside the receipt rather than instead of
                    // it: the files did move, which is why the missing record
                    // matters.
                    if !receipt.isRecorded {
                        BeforeAfterCautionBanner(
                            text: localised("The files moved, but this sort could not be written to the history — so it can't be undone from here. Open the folder in the Finder to see where they went.")
                        )
                    }
                    BeforeAfterStatusTree(folders: folders, mark: .done) {
                        failures
                    }
                }
            }
        }
        .padding(.top, 8)
        .tidyBar(edge: .bottom) { actionBar }
    }

    /// The check and "is tidy now" — or, when every move failed, a caution
    /// and what that means for the folder, with the reasons in the tree.
    @ViewBuilder
    private var header: some View {
        if ReceiptWording.movedNothing(receipt) {
            BeforeAfterOutcomeHeader(
                symbol: "exclamationmark.triangle.fill",
                tint: AnyShapeStyle(Theme.caution),
                title: ReceiptWording.nothingMoved,
                detail: ReceiptWording.nothingMovedDetail(folderName: folder.displayName)
            )
        } else {
            BeforeAfterOutcomeHeader(
                symbol: "checkmark.circle.fill",
                tint: AnyShapeStyle(Theme.mintMark),
                title: localised("\(folder.displayName) is sorted now"),
                detail: ReceiptWording.summary(receipt)
            )
        }
    }

    /// Folders that received files, counting each dated folder as one — the
    /// way the tidy counts them.
    static func folderCount(_ folders: [TidiedFolder]) -> Int {
        folders.map { max(1, $0.subfolders.count) }.reduce(0, +)
    }

    /// Failures are never buried: every one is named, with its reason.
    @ViewBuilder
    private var failures: some View {
        if receipt.hasFailures {
            Text(localised("\(receipt.failures.count) couldn’t move"))
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            ForEach(receipt.failures, id: \.operation.sourceRelativePath) { failure in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.caution)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: failure.operation.sourceRelativePath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(verbatim: failure.reason)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var actionBar: some View {
        BeforeAfterActionBar {
            // Offered only when there is something on record to undo from,
            // and something moved to undo.
            if ReceiptWording.offersUndo(receipt, canUndoLastTidy: viewModel.canUndoLastTidy) {
                Button {
                    Task { await viewModel.undo() }
                } label: {
                    Label(module: "Undo", systemImage: "arrow.uturn.backward")
                }
                .tidyButtonStyle(.secondary)
                .disabled(viewModel.isUndoing)
                .tidyShortcut(KeyboardShortcut("z", modifiers: .command))
            }
            Button(module: "Show in Finder") {
                Task { couldNotReveal = !(await viewModel.revealTidiedFolder()) }
            }
            .tidyButtonStyle(.secondary)
            Button {
                viewModel.startOver()
            } label: {
                Label(module: "New Sort", systemImage: "wand.and.sparkles")
            }
            .tidyButtonStyle(.primary)
            // The window cannot leave the receipt while the undo is moving
            // files, so the button does not pretend it can.
            .disabled(viewModel.isUndoing)
        }
    }
}

/// Before & After — undone. The picture reversed: the files back on the left,
/// and on the right the folders the tidy made, gone again, drawn as the same
/// faint ghost the empty window shows.
///
/// Only as far as the undo went. A file it could not put back leaves its
/// place on the left empty and flagged, and the folder still holding it is
/// drawn as a folder, with how many files stayed in it.
struct BeforeAfterUndoneView: View {
    let folder: FolderReference
    let receipt: UndoReceipt
    @Bindable var viewModel: MainViewModel

    var body: some View {
        let plan = viewModel.tidiedPlan ?? TidyPlan()
        let field = BeforeAfterTileField.undone(plan: plan, receipt: receipt)
        let here = field.tiles.filter { $0.look == .filled }
        let legend: [(swatch: BeforeAfterLegend.Swatch, text: String)] = field.flaggedCount == 0
            ? []
            : [
                (.filled, localised("\(here.count) in the folder")),
                (.flag, localised("\(field.flaggedCount) couldn’t be put back"))
            ]

        VStack(alignment: .leading, spacing: 12) {
            BeforeAfterOutcomeHeader(
                symbol: "arrow.uturn.backward.circle.fill",
                tint: AnyShapeStyle(.secondary),
                title: UndoWording.headline(receipt),
                detail: UndoWording.isComplete(receipt)
                    ? localised("\(folder.displayName) is as it was before sorting")
                    : UndoWording.detail(folderName: folder.displayName, receipt)
            )
            UndoAccount(receipt: receipt, alignment: .leading)
                .padding(.horizontal, 16)
            if let notice = viewModel.notice {
                BeforeAfterNoticeBar(text: notice) { viewModel.dismissNotice() }
                    .padding(.horizontal, 16)
            }
            BeforeAfterPanes {
                VStack(alignment: .leading, spacing: 10) {
                    BeforeAfterPaneHeader(
                        title: localised("\(folder.displayName) now"),
                        // What is in the folder now, not every file it had:
                        // a file the undo left behind is not.
                        detail: localised("\(here.count) items")
                    )
                    if !field.tiles.isEmpty {
                        BeforeAfterTileFieldView(
                            field: field,
                            summary: legend.isEmpty
                                ? localised("\(here.count) items")
                                : legend.map(\.text).joined(separator: ", ")
                        )
                        if !legend.isEmpty {
                            BeforeAfterLegend(items: legend)
                        }
                    }
                }
            } after: {
                VStack(alignment: .leading, spacing: 10) {
                    BeforeAfterPaneHeader(
                        // Where the tidy made its folders, when it was not
                        // the folder it read.
                        title: viewModel.destinationFolderName.map(ReceiptWording.inside)
                            ?? localised("After"),
                        detail: UndoStatus.word(for: receipt)
                    )
                    BeforeAfterGhostTree(
                        folders: BeforeAfterGhostTree.folders(filedBy: plan, leftBehind: receipt.failures),
                        note: Self.note(for: receipt)
                    )
                }
            }
        }
        .padding(.top, 8)
        .tidyBar(edge: .bottom) {
            BeforeAfterActionBar {
                Button {
                    Task { await viewModel.tidyAgain() }
                } label: {
                    Label(module: "Sort Again", systemImage: "arrow.clockwise")
                }
                .tidyButtonStyle(.secondary)
                Button {
                    viewModel.startOver()
                } label: {
                    Label(module: "New Sort", systemImage: "wand.and.sparkles")
                }
                .tidyButtonStyle(.primary)
            }
            // Neither may leave while an undo is still moving files.
            .disabled(viewModel.isUndoing)
        }
    }

    /// What became of the folders the tidy made: removed, unless something
    /// is still in them — said only as far as it is true.
    static func note(for receipt: UndoReceipt) -> String {
        switch receipt.state {
        case .fullyUndone:
            localised("The folders this sort made were removed, unless something else is in them.")
        case .partiallyUndone:
            localised("Folders still holding a file that couldn’t be put back were kept; the rest were removed, unless something else is in them.")
        case .notUndone:
            localised("Nothing came back, so the folders this sort made are still there.")
        }
    }
}

#if DEBUG
#Preview("Before & After — Done", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.done, layout: .beforeAfter)
}

#Preview("Before & After — Done (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.done, layout: .beforeAfter)
        .preferredColorScheme(.dark)
}

#Preview("Before & After — Undone", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.undone, layout: .beforeAfter)
}

#Preview("Before & After — Partly undone", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.partlyUndone, layout: .beforeAfter)
}
#endif
