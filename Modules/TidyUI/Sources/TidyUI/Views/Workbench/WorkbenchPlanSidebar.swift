internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// The plan's table of contents: the folder, the review queue, every folder the
/// files will move into with its count, and what stays where it is. Where the
/// files go, and which rules sent them there, is pinned to its foot so it stays
/// in view whatever is selected.
struct WorkbenchPlanSidebar: View {
    @Bindable var viewModel: MainViewModel
    let folderName: String
    let digest: PlanDigest
    let outline: WorkbenchOutline
    @Binding var selection: WorkbenchSelection

    var body: some View {
        // Stacked under the list rather than inset into it: a List on macOS
        // does not scroll its last rows clear of a bottom safe-area inset, so
        // in a short window the footer was drawn over them.
        VStack(spacing: 0) {
            list
            WorkbenchWhereBlock(viewModel: viewModel, folderName: folderName)
        }
    }

    private var list: some View {
        List(selection: listSelection) {
            let items = digest.plan.candidateCount
            WorkbenchFolderHeader(name: folderName, detail: localised("\(items) items"))
                .selectionDisabled()

            WorkbenchSidebarRow(title: localised("Needs a look"), symbol: "hand.raised") {
                if viewModel.isReadingFiles {
                    // The queue can still grow while suggestions are looked
                    // for, and the count beside it should not pass for final.
                    ProgressView()
                        .controlSize(.mini)
                        .help(Text(module: "Looking for anything worth suggesting…"))
                }
                if outline.needsALookCount > 0 {
                    WorkbenchSidebarCount(
                        text: outline.needsALookCount.formatted(),
                        isEmphasised: true
                    )
                }
            }
            .tag(WorkbenchSelection.needsALook)

            if !outline.destinations.isEmpty {
                Section {
                    ForEach(outline.destinations) { destination in
                        WorkbenchSidebarRow(title: destination.title, symbol: destination.symbol) {
                            WorkbenchSidebarCount(text: destination.countText)
                        }
                        .tag(WorkbenchSelection.group(destination.id))
                        .contextMenu {
                            if let group = digest.plan.groups.first(where: { $0.id == destination.id }) {
                                RuleEditMenuItems(group: group, viewModel: viewModel)
                            }
                        }
                    }
                } header: {
                    Text(module: "Will move")
                }
            }

            if outline.unsortedCount > 0 || outline.skippedCount > 0 {
                Section {
                    if outline.unsortedCount > 0 {
                        WorkbenchSidebarRow(
                            title: localised("Unsorted"),
                            symbol: "questionmark.folder"
                        ) {
                            if hasUnsortedSuggestions {
                                // Suggestions for files no rule matched live
                                // here rather than in the queue, so the row
                                // says it has some.
                                Image(systemName: "sparkles")
                                    .foregroundStyle(Theme.mint)
                                    .help(Text(module: "Suggestions"))
                                    .accessibilityLabel(Text(module: "Suggestions"))
                            }
                            WorkbenchSidebarCount(text: outline.unsortedCount.formatted())
                        }
                        .tag(WorkbenchSelection.unsorted)
                    }
                    if outline.skippedCount > 0 {
                        WorkbenchSidebarRow(title: localised("Skipped"), symbol: "minus.circle") {
                            WorkbenchSidebarCount(text: outline.skippedCount.formatted())
                        }
                        .tag(WorkbenchSelection.skipped)
                    }
                } header: {
                    Text(module: "Won’t move")
                }
            }
        }
        .listStyle(.sidebar)
    }

    /// The List wants an optional; the Workbench always has something selected.
    private var listSelection: Binding<WorkbenchSelection?> {
        Binding(
            get: { selection },
            set: { if let chosen = $0 { selection = chosen } }
        )
    }

    private var hasUnsortedSuggestions: Bool {
        digest.plan.unsorted.contains { viewModel.suggestion(forCandidate: $0) != nil }
    }
}

/// Where the files go and which rules sent them there.
struct WorkbenchWhereBlock: View {
    @Bindable var viewModel: MainViewModel
    let folderName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Label {
                // Named, and named differently: filing into another folder is
                // not what "tidy this folder" leads anyone to expect.
                if let elsewhere = viewModel.destinationFolderName {
                    Text(module: "These files will be moved out to “\(elsewhere)”")
                } else {
                    Text(module: "Destination: inside “\(folderName)”")
                }
            } icon: {
                Image(systemName: viewModel.destinationFolderName == nil
                    ? "folder"
                    : "arrow.up.forward.app")
            }
            if let sources = viewModel.ruleSourceSummary {
                RuleSourcesButton(viewModel: viewModel) {
                    Label {
                        Text(sources)
                    } icon: {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
}
