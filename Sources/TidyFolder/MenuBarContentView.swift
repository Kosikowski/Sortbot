import AppKit
import SwiftUI
import TidyDomain
import TidyUI

/// The resident presence: proof the app is running, and the way back to the
/// window. Deliberately status-plus-one-action; management lives in the window.
///
/// With folders listed, each one's Preview is the way in. Only an empty list
/// offers to open the window, since it has nothing else to offer.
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
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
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
            }

            Divider()

            HStack {
                if !viewModel.isWatching {
                    Button("Open Tidy Folders", action: openMainWindow)
                        .buttonStyle(.glass)
                }

                Spacer()

                SettingsLink {
                    Label("Settings…", systemImage: "gearshape")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("Settings…")

                Button(action: quit) {
                    Label("Quit", systemImage: "power")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("Quit")
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}
