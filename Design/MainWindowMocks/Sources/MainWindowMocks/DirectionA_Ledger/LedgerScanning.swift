import SwiftUI

/// Ledger — Scanning. Not a spinner on an empty window: the plan's own layout,
/// filling in as the folder is read. Counts stream in monospaced digits, the
/// group lines appear as their first file is found, and the action bar is
/// already where it will be, holding a progress ring until the plan is whole.
public struct LedgerScanningState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    /// 16 + 34 + 19 + 11 + 6 + 4 matched, 5 unsorted, 2 skipped = 97 so far.
    private var partial: [(symbol: String, title: String, folder: String, count: Int)] {
        [
            ("camera.viewfinder", s.screenshotsFolder, s.screenshotsFolder, 16),
            ("photo", s.pick("Images", "Obrazy"), s.pick("Images", "Obrazy"), 34),
            ("doc.richtext", s.pick("PDFs", "Pliki PDF"), "PDFs", 19),
            ("doc.text", s.pick("Documents", "Dokumenty"), s.pick("Documents", "Dokumenty"), 11),
            ("archivebox", s.pick("Archives", "Archiwa"), s.pick("Archives", "Archiwa"), 6),
            ("shippingbox", s.pick("Installers", "Instalatory"), s.pick("Installers", "Instalatory"), 4),
        ]
    }

    public var body: some View {
        MockWindow(title: s.downloads, subtitle: s.stillReading) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        CountSentence(parts: s.scanningParts(97))
                        Spacer()
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(s.reading(s.downloads))
                    }
                    Label(s.readingNote, systemImage: "eye")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                Divider().padding(.horizontal, 20)

                List {
                    ForEach(partial, id: \.title) { group in
                        HStack(spacing: 8) {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.quaternary)
                                .frame(width: 14)
                            Image(systemName: group.symbol)
                                .foregroundStyle(.secondary)
                                .frame(width: 20)
                            Text(group.title)
                                .font(.body.weight(.semibold))
                            Text("\(group.count)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Label(group.folder, systemImage: "arrow.right")
                                .font(.callout)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.top, 6)
                        .listRowSeparator(.hidden)
                    }
                    ForEach(0..<3) { index in
                        HStack(spacing: 8) {
                            Color.clear.frame(width: 14)
                            Image(systemName: "doc")
                                .frame(width: 20)
                            Text(index == 0 ? "Placeholder category" : "Placeholder")
                                .font(.body.weight(.semibold))
                            Spacer()
                            Text("Somewhere")
                        }
                        .redacted(reason: .placeholder)
                        .opacity(1 - Double(index) * 0.3)
                        .padding(.top, 6)
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .tidyBar(edge: .bottom) {
                    LedgerActionBar(moving: 0, isWorking: true, isEnabled: false)
                }
            }
            .padding(.top, 4)
        }
    }
}

extension MockStrings {
    func scanningParts(_ n: Int) -> [CountSentence.Part] {
        switch language {
        case .english: [.number(n), .text(" items found so far")]
        case .polish: [.text("Znaleziono na razie "), .number(n), .text(" elementów")]
        }
    }
}

#Preview("Ledger — Scanning", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerScanningState()
}

#Preview("Ledger — Scanning (dark)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerScanningState()
        .preferredColorScheme(.dark)
}
