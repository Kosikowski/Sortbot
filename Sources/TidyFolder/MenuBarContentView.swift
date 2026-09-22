import SwiftUI
import TidyDomain
import TidyUI

/// The resident presence: proof the app is running, and the way back to the
/// window. Deliberately status-plus-one-action; management lives in the window.
struct MenuBarContentView: View {
    @Bindable var viewModel: MenuBarViewModel
    let openMainWindow: () -> Void
    let openFolder: (FolderID) -> Void
    let quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The product name, which is not translated.
            Label {
                Text(verbatim: "Tidy Folders")
            } icon: {
                Image(systemName: "folder")
            }
                .font(.headline)

            if viewModel.isWatching {
                ForEach(viewModel.statuses) { status in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(status.displayName)
                            Text(status.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if status.isReady {
                            Button("Preview…") { openFolder(status.id) }
                                .buttonStyle(.glass)
                        }
                    }
                }
            } else {
                Text("Drop a folder in the window to tidy it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Button("Open Tidy Folders", action: openMainWindow)
                .buttonStyle(.glass)

            HStack {
                SettingsLink {
                    Text("Settings…")
                }
                .buttonStyle(.glass)

                Spacer()

                Button("Quit", action: quit)
                    .buttonStyle(.glass)
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}
