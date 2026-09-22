import SwiftUI

// Direction A — Ledger.
//
// Today's structure — one column, a summary, a grouped list, a floating glass
// action bar — executed with a clear hierarchy. The plan reads like a ledger:
// one line per destination folder, the files that need a decision shown
// inline under it, everything ordinary folded into a single "and 45 more".

extension MockStrings {
    func summaryParts(moving: Int, folders: Int) -> [CountSentence.Part] {
        switch language {
        case .english:
            [.number(moving), .text(moving == 1 ? " file will move into " : " files will move into "),
             .number(folders), .text(folders == 1 ? " folder" : " folders")]
        case .polish:
            [.number(moving), .text(" plików trafi do "), .number(folders), .text(" folderów")]
        }
    }
}

/// Summary first, as numbers; then the two facts that change what the numbers
/// mean — where the files go, and which rules put them there.
struct LedgerSummaryHeader: View {
    let plan: MockPlan
    @Environment(\.mockStrings) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                CountSentence(parts: s.summaryParts(moving: plan.movingCount, folders: plan.folderCount))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                Text(s.stayPut(plan.stayCount))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
            LedgerFactsLine(plan: plan)
        }
    }
}

struct LedgerFactsLine: View {
    let plan: MockPlan
    @Environment(\.mockStrings) private var s

    var body: some View {
        // Side by side when they fit; stacked when a longer language needs it.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { destination; rules }
            VStack(alignment: .leading, spacing: 4) { destination; rules }
        }
        .font(.callout)
    }

    private var destination: some View {
        Menu {
            Button(s.changeDestination) {}
            Button(s.keepInPlace) {}
        } label: {
            Label {
                HStack(spacing: 3) {
                    Text(destinationText)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                }
            } icon: {
                Image(systemName: plan.destinationFolder == nil ? "folder" : "arrow.up.forward.app")
            }
            .foregroundStyle(.secondary)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var rules: some View {
        Button {} label: {
            Label(s.ruleSourcesShort(plan.folderRuleCount, for: plan.folderName), systemImage: "slider.horizontal.3")
        }
        .buttonStyle(.borderless)
        .tint(.secondary)
        .help(s.ruleSources(plan.folderRuleCount, for: plan.folderName))
        .fixedSize()
    }

    private var destinationText: String {
        if let folder = plan.destinationFolder {
            return s.movingOutTo(folder, in: plan.destinationParent)
        }
        return s.insideFolder(plan.folderName)
    }
}

/// One destination folder: the fold, the group checkbox (mixed when some
/// files are unticked), the count that follows the checkboxes, and where the
/// files land.
struct LedgerGroupHeaderRow: View {
    @Binding var group: PlanGroup
    @Binding var isExpanded: Bool
    @Environment(\.mockStrings) private var s

    var body: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 14, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? s.hideFiles(in: group.title) : s.showFiles(in: group.title))

            Toggle(sources: $group.files, isOn: \.isSelected) {
                HStack(spacing: 8) {
                    Image(systemName: group.symbol)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                    Text(group.title)
                        .font(.body.weight(.semibold))
                    Text(group.moving == group.total ? "\(group.total)" : s.ofTotal(group.moving, group.total))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .tidyCheckbox()

            Spacer(minLength: 8)

            destination
        }
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var destination: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
            if group.subfolders.isEmpty {
                Text(group.folder)
            } else {
                Text("\(group.folder)/ · \(s.toFolders(group.subfolders.count))")
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
    }
}

/// A file. The name is primary; anything unusual about where it lands sits on
/// a second line, so the first line of every row scans the same way.
struct LedgerFileRow: View {
    @Binding var file: PlanFile
    let group: PlanGroup
    @Environment(\.mockStrings) private var s
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Toggle(isOn: $file.isSelected) {
                    HStack(spacing: 6) {
                        FileKindIcon(kind: file.kind)
                        Text(file.name)
                            .foregroundStyle(file.isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .tidyCheckbox()
                .layoutPriority(1)

                Spacer(minLength: 8)

                if file.conflict != nil {
                    ConflictMenu(choice: Binding(get: { file.conflict ?? .keepBoth }, set: { file.conflict = $0 }))
                }
                if file.isInCloud {
                    CloudBadge()
                }
                Text(file.size.fileSize(locale))
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .frame(width: 62, alignment: .trailing)
            }

            if let line = secondLine {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.leading, 22)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(s.willBeFiledAs(line))
            }

            if let suggestion = file.suggestion {
                SuggestionLine(suggestion: suggestion)
                    .padding(.leading, 22)
            }
        }
        .padding(.leading, 22)
        .contextMenu {
            Button(s.neverMoveThis) {}
            Button(s.showInFinder) {}
        }
    }

    private var secondLine: String? {
        guard file.moves else { return nil }
        if let newName = file.newName {
            if let sub = file.subfolder { return "\(sub)/\(newName)" }
            if file.conflict == .keepBoth { return "\(newName) — \(s.nameTaken(in: group.folder))" }
            return newName
        }
        if file.conflict == .replace { return s.replacesExisting }
        return nil
    }
}

/// Everything ordinary in a group, folded into one line that still names a
/// few of them — so a folded group never feels like a hidden one.
struct LedgerMoreRow: View {
    let hidden: [PlanFile]
    let total: Int
    @Binding var isExpanded: Bool
    @Environment(\.mockStrings) private var s

    var body: some View {
        HStack(spacing: 8) {
            if isExpanded {
                Spacer()
            } else {
                Text(sample)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
            }
            Button(isExpanded ? s.showFewer : s.showAll(total)) {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            }
            .buttonStyle(.borderless)
            .fixedSize()
        }
        .font(.callout)
        .padding(.leading, 44)
    }

    private var sample: String {
        let names = hidden.prefix(3).map(\.name).joined(separator: ", ")
        return "\(names) \(s.andMore(max(0, hidden.count - 3)))"
    }
}

/// Unsorted, told honestly: what did not match, and that it stays put.
struct LedgerUnsortedRows: View {
    let files: [PlanFile]
    @Environment(\.mockStrings) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "questionmark.folder")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(s.unsorted)
                    .font(.body.weight(.semibold))
                Text("\(files.count)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text(s.staysPut)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text(files.map(\.name).joined(separator: ", "))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.leading, 28)
        }
        .padding(.leading, 22)
        .padding(.top, 10)
    }
}

/// Skipped, each with its reason — never a silent count.
struct LedgerSkippedRows: View {
    let skipped: [SkippedFile]
    @Environment(\.mockStrings) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(s.skipped)
                    .font(.body.weight(.semibold))
                Text("\(skipped.count)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text(s.staysPut)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(skipped) { item in
                HStack(spacing: 6) {
                    FileKindIcon(kind: item.file.kind)
                    Text(item.file.name)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    SkipReasonLabel(reason: item.reason)
                        .lineLimit(1)
                }
                .padding(.leading, 28)
            }
        }
        .padding(.leading, 22)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }
}

/// The app's one custom glass element: Cancel beside the single primary
/// action, whose label is the contract.
struct LedgerActionBar: View {
    let moving: Int
    var isWorking = false
    var isEnabled = true
    @Environment(\.mockStrings) private var s

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button(s.cancel) {}
                    .tidyButtonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.large)

                Button {} label: {
                    HStack(spacing: 6) {
                        if isWorking {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "wand.and.sparkles")
                        }
                        Text(moving > 0 ? s.tidyFiles(moving) : s.tidy)
                            .monospacedDigit()
                    }
                }
                .tidyButtonStyle(.primary)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!isEnabled)
                .help("\(s.tidyFiles(moving)) (⌘↩)")
            }
        }
        .padding(.bottom, 14)
    }
}
