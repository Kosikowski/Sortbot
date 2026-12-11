internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// Ledger — the plan, on one sheet.
///
/// The summary first, as numbers, and the two facts that change what they
/// mean; then one line per destination folder, with only the files that need
/// a decision under it and everything ordinary folded into a line that still
/// names a few; then what stays, and why. The one action floats below.
struct LedgerPreviewView: View {
    @Bindable var viewModel: MainViewModel

    /// Groups the user asked to see in full. Held here rather than in the
    /// model: it is how this layout reads a group, not a decision about the
    /// plan, and the view outlives the re-plans that accepting a suggestion or
    /// excluding a file cause. The model's own fold — the chevron — still
    /// puts a whole group away, as it does in every layout.
    @State private var showingAll: Set<PlanGroup.ID> = []
    @State private var showsAllUnsorted = false
    /// Files the user has ticked, unticked or settled a clash for. A folded
    /// group keeps them in view, so a row does not vanish from under the click
    /// that made it ordinary again.
    @State private var touched: Set<PlanEntry.ID> = []

    var body: some View {
        if let digest = viewModel.planDigest {
            VStack(alignment: .leading, spacing: 10) {
                LedgerSummaryHeader(viewModel: viewModel, digest: digest)
                    .padding(.horizontal, 20)
                Divider()
                    .padding(.horizontal, 20)
                if let notice = viewModel.notice {
                    // Pinned above the plan, as every other layout has it. As
                    // the plan's first row it scrolled away with the plan, and
                    // a notice is said once, about the screen as it is now.
                    LedgerNoticeBanner(text: notice) { viewModel.dismissNotice() }
                        .padding(.horizontal, 20)
                }
                planList(digest)
                    .tidyBar(edge: .bottom) {
                        LedgerActionBar(viewModel: viewModel)
                    }
            }
            .padding(.top, 14)
        }
    }

    private func planList(_ digest: PlanDigest) -> some View {
        let rows = rows(digest)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    view(for: row)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .environment(\.pickableFiles, Self.pickableFiles(in: rows))
    }

    // MARK: Rows

    /// One flat list, so a group shown in full is as lazy as the rest.
    enum Row: Identifiable {
        case caution(Int, TidyCaution)
        case group(PlanGroup)
        case entry(PlanEntry, PlanGroup)
        case more(PlanGroup, hiddenNames: [String], isShowingAll: Bool)
        case stayingDivider
        case unsortedHeader(count: Int)
        case unsorted(FileCandidate)
        case unsortedMore(hiddenNames: [String], total: Int, isShowingAll: Bool)
        case skippedHeader(count: Int)
        case skipped(SkippedEntry)

        /// A row's identity, by kind and then by what it shows.
        ///
        /// Not a string: built as one, an unsorted file named "more" had the
        /// identity of the line that folds the unsorted files, and two rows
        /// with one identity in a ForEach are drawn however it likes.
        enum ID: Hashable {
            case caution(Int)
            case group(RuleID)
            case entry(PlanEntry.ID)
            case more(RuleID)
            case stayingDivider
            case unsortedHeader
            case unsorted(FileCandidate.ID)
            case unsortedMore
            case skippedHeader
            case skipped(SkippedEntry.ID)
        }

        var id: ID {
            switch self {
            case let .caution(index, _): .caution(index)
            case let .group(group): .group(group.id)
            case let .entry(entry, _): .entry(entry.id)
            case let .more(group, _, _): .more(group.id)
            case .stayingDivider: .stayingDivider
            case .unsortedHeader: .unsortedHeader
            case let .unsorted(candidate): .unsorted(candidate.id)
            case .unsortedMore: .unsortedMore
            case .skippedHeader: .skippedHeader
            case let .skipped(skipped): .skipped(skipped.id)
            }
        }
    }

    private func rows(_ digest: PlanDigest) -> [Row] {
        Self.rows(
            digest,
            isExpanded: viewModel.isExpanded(groupID:),
            hasSuggestion: { viewModel.suggestion(forCandidate: $0) != nil },
            showingAll: showingAll,
            touched: touched,
            showsAllUnsorted: showsAllUnsorted
        )
    }

    /// The files the rows show that can be picked, in their order.
    nonisolated static func pickableFiles(in rows: [Row]) -> [String] {
        rows.compactMap { row in
            switch row {
            case let .entry(entry, _): entry.id
            case let .unsorted(candidate): candidate.relativePath
            default: nil
            }
        }
    }

    /// The rows, from the plan and how this view is reading it.
    nonisolated static func rows(
        _ digest: PlanDigest,
        isExpanded: (PlanGroup.ID) -> Bool,
        hasSuggestion: (FileCandidate) -> Bool,
        showingAll: Set<PlanGroup.ID>,
        touched: Set<PlanEntry.ID>,
        showsAllUnsorted: Bool
    ) -> [Row] {
        let plan = digest.plan
        var rows = plan.cautions.enumerated().map { Row.caution($0.offset, $0.element) }

        for group in plan.groups {
            rows.append(.group(group))
            guard isExpanded(group.id) else { continue }
            let isShowingAll = showingAll.contains(group.id)
            let fold = LedgerGroupFold(
                group: group,
                digest: digest,
                keepingInView: touched,
                isShowingAll: isShowingAll
            )
            rows += fold.shown.map { Row.entry($0, group) }
            if fold.isFoldable {
                let names = fold.hidden.map(\.candidate.name)
                rows.append(.more(group, hiddenNames: names, isShowingAll: isShowingAll))
            }
        }

        if !plan.unsorted.isEmpty || !plan.skipped.isEmpty {
            rows.append(.stayingDivider)
        }
        if !plan.unsorted.isEmpty {
            rows += unsortedRows(plan.unsorted, hasSuggestion: hasSuggestion, showsAll: showsAllUnsorted)
        }
        if !plan.skipped.isEmpty {
            rows.append(.skippedHeader(count: plan.skipped.count))
            rows += plan.skipped.map(Row.skipped)
        }
        return rows
    }

    /// Unsorted folds the way a group does: the files with a suggestion are
    /// named on their own, the rest share a line until the user asks for them.
    nonisolated private static func unsortedRows(
        _ unsorted: [FileCandidate],
        hasSuggestion: (FileCandidate) -> Bool,
        showsAll: Bool
    ) -> [Row] {
        let rest = unsorted.filter { !hasSuggestion($0) }
        let isFoldable = rest.count >= LedgerGroupFold.minimumHidden
        var rows: [Row] = [.unsortedHeader(count: unsorted.count)]
        if isFoldable, !showsAll {
            let offered = unsorted.filter(hasSuggestion)
            rows += offered.map(Row.unsorted)
            let names = rest.map(\.name)
            rows.append(
                .unsortedMore(hiddenNames: names, total: unsorted.count, isShowingAll: false)
            )
        } else {
            rows += unsorted.map(Row.unsorted)
            if isFoldable {
                rows.append(
                    .unsortedMore(hiddenNames: [], total: unsorted.count, isShowingAll: true)
                )
            }
        }
        return rows
    }

    @ViewBuilder
    private func view(for row: Row) -> some View {
        switch row {
        case let .caution(_, caution):
            // A caution, not a refusal: this folder is the user's to tidy, and
            // the app's job is to make sure they know what it is first.
            LedgerCautionBanner(text: PreviewView.describe(caution))
                .padding(.vertical, 6)
        case let .group(group):
            LedgerGroupHeader(group: group, viewModel: viewModel)
        case let .entry(entry, group):
            LedgerFileRow(
                entry: entry,
                group: group,
                suggestion: viewModel.suggestion(forEntry: entry),
                viewModel: viewModel,
                onTouch: { touched.insert($0) }
            )
        case let .more(group, names, isShowingAll):
            LedgerMoreRow(
                title: group.title,
                hiddenNames: names,
                total: group.entries.count,
                isShowingAll: isShowingAll
            ) {
                if isShowingAll {
                    showingAll.remove(group.id)
                } else {
                    showingAll.insert(group.id)
                }
            }
        case .stayingDivider:
            Divider()
                .padding(.leading, 22)
                .padding(.top, 14)
                .padding(.bottom, 2)
        case let .unsortedHeader(count):
            LedgerStayingHeader(
                symbol: "questionmark.folder",
                title: Text(module: "Unsorted"),
                count: count
            )
        case let .unsorted(candidate):
            LedgerUnsortedRow(
                candidate: candidate,
                suggestion: viewModel.suggestion(forCandidate: candidate),
                viewModel: viewModel
            )
        case let .unsortedMore(names, total, isShowingAll):
            LedgerMoreRow(
                title: localised("Unsorted"),
                hiddenNames: names,
                total: total,
                isShowingAll: isShowingAll
            ) {
                showsAllUnsorted.toggle()
            }
        case let .skippedHeader(count):
            LedgerStayingHeader(
                symbol: "minus.circle",
                title: Text(module: "Skipped"),
                count: count
            )
        case let .skipped(skipped):
            LedgerSkippedRow(skipped: skipped)
        }
    }
}

/// The numbers first — how many files move, into how many folders, and how
/// many stay — then the facts that change what the numbers mean.
private struct LedgerSummaryHeader: View {
    @Bindable var viewModel: MainViewModel
    let digest: PlanDigest

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                headline
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 12)
                if digest.stayingCount > 0 {
                    Text(localised("\(digest.stayingCount) files stay where they are"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .layoutPriority(-1)
                }
            }
            LedgerFactsLine(viewModel: viewModel)
            if viewModel.isReadingFiles {
                // Said quietly and only while it runs. The plan is already
                // whole; this is the app looking for something to add.
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(module: "Looking for anything worth suggesting…")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var headline: some View {
        if digest.movingCount > 0 {
            LedgerCountText(
                sentence: localised(
                    "\(digest.movingCount) files will move into \(digest.folderCount) folders"
                )
            )
        } else if let summary = viewModel.summary {
            // Nothing to move, or nothing ticked: the model's own words.
            Text(summary)
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }
}

/// Where the files go and which rules sent them there, side by side when they
/// fit and stacked when a longer language needs the room.
private struct LedgerFactsLine: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                destination
                rules
            }
            VStack(alignment: .leading, spacing: 4) {
                destination
                rules
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    /// Named, and drawn differently: filing into another folder is not what
    /// "tidy this folder" leads anyone to expect.
    @ViewBuilder
    private var destination: some View {
        if let elsewhere = viewModel.destinationFolderName {
            Label {
                Text(module: "Moving out to “\(elsewhere)”")
            } icon: {
                Image(systemName: "arrow.up.forward.app")
            }
        } else if case let .preview(folder, _, _, _) = viewModel.state {
            Label {
                Text(module: "Inside “\(folder.displayName)”")
            } icon: {
                Image(systemName: "folder")
            }
        }
    }

    @ViewBuilder
    private var rules: some View {
        if let sources = viewModel.ruleSourceSummary {
            RuleSourcesButton(viewModel: viewModel) {
                Label(sources, systemImage: "slider.horizontal.3")
            }
        }
    }
}

/// Cancel beside the single forward action, whose label is the contract.
private struct LedgerActionBar: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                // Esc too, which asks first when the plan holds the person's
                // choices: see `MainViewModel.cancelPlan()`.
                Button(module: "Cancel") { viewModel.cancelPlan() }
                    .tidyButtonStyle(.secondary)
                    .controlSize(.large)
                    .tidyShortcut(.cancelAction)

                Button {
                    Task { await viewModel.tidy() }
                } label: {
                    Label(viewModel.primaryActionTitle, systemImage: "wand.and.sparkles")
                        .monospacedDigit()
                }
                .tidyButtonStyle(.primary)
                .controlSize(.large)
                .tidyShortcut(KeyboardShortcut(.return, modifiers: .command))
                .disabled(!viewModel.canTidy)
                .help(Text(verbatim: "\(viewModel.primaryActionTitle) (⌘↩)"))
            }
        }
        .padding(.bottom, 14)
    }
}

/// A sentence whose numbers are set in the rounded count face and whose words
/// stay quiet, wherever the language puts the numbers.
struct LedgerCountText: View {
    let sentence: String
    var numberFont: Font = .count(.title)
    var wordFont: Font = .title3

    var body: some View {
        Text(styled)
    }

    private var styled: AttributedString {
        let segments = LedgerCountSentence.segments(of: sentence)
        return segments.reduce(into: AttributedString()) { text, segment in
            var piece = AttributedString(segment.text)
            piece.font = segment.isNumber ? numberFont : wordFont
            piece.foregroundColor = segment.isNumber ? .primary : .secondary
            text += piece
        }
    }
}

#if DEBUG
#Preview("Ledger — Preview", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.preview, layout: .ledger)
}

#Preview("Ledger — Preview (dark)", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.preview, layout: .ledger)
        .preferredColorScheme(.dark)
}
#endif
