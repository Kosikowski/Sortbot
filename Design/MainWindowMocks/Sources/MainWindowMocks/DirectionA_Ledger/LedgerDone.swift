import SwiftUI

/// Ledger — Done. A receipt, not a celebration: one check mark, the sentence
/// that says what happened, then the receipt itself — every folder that
/// received files, with its count on a dotted leader — and the two files that
/// did not move, with reasons, open rather than hidden behind a link.
public struct LedgerDoneState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    public var body: some View {
        MockWindow(title: s.downloads, subtitle: s.done) {
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.mintMark)
                    .accessibilityHidden(true)

                VStack(spacing: 4) {
                    Text(s.isTidy(s.downloads))
                        .font(.title.weight(.semibold))
                    Text(s.sortedInto(SampleData.movedCount, 7, seconds: SampleData.seconds))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)

                LedgerReceiptCard()
                    .frame(maxWidth: 500)

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {} label: { Label(s.undo, systemImage: "arrow.uturn.backward") }
                            .tidyButtonStyle(.secondary)
                            .keyboardShortcut("z", modifiers: .command)
                        Button(s.showInFinder) {}
                            .tidyButtonStyle(.secondary)
                        Button {} label: { Label(s.newTidy, systemImage: "wand.and.sparkles") }
                            .tidyButtonStyle(.primary)
                    }
                    .controlSize(.large)
                }
                Text(s.reversibleNote)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 2)
            .padding(.bottom, 14)
        }
    }
}

/// The receipt: where every file went, then what did not move and why.
struct LedgerReceiptCard: View {
    @State private var showsSkipped = true
    @Environment(\.mockStrings) private var s

    var body: some View {
        let lines = SampleData.receipt(s)
        VStack(alignment: .leading, spacing: 10) {
            Text(s.whereThingsWent)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)

            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                ForEach(Array(stride(from: 0, to: lines.count, by: 2)), id: \.self) { index in
                    GridRow {
                        ReceiptLineView(line: lines[index])
                        if index + 1 < lines.count {
                            ReceiptLineView(line: lines[index + 1])
                        } else {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        }
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { showsSkipped.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.caution)
                        Text(s.skippedFiles(SampleData.receiptFailures(s).count))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(showsSkipped ? 0 : -90))
                    }
                    .font(.callout.weight(.medium))
                }
                .buttonStyle(.plain)

                if showsSkipped {
                    ForEach(SampleData.receiptFailures(s)) { failure in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(failure.name)
                                .foregroundStyle(.primary)
                            Text(failure.reason)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .font(.callout)
                        .padding(.leading, 22)
                    }
                }
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.quaternary.opacity(0.5))
        }
    }
}

struct ReceiptLineView: View {
    let line: ReceiptLine

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: line.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(line.folder)
                .lineLimit(1)
                .layoutPriority(1)
            DottedLeader()
            Text("\(line.count)")
                .monospacedDigit()
                .fontWeight(.medium)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// The dots that join a name to its number on a receipt.
struct DottedLeader: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                let y = proxy.size.height * 0.72
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: proxy.size.width, y: y))
            }
            .stroke(.tertiary, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [0.1, 4]))
        }
        .frame(minWidth: 12)
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

#Preview("Ledger — Done", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerDoneState()
}

#Preview("Ledger — Done (dark)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerDoneState()
        .preferredColorScheme(.dark)
}

#Preview("Ledger — Done (Polish)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerDoneState()
        .polish()
}
