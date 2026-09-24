internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// Before & After — the plan. On the left the folder as it is, one tile per
/// file: what moves filled, what stays outlined, what wants a look dotted. On
/// the right the folder it will become, drawn as Finder will draw it, with
/// every file under the name it will have. Choosing or pointing at a folder on
/// the right lights up its files on the left.
struct BeforeAfterPreviewView: View {
    @Bindable var viewModel: MainViewModel
    @State private var selection = BeforeAfterSelection()
    @State private var folding: BeforeAfterFolding

    /// - Parameters:
    ///   - chosen: a folder to light up from the start, for previews.
    ///   - folding: what starts unfolded, for previews.
    init(
        viewModel: MainViewModel,
        chosen: BeforeAfterHighlight? = nil,
        folding: BeforeAfterFolding = BeforeAfterFolding()
    ) {
        self.viewModel = viewModel
        let selection = BeforeAfterSelection()
        selection.selected = chosen
        _selection = State(initialValue: selection)
        _folding = State(initialValue: folding)
    }

    var body: some View {
        if case let .preview(folder, _, _, _) = viewModel.state,
           let digest = viewModel.planDigest {
            BeforeAfterPanes {
                nowPane(folder: folder, digest: digest)
            } after: {
                afterPane(folder: folder, digest: digest)
            }
            .padding(.top, 4)
            .tidyBar(edge: .bottom) { actionBar }
        }
    }

    // MARK: Now

    private func nowPane(folder: FolderReference, digest: PlanDigest) -> some View {
        let field = BeforeAfterTileField.preview(digest)
        let legend: [(swatch: BeforeAfterLegend.Swatch, text: String)] = [
            (.filled, localised("\(field.filledCount) will move")),
            (.outlined, localised("\(field.outlinedCount) stay"))
        ] + (field.flaggedCount > 0
            ? [(.flag, localised("\(field.flaggedCount) need a look"))]
            : [])
        let summary = ([localised("\(field.tiles.count) items")] + legend.map(\.text))
            .joined(separator: ", ")

        return VStack(alignment: .leading, spacing: 10) {
            BeforeAfterPaneHeader(
                title: localised("\(folder.displayName) now"),
                detail: viewModel.summary ?? ""
            )
            if !field.tiles.isEmpty {
                BeforeAfterTileFieldView(field: field, summary: summary, selection: selection)
                BeforeAfterLegend(items: legend)
            }
            // A caution, not a refusal: the folder is the user's to tidy, and
            // the app's job is to make sure they know what it is before they
            // approve the plan — not to decide for them.
            ForEach(digest.plan.cautions, id: \.self) { caution in
                BeforeAfterCautionBanner(text: PreviewView.describe(caution))
            }
        }
    }

    // MARK: After

    private func afterPane(folder: FolderReference, digest: PlanDigest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BeforeAfterPaneHeader(
                title: localised("After tidying"),
                detail: destination(of: folder)
            )
            facts
            BeforeAfterPlanTree(
                viewModel: viewModel,
                digest: digest,
                folderName: folder.displayName,
                selection: selection,
                folding: $folding
            )
        }
    }

    /// Filing into another folder is not what "tidy this folder" leads anyone
    /// to expect, so the heading says where the files go either way.
    private func destination(of folder: FolderReference) -> String {
        if let elsewhere = viewModel.destinationFolderName {
            return localised("Moving out to “\(elsewhere)”")
        }
        return localised("Inside “\(folder.displayName)”")
    }

    @ViewBuilder
    private var facts: some View {
        if let sources = viewModel.ruleSourceSummary {
            RuleSourcesButton(viewModel: viewModel) {
                Text(sources)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.caption)
        }
        if viewModel.isReadingFiles {
            // Quiet, and only while it runs: the plan is already complete, and
            // this is the app looking for something to add to it.
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text(module: "Looking for anything worth suggesting…")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if let notice = viewModel.notice {
            // A real button, so a person using VoiceOver can reach it and
            // clear it.
            Button { viewModel.dismissNotice() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(notice)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(.quaternary.opacity(0.5))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(module: "Dismisses this message"))
        }
    }

    // MARK: Actions

    private var actionBar: some View {
        BeforeAfterActionBar {
            Button(module: "Cancel") { viewModel.startOver() }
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
        }
    }
}

/// The folder the plan will become, then what stays behind.
///
/// A lazy stack in a scroll view rather than a `List`: the tree's rows are
/// its own anatomy, not a list's, and a group of thousands only builds the
/// rows on screen.
struct BeforeAfterPlanTree: View {
    @Bindable var viewModel: MainViewModel
    let digest: PlanDigest
    let folderName: String
    let selection: BeforeAfterSelection
    @Binding var folding: BeforeAfterFolding

    var body: some View {
        let rows = BeforeAfterTree.rows(
            digest: digest,
            isExpanded: viewModel.isExpanded(groupID:),
            folding: folding,
            suggestedPaths: Set(viewModel.suggestions.map(\.relativePath))
        )
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { row in
                    view(for: row)
                }
            }
            .padding(.bottom, 12)
        }
        .environment(\.pickableFiles, BeforeAfterTree.pickableFiles(in: rows))
    }

    @ViewBuilder
    private func view(for row: BeforeAfterTreeRow) -> some View {
        switch row {
        case let .folder(folder):
            BeforeAfterFolderRow(folder: folder, viewModel: viewModel, selection: selection)
                .padding(.top, 4)
                .contextMenu {
                    if let group = viewModel.plan?.groups.first(where: { $0.id == folder.groupID }) {
                        RuleEditMenuItems(group: group, viewModel: viewModel)
                    }
                }
        case let .period(period):
            BeforeAfterPeriodRow(period: period, selection: selection) {
                folding.periods[period.directory] = !period.isExpanded
            }
        case let .file(file):
            BeforeAfterFileRow(file: file, viewModel: viewModel)
        case let .more(fold, hidden, total, depth):
            BeforeAfterMoreRow(hidden: hidden, total: total, depth: depth) {
                folding.showsAll.insert(fold)
            }
        case let .fewer(fold, depth):
            BeforeAfterFewerRow(depth: depth) {
                folding.showsAll.remove(fold)
            }
        case .staysHeader:
            Text(module: "Stays in “\(folderName)”")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 14)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
        case let .unsorted(count):
            BeforeAfterStaysRow(
                symbol: "questionmark.folder",
                title: Text(module: "Unsorted"),
                count: count
            )
        case let .unsortedFile(candidate):
            BeforeAfterUnsortedFileRow(candidate: candidate, viewModel: viewModel)
        case let .unticked(count, names):
            BeforeAfterStaysRow(
                symbol: "square.dashed",
                title: Text(module: "Unticked"),
                count: count,
                detail: names.joined(separator: ", ")
            )
        case let .skipped(count):
            BeforeAfterStaysRow(
                symbol: "minus.circle",
                title: Text(module: "Skipped"),
                count: count
            )
        case let .skippedFile(skipped):
            BeforeAfterSkippedFileRow(skipped: skipped)
        }
    }
}

#if DEBUG
#Preview("Before & After — Preview", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.preview, layout: .beforeAfter)
}

#Preview("Before & After — Preview (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    MainWindowPreview(.preview, layout: .beforeAfter)
        .preferredColorScheme(.dark)
}
#endif
