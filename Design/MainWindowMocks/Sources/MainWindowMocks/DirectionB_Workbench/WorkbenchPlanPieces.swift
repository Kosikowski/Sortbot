import SwiftUI

/// What the Workbench sidebar can select.
enum WorkbenchSelection: Hashable {
    case needsALook
    case group(String)
    case unsorted
    case skipped
}

/// The plan's table of contents: the folder, the review queue, every
/// destination with its count, and what stays put.
struct WorkbenchPlanSidebar: View {
    @Binding var plan: MockPlan
    @Binding var selection: WorkbenchSelection?
    @Environment(\.mockStrings) private var s

    var body: some View {
        List(selection: $selection) {
            WorkbenchFolderHeader(name: plan.folderName, detail: s.items(plan.totalItems))
                .selectionDisabled()

            HStack {
                Label(s.needsALook, systemImage: "hand.raised")
                Spacer()
                SidebarCount(text: "\(plan.attentionFiles.count)", emphasised: true)
            }
            .tag(WorkbenchSelection.needsALook)

            Section(s.willMoveSection) {
                ForEach(plan.groups) { group in
                    HStack {
                        Label(group.title, systemImage: group.symbol)
                        Spacer()
                        SidebarCount(text: group.moving == group.total ? "\(group.total)" : s.ofTotal(group.moving, group.total))
                    }
                    .tag(WorkbenchSelection.group(group.id))
                }
            }

            Section(s.wontMoveSection) {
                HStack {
                    Label(s.unsorted, systemImage: "questionmark.folder")
                    Spacer()
                    SidebarCount(text: "\(plan.unsorted.count)")
                }
                .tag(WorkbenchSelection.unsorted)
                HStack {
                    Label(s.skipped, systemImage: "minus.circle")
                    Spacer()
                    SidebarCount(text: "\(plan.skipped.count)")
                }
                .tag(WorkbenchSelection.skipped)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            WorkbenchWhereBlock(plan: plan)
        }
    }
}

/// Where the files go and which rules sent them there, pinned to the foot of
/// the sidebar so it stays in view whatever is selected.
struct WorkbenchWhereBlock: View {
    let plan: MockPlan
    @Environment(\.mockStrings) private var s

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Menu {
                Button(s.changeDestination) {}
                Button(s.keepInPlace) {}
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "arrow.up.forward.app")
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(plan.destinationFolder ?? plan.folderName)
                            .foregroundStyle(.primary)
                        Text(s.pick("in \(plan.destinationParent)", "w folderze \(plan.destinationParent)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .accessibilityLabel(s.movingOutTo(plan.destinationFolder ?? plan.folderName, in: plan.destinationParent))

            Button {} label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(s.ruleSourcesShort(plan.folderRuleCount, for: plan.folderName))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(s.ruleSources(plan.folderRuleCount, for: plan.folderName))
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
}

/// The review queue: the files where the app chose something on the user's
/// behalf, grouped by the kind of choice, each with the control that changes
/// it right there.
struct WorkbenchReviewList: View {
    @Binding var plan: MockPlan
    @Environment(\.mockStrings) private var s
    @Environment(\.locale) private var locale

    var body: some View {
        List {
            if let project = plan.projectName {
                CautionBanner(text: s.holdsProject(project), actionTitle: s.show)
                    .listRowSeparator(.hidden)
                    .padding(.bottom, 4)
            }

            Section {
                ForEach(conflictIndices, id: \.self) { path in
                    conflictRow(group: path.group, file: path.file)
                }
            } header: {
                header(s.nameClashes, count: plan.conflicts.count, symbol: "doc.on.doc")
            }

            Section {
                ForEach(suggestionIndices, id: \.self) { path in
                    suggestionRow(group: path.group, file: path.file)
                }
            } header: {
                header(s.suggestions, count: plan.suggestions.count, symbol: "sparkles", note: s.onDeviceNote)
            }

            Section {
                ForEach(cloudIndices, id: \.self) { path in
                    cloudRow(group: path.group, file: path.file)
                }
            } header: {
                header(s.willDownloadShort, count: plan.cloudFiles.count, symbol: "icloud.and.arrow.down")
            }
        }
        .listStyle(.inset)
    }

    private func header(_ title: String, count: Int, symbol: String, note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
            Text(title)
            Text("\(count)")
                .foregroundStyle(.tertiary)
                .monospacedDigit()
            Spacer()
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.top, 6)
    }

    // MARK: Rows

    private func conflictRow(group gi: Int, file fi: Int) -> some View {
        let group = plan.groups[gi]
        let file = plan.groups[gi].files[fi]
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            FileKindIcon(kind: file.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                Text(file.conflict == .replace
                     ? "\(plan.destinationPath(for: group))/\(file.name) · \(s.replacesExisting)"
                     : "\(plan.destinationPath(for: group))/\(file.newName ?? file.name) · \(s.nameTaken(in: group.folder))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            ConflictMenu(
                choice: Binding(get: { plan.groups[gi].files[fi].conflict ?? .keepBoth },
                                set: { plan.groups[gi].files[fi].conflict = $0 }),
                showsIcon: false
            )
        }
        .padding(.vertical, 3)
    }

    private func suggestionRow(group gi: Int, file fi: Int) -> some View {
        let group = plan.groups[gi]
        let file = plan.groups[gi].files[fi]
        let suggestion = file.suggestion!
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            FileKindIcon(kind: file.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                Text(suggestion.reading)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            SuggestionPicker(current: group.folder, suggested: suggestion.destination)
        }
        .padding(.vertical, 3)
    }

    private func cloudRow(group gi: Int, file fi: Int) -> some View {
        let group = plan.groups[gi]
        let file = plan.groups[gi].files[fi]
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            FileKindIcon(kind: file.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                Text("\(s.willDownloadHelp) · \(plan.destinationPath(for: group))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(file.size.fileSize(locale))
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 3)
    }

    // MARK: Index paths into the plan, so rows can bind to it

    private func paths(_ test: (PlanFile) -> Bool) -> [Pair] {
        plan.groups.indices.flatMap { gi in
            plan.groups[gi].files.indices.filter { test(plan.groups[gi].files[$0]) }.map { Pair(gi, $0) }
        }
    }
    private var conflictIndices: [Pair] { paths { $0.conflict != nil } }
    private var suggestionIndices: [Pair] { paths { $0.suggestion != nil } }
    private var cloudIndices: [Pair] { paths(\.isInCloud) }

    struct Pair: Hashable {
        let group: Int, file: Int
        init(_ group: Int, _ file: Int) { self.group = group; self.file = file }
    }
}

/// A suggestion as a choice between two folders, the rule's and the model's.
/// Nothing is applied until the user picks the second.
struct SuggestionPicker: View {
    let current: String
    let suggested: String
    @State private var choice = 0

    var body: some View {
        Picker(selection: $choice) {
            Text(current).tag(0)
            Label(suggested, systemImage: "sparkles").tag(1)
        } label: {
            EmptyView()
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// One destination folder's files as a Table: tick, name, where it lands
/// when that is not simply the folder, and size.
struct WorkbenchGroupTable: View {
    @Binding var group: PlanGroup
    let plan: MockPlan
    @Environment(\.mockStrings) private var s
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Toggle(sources: $group.files, isOn: \.isSelected) {
                    Text(s.pick("Move \(group.moving) of \(group.total) to \(plan.destinationPath(for: group))",
                                "Przenieś \(group.moving) z \(group.total) do \(plan.destinationPath(for: group))"))
                        .monospacedDigit()
                }
                .tidyCheckbox()
                Spacer()
                if group.renamesDateFirst {
                    Label(s.renamedByMonth, systemImage: "calendar")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            Table($group.files) {
                TableColumn("") { $file in
                    Toggle("", isOn: $file.isSelected)
                        .labelsHidden()
                        .tidyCheckbox()
                        .accessibilityLabel(file.name)
                }
                .width(22)

                TableColumn(s.pick("Name", "Nazwa")) { $file in
                    HStack(spacing: 6) {
                        FileKindIcon(kind: file.kind)
                        Text(file.name)
                            .foregroundStyle(file.isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .width(min: 150, ideal: 240)

                TableColumn(s.pick("Lands as", "Trafi jako")) { $file in
                    landsAs(file)
                }
                .width(min: 110, ideal: 170)

                TableColumn(s.pick("Size", "Rozmiar")) { $file in
                    Text(file.size.fileSize(locale))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .width(min: 56, ideal: 64)
            }
            .tableStyle(.inset)
        }
    }

    @ViewBuilder
    private func landsAs(_ file: PlanFile) -> some View {
        if !file.isSelected {
            Text(s.staysPut).foregroundStyle(.tertiary)
        } else if let choice = file.conflict {
            HStack(spacing: 6) {
                if choice == .keepBoth, let newName = file.newName {
                    Text(newName).lineLimit(1)
                }
                ConflictMenu(choice: .constant(choice), showsIcon: false)
            }
        } else if file.isInCloud {
            CloudBadge()
        } else if let newName = file.newName {
            // The month folder is said once, above the table.
            Text(newName)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(file.subfolder.map { "\($0)/\(newName)" } ?? newName)
        } else if let suggestion = file.suggestion {
            Label(suggestion.reading, systemImage: "sparkles")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            Text("—").foregroundStyle(.quaternary)
        }
    }
}
