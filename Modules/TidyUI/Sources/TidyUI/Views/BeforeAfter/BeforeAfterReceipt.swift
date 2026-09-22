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
            BeforeAfterOutcomeHeader(
                symbol: "checkmark.circle.fill",
                tint: AnyShapeStyle(Theme.mintMark),
                title: localised("\(folder.displayName) is tidy now"),
                detail: summary
            )
            if couldNotReveal {
                BeforeAfterCautionBanner(
                    text: localised("That folder can no longer be opened. Open it in Tidy Folders once to restore access.")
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
                        title: localised("Where everything went"),
                        detail: localised("\(filedCount) files in \(folderCount) folders")
                    )
                    // Said plainly, beside the receipt rather than instead of
                    // it: the files did move, which is why the missing record
                    // matters.
                    if !receipt.isRecorded {
                        BeforeAfterCautionBanner(
                            text: localised("The files moved, but this tidy could not be written to the history — so it can't be undone from here. Open the folder in the Finder to see where they went.")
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

    private var summary: String {
        let fileText = localised("\(receipt.movedCount) files")
        let folderText = localised("\(receipt.folderCount) folders")
        let seconds = receipt.duration.formatted(.number.precision(.fractionLength(1)))
        return localised("\(fileText) sorted into \(folderText) in \(seconds)s")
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
            // Offered only when there is something on record to undo from.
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
            Button {
                viewModel.startOver()
            } label: {
                Label(module: "New Tidy", systemImage: "wand.and.sparkles")
            }
            .tidyButtonStyle(.primary)
        }
    }
}

/// Before & After — undone. The picture reversed: every file back on the left,
/// and on the right the folders the tidy made, gone again, drawn as the same
/// faint ghost the empty window shows.
struct BeforeAfterUndoneView: View {
    let folder: FolderReference
    let restoredCount: Int
    @Bindable var viewModel: MainViewModel

    var body: some View {
        let plan = viewModel.tidiedPlan ?? TidyPlan()
        let field = BeforeAfterTileField.undone(plan: plan)

        VStack(alignment: .leading, spacing: 12) {
            BeforeAfterOutcomeHeader(
                symbol: "arrow.uturn.backward.circle.fill",
                tint: AnyShapeStyle(.secondary),
                title: localised("\(restoredCount) files restored"),
                detail: localised("\(folder.displayName) is as it was before the tidy")
            )
            BeforeAfterPanes {
                VStack(alignment: .leading, spacing: 10) {
                    BeforeAfterPaneHeader(
                        title: localised("\(folder.displayName) now"),
                        detail: localised("\(field.tiles.count) items")
                    )
                    if !field.tiles.isEmpty {
                        BeforeAfterTileFieldView(
                            field: field,
                            summary: localised("\(field.tiles.count) items")
                        )
                    }
                }
            } after: {
                VStack(alignment: .leading, spacing: 10) {
                    BeforeAfterPaneHeader(
                        title: localised("After"),
                        detail: localised("Undone")
                    )
                    BeforeAfterGhostTree(
                        folders: Self.ghosts(of: plan),
                        note: localised("The folders this tidy made were removed, unless something else is in them.")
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
                    Label(module: "Tidy Again", systemImage: "arrow.clockwise")
                }
                .tidyButtonStyle(.secondary)
                Button {
                    viewModel.startOver()
                } label: {
                    Label(module: "New Tidy", systemImage: "wand.and.sparkles")
                }
                .tidyButtonStyle(.primary)
            }
        }
    }

    /// The folders the undone tidy filed into, by the names they had on disk.
    static func ghosts(of plan: TidyPlan) -> [BeforeAfterGhostTree.Folder] {
        TidiedFolder.list(plan: plan, failures: []).flatMap { folder in
            [BeforeAfterGhostTree.Folder(
                id: folder.id,
                name: BeforeAfterTree.folderName(of: folder)
            )] + folder.subfolders.map {
                BeforeAfterGhostTree.Folder(id: $0.id, name: $0.title, depth: 1)
            }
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
#endif
