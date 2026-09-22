import SwiftUI

/// Ledger — Tidying. The ledger is ticked off group by group. A determinate
/// bar and a count say how far along it is; each group says whether it is
/// done, moving or waiting; the file in flight is named. The note under the
/// count is the reason a person can watch this calmly.
public struct LedgerTidyingState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    private enum Status { case done, moving, waiting }

    /// 16 + 47 + 10 = 73 of 128 moved.
    private var rows: [(symbol: String, title: String, moved: Int, total: Int, status: Status)] {
        [
            ("camera.viewfinder", s.screenshotsFolder, 16, 16, .done),
            ("photo", s.pick("Images", "Obrazy"), 47, 47, .done),
            ("doc.richtext", s.pick("PDFs", "Pliki PDF"), 10, 25, .moving),
            ("doc.text", s.pick("Documents", "Dokumenty"), 0, 16, .waiting),
            ("archivebox", s.pick("Archives", "Archiwa"), 0, 14, .waiting),
            ("shippingbox", s.pick("Installers", "Instalatory"), 0, 10, .waiting),
        ]
    }

    public var body: some View {
        MockWindow(title: s.downloads, subtitle: s.tidying(s.downloads)) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    CountSentence(parts: s.tidyingParts(73, of: 128))
                    ProgressView(value: 73, total: 128)
                        .progressViewStyle(.linear)
                        .tint(Theme.mint)
                        .accessibilityLabel(s.movedOf(73, 128))
                    Label(s.tidyingNote, systemImage: "list.bullet.clipboard")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                Divider().padding(.horizontal, 20)

                List {
                    ForEach(rows, id: \.title) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                statusMark(row.status)
                                    .frame(width: 18)
                                Image(systemName: row.symbol)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 20)
                                Text(row.title)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(row.status == .waiting ? .secondary : .primary)
                                Spacer()
                                Text(s.ofTotal(row.moved, row.total))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            if row.status == .moving {
                                HStack(spacing: 6) {
                                    Text(s.nowMoving)
                                        .foregroundStyle(.tertiary)
                                    FileKindIcon(kind: .pdf)
                                    Text(verbatim: "boarding-pass-KRK-LHR.pdf")
                                        .foregroundStyle(.secondary)
                                }
                                .font(.callout)
                                .padding(.leading, 54)
                            }
                        }
                        .padding(.vertical, 3)
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .tidyBar(edge: .bottom) {
                    GlassEffectContainer {
                        Label(s.tidying(s.downloads), systemImage: "wand.and.sparkles")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 18)
                            .frame(height: 36)
                            .tidyGlass(in: Capsule())
                    }
                    .padding(.bottom, 14)
                }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func statusMark(_ status: Status) -> some View {
        switch status {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.mintMark)
                .accessibilityLabel(s.done)
        case .moving:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(s.nowMoving)
        case .waiting:
            Image(systemName: "circle.dashed")
                .foregroundStyle(.tertiary)
                .accessibilityLabel(s.waiting)
        }
    }
}

extension MockStrings {
    func tidyingParts(_ done: Int, of total: Int) -> [CountSentence.Part] {
        switch language {
        case .english: [.number(done), .text(" of "), .number(total), .text(" files moved")]
        case .polish: [.text("Przeniesiono "), .number(done), .text(" z "), .number(total), .text(" plików")]
        }
    }
}

#Preview("Ledger — Tidying", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerTidyingState()
}

#Preview("Ledger — Tidying (dark)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerTidyingState()
        .preferredColorScheme(.dark)
}
