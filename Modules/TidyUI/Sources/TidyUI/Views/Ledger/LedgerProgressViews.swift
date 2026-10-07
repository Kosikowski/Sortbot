internal import SwiftUI
internal import TidyDomain

/// Ledger — Scanning. Not a spinner on an empty window: the plan's own layout,
/// waiting to be filled, with the action bar already where it will be.
///
/// The scan reports nothing until it is done, so there are no counts to show
/// and none are made up: the rows are placeholders, and say so by looking
/// like them.
struct LedgerScanningView: View {
    let folderName: String
    /// Stops the read and goes back to the drop target.
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(module: "Reading “\(folderName)”…")
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 12)
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                Label(module: "Counting and sorting files. Nothing is moved.", systemImage: "eye")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            Divider()
                .padding(.horizontal, 20)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(0 ..< Self.placeholderWidths.count, id: \.self) { index in
                    placeholderRow(index)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .accessibilityHidden(true)
            .tidyBar(edge: .bottom) {
                LedgerWaitingActionBar(cancel: cancel)
            }
        }
        .padding(.top, 14)
    }

    /// Title and destination widths, so the rows read as a plan's shape rather
    /// than a stripe pattern. They fade as they go, as if still arriving.
    private static let placeholderWidths: [(title: CGFloat, destination: CGFloat)] = [
        (110, 90), (80, 60), (60, 44), (120, 96), (84, 70), (96, 80)
    ]

    private func placeholderRow(_ index: Int) -> some View {
        let widths = Self.placeholderWidths[index]
        return HStack(spacing: 8) {
            Color.clear.frame(width: 14, height: 1)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .frame(width: 14, height: 14)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .frame(width: 20, height: 16)
            Capsule()
                .frame(width: widths.title, height: 11)
            Spacer()
            Capsule()
                .frame(width: widths.destination, height: 9)
        }
        .foregroundStyle(.quaternary)
        .frame(height: 30)
        .padding(.top, 6)
        .opacity(1 - Double(index) * 0.14)
    }
}

/// The action bar before there is anything to act on: the button in its
/// place, working, not yet a promise — and the way out of a read that is
/// taking too long, or was of the wrong folder.
private struct LedgerWaitingActionBar: View {
    let cancel: () -> Void

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                // Esc too: nothing has been decided yet, so there is nothing
                // to lose by it.
                Button(module: "Cancel", action: cancel)
                    .tidyButtonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                Button {} label: {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(module: "Sort")
                    }
                }
                .tidyButtonStyle(.primary)
                .disabled(true)
            }
            .controlSize(.large)
        }
        .padding(.bottom, 14)
    }
}

/// Ledger — Tidying. What is being moved and where, from the plan that was
/// approved.
///
/// The move reports nothing until it is done, so there is no running count:
/// the bar says the work is under way, the groups say what it is, and the note
/// says why a person can watch it calmly.
struct LedgerTidyingView: View {
    let folderName: String
    let plan: TidyPlan?
    /// Said while the files move — a folder dropped meanwhile was not opened,
    /// and why — and dismissed with the banner's own button.
    var notice: String?
    var dismissNotice: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let notice {
                LedgerNoticeBanner(text: notice, dismiss: dismissNotice)
                    .padding(.horizontal, 20)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let plan {
                    LedgerCountText(
                        sentence: localised(
                            "Moving \(plan.movingCount) files into \(plan.destinationFolderCount) folders"
                        )
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                } else {
                    Text(module: "Sorting “\(folderName)”…")
                        .font(.title3.weight(.semibold))
                }
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Theme.mint)
                    .accessibilityLabel(Text(module: "Sorting “\(folderName)”…"))
                Label(
                    module: "Everything this sort does is written down first, so it can be undone.",
                    systemImage: "list.bullet.clipboard"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            Divider()
                .padding(.horizontal, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(movingGroups) { group in
                        row(group)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
            .tidyBar(edge: .bottom) {
                GlassEffectContainer {
                    Label {
                        Text(module: "Sorting “\(folderName)”…")
                    } icon: {
                        Image(systemName: "wand.and.sparkles")
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .frame(height: 36)
                    .tidyGlass(in: Capsule())
                }
                .padding(.bottom, 14)
                .accessibilityHidden(true)
            }
        }
        .padding(.top, 14)
    }

    private var movingGroups: [PlanGroup] {
        plan?.groups.filter { !$0.movingEntries.isEmpty } ?? []
    }

    private func row(_ group: PlanGroup) -> some View {
        HStack(spacing: 8) {
            Image(systemName: GroupSymbol.symbol(for: group))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(group.title)
                .font(.body.weight(.semibold))
                .lineLimit(1)
            Text(localised("\(group.movingEntries.count) files"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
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
        .padding(.leading, 22)
        .frame(height: 30)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("Ledger — Scanning", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.scanning, layout: .ledger)
}

#Preview("Ledger — Tidying", traits: .fixedLayout(width: 780, height: 560)) {
    MainWindowPreview(.tidying, layout: .ledger)
}
#endif
