import SwiftUI

/// Workbench — Preview. Opens on "Needs a look": the six files where the app
/// chose something for the user (two name clashes, two suggestions, two
/// downloads), each with the control that changes the choice beside it.
/// Everything else is one click away in the sidebar, as a Table that stays
/// readable at 48 files or 1,400.
public struct WorkbenchPreviewState: View {
    private let initialSelection: WorkbenchSelection
    @Environment(\.mockStrings) private var s

    public init() { initialSelection = .needsALook }
    init(selection: WorkbenchSelection) { initialSelection = selection }

    /// The density case: the 48-file Images folder selected.
    public static func imagesSelected() -> some View {
        WorkbenchPreviewState(selection: .group("images"))
    }

    /// The dated, renaming rule selected.
    public static func screenshotsSelected() -> some View {
        WorkbenchPreviewState(selection: .group("screenshots"))
    }

    public var body: some View {
        WorkbenchPreviewContent(plan: SampleData.plan(s), selection: initialSelection)
            .id(s.language)
    }
}

struct WorkbenchPreviewContent: View {
    @State private var plan: MockPlan
    @State private var selection: WorkbenchSelection?
    @Environment(\.mockStrings) private var s

    init(plan: MockPlan, selection: WorkbenchSelection) {
        _plan = State(initialValue: plan)
        _selection = State(initialValue: selection)
    }

    var body: some View {
        WorkbenchWindow(title: title, subtitle: subtitle) {
            WorkbenchPlanSidebar(plan: $plan, selection: $selection)
        } detail: {
            detail
        } bar: {
            WorkbenchActionBar {
                Text(s.summarySentence(moving: plan.movingCount, total: plan.totalItems, folders: plan.folderCount))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)
            } actions: {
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

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case let .group(id):
            if let index = plan.groups.firstIndex(where: { $0.id == id }) {
                WorkbenchGroupTable(group: $plan.groups[index], plan: plan)
            }
        case .unsorted:
            WorkbenchStaysList(files: plan.unsorted.map { ($0, nil) }, note: s.unsortedNote)
        case .skipped:
            WorkbenchStaysList(files: plan.skipped.map { ($0.file, $0.reason) }, note: s.skippedNote)
        case .needsALook, nil:
            WorkbenchReviewList(plan: $plan)
        }
    }

    private var title: String {
        switch selection {
        case let .group(id): plan.groups.first { $0.id == id }?.title ?? ""
        case .unsorted: s.unsorted
        case .skipped: s.skippedLong
        case .needsALook, nil: s.needsALook
        }
    }

    private var subtitle: String {
        switch selection {
        case let .group(id):
            if let group = plan.groups.first(where: { $0.id == id }) {
                return "\(plan.folderName) → \(plan.destinationPath(for: group))"
            }
            return plan.folderName
        case .unsorted, .skipped: return "\(plan.folderName) · \(s.staysPut)"
        case .needsALook, nil:
            return s.pick("\(plan.folderName) · where Tidy Folders chose for you",
                          "\(plan.folderName) · tu Tidy Folders wybrał za Ciebie")
        }
    }
}

/// Unsorted or skipped: files that stay, and why.
struct WorkbenchStaysList: View {
    let files: [(PlanFile, SkipReason?)]
    let note: String
    @Environment(\.locale) private var locale

    var body: some View {
        List {
            Text(note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .listRowSeparator(.hidden)
            ForEach(files, id: \.0.id) { file, reason in
                HStack(spacing: 8) {
                    FileKindIcon(kind: file.kind)
                    Text(file.name)
                    Spacer()
                    if let reason {
                        SkipReasonLabel(reason: reason)
                    } else {
                        Text(file.size.fileSize(locale))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
        .listStyle(.inset)
    }
}

#Preview("Workbench — Preview", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchPreviewState()
}

#Preview("Workbench — Preview (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchPreviewState()
        .preferredColorScheme(.dark)
}

#Preview("Workbench — Preview (Polish)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchPreviewState()
        .polish()
}

#Preview("Workbench — Preview, Images (density)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchPreviewState.imagesSelected()
}

#Preview("Workbench — Preview, Screenshots (renames)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchPreviewState.screenshotsSelected()
}
