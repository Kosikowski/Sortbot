internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

// The rows of the After tree. Every row keeps one anatomy — a fold column, a
// checkbox column, a glyph, a name — so the eye can run down the tree looking
// for exceptions, which sit in a column of their own on the right.

private enum Indent {
    /// The fold chevron and the gap after it.
    static let fold: CGFloat = 19
    /// One level of the tree.
    static let level: CGFloat = 20
    /// A checkbox and the gap after it.
    static let checkbox: CGFloat = 21
    /// A file's glyph and the gap after it.
    static let glyph: CGFloat = 25

    static func row(depth: Int) -> CGFloat {
        fold + CGFloat(depth) * level
    }
}

/// The fold control. A real button rather than a tap gesture on the chevron,
/// so it is reachable by keyboard and says what it does.
struct BeforeAfterChevron: View {
    let isExpanded: Bool
    let label: Text
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(.fold(reduceMotion: reduceMotion)) { toggle() }
        } label: {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 12, height: 18)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isExpanded ? Text(module: "Expanded") : Text(module: "Collapsed"))
    }
}

/// A count beside a folder: all of it, or how much of it moves.
private struct FolderCount: View {
    let moving: Int
    let total: Int

    var body: some View {
        Group {
            if moving == total {
                Text(total, format: .number)
            } else {
                Text(module: "\(moving) of \(total)")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

/// Shown on a folded folder: how many of its files want a look.
private struct NeedsALookBadge: View {
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Theme.caution).frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(module: "\(count) worth a look")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

/// A folder in the tree that can be chosen to light up its files in the Now
/// pane, and that lights them up while the pointer is over it.
///
/// A click anywhere on the row chooses it. That was the only way, which left
/// it to the pointer alone; the folder's name is now a button too, so the
/// keyboard and VoiceOver can choose it — see `BeforeAfterHighlightName`.
private struct Highlighting: ViewModifier {
    let highlight: BeforeAfterHighlight
    let selection: BeforeAfterSelection

    func body(content: Content) -> some View {
        content
            .padding(.vertical, 3)
            .padding(.trailing, 6)
            .background {
                if selection.selected == highlight {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.mintWash)
                        .padding(.leading, -4)
                }
            }
            .contentShape(.rect)
            .onTapGesture { selection.toggle(highlight) }
            .onHover { isOver in
                if isOver {
                    selection.hovered = highlight
                } else if selection.hovered == highlight {
                    selection.hovered = nil
                }
            }
    }
}

/// A folder's name in the tree, as the button that lights its files up in the
/// Now pane — the same as a click on its row, for the keyboard and VoiceOver.
private struct BeforeAfterHighlightName<Label: View>: View {
    let highlight: BeforeAfterHighlight
    let selection: BeforeAfterSelection
    @ViewBuilder var label: Label

    var body: some View {
        Button {
            selection.toggle(highlight)
        } label: {
            label
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(module: "Shows which files on the left go here"))
        .accessibilityAddTraits(selection.selected == highlight ? .isSelected : [])
    }
}

// MARK: - Folders

struct BeforeAfterFolderRow: View {
    let folder: BeforeAfterTreeRow.Folder
    @Bindable var viewModel: MainViewModel
    let selection: BeforeAfterSelection

    var body: some View {
        HStack(spacing: 7) {
            BeforeAfterChevron(
                isExpanded: folder.isExpanded,
                label: folder.isExpanded
                    ? Text(module: "Hide the files in \(folder.name)")
                    : Text(module: "Show the files in \(folder.name)")
            ) {
                viewModel.setExpanded(!folder.isExpanded, groupID: folder.groupID)
            }
            checkbox
            BeforeAfterFolderGlyph()
            BeforeAfterHighlightName(highlight: highlight, selection: selection) {
                Text(verbatim: folder.name)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .layoutPriority(1)
            FolderCount(moving: folder.moving, total: folder.total)
            if let ruleTitle = folder.ruleTitle {
                Text(verbatim: ruleTitle)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if !folder.isExpanded, folder.needsALookCount > 0 {
                NeedsALookBadge(count: folder.needsALookCount)
            }
        }
        .modifier(Highlighting(highlight: highlight, selection: selection))
    }

    private var highlight: BeforeAfterHighlight {
        BeforeAfterHighlight(groupID: folder.groupID)
    }

    /// Ticked when every file in the folder moves, clear when none does, and
    /// mixed in between — two sources, "all" and "any", give the checkbox
    /// exactly those three states.
    private var checkbox: some View {
        let groupID = folder.groupID
        let sources = [
            Binding(
                get: { folder.allSelected },
                set: { viewModel.setSelected($0, groupID: groupID) }
            ),
            Binding(
                get: { folder.anySelected },
                set: { viewModel.setSelected($0, groupID: groupID) }
            )
        ]
        return Toggle(sources: sources, isOn: \.self) {
            Text(verbatim: folder.name)
        }
        .labelsHidden()
        .tidyCheckbox()
    }
}

struct BeforeAfterPeriodRow: View {
    let period: BeforeAfterTreeRow.Period
    let selection: BeforeAfterSelection
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            BeforeAfterChevron(
                isExpanded: period.isExpanded,
                label: period.isExpanded
                    ? Text(module: "Hide the files in \(period.name)")
                    : Text(module: "Show the files in \(period.name)"),
                toggle: toggle
            )
            BeforeAfterFolderGlyph()
            BeforeAfterHighlightName(highlight: highlight, selection: selection) {
                Text(verbatim: period.name)
                    .lineLimit(1)
            }
            FolderCount(moving: period.moving, total: period.total)
            Spacer(minLength: 6)
            if !period.isExpanded, period.needsALookCount > 0 {
                NeedsALookBadge(count: period.needsALookCount)
            }
        }
        .padding(.leading, Indent.level)
        .modifier(Highlighting(highlight: highlight, selection: selection))
    }

    private var highlight: BeforeAfterHighlight {
        BeforeAfterHighlight(groupID: period.groupID, directory: period.directory)
    }
}

// MARK: - Files

struct BeforeAfterFileRow: View {
    let file: BeforeAfterTreeRow.File
    @Bindable var viewModel: MainViewModel
    /// Told when the user ticks or unticks this file, so a folded run keeps
    /// it in view.
    var onTouch: (PlanEntry.ID) -> Void = { _ in }

    var body: some View {
        let entry = file.entry
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Toggle(
                    isOn: Binding(
                        get: { entry.isSelected },
                        set: {
                            onTouch(entry.id)
                            viewModel.setSelected($0, entryID: entry.id)
                        }
                    )
                ) {
                    Text(verbatim: entry.candidate.name)
                }
                .labelsHidden()
                .tidyCheckbox()

                Image(systemName: FileIcon.symbol(for: entry.candidate))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(verbatim: file.displayName)
                    .foregroundStyle(file.moves ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                badges(entry)
            }
            Group {
                if let note = file.note {
                    noteLine(note)
                }
                if let suggestion = viewModel.suggestion(forEntry: entry) {
                    BeforeAfterSuggestionLine(suggestion: suggestion, viewModel: viewModel)
                }
            }
            .padding(.leading, Indent.checkbox + Indent.glyph)
        }
        .padding(.leading, Indent.row(depth: file.depth))
        .padding(.vertical, 2)
        .padding(.trailing, 6)
        .pickableForRule(entry.id, viewModel: viewModel)
        .contextMenu {
            // Unticking keeps a file out of this tidy; this keeps it out of
            // every tidy. Offered here because the preview is where a person
            // notices the file they never want moved.
            Button(module: "Never Move This") {
                Task { await viewModel.neverMove(entry.candidate) }
            }
            CreateRuleMenuItem(viewModel: viewModel, path: entry.id)
        }
    }

    @ViewBuilder
    private func badges(_ entry: PlanEntry) -> some View {
        if entry.conflict != nil {
            // Beside the choice, so the files can be seen before it is made.
            ClashCompareButton(entry: entry, viewModel: viewModel)
            BeforeAfterConflictMenu(entry: entry, viewModel: viewModel)
        }
        // Any file whose contents are not on disk yet. Reaching a group at all
        // means the policy is "download, then move", so the badge can say what
        // will happen rather than only where the file is.
        if entry.candidate.cloudStatus != .local {
            Label {
                Text(module: "Downloads first")
            } icon: {
                Image(systemName: "icloud.and.arrow.down")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .help(Text(module: "Will be downloaded before it moves"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(module: "Will be downloaded before it moves"))
        }
        if !entry.isSelected {
            Text(module: "Stays put")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    private func noteLine(_ note: BeforeAfterFileNote) -> some View {
        Group {
            switch note {
            case let .was(earlierName):
                Text(module: "was \(earlierName)")
            case let .nameTaken(original, takenIn):
                Text(module: "\(original) — name taken in \(takenIn)")
            case .replaces:
                Text(module: "Replaces the file already there")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
    }
}

/// A name clash and how it is settled, as a menu. A word, not a coloured chip —
/// except that Replace turns red, and still says "Replace": it is the one
/// choice that destroys something.
struct BeforeAfterConflictMenu: View {
    let entry: PlanEntry
    @Bindable var viewModel: MainViewModel

    var body: some View {
        Menu {
            Picker(
                selection: Binding(
                    get: { entry.resolution },
                    set: { viewModel.setResolution($0, entryID: entry.id) }
                )
            ) {
                Text(module: "Keep Both").tag(ConflictResolution.keepBoth)
                Text(module: "Skip").tag(ConflictResolution.skip)
                // Replace is a promise about a file that was there before the
                // tidy; against another file in this plan it would destroy one
                // of the user's own to make room for the other. One of the
                // picker's own choices, set apart: as a button beside it,
                // choosing it left a selection that matched none of its tags.
                if entry.offersReplace {
                    Divider()
                    Text(module: "Replace").tag(ConflictResolution.replace)
                }
            } label: {
                Text(module: "When a file of the same name exists")
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            label.font(.callout)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .tint(entry.resolution == .replace ? Theme.danger : Theme.secondaryLabel)
        .menuIndicator(.visible)
        .fixedSize()
        .accessibilityLabel(Text(module: "Name taken: \(resolutionName)"))
    }

    private var label: Text {
        switch entry.resolution {
        case .keepBoth: Text(module: "Keep Both")
        case .skip: Text(module: "Skip")
        case .replace: Text(module: "Replace")
        }
    }

    private var resolutionName: String {
        switch entry.resolution {
        case .keepBoth: localised("Keep Both")
        case .skip: localised("Skip")
        case .replace: localised("Replace")
        }
    }
}

/// What the app thinks a file might be, offered rather than applied: hedged
/// wording, the destination spelled out in the button, and both answers one
/// click away.
struct BeforeAfterSuggestionLine: View {
    let suggestion: CategorySuggestion
    @Bindable var viewModel: MainViewModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundStyle(Theme.mint)
                .accessibilityHidden(true)
            Text(verbatim: suggestion.reading)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            Button {
                Task { await viewModel.accept(suggestion) }
            } label: {
                Text(module: "Move to \(suggestion.destination)")
            }
            .buttonStyle(.borderless)
            .fontWeight(.medium)
            .fixedSize()
            Button {
                viewModel.dismiss(suggestion)
            } label: {
                Label(module: "No Thanks", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .tint(Theme.secondaryLabel)
            .help(Text(module: "No Thanks"))
        }
        .font(.callout)
    }
}

// MARK: - Folding

struct BeforeAfterMoreRow: View {
    let hidden: Int
    let total: Int
    let depth: Int
    let showAll: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Text(module: "and \(hidden) more")
                .foregroundStyle(.secondary)
            Button {
                withAnimation(.fold(reduceMotion: reduceMotion)) { showAll() }
            } label: {
                Text(module: "Show All \(total)")
            }
            .buttonStyle(.borderless)
        }
        .font(.callout)
        .monospacedDigit()
        .padding(.leading, Indent.row(depth: depth) + Indent.checkbox)
        .padding(.vertical, 2)
    }
}

struct BeforeAfterFewerRow: View {
    let depth: Int
    let showFewer: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(.fold(reduceMotion: reduceMotion)) { showFewer() }
        } label: {
            Text(module: "Show Fewer")
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.leading, Indent.row(depth: depth) + Indent.checkbox)
        .padding(.vertical, 2)
    }
}

// MARK: - What stays

/// A line naming a kind of file that stays: unsorted, unticked, skipped.
struct BeforeAfterStaysRow: View {
    let symbol: String
    let title: Text
    let count: Int
    var detail: String?

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            title
            Text(count, format: .number)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if let detail {
                Text(verbatim: detail)
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, Indent.fold)
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// A file no rule claimed. It may still carry a suggestion, which is how it can
/// find a folder after all.
struct BeforeAfterUnsortedFileRow: View {
    let candidate: FileCandidate
    @Bindable var viewModel: MainViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: FileIcon.symbol(for: candidate))
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(verbatim: candidate.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            if let suggestion = viewModel.suggestion(forCandidate: candidate) {
                BeforeAfterSuggestionLine(suggestion: suggestion, viewModel: viewModel)
                    .padding(.leading, Indent.glyph)
            }
        }
        .padding(.leading, Indent.row(depth: 1) + Indent.checkbox)
        .padding(.vertical, 2)
        .pickableForRule(candidate.relativePath, viewModel: viewModel)
        .contextMenu {
            CreateRuleMenuItem(viewModel: viewModel, path: candidate.relativePath)
        }
    }
}

/// A file left alone on purpose, with why — and, on hover, what the user could
/// do about it.
struct BeforeAfterSkippedFileRow: View {
    let skipped: SkippedEntry
    var viewModel: MainViewModel?
    /// The file a click on its tile went to. A skipped file cannot be picked
    /// for a rule, so it is washed as a picked row is, without the pick —
    /// while nothing else is picked, so it never looks picked beside a row
    /// that is.
    var isRevealed = false

    /// Read here rather than by the tree, so a pick redraws this row and not
    /// every row of the plan.
    private var isWashed: Bool {
        isRevealed && viewModel?.pickedForRule.isEmpty != false
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: FileIcon.symbol(for: skipped.candidate))
                .font(.callout)
                .foregroundStyle(.tertiary)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(verbatim: skipped.candidate.name)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            // The other half of the cloud badge in the groups: a file left
            // behind because it is not on disk wears the cloud too, so the two
            // read as one choice — which is what the setting is.
            Label {
                Text(SkipWording.phrase(skipped.reason))
            } icon: {
                Image(systemName: Self.symbol(for: skipped.reason))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(.leading, Indent.row(depth: 1) + Indent.checkbox)
        .padding(.vertical, 2)
        .padding(.trailing, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isWashed ? Color.accentColor.opacity(0.16) : .clear)
                .padding(.horizontal, -6)
        )
        .help(SkipWording.explanation(for: skipped))
        .accessibilityElement(children: .combine)
        .accessibilityHint(SkipWording.explanation(for: skipped))
        .accessibilityAddTraits(isWashed ? .isSelected : [])
    }

    static func symbol(for reason: SkipReason) -> String {
        switch reason {
        case .excluded: "nosign"
        case .dataless: "icloud"
        case .alreadyInPlace: "checkmark.circle"
        case .settling: "hourglass"
        case .movedBack: "arrow.uturn.backward"
        }
    }
}
