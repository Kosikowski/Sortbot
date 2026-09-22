import SwiftUI

/// Before & After — Preview. Left, Downloads as it is: 144 tiles, jumbled,
/// the 16 that stay drawn as outlines, the six worth a look dotted, the Xcode
/// project ringed in the caution colour. Right, the Sorted folder it will
/// become, with files under their new names. Images is selected, so its 47
/// files light up in the mess — the question "where is this coming from?"
/// answered without a word.
public struct BeforeAfterPreviewState: View {
    private let selected: String?
    private let expanded: Set<String>
    @Environment(\.mockStrings) private var s

    public init() {
        selected = "images"
        expanded = ["screenshots", "images", "pdfs"]
    }

    init(selected: String?, expanded: Set<String>) {
        self.selected = selected
        self.expanded = expanded
    }

    /// The density case: the 48-file Images folder unfolded in full.
    public static func imagesUnfolded() -> some View {
        BeforeAfterPreviewState(selected: "images", expanded: ["images", "images-all"])
    }

    public var body: some View {
        BeforeAfterPreviewContent(plan: SampleData.plan(s), selected: selected, expanded: expanded)
            .id(s.language)
    }
}

struct BeforeAfterPreviewContent: View {
    @State private var plan: MockPlan
    @State private var selected: String?
    @State private var expanded: Set<String>
    private let tiles: [NowTile]
    @Environment(\.mockStrings) private var s

    init(plan: MockPlan, selected: String?, expanded: Set<String>) {
        _plan = State(initialValue: plan)
        _selected = State(initialValue: selected)
        _expanded = State(initialValue: expanded)
        tiles = SampleData.nowTiles(plan)
    }

    var body: some View {
        MockWindow(title: plan.folderName, subtitle: s.items(plan.totalItems)) {
            BeforeAfterPanes {
                NowPane(
                    title: s.pick("\(plan.folderName) now", "\(plan.folderName) teraz"),
                    detail: s.pick("\(plan.totalItems) loose items, as they are", "\(plan.totalItems) luźne elementy, tak jak leżą"),
                    tiles: tiles,
                    highlightedGroup: selected
                ) {
                    TileLegend(moving: plan.movingCount, staying: plan.stayCount)
                    if let project = plan.projectName {
                        CautionBanner(text: s.holdsProject(project))
                    }
                }
            } after: {
                VStack(alignment: .leading, spacing: 8) {
                    PaneHeader(
                        title: s.pick("After tidying", "Po uporządkowaniu"),
                        detail: s.movingOutTo(plan.destinationFolder ?? plan.folderName, in: plan.destinationParent)
                    ) {
                        Menu {
                            Button(s.changeDestination) {}
                            Button(s.keepInPlace) {}
                            Divider()
                            Button(s.editRules) {}
                        } label: {
                            Label(s.pick("Destination and rules", "Miejsce i reguły"), systemImage: "slider.horizontal.3")
                                .labelStyle(.iconOnly)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.borderless)
                        .fixedSize()
                        .help(s.ruleSources(plan.folderRuleCount, for: plan.folderName))
                    }
                    Text(s.ruleSources(plan.folderRuleCount, for: plan.folderName))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    tree
                }
            }
            .padding(.top, 4)
            .tidyBar(edge: .bottom) {
                BeforeAfterActionBar {
                    Button(s.cancel) {}
                        .tidyButtonStyle(.secondary)
                        .keyboardShortcut(.cancelAction)
                    Button {} label: {
                        Label(s.tidyFiles(plan.movingCount), systemImage: "wand.and.sparkles")
                            .monospacedDigit()
                    }
                    .tidyButtonStyle(.primary)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("\(s.tidyFiles(plan.movingCount)) (⌘↩)")
                }
            }
        }
    }

    private var tree: some View {
        List {
            ForEach($plan.groups) { $group in
                let isOpen = binding(for: group.id)
                AfterFolderRow(
                    title: group.folder,
                    count: group.moving == group.total ? "\(group.total)" : s.ofTotal(group.moving, group.total),
                    isExpanded: isOpen,
                    isSelected: selected == group.id,
                    group: $group
                ) {
                    folderTrailing(group, isOpen: isOpen.wrappedValue)
                }
                .contentShape(.rect)
                .onTapGesture { selected = group.id }
                .listRowSeparator(.hidden)

                if isOpen.wrappedValue {
                    if group.subfolders.isEmpty {
                        let showsAll = expanded.contains("\(group.id)-all")
                        let shown = showsAll ? group.attention + group.ordinary : group.attention
                        ForEach(shown) { file in
                            if let index = group.files.firstIndex(where: { $0.id == file.id }) {
                                AfterFileRow(file: $group.files[index], folder: group.folder)
                                    .listRowSeparator(.hidden)
                            }
                        }
                        if !showsAll, group.ordinary.count > 0 {
                            moreRow(group)
                        }
                    } else {
                        ForEach(group.subfolders, id: \.self) { month in
                            let monthOpen = binding(for: "\(group.id)/\(month)")
                            AfterFolderRow(
                                title: month,
                                count: "\(group.files.filter { $0.subfolder == month }.count)",
                                depth: 1,
                                isExpanded: monthOpen
                            ) {
                                EmptyView()
                            }
                            .listRowSeparator(.hidden)
                            if monthOpen.wrappedValue {
                                ForEach(group.files.filter { $0.subfolder == month }) { file in
                                    if let index = group.files.firstIndex(where: { $0.id == file.id }) {
                                        AfterFileRow(file: $group.files[index], folder: month, depth: 2)
                                            .listRowSeparator(.hidden)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            staysSection
        }
        .listStyle(.plain)
    }

    @ViewBuilder
    private func folderTrailing(_ group: PlanGroup, isOpen: Bool) -> some View {
        if group.renamesDateFirst {
            Text(s.renamedDateFirst)
                .font(.caption)
                .foregroundStyle(.tertiary)
        } else if !isOpen, !group.attention.isEmpty {
            HStack(spacing: 4) {
                Circle().fill(Theme.caution).frame(width: 6, height: 6)
                Text(s.needALook(group.attention.count))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func moreRow(_ group: PlanGroup) -> some View {
        HStack(spacing: 6) {
            Text(s.andMore(group.ordinary.count))
                .foregroundStyle(.secondary)
            Button(s.showAll(group.total)) {
                withAnimation(.snappy(duration: 0.2)) { _ = expanded.insert("\(group.id)-all") }
            }
            .buttonStyle(.borderless)
        }
        .font(.callout)
        .padding(.leading, 66)
        .listRowSeparator(.hidden)
    }

    /// What stays, named: the other half of the tile field's outlines. The
    /// skipped files are listed one by one, each with its reason.
    @ViewBuilder
    private var staysSection: some View {
        Text(s.pick("Stays in \(plan.folderName)", "Zostaje w \(plan.folderName)"))
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 10)
            .listRowSeparator(.hidden)
        staysRow(symbol: "questionmark.folder", title: s.unsorted, count: plan.unsorted.count,
                 detail: plan.unsorted.prefix(3).map(\.name).joined(separator: ", "))
        staysRow(symbol: "square.dashed", title: s.unticked, count: plan.untickedCount,
                 detail: s.pick("wallpaper-KEEP.png and 2 more", "wallpaper-KEEP.png i 2 inne"))
        staysRow(symbol: "minus.circle", title: s.skipped, count: plan.skipped.count, detail: "")
        ForEach(plan.skipped) { item in
            HStack(spacing: 7) {
                FileKindIcon(kind: item.file.kind)
                Text(item.file.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                SkipReasonLabel(reason: item.reason)
                    .lineLimit(1)
            }
            .padding(.leading, 59)
            .listRowSeparator(.hidden)
        }
    }

    private func staysRow(symbol: String, title: String, count: Int, detail: String) -> some View {
        HStack(spacing: 7) {
            Color.clear.frame(width: 12, height: 1)
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(title)
            Text("\(count)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text(detail)
                .font(.callout)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .listRowSeparator(.hidden)
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } }
        )
    }
}

#Preview("Before & After — Preview", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterPreviewState()
}

#Preview("Before & After — Preview (dark)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterPreviewState()
        .preferredColorScheme(.dark)
}

#Preview("Before & After — Preview (Polish)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterPreviewState()
        .polish()
}

#Preview("Before & After — Preview, Images unfolded (density)", traits: .fixedLayout(width: 840, height: 560)) {
    BeforeAfterPreviewState.imagesUnfolded()
}
