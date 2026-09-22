import SwiftUI

/// Before & After — Undone. The picture reversed: every tile back in its
/// jumbled place on the left, and on the right the folders the tidy made
/// gone again — drawn as the same faint ghost the empty window shows.
public struct BeforeAfterUndoneState: View {
    public init() {}
    @Environment(\.mockStrings) private var s

    public var body: some View {
        let tiles = SampleData.nowTiles(SampleData.plan(s)).map {
            NowTile(id: $0.id, kind: $0.kind, groupID: $0.groupID ?? "stays", needsALook: false, isCautionSubject: false)
        }
        MockWindow(title: s.downloads, subtitle: s.pick("Undone", "Cofnięte")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.restored(SampleData.movedCount))
                            .font(.title2.weight(.semibold))
                            .monospacedDigit()
                        Text(s.backToHowItWas(s.downloads))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .accessibilityElement(children: .combine)

                BeforeAfterPanes {
                    NowPane(
                        title: s.pick("\(s.downloads) now", "\(s.downloads) teraz"),
                        detail: s.pick("144 items, as they were", "144 elementy, tak jak były"),
                        tiles: tiles
                    ) {
                        EmptyView()
                    }
                } after: {
                    VStack(alignment: .leading, spacing: 10) {
                        PaneHeader(title: s.sorted, detail: s.pick("Removed — it was empty again", "Usunięty — znów był pusty"))
                        GhostTree(note: s.foldersRemoved)
                    }
                }
            }
            .padding(.top, 8)
            .frame(maxHeight: .infinity, alignment: .top)
            .tidyBar(edge: .bottom) {
                BeforeAfterActionBar {
                    Button {} label: { Label(s.redoTidy, systemImage: "arrow.uturn.forward") }
                        .tidyButtonStyle(.secondary)
                    Button {} label: { Label(s.newTidy, systemImage: "wand.and.sparkles") }
                        .tidyButtonStyle(.primary)
                }
            }
        }
    }
}

#Preview("Before & After — Undone", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterUndoneState()
}

#Preview("Before & After — Undone (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterUndoneState()
        .preferredColorScheme(.dark)
}
