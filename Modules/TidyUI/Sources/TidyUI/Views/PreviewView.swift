internal import SwiftUI
internal import TidyDomain

/// The differentiator: the plan, in full, before anything moves.
struct PreviewView: View {
    @Bindable var viewModel: MainViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            planList
        }
        // safeAreaBar (not an overlay) so the list is inset *and* the scroll edge
        // effect extends under the bar, keeping content legible beneath it.
        .safeAreaBar(edge: .bottom) { actionBar }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let summary = viewModel.summary {
                Text(summary)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            }
            if case let .preview(folder, _, _) = viewModel.state {
                Text("Destination: inside “\(folder.displayName)”")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let sources = viewModel.ruleSourceSummary {
                Text(sources)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var planList: some View {
        List {
            if let plan = viewModel.plan {
                ForEach(plan.groups) { group in
                    Section {
                        ForEach(group.entries) { entry in
                            entryRow(entry)
                        }
                    } header: {
                        groupHeader(group)
                    }
                }

                if !plan.unsorted.isEmpty {
                    Section {
                        ForEach(plan.unsorted) { candidate in
                            Text(candidate.name)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Label(
                            "Unsorted — \(plan.unsorted.count) files won't move",
                            systemImage: "questionmark.folder"
                        )
                    }
                }

                if !plan.skipped.isEmpty {
                    Section("Skipped") {
                        ForEach(plan.skipped) { skipped in
                            HStack {
                                Text(skipped.candidate.name)
                                Spacer()
                                Text(Self.describe(skipped.reason))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
    }

    private func groupHeader(_ group: PlanGroup) -> some View {
        HStack {
            Toggle(
                isOn: Binding(
                    get: { group.entries.allSatisfy(\.isSelected) },
                    set: { viewModel.setSelected($0, groupID: group.ruleID) }
                )
            ) {
                Text(group.title)
                    .font(.body.weight(.medium))
            }
            .toggleStyle(.checkbox)

            Spacer()

            Text("\(group.entries.count) files → \(group.destinationDirectory)/")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func entryRow(_ entry: PlanEntry) -> some View {
        HStack(spacing: 8) {
            Toggle(
                isOn: Binding(
                    get: { entry.isSelected },
                    set: { viewModel.setSelected($0, entryID: entry.id) }
                )
            ) {
                Text(entry.candidate.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .toggleStyle(.checkbox)

            Spacer()

            if entry.conflict != nil {
                conflictMenu(entry)
            }

            if entry.candidate.cloudStatus == .dataless {
                Label("iCloud", systemImage: "icloud.and.arrow.down")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            }

            Text(Self.formatBytes(entry.candidate.byteSize))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func conflictMenu(_ entry: PlanEntry) -> some View {
        Menu {
            Button("Keep Both") { viewModel.setResolution(.keepBoth, entryID: entry.id) }
            Button("Skip") { viewModel.setResolution(.skip, entryID: entry.id) }
            Button("Replace", role: .destructive) {
                viewModel.setResolution(.replace, entryID: entry.id)
            }
        } label: {
            Text(Self.describe(entry.resolution))
                .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var actionBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button("Cancel") { viewModel.startOver() }
                    .buttonStyle(.glass)

                Button {
                    Task { await viewModel.tidy() }
                } label: {
                    Label(viewModel.primaryActionTitle, systemImage: "wand.and.sparkles")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(!viewModel.canTidy)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(8)
        }
    }

    private static func describe(_ reason: SkipReason) -> String {
        switch reason {
        case .excluded: "on the ignore list"
        case .dataless: "not downloaded"
        case .alreadyInPlace: "already in place"
        }
    }

    private static func describe(_ resolution: ConflictResolution) -> String {
        switch resolution {
        case .keepBoth: "keep both"
        case .skip: "skip"
        case .replace: "replace"
        }
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
