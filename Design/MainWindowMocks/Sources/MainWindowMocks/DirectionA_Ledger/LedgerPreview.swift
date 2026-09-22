import SwiftUI

/// Ledger — Preview. The plan, on one sheet.
///
/// Groups open folded: each shows the files that need a decision (a name
/// clash, a download, a suggestion, an unticked file), then one line for the
/// rest. So 144 files read as 6 lines plus the 9 that matter, and the 48-file
/// group is one click from being read in full.
public struct LedgerPreviewState: View {
    private let expandedGroups: Set<String>
    @Environment(\.mockStrings) private var s

    public init(expandedGroups: Set<String> = []) {
        self.expandedGroups = expandedGroups
    }

    public var body: some View {
        LedgerPreviewContent(plan: SampleData.plan(s), expanded: expandedGroups)
            .id(s.language)
    }
}

/// Holds the plan as local state so the checkboxes, menus and folds work in
/// the canvas.
struct LedgerPreviewContent: View {
    @State private var plan: MockPlan
    @State private var expanded: Set<String>
    @Environment(\.mockStrings) private var s

    init(plan: MockPlan, expanded: Set<String>) {
        _plan = State(initialValue: plan)
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        MockWindow(title: plan.folderName, subtitle: s.folderSubtitle(plan.totalItems)) {
            VStack(alignment: .leading, spacing: 10) {
                LedgerSummaryHeader(plan: plan)
                    .padding(.horizontal, 20)
                Divider()
                    .padding(.horizontal, 20)
                planList
                    .tidyBar(edge: .bottom) {
                        LedgerActionBar(moving: plan.movingCount, isEnabled: plan.movingCount > 0)
                    }
            }
            .padding(.top, 4)
        }
    }

    private var planList: some View {
        List {
            if let project = plan.projectName {
                CautionBanner(text: s.holdsProject(project), actionTitle: s.show)
                    .listRowSeparator(.hidden)
                    .padding(.vertical, 4)
            }

            ForEach($plan.groups) { $group in
                let isExpanded = Binding(
                    get: { expanded.contains(group.id) },
                    set: { if $0 { expanded.insert(group.id) } else { expanded.remove(group.id) } }
                )
                LedgerGroupHeaderRow(group: $group, isExpanded: isExpanded)
                    .listRowSeparator(.hidden)

                ForEach(visibleFiles(of: group, expanded: isExpanded.wrappedValue)) { file in
                    if let index = group.files.firstIndex(where: { $0.id == file.id }) {
                        LedgerFileRow(file: $group.files[index], group: group)
                            .listRowSeparator(.hidden)
                    }
                }

                let hidden = hiddenFiles(of: group, expanded: isExpanded.wrappedValue)
                if !hidden.isEmpty || isExpanded.wrappedValue {
                    LedgerMoreRow(hidden: hidden, total: group.total, isExpanded: isExpanded)
                        .listRowSeparator(.hidden)
                }
            }

            LedgerUnsortedRows(files: plan.unsorted)
                .listRowSeparator(.hidden)
            LedgerSkippedRows(skipped: plan.skipped)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
    }

    /// Folded: the files worth a look (or, for a renaming rule, one example of
    /// the rename). Unfolded: every file, the ones worth a look first.
    private func visibleFiles(of group: PlanGroup, expanded: Bool) -> [PlanFile] {
        if expanded { return group.attention + group.ordinary }
        if !group.attention.isEmpty { return group.attention }
        if group.renamesDateFirst { return Array(group.files.prefix(1)) }
        return []
    }

    private func hiddenFiles(of group: PlanGroup, expanded: Bool) -> [PlanFile] {
        let shown = Set(visibleFiles(of: group, expanded: expanded).map(\.id))
        return group.files.filter { !shown.contains($0.id) }
    }
}

#Preview("Ledger — Preview", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerPreviewState()
}

#Preview("Ledger — Preview (dark)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerPreviewState()
        .preferredColorScheme(.dark)
}

#Preview("Ledger — Preview (Polish)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerPreviewState()
        .polish()
}

#Preview("Ledger — Preview, Images unfolded (density)", traits: .fixedLayout(width: 640, height: 520)) {
    LedgerPreviewState(expandedGroups: ["images"])
}
