import SwiftUI

// Direction C — Before & After.
//
// The window shows the folder as it is now beside the folder it will become.
// On the left, "Now": every loose file is one small tile, in the jumbled
// order the folder is actually in — the mess, made visible, and a map of what
// moves and what stays. On the right, "After": the tidy tree, drawn the way
// Finder will show it, with blue folders (the app icon's folder) and files
// under the names they will have. Selecting a folder lights up its files in
// the mess. The tidy is then literally the left emptying into the right.

// MARK: - The "Now" tile field

/// One loose file in the folder as it is now.
struct NowTile: Identifiable, Sendable {
    let id: Int
    let kind: FileKind
    /// The group it moves with; nil if it stays.
    let groupID: String?
    /// A name clash, a download or a suggestion.
    let needsALook: Bool
    /// The file the caution is about.
    let isCautionSubject: Bool
}

enum TilePresence {
    case here
    /// Moved out by a tidy that has run (or is running).
    case gone
    /// Not read yet.
    case unread
}

extension SampleData {
    /// Every file in the plan as a tile, shuffled the way a real Downloads
    /// folder is jumbled — deterministically, so the picture never changes.
    static func nowTiles(_ plan: MockPlan) -> [NowTile] {
        var tiles: [NowTile] = []
        for group in plan.groups {
            for file in group.files {
                tiles.append(NowTile(id: tiles.count, kind: file.kind, groupID: file.moves ? group.id : nil,
                                     needsALook: file.needsALook, isCautionSubject: false))
            }
        }
        for file in plan.unsorted {
            tiles.append(NowTile(id: tiles.count, kind: file.kind, groupID: nil, needsALook: false,
                                 isCautionSubject: file.name == plan.projectName))
        }
        for skipped in plan.skipped {
            tiles.append(NowTile(id: tiles.count, kind: skipped.file.kind, groupID: nil, needsALook: false,
                                 isCautionSubject: false))
        }
        // A fixed linear-congruential shuffle.
        var seed: UInt64 = 0x7F4A_7C15
        for index in stride(from: tiles.count - 1, to: 0, by: -1) {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let other = Int((seed >> 33) % UInt64(index + 1))
            tiles.swapAt(index, other)
        }
        return tiles
    }
}

/// The folder as it is: one tile per loose file. Tiles that move are filled;
/// tiles that stay are outlined; the selected folder's tiles light up.
struct TileField: View {
    let tiles: [NowTile]
    var highlightedGroup: String? = nil
    var presence: (NowTile) -> TilePresence = { _ in .here }
    var tileSize: CGFloat = 18
    var spacing: CGFloat = 4

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: tileSize, maximum: tileSize), spacing: spacing)],
            alignment: .leading,
            spacing: spacing
        ) {
            ForEach(tiles) { tile in
                TileView(
                    tile: tile,
                    isHighlighted: highlightedGroup != nil && tile.groupID == highlightedGroup,
                    presence: presence(tile),
                    size: tileSize
                )
            }
        }
        // One summary for VoiceOver rather than 144 unlabelled squares; the
        // After tree beside it is where each file can be reached.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    private var summary: String {
        let here = tiles.filter { presence($0) == .here }
        let moving = here.filter { $0.groupID != nil }.count
        return "\(here.count) items: \(moving) will move, \(here.count - moving) stay"
    }
}

struct TileView: View {
    let tile: NowTile
    let isHighlighted: Bool
    let presence: TilePresence
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        ZStack {
            switch presence {
            case .unread:
                shape.fill(.quaternary.opacity(0.35))
            case .gone:
                shape.stroke(.quaternary, style: StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
            case .here:
                if tile.groupID == nil {
                    shape.fill(Theme.contentBackground)
                    shape.stroke(tile.isCautionSubject ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(.tertiary),
                                 style: StrokeStyle(lineWidth: tile.isCautionSubject ? 1.5 : 1, dash: tile.isCautionSubject ? [] : [2.5, 2]))
                } else if isHighlighted {
                    shape.fill(Theme.mintMark.opacity(0.78))
                } else {
                    shape.fill(.quaternary)
                }
                Image(systemName: tile.kind.symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(glyphStyle)
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .topTrailing) {
            if presence == .here, tile.needsALook {
                Circle()
                    .fill(Theme.caution)
                    .overlay { Circle().stroke(Theme.contentBackground, lineWidth: 1) }
                    .frame(width: 6, height: 6)
                    .offset(x: 2, y: -2)
            }
        }
    }

    private var glyphStyle: AnyShapeStyle {
        if tile.groupID == nil {
            return tile.isCautionSubject ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(.tertiary)
        }
        return isHighlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)
    }
}

/// The small key under the tile field.
struct TileLegend: View {
    enum Swatch { case filled, outlined, ghost, dot }
    let items: [(Swatch, String)]
    @Environment(\.mockStrings) private var s

    /// The Preview key: what moves, what stays, what is worth a look.
    init(moving: Int, staying: Int) {
        self.items = []
        self.moving = moving
        self.staying = staying
    }

    init(items: [(Swatch, String)]) {
        self.items = items
        self.moving = 0
        self.staying = 0
    }

    private let moving: Int
    private let staying: Int

    var body: some View {
        let shown = items.isEmpty
            ? [(Swatch.filled, s.pick("\(moving) will move", "\(moving) do przeniesienia")),
               (.outlined, s.pick("\(staying) stay", "\(staying) zostaje")),
               (.dot, s.needsALook)]
            : items
        HStack(spacing: 14) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 5) {
                    swatch(item.0)
                    Text(item.1)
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
            shape.stroke(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])).frame(width: 10, height: 10)
        case .ghost:
            shape.stroke(.quaternary, style: StrokeStyle(lineWidth: 0.75, dash: [2, 2])).frame(width: 10, height: 10)
        case .dot:
            Circle().fill(Theme.caution).frame(width: 6, height: 6)
        }
    }
}

// MARK: - Panes

/// The two panes and the arrow between them. The arrow is the whole idea of
/// the app in one glyph, so it sits where the eye crosses from one to the
/// other.
struct BeforeAfterPanes<Now: View, After: View>: View {
    @ViewBuilder var now: Now
    @ViewBuilder var after: After

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            now
                .frame(width: 330)
            Image(systemName: "arrow.right")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 36)
                .padding(.top, 14)
                .accessibilityHidden(true)
            after
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16)
    }
}

/// A pane's heading: a name and one line under it.
struct PaneHeader<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.title3.weight(.semibold))
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(title: String, detail: String) {
        self.title = title
        self.detail = detail
        self.trailing = EmptyView()
    }
}

/// The "Now" pane: the folder's tiles on a quiet desk-coloured ground.
struct NowPane<Footer: View>: View {
    let title: String
    let detail: String
    let tiles: [NowTile]
    var highlightedGroup: String? = nil
    var presence: (NowTile) -> TilePresence = { _ in .here }
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PaneHeader(title: title, detail: detail)
            TileField(tiles: tiles, highlightedGroup: highlightedGroup, presence: presence)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.quaternary.opacity(0.45))
                }
            footer
        }
    }
}

// MARK: - The "After" tree

/// A destination folder as Finder will draw it: the icon's blue folder.
struct BlueFolder: View {
    var size: CGFloat = 16
    var isGhost = false
    var body: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: size))
            .foregroundStyle(isGhost ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Theme.folderBlue))
            .frame(width: size + 6)
            .accessibilityHidden(true)
    }
}

/// A folder line in the After tree: fold, tick, blue folder, name, count.
struct AfterFolderRow<Trailing: View>: View {
    let title: String
    let count: String
    var depth = 0
    var isExpanded: Binding<Bool>? = nil
    var isSelected = false
    /// The group whose files the checkbox ticks; mixed when some are unticked.
    var group: Binding<PlanGroup>? = nil
    @ViewBuilder var trailing: Trailing
    @Environment(\.mockStrings) private var s

    var body: some View {
        HStack(spacing: 7) {
            if let isExpanded {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { isExpanded.wrappedValue.toggle() }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                        .frame(width: 12, height: 18)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded.wrappedValue ? s.hideFiles(in: title) : s.showFiles(in: title))
            } else {
                Color.clear.frame(width: 12, height: 1)
            }
            if let group {
                Toggle(sources: group.files, isOn: \.isSelected) { Text(title) }
                    .labelsHidden()
                    .tidyCheckbox()
            }
            BlueFolder()
            Text(title)
                .fontWeight(depth == 0 ? .semibold : .regular)
                .lineLimit(1)
            Text(count)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 6)
            trailing
        }
        .padding(.leading, CGFloat(depth) * 20)
        .padding(.vertical, 1)
        .listRowBackground(
            isSelected
                ? RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.mintWash).padding(.horizontal, 6)
                : nil
        )
    }
}

/// A file in the After tree, under the name it will have.
struct AfterFileRow: View {
    @Binding var file: PlanFile
    let folder: String
    var depth = 1
    @Environment(\.mockStrings) private var s
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Toggle("", isOn: $file.isSelected)
                    .labelsHidden()
                    .tidyCheckbox()
                    .accessibilityLabel(file.name)
                FileKindIcon(kind: file.kind)
                Text(resultName)
                    .foregroundStyle(file.isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                if file.conflict != nil {
                    ConflictMenu(choice: Binding(get: { file.conflict ?? .keepBoth }, set: { file.conflict = $0 }), showsIcon: false)
                }
                if file.isInCloud {
                    CloudBadge()
                }
                if !file.isSelected {
                    Text(s.staysPut)
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
            }
            if let was = wasLine {
                Text(was)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 47)
            }
            if let suggestion = file.suggestion {
                SuggestionLine(suggestion: suggestion, compact: true)
                    .padding(.leading, 47)
            }
        }
        .padding(.leading, 19 + CGFloat(depth) * 20)
        .contextMenu {
            Button(s.neverMoveThis) {}
            Button(s.showInFinder) {}
        }
    }

    /// What Finder will show once the tidy has run.
    private var resultName: String {
        guard file.moves else { return file.name }
        if file.conflict == .keepBoth, let newName = file.newName { return newName }
        return file.newName ?? file.name
    }

    private var wasLine: String? {
        guard file.moves else { return nil }
        if file.conflict == .keepBoth { return s.pick("\(file.name) — name taken in \(folder)", "\(file.name) — nazwa zajęta w \(folder)") }
        if file.conflict == .replace { return s.replacesExisting }
        if file.newName != nil { return s.pick("was \(file.name)", "wcześniej \(file.name)") }
        return nil
    }
}

/// A folder the tidy would make, drawn faint: the promise before a folder is
/// chosen, or the memory after an undo.
struct GhostTree: View {
    var note: String
    var dimmed = true
    /// Stretch to the height offered, to sit level with a neighbouring pane.
    var fills = false
    @Environment(\.mockStrings) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 8) {
                    BlueFolder(size: 16, isGhost: dimmed)
                    Text(name)
                        .foregroundStyle(dimmed ? .tertiary : .secondary)
                }
                .padding(.leading, index == 1 || index == 2 ? 24 : 0)
            }
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
    }

    private var names: [String] {
        [s.screenshotsFolder, "2026-09", "2026-08", s.pick("Images", "Obrazy"), "PDFs",
         s.pick("Documents", "Dokumenty"), s.pick("Archives", "Archiwa")]
    }
}

/// Cancel beside the one primary action, floating over the bottom edge.
struct BeforeAfterActionBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) { content }
                .controlSize(.large)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.bottom, 14)
        .padding(.top, 4)
    }
}
