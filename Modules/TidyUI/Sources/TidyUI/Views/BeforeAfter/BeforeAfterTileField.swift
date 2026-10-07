internal import Observation
internal import SwiftUI
internal import TidyDomain

/// The folder in the After tree whose files are lit up in the Now pane.
///
/// A class of its own rather than state on the window, so a hover re-draws the
/// tiles and the folder rows that read it and nothing else: the pane holding
/// both never reads it, and does not rebuild the plan on every mouse move.
@MainActor
@Observable
final class BeforeAfterSelection {
    var selected: BeforeAfterHighlight?
    var hovered: BeforeAfterHighlight?

    /// What the tiles show: the folder under the pointer, else the one chosen.
    var shown: BeforeAfterHighlight? { hovered ?? selected }

    func toggle(_ highlight: BeforeAfterHighlight) {
        selected = selected == highlight ? nil : highlight
    }
}

/// The folder as it is: one small tile per file on a quiet ground.
///
/// A summary rather than an interface, so VoiceOver hears it as one sentence
/// instead of hundreds of unlabelled squares; every file in it can be reached
/// in the tree beside it. A click on a tile is a shortcut there for the
/// pointer, not the only way.
struct BeforeAfterTileFieldView: View {
    let field: BeforeAfterTileField
    let summary: String
    var selection: BeforeAfterSelection?
    /// Lights up every file that is moving, while the tidy runs.
    var highlightsMoving = false
    /// Files ringed as picked in the tree beside the field.
    var marked: Set<String> = []
    /// Told the file of a tile clicked, when a click finds it in the tree.
    var onReveal: ((String) -> Void)?
    @Environment(\.beforeAfterPaneWidth) private var paneWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let metrics = BeforeAfterTileMetrics(count: field.tiles.count)
        // Adaptive rather than a fixed count, so a scroll bar that takes its
        // width out of the pane costs a column instead of pushing the field
        // wider than the pane.
        let columns = [
            GridItem(
                .adaptive(minimum: metrics.size, maximum: metrics.size),
                spacing: metrics.spacing
            )
        ]
        let highlight = selection?.shown
        let height = metrics.contentHeight(
            for: field.tiles.count,
            in: paneWidth - 2 * BeforeAfterTileMetrics.inset
        )

        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: metrics.spacing) {
                ForEach(field.tiles) { tile in
                    let view = BeforeAfterTileView(
                        tile: tile,
                        isHighlighted: highlightsMoving
                            ? tile.look == .filled
                            : highlight?.covers(tile) == true,
                        isMarked: marked.contains(tile.id),
                        metrics: metrics
                    )
                    if let onReveal, tile.look != .placeholder {
                        view
                            .contentShape(.rect)
                            .onTapGesture { onReveal(tile.id) }
                            .pointerStyle(.link)
                            .help(Text(verbatim: RelativePath.lastComponent(of: tile.id)))
                    } else {
                        view
                    }
                }
            }
            .padding(BeforeAfterTileMetrics.inset)
        }
        .scrollBounceBehavior(.basedOnSize)
        // As tall as the tiles and no taller, so the key sits right under
        // them; a folder too big for the pane scrolls inside it instead.
        .frame(maxHeight: height + 2 * BeforeAfterTileMetrics.inset)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.quaternary.opacity(0.45))
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.change(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }
}

extension EnvironmentValues {
    /// The width of the Now pane, which `BeforeAfterPanes` sets from the
    /// window's, for the tile field to lay its rows out across.
    @Entry var beforeAfterPaneWidth = BeforeAfterTileMetrics.minimumPaneWidth
}

struct BeforeAfterTileView: View {
    let tile: BeforeAfterTile
    let isHighlighted: Bool
    /// Picked in the tree: ringed in the colour the picked row is washed in.
    var isMarked = false
    let metrics: BeforeAfterTileMetrics

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.size * 0.24, style: .continuous)
        ZStack {
            switch tile.look {
            case .placeholder:
                shape.fill(.quaternary.opacity(0.35))
            case .ghost:
                shape.stroke(.quaternary, style: StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
            case .filled:
                shape.fill(
                    isHighlighted
                        ? AnyShapeStyle(Theme.mintMark.opacity(0.78))
                        : AnyShapeStyle(.quaternary)
                )
                glyph
            case .outlined:
                shape.fill(Theme.contentBackground)
                shape.stroke(
                    isHighlighted ? AnyShapeStyle(Theme.mintMark) : AnyShapeStyle(.tertiary),
                    style: StrokeStyle(
                        lineWidth: 1,
                        dash: metrics.showsGlyph ? [2.5, 2] : [1.5, 1.5]
                    )
                )
                glyph
            }
        }
        .overlay {
            // The file a caution is about, ringed so the banner under the
            // field can be matched to it.
            if tile.isCautionSubject, tile.look != .ghost {
                shape.strokeBorder(Theme.caution, lineWidth: metrics.showsGlyph ? 1.5 : 1)
            }
        }
        .frame(width: metrics.size, height: metrics.size)
        .overlay {
            // Outside the tile, so it reads on a filled one, a ringed one and
            // the smallest marks alike.
            if isMarked {
                shape.stroke(Color.accentColor, lineWidth: 1.5)
                    .padding(-2)
            }
        }
        .overlay(alignment: .topTrailing) {
            if tile.isFlagged {
                let dot = metrics.showsGlyph ? 6.0 : 4.0
                Circle()
                    .fill(Theme.caution)
                    .overlay { Circle().stroke(Theme.contentBackground, lineWidth: 1) }
                    .frame(width: dot, height: dot)
                    .offset(x: dot / 3, y: -dot / 3)
            }
        }
    }

    @ViewBuilder
    private var glyph: some View {
        if metrics.showsGlyph, !tile.symbol.isEmpty {
            Image(systemName: tile.symbol)
                .font(.system(size: metrics.size * 0.46, weight: .semibold))
                .foregroundStyle(glyphStyle)
        }
    }

    private var glyphStyle: AnyShapeStyle {
        if tile.isCautionSubject { return AnyShapeStyle(Theme.caution) }
        switch tile.look {
        case .filled: return isHighlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)
        default: return AnyShapeStyle(.tertiary)
        }
    }
}

/// The small key under the tile field. Each swatch is drawn the way its tiles
/// are, so the key reads without colour.
struct BeforeAfterLegend: View {
    enum Swatch {
        case filled
        case outlined
        case ghost
        case flag
    }

    let items: [(swatch: Swatch, text: String)]

    var body: some View {
        FlowLayout(spacing: 14, lineSpacing: 4) {
            ForEach(items.indices, id: \.self) { index in
                HStack(spacing: 5) {
                    swatch(items[index].swatch)
                        .accessibilityHidden(true)
                    Text(items[index].text)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }

    @ViewBuilder
    private func swatch(_ swatch: Swatch) -> some View {
        let shape = RoundedRectangle(cornerRadius: 2.5, style: .continuous)
        switch swatch {
        case .filled:
            shape.fill(.quaternary).frame(width: 10, height: 10)
        case .outlined:
            shape.stroke(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [2.5, 2]))
                .frame(width: 10, height: 10)
        case .ghost:
            shape.stroke(.quaternary, style: StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
                .frame(width: 10, height: 10)
        case .flag:
            Circle().fill(Theme.caution).frame(width: 6, height: 6).frame(width: 10)
        }
    }
}
