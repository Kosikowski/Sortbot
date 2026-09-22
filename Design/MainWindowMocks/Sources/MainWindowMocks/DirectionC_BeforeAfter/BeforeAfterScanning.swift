import SwiftUI

/// Before & After — Scanning. The mess assembles itself tile by tile on the
/// left as files are found, while the folders they will go to appear on the
/// right and count up. Both halves fill at once, so the preview arrives
/// rather than appears.
public struct BeforeAfterScanningState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    public var body: some View {
        let tiles = SampleData.nowTiles(SampleData.plan(s))
        let read = Set(tiles.prefix(97).map(\.id))
        MockWindow(title: s.downloads, subtitle: s.stillReading) {
            BeforeAfterPanes {
                NowPane(
                    title: s.pick("\(s.downloads) now", "\(s.downloads) teraz"),
                    detail: s.foundSoFar(97),
                    tiles: tiles,
                    presence: { read.contains($0.id) ? .here : .unread }
                ) {
                    Label(s.readingNote, systemImage: "eye")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } after: {
                VStack(alignment: .leading, spacing: 8) {
                    PaneHeader(title: s.pick("After tidying", "Po uporządkowaniu"), detail: s.sortingIntoCategories) {
                        ProgressView().controlSize(.small)
                    }
                    AfterStatusTree(rows: [
                        .init(title: s.screenshotsFolder, status: .counting(16)),
                        .init(title: s.pick("Images", "Obrazy"), status: .counting(34)),
                        .init(title: "PDFs", status: .counting(19)),
                        .init(title: s.pick("Documents", "Dokumenty"), status: .counting(11)),
                        .init(title: s.pick("Archives", "Archiwa"), status: .counting(6)),
                        .init(title: s.pick("Installers", "Instalatory"), status: .counting(4)),
                        .init(title: "placeholder", status: .placeholder),
                    ])
                }
            }
            .padding(.top, 4)
            .tidyBar(edge: .bottom) {
                BeforeAfterActionBar {
                    Button(s.cancel) {}
                        .tidyButtonStyle(.secondary)
                    Button {} label: {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(s.tidy)
                        }
                    }
                    .tidyButtonStyle(.primary)
                    .disabled(true)
                }
            }
        }
    }
}

#Preview("Before & After — Scanning", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterScanningState()
}

#Preview("Before & After — Scanning (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterScanningState()
        .preferredColorScheme(.dark)
}
