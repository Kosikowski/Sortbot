import SwiftUI

/// Before & After — Tidying. The left empties as the right fills: every file
/// that has moved leaves a faint outline where it was, and its folder on the
/// right ticks over. A person can watch the mess become the tree.
public struct BeforeAfterTidyingState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    public var body: some View {
        let tiles = SampleData.nowTiles(SampleData.plan(s))
        // Screenshots and Images have moved, and the first 10 PDFs: 73.
        let movedPDFs = Set(tiles.filter { $0.groupID == "pdfs" }.prefix(10).map(\.id))
        MockWindow(title: s.downloads, subtitle: s.tidying(s.downloads)) {
            BeforeAfterPanes {
                NowPane(
                    title: s.pick("\(s.downloads) now", "\(s.downloads) teraz"),
                    detail: s.pick("71 items still here", "Zostało jeszcze 71 elementów"),
                    tiles: tiles,
                    presence: { tile in
                        tile.groupID == "screenshots" || tile.groupID == "images" || movedPDFs.contains(tile.id) ? .gone : .here
                    }
                ) {
                    Label(s.tidyingNote, systemImage: "list.bullet.clipboard")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } after: {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 6) {
                        CountSentence(parts: s.tidyingParts(73, of: 128), numberFont: .count(.title2), textFont: .body)
                        ProgressView(value: 73, total: 128)
                            .tint(Theme.mint)
                            .accessibilityLabel(s.movedOf(73, 128))
                    }
                    AfterStatusTree(rows: [
                        .init(title: s.screenshotsFolder, status: .done(16)),
                        .init(title: s.pick("Images", "Obrazy"), status: .done(47)),
                        .init(title: "PDFs", status: .moving(10, of: 25)),
                        .init(title: s.pick("Documents", "Dokumenty"), status: .waiting(16)),
                        .init(title: s.pick("Archives", "Archiwa"), status: .waiting(14)),
                        .init(title: s.pick("Installers", "Instalatory"), status: .waiting(10)),
                    ])
                }
            }
            .padding(.top, 4)
            .tidyBar(edge: .bottom) {
                BeforeAfterActionBar {
                    Button {} label: {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(s.pick("Tidying…", "Porządkowanie…"))
                        }
                    }
                    .tidyButtonStyle(.primary)
                    .disabled(true)
                }
            }
        }
    }
}

#Preview("Before & After — Tidying", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterTidyingState()
}

#Preview("Before & After — Tidying (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterTidyingState()
        .preferredColorScheme(.dark)
}
