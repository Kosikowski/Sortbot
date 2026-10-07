internal import SwiftUI
internal import TidyApplication
internal import TidyDomain

/// Before a folder is open the sidebar holds the folders already granted, so
/// tidying one again is one click. Used by Drop, Failure and Undone.
struct WorkbenchRecentsSidebar: View {
    @Bindable var viewModel: MainViewModel
    /// The folder the window has just been working on, drawn selected.
    var current: FolderReference?
    /// What to say under the current folder's name.
    var currentStatus: String?

    var body: some View {
        // Selection only marks the current folder. Opening is a click on the
        // row, not a change of selection, so moving through the list with the
        // arrow keys does not start reading every folder it passes.
        List(selection: .constant(currentID)) {
            Section {
                if viewModel.recentFolders.isEmpty {
                    Text(module: "Folders you tidy appear here, so you can open them again in one click.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(viewModel.recentFoldersByName) { folder in
                    row(folder)
                        .tag(folder.id)
                }
            } header: {
                Text(module: "Recent")
            }
        }
        .listStyle(.sidebar)
    }

    private var currentID: FolderID? {
        guard let current else { return nil }
        // By identity, and by place for a folder whose grant was renewed
        // under a new identity since.
        return viewModel.recentFolders.first { $0.id == current.id }?.id
            ?? viewModel.recentFolders.first { $0.path == current.url.path }?.id
    }

    private func row(_ folder: RecentFolder) -> some View {
        Button {
            Task { await viewModel.openRecent(folder) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: folder.hasLostAccess ? "questionmark.folder" : "folder")
                    .foregroundStyle(folder.hasLostAccess ? .tertiary : .secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(folder.displayName)
                        .foregroundStyle(folder.hasLostAccess ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let status = status(of: folder) {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(
            folder.hasLostAccess
                ? Text(module: "Access was lost — open it again to re-grant")
                : Text(verbatim: folder.path)
        )
    }

    private func status(of folder: RecentFolder) -> String? {
        if folder.id == currentID, let currentStatus { return currentStatus }
        return folder.hasLostAccess ? localised("Access lost") : nil
    }
}

/// The drop target, where the plan will be. The whole window takes the drop;
/// this card is only the affordance that says so. A refusal is said inside it,
/// so the way on stays in view.
struct WorkbenchDropCard<Content: View>: View {
    let isTargeted: Bool
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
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
                        style: StrokeStyle(
                            lineWidth: isTargeted ? 2 : 1.25,
                            dash: isTargeted ? [] : [6, 5]
                        )
                    )
            }
            .containerShape(.rect(cornerRadius: 22))
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 16)
            // A fade rather than a spring when motion is reduced.
            .animation(.change(.spring(duration: 0.25), reduceMotion: reduceMotion), value: isTargeted)
    }
}

/// What the drop card says: what the app does, or, while a folder is dragged
/// over, what letting go will do.
struct WorkbenchDropPrompt: View {
    let isTargeted: Bool

    var body: some View {
        VStack(spacing: 14) {
            AppIconDropArt(isTargeted: isTargeted)
            VStack(spacing: 6) {
                if isTargeted {
                    Text(module: "Release to see the plan")
                        .font(.title.weight(.semibold))
                    Text(module: "Nothing moves yet — you’ll review every file first.")
                        .foregroundStyle(.secondary)
                } else {
                    Text(module: "Drop a folder to tidy")
                        .font(.title.weight(.semibold))
                    Text(module: "Files are sorted into neat subfolders.\nNothing moves until you approve it.")
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A refused folder, or anything else that stopped the flow, said where the
/// plan would have been. Never an alert.
struct WorkbenchRefusal: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "xmark.octagon")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .accessibilityElement(children: .combine)
    }
}
