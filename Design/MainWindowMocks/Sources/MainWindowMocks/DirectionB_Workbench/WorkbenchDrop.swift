import SwiftUI

/// Workbench — Drop. Before a folder is open, the sidebar holds the folders
/// already granted, each with what it is waiting for, so "tidy Downloads
/// again" is one click. The detail is the drop target; the button that
/// opens a folder sits where every state's forward action sits, bottom right.
public struct WorkbenchDropState: View {
    public init() {}
    public var body: some View {
        WorkbenchDropView(isTargeted: false)
    }
}

/// Shared by Drop, Drop-targeted and Failure.
struct WorkbenchDropView: View {
    let isTargeted: Bool
    var failure: RefusedFolderCard? = nil
    @Environment(\.mockStrings) private var s

    var body: some View {
        WorkbenchWindow(title: s.appName) {
            WorkbenchRecentsSidebar()
        } detail: {
            card
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
        } bar: {
            WorkbenchActionBar {
                Label(s.privacyLine, systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } actions: {
                Button(failure == nil ? s.chooseFolder : s.chooseAnotherFolder) {}
                    .tidyButtonStyle(.primary)
            }
        }
    }

    private var card: some View {
        VStack(spacing: 14) {
            if let failure {
                failure
            } else {
                DropStillLife(isTargeted: isTargeted)
                VStack(spacing: 6) {
                    Text(isTargeted ? s.dropReleaseTitle : s.dropTitle)
                        .font(.title.weight(.semibold))
                    Text(isTargeted ? s.dropReleaseSubtitle : s.dropSubtitle)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ConcentricRectangle(corners: .concentric(minimum: .fixed(14)))
                .fill(isTargeted ? AnyShapeStyle(Theme.mintWash) : AnyShapeStyle(.clear))
        }
        .overlay {
            ConcentricRectangle(corners: .concentric(minimum: .fixed(14)))
                .stroke(
                    isTargeted ? AnyShapeStyle(Theme.mintMark) : AnyShapeStyle(.tertiary),
                    style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.25, dash: isTargeted ? [] : [6, 5])
                )
        }
        .containerShape(.rect(cornerRadius: 22))
    }
}

/// The granted folders, each saying what it is waiting for.
struct WorkbenchRecentsSidebar: View {
    var selected: String? = nil
    var selectedStatus: String? = nil
    @State private var selection: String?
    @Environment(\.mockStrings) private var s

    init(selected: String? = nil, selectedStatus: String? = nil) {
        self.selected = selected
        self.selectedStatus = selectedStatus
        _selection = State(initialValue: selected)
    }

    var body: some View {
        List(selection: $selection) {
            Section(s.recent) {
                ForEach(SampleData.recents(s)) { folder in
                    HStack(spacing: 8) {
                        Image(systemName: folder.symbol)
                            .foregroundStyle(folder.hasLostAccess ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.name)
                                .foregroundStyle(folder.hasLostAccess ? .secondary : .primary)
                            if let status = folder.name == selected ? selectedStatus ?? folder.status : folder.status {
                                Text(status)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if folder.isWatched {
                            Image(systemName: "eye")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .help(s.watching)
                                .accessibilityLabel(s.watching)
                        }
                    }
                    .padding(.vertical, 2)
                    .tag(folder.name)
                    .contextMenu {
                        Button(s.tidyAgain) {}
                        Button(s.showInFinder) {}
                        Divider()
                        Button(s.pick("Forget", "Zapomnij"), role: .destructive) {}
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

#Preview("Workbench — Drop", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchDropState()
}

#Preview("Workbench — Drop (dark)", traits: .fixedLayout(width: 820, height: 560)) {
    WorkbenchDropState()
        .preferredColorScheme(.dark)
}
