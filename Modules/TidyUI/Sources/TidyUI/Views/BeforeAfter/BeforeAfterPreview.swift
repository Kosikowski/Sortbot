internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// Before & After — the plan. On the left the folder as it is, one tile per
/// file: what moves filled, what stays outlined, what wants a look dotted. On
/// the right the folder it will become, drawn as Finder will draw it, with
/// every file under the name it will have. Choosing or pointing at a folder on
/// the right lights up its files on the left; clicking a tile on the left
/// finds its file on the right.
struct BeforeAfterPreviewView: View {
    @Bindable var viewModel: MainViewModel
    /// What is lit up and unfolded, kept by the window so a switch of layout
    /// does not lose it.
    @Bindable var memory: BeforeAfterMemory

    private var selection: BeforeAfterSelection { memory.selection }
    private var finderOrder: BeforeAfterFinderOrder { memory.finderOrder }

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
        let field = BeforeAfterTileField.preview(digest, byName: finderOrder.candidates(of: digest.plan))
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
                BeforeAfterPreviewTiles(viewModel: viewModel, field: field, summary: summary, selection: selection) {
                    memory.reveal($0, in: digest.plan, viewModel: viewModel)
                }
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
                title: localised("After sorting"),
                detail: destination(of: folder)
            )
            facts
            BeforeAfterPlanTree(
                viewModel: viewModel,
                digest: digest,
                folderName: folder.displayName,
                selection: selection,
                folding: $memory.folding,
                scrollRequest: memory.scrollRequest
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
            BeforeAfterNoticeBar(text: notice) { viewModel.dismissNotice() }
        }
    }

    // MARK: Actions

    private var actionBar: some View {
        BeforeAfterActionBar {
            // Esc too, which asks first when the plan holds the person's
            // choices: see `MainViewModel.cancelPlan()`.
            Button(module: "Cancel") { viewModel.cancelPlan() }
                .tidyButtonStyle(.secondary)
                .tidyShortcut(.cancelAction)
            Button {
                Task { await viewModel.tidy() }
            } label: {
                Label(viewModel.primaryActionTitle, systemImage: "wand.and.sparkles")
                    .monospacedDigit()
            }
            .tidyButtonStyle(.primary)
            .disabled(!viewModel.canTidy)
            .tidyShortcut(KeyboardShortcut(.return, modifiers: .command))
        }
    }
}

/// The Now pane's tiles in the preview, where a click on one finds its file in
/// the tree and the files picked there are ringed.
///
/// A view of its own so the picks are read here: a pick redraws the tiles,
/// not the pane that works the field out.
private struct BeforeAfterPreviewTiles: View {
    let viewModel: MainViewModel
    let field: BeforeAfterTileField
    let summary: String
    let selection: BeforeAfterSelection
    let reveal: (String) -> Void

    var body: some View {
        BeforeAfterTileFieldView(
            field: field,
            summary: summary,
            selection: selection,
            marked: viewModel.pickedForRule,
            onReveal: reveal
        )
    }
}

/// What Before & After has lit up and unfolded for the plan on screen.
///
/// Kept by the window rather than in the layout's own state, which went with
/// the layout: switching to another layout and back lost the folder lit up
/// and every Show All. Not a decision about the plan, so not the view
/// model's; forgotten when the plan goes, as the Workbench's selection is.
@MainActor
@Observable
final class BeforeAfterMemory {
    let selection = BeforeAfterSelection()
    var folding = BeforeAfterFolding()
    /// The row a click on a tile asked the tree to bring into view.
    var scrollRequest: BeforeAfterScrollRequest?
    @ObservationIgnored let finderOrder = BeforeAfterFinderOrder()

    /// - Parameters:
    ///   - chosen: a folder to light up from the start, for previews.
    ///   - folding: what starts unfolded, for previews.
    init(chosen: BeforeAfterHighlight? = nil, folding: BeforeAfterFolding = BeforeAfterFolding()) {
        selection.selected = chosen
        self.folding = folding
    }

    /// Lets go of everything, for the next plan to start afresh.
    func forget() {
        selection.selected = nil
        selection.hovered = nil
        folding = BeforeAfterFolding()
        scrollRequest = nil
    }

    /// Takes the tree to a file clicked in the Now pane: opens whatever hides
    /// its row, picks it, and asks the tree to scroll to it.
    ///
    /// Picked rather than given a highlight of its own, so the row is drawn
    /// as any clicked row is, and "Create Rule from…" on it means this file.
    /// A skipped file cannot be picked: the picks are let go instead, as a
    /// click on another file lets them go, and its row is washed while
    /// nothing else is picked.
    func reveal(_ path: String, in plan: TidyPlan, viewModel: MainViewModel) {
        guard let reveal = BeforeAfterTree.reveal(path, in: plan) else { return }
        if let groupID = reveal.groupID, !viewModel.isExpanded(groupID: groupID) {
            viewModel.setExpanded(true, groupID: groupID)
        }
        // Set even where it would open by itself: one the user closed stays
        // closed until something opens it.
        if let period = reveal.period {
            folding.periods[period] = true
        }
        folding.revealed = path
        if reveal.isPickable {
            viewModel.pick(path, .alone)
        } else {
            viewModel.clearPicks()
        }
        scrollRequest = BeforeAfterScrollRequest(rowID: reveal.rowID)
    }
}

/// A row the tree is asked to scroll to. Each request is new, so clicking the
/// same tile again scrolls back to a row the user has since scrolled away from.
struct BeforeAfterScrollRequest: Equatable {
    let rowID: String
    private let serial = UUID()

    init(rowID: String) {
        self.rowID = rowID
    }
}

/// The plan's files in the order the Finder lists them, worked out once for a
/// set of files and kept while the plan is ticked and re-planned around them.
///
/// Sorting by name the Finder's way is the dear part of drawing the tile
/// field, and it ran on every tick: a tick changes what each tile looks like,
/// never which files there are or what they are called. A class rather than a
/// value, so keeping it from inside `body` changes nothing SwiftUI watches.
@MainActor
final class BeforeAfterFinderOrder {
    /// The files' paths, in the plan's order, that `order` was worked out for.
    private var paths: [String] = []
    private var order: [Int] = []

    func candidates(of plan: TidyPlan) -> [FileCandidate] {
        let candidates = plan.allCandidates
        let paths = candidates.map(\.id)
        if paths != self.paths {
            self.paths = paths
            order = PlanDigest.finderOrder(of: candidates)
        }
        // Laid over the files as this plan has them, so a file whose details
        // changed in a re-plan is drawn as it is now.
        return order.map { candidates[$0] }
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
    /// The row a click on a tile asked to see.
    var scrollRequest: BeforeAfterScrollRequest?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let rows = BeforeAfterTree.rows(
            digest: digest,
            isExpanded: viewModel.isExpanded(groupID:),
            folding: folding,
            suggestedPaths: Set(viewModel.suggestions.map(\.relativePath))
        )
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(rows) { row in
                        view(for: row)
                    }
                }
                .padding(.bottom, 12)
            }
            // Read after the rows the request unfolded are laid out, so the
            // row is there to scroll to.
            .onChange(of: scrollRequest) { _, request in
                guard let request else { return }
                withAnimation(.fold(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(request.rowID, anchor: .center)
                }
            }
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
            BeforeAfterFileRow(file: file, viewModel: viewModel) { folding.touched.insert($0) }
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
            BeforeAfterSkippedFileRow(skipped: skipped, viewModel: viewModel, isRevealed: folding.revealed == skipped.id)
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
