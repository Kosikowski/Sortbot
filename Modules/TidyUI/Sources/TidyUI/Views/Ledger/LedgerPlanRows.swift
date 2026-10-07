internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

// The rows of the Ledger's plan. Every row keeps one anatomy — a gutter for
// the fold, the checkbox, the kind glyph, the name, then a column of badges
// and the size — so the eye can run down the list looking for exceptions.
// Anything unusual about where a file lands goes on a second line.

/// Room for the fold chevron and its spacing, so a file's checkbox sits under
/// its group's.
private let foldGutter: CGFloat = 22
/// From a row's checkbox to its kind glyph: a second line starts here.
private let glyphColumn: CGFloat = 20

/// One destination folder: the fold, the group's checkbox (mixed when some of
/// its files are unticked), the count that follows the checkboxes, and where
/// the files land.
struct LedgerGroupHeader: View {
    let group: PlanGroup
    @Bindable var viewModel: MainViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isExpanded = viewModel.isExpanded(groupID: group.id)
        HStack(spacing: 8) {
            Button {
                withAnimation(.fold(reduceMotion: reduceMotion)) {
                    viewModel.setExpanded(!isExpanded, groupID: group.id)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 14, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(foldLabel(isExpanded))
            // Said as a state too, so it is heard whichever way round the
            // label puts it.
            .accessibilityValue(isExpanded ? Text(module: "Expanded") : Text(module: "Collapsed"))
            .help(foldLabel(isExpanded))

            // The box alone, named for VoiceOver by the group, so the name
            // beside it can be a heading: as the box's label it was part of a
            // checkbox, and a rotor of headings found none of the groups.
            Toggle(sources: selection, isOn: \.self) {
                Text(group.title)
            }
            .labelsHidden()
            .tidyCheckbox()

            HStack(spacing: 8) {
                Image(systemName: GroupSymbol.symbol(for: group))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(group.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                count
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .contentShape(.rect)
            // A click on the name still ticks the group, as it did when the
            // name was the checkbox's label: on from mixed, as the box does.
            .onTapGesture {
                viewModel.setSelected(!group.entries.allSatisfy(\.isSelected), groupID: group.id)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(LedgerGroupDestination.describe(group))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        .padding(.top, 12)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .contextMenu {
            RuleEditMenuItems(group: group, viewModel: viewModel)
        }
    }

    /// Two sources standing for the whole group — every file ticked, any file
    /// ticked — so the checkbox reads on, off or mixed without a binding per
    /// file, and one click sets the group in one change to the plan.
    private var selection: [Binding<Bool>] {
        [
            Binding(
                get: { group.entries.allSatisfy(\.isSelected) },
                set: { viewModel.setSelected($0, groupID: group.id) }
            ),
            Binding(get: { group.entries.contains(where: \.isSelected) }, set: { _ in })
        ]
    }

    /// The count follows the checkboxes, as the classic heading's does.
    @ViewBuilder
    private var count: some View {
        let moving = group.movingEntries.count
        let total = group.entries.count
        if moving == total {
            Text(total, format: .number)
        } else {
            Text(module: "\(moving) of \(total)")
        }
    }

    private func foldLabel(_ isExpanded: Bool) -> Text {
        isExpanded
            ? Text(module: "Hide the files in \(group.title)")
            : Text(module: "Show the files in \(group.title)")
    }
}

/// A file. The first line always scans the same way; where it lands, when the
/// heading does not already say, and any suggestion about it sit below.
struct LedgerFileRow: View {
    let entry: PlanEntry
    let group: PlanGroup
    let suggestion: CategorySuggestion?
    @Bindable var viewModel: MainViewModel
    /// Told when the user changes this file, so a folded group keeps it in view.
    let onTouch: (PlanEntry.ID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    // The box alone, so a click on the name picks the file for
                    // a rule rather than unticking it.
                    Toggle(isOn: selection) {
                        Text(entry.candidate.name)
                    }
                    .labelsHidden()
                    .tidyCheckbox()
                    LedgerKindGlyph(symbol: FileIcon.symbol(for: entry.candidate))
                    Text(entry.candidate.name)
                        .foregroundStyle(moves ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(ruleHelp(entry, in: group))
                .layoutPriority(1)

                Spacer(minLength: 8)

                if entry.conflict != nil {
                    LedgerConflictMenu(entry: entry, viewModel: viewModel, onTouch: onTouch)
                }
                // Reaching a group at all means the policy is "download, then
                // move" — the planner skips these outright under the other one
                // — so the badge can say what will happen, not only where the
                // file is.
                if entry.candidate.cloudStatus != .local {
                    Label(module: "Will be downloaded", systemImage: "icloud.and.arrow.down")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .help(Text(module: "Will be downloaded before it moves"))
                }
                LedgerSize(bytes: entry.candidate.byteSize)
            }

            ForEach(Self.secondLines(for: entry, headingNames: group.destinationDirectory), id: \.self) { line in
                LedgerLandingLine(text: line.text, accessibilityText: line.accessibilityText)
            }

            if let suggestion {
                LedgerSuggestionLine(suggestion: suggestion, viewModel: viewModel)
                    .padding(.leading, glyphColumn)
            }
        }
        .padding(.leading, foldGutter)
        .padding(.vertical, 4)
        .pickableForRule(entry.id, viewModel: viewModel)
        .contextMenu {
            // Unticking keeps a file out of this tidy; this keeps it out of
            // every tidy. Offered here because the plan is where a person
            // notices the file they never want moved.
            Button(module: "Never Move This") {
                Task { await viewModel.neverMove(entry.candidate) }
            }
            CreateRuleMenuItem(viewModel: viewModel, path: entry.id)
        }
    }

    private var moves: Bool {
        entry.isSelected && entry.resolution != .skip
    }

    private var selection: Binding<Bool> {
        Binding(
            get: { entry.isSelected },
            set: {
                onTouch(entry.id)
                viewModel.setSelected($0, entryID: entry.id)
            }
        )
    }

    struct SecondLine: Hashable {
        let text: String
        let accessibilityText: String
    }

    /// Where it lands, when the heading does not already say — the classic
    /// preview's rule — and, for a replace, what the move will do to the file
    /// already there.
    ///
    /// Given the folder the heading names rather than the group, so a row
    /// costs the same in a group of five files as in one of five thousand.
    nonisolated static func secondLines(for entry: PlanEntry, headingNames directory: String?) -> [SecondLine] {
        var lines: [SecondLine] = []
        if let destination = PreviewView.destinationToShow(for: entry, headingNames: directory) {
            lines.append(SecondLine(
                text: destination,
                accessibilityText: localised("Will be filed as \(destination)")
            ))
        }
        if entry.resolution == .replace {
            let replaces = localised("Replaces the file already there")
            lines.append(SecondLine(text: replaces, accessibilityText: replaces))
        }
        return lines
    }
}

/// The second line of a file row: where the file lands, or what landing does.
private struct LedgerLandingLine: View {
    let text: String
    let accessibilityText: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.turn.down.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, glyphColumn)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }
}

/// A file's kind, as a quiet monochrome glyph.
private struct LedgerKindGlyph: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}

/// The size column, fixed in width so the badges beside it line up.
private struct LedgerSize: View {
    let bytes: Int64

    var body: some View {
        Text(FileSizeText.string(bytes))
            .font(.callout)
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: 64, alignment: .trailing)
    }
}

/// A name clash and how it is settled. Words, not a coloured chip — except
/// that Replace turns red, and says Replace, because it is the one choice that
/// destroys something. Offered only where there is a file already there to
/// replace.
struct LedgerConflictMenu: View {
    let entry: PlanEntry
    @Bindable var viewModel: MainViewModel
    let onTouch: (PlanEntry.ID) -> Void

    var body: some View {
        Menu {
            // Replace is one of the picker's own choices, set apart by a
            // divider, rather than a button beside it: as a button, choosing
            // it left the picker with a selection that matched none of its
            // tags. It still turns the label red, and says Replace.
            Picker(module: "Name taken", selection: resolution) {
                Text(module: "Keep Both").tag(ConflictResolution.keepBoth)
                Text(module: "Skip").tag(ConflictResolution.skip)
                if entry.offersReplace {
                    Divider()
                    Text(module: "Replace").tag(ConflictResolution.replace)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "doc.on.doc")
                Text(title)
            }
            .font(.callout)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.visible)
        .tint(entry.resolution == .replace ? Theme.danger : Theme.secondaryLabel)
        .fixedSize()
        .accessibilityLabel(Text(localised("Name taken: \(title)")))
    }

    private var resolution: Binding<ConflictResolution> {
        Binding(
            get: { entry.resolution },
            set: {
                onTouch(entry.id)
                viewModel.setResolution($0, entryID: entry.id)
            }
        )
    }

    private var title: String {
        switch entry.resolution {
        case .keepBoth: localised("Keep Both")
        case .skip: localised("Skip")
        case .replace: localised("Replace")
        }
    }
}

/// What the app thinks a file might be, offered rather than applied: hedged
/// wording, the destination spelled out, and both answers one click away.
struct LedgerSuggestionLine: View {
    let suggestion: CategorySuggestion
    @Bindable var viewModel: MainViewModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(Theme.mint)
                .accessibilityHidden(true)
            Text(module: "\(suggestion.reading) — move to \(suggestion.destination)/ instead?")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(-1)
            Button(module: "Move There") {
                Task { await viewModel.accept(suggestion) }
            }
            .buttonStyle(.borderless)
            .fontWeight(.medium)
            .fixedSize()
            Button(module: "No Thanks") { viewModel.dismiss(suggestion) }
                .buttonStyle(.borderless)
                .tint(Theme.secondaryLabel)
                .fixedSize()
        }
        .font(.callout)
    }
}

/// Everything ordinary in a group, folded into one line that still names a few
/// of them — so a folded group never reads as a hidden one.
struct LedgerMoreRow: View {
    /// The group's name, or "Unsorted": which files the button shows, for a
    /// person who hears the button without the rows around it.
    let title: String
    let hiddenNames: [String]
    let total: Int
    let isShowingAll: Bool
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            if !isShowingAll {
                Text(LedgerGroupFold.sample(of: hiddenNames))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            Group {
                if isShowingAll {
                    Button(module: "Show Fewer") { withAnimation(.fold(reduceMotion: reduceMotion), toggle) }
                        .accessibilityLabel(Text(module: "Show Fewer in \(title)"))
                } else {
                    Button(module: "Show All \(total)") {
                        withAnimation(.fold(reduceMotion: reduceMotion), toggle)
                    }
                    // Led by the words on the button, so Voice Control still
                    // answers to them.
                    .accessibilityLabel(Text(module: "Show All \(total) in \(title)"))
                }
            }
            .buttonStyle(.borderless)
            .fixedSize()
        }
        .font(.callout)
        .padding(.leading, foldGutter + glyphColumn)
        .padding(.vertical, 4)
    }
}

/// The heading of what stays where it is: Unsorted and Skipped. Said as
/// staying, so nothing here reads as part of what will move.
struct LedgerStayingHeader: View {
    let symbol: String
    let title: Text
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            title
                .font(.body.weight(.semibold))
            Text(count, format: .number)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 8)
            Text(module: "Stays put")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, foldGutter)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A file no rule matched. Named on its own only when there is something to
/// decide about it, or when the user asked to see them all.
struct LedgerUnsortedRow: View {
    let candidate: FileCandidate
    let suggestion: CategorySuggestion?
    @Bindable var viewModel: MainViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                LedgerKindGlyph(symbol: FileIcon.symbol(for: candidate))
                Text(candidate.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                LedgerSize(bytes: candidate.byteSize)
            }
            if let suggestion {
                LedgerSuggestionLine(suggestion: suggestion, viewModel: viewModel)
                    .padding(.leading, 24)
            }
        }
        .padding(.leading, foldGutter + glyphColumn)
        .padding(.vertical, 3)
        .pickableForRule(candidate.relativePath, viewModel: viewModel)
        .contextMenu {
            CreateRuleMenuItem(viewModel: viewModel, path: candidate.relativePath)
        }
    }
}

/// A file left alone on purpose, with the reason beside it — never a silent
/// count — and what could be done about it on hover.
struct LedgerSkippedRow: View {
    let skipped: SkippedEntry

    var body: some View {
        HStack(spacing: 6) {
            LedgerKindGlyph(symbol: FileIcon.symbol(for: skipped.candidate))
            Text(skipped.candidate.name)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Label(
                SkipWording.title(skipped.reason),
                systemImage: LedgerSkipReason.symbol(skipped.reason)
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
        }
        .padding(.leading, foldGutter + glyphColumn)
        .padding(.vertical, 3)
        .help(SkipWording.explanation(for: skipped))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ledger.skipped.\(skipped.candidate.relativePath)")
    }
}

/// A caution, not a refusal: said in the content, in words, with a mark that
/// does not depend on colour to be read.
struct LedgerCautionBanner: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.caution)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.cautionWash)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.caution.opacity(0.28), lineWidth: 0.75)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Something worth saying that is not worth throwing the plan away for, with a
/// real button to put it away.
struct LedgerNoticeBanner: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(action: dismiss) {
                Label(module: "Dismiss", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .tint(Theme.secondaryLabel)
            .help(Text(module: "Dismiss"))
            .accessibilityHint(Text(module: "Dismisses this message"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.quaternary.opacity(0.5))
        }
    }
}
