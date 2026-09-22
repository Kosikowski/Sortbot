import SwiftUI

/// Before & After — Done. The receipt is the picture itself: the left is
/// Downloads as it is now — 18 items, every one there on purpose, the moved
/// files' places empty — and the right is the folder that received them,
/// ticked, with the two files that could not move named and explained.
public struct BeforeAfterDoneState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    public var body: some View {
        let tiles = SampleData.nowTiles(SampleData.plan(s))
        // The two files that failed mid-tidy stay, flagged.
        let failed = Set([
            tiles.first { $0.groupID == "installers" }?.id,
            tiles.first { $0.groupID == "archives" && !$0.needsALook }?.id,
        ].compactMap { $0 })
        let remaining = tiles.map { tile in
            failed.contains(tile.id)
                ? NowTile(id: tile.id, kind: tile.kind, groupID: nil, needsALook: true, isCautionSubject: false)
                : tile
        }

        MockWindow(title: s.downloads, subtitle: s.done) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(Theme.mintMark)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.isTidy(s.downloads))
                            .font(.title2.weight(.semibold))
                        Text(s.sortedInto(SampleData.movedCount, 7, seconds: SampleData.seconds))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 20)
                .accessibilityElement(children: .combine)

                BeforeAfterPanes {
                    NowPane(
                        title: s.pick("\(s.downloads) now", "\(s.downloads) teraz"),
                        detail: s.pick("18 items left, each on purpose", "Zostało 18 elementów, każdy celowo"),
                        tiles: remaining,
                        presence: { $0.groupID == nil ? .here : .gone }
                    ) {
                        TileLegend(items: [
                            (.ghost, s.pick("126 moved out", "126 przeniesionych")),
                            (.outlined, s.pick("16 stayed", "16 zostało")),
                            (.dot, s.pick("2 couldn’t move", "2 nie dało się przenieść")),
                        ])
                    }
                } after: {
                    VStack(alignment: .leading, spacing: 8) {
                        PaneHeader(title: s.sorted, detail: s.pick("in \(s.documents) · 126 files in 7 folders", "w folderze \(s.documents) · 126 plików w 7 folderach"))
                        AfterStatusTree(
                            rows: [
                                .init(title: s.screenshotsFolder, status: .done(16)),
                                .init(title: "2026-09", depth: 1, status: .done(7)),
                                .init(title: "2026-08", depth: 1, status: .done(9)),
                                .init(title: s.pick("Images", "Obrazy"), status: .done(47)),
                                .init(title: "PDFs", status: .done(25)),
                                .init(title: s.pick("Documents", "Dokumenty"), status: .done(16)),
                                .init(title: s.pick("Archives", "Archiwa"), status: .done(13)),
                                .init(title: s.pick("Installers", "Instalatory"), status: .done(9)),
                            ],
                            footer: SampleData.receiptFailures(s).map {
                                ("exclamationmark.triangle.fill", $0.name, $0.reason)
                            }
                        )
                    }
                }
            }
            .padding(.top, 8)
            .frame(maxHeight: .infinity, alignment: .top)
            .tidyBar(edge: .bottom) {
                BeforeAfterActionBar {
                    Button {} label: { Label(s.undo, systemImage: "arrow.uturn.backward") }
                        .tidyButtonStyle(.secondary)
                        .keyboardShortcut("z", modifiers: .command)
                    Button(s.showInFinder) {}
                        .tidyButtonStyle(.secondary)
                    Button {} label: { Label(s.newTidy, systemImage: "wand.and.sparkles") }
                        .tidyButtonStyle(.primary)
                }
            }
        }
    }
}

#Preview("Before & After — Done", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterDoneState()
}

#Preview("Before & After — Done (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterDoneState()
        .preferredColorScheme(.dark)
}

#Preview("Before & After — Done (Polish)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterDoneState()
        .polish()
}
