import AppKit
import SwiftUI
import TidyDomain
import TidyUI

/// The resident presence: proof the app is running, and the way back to the
/// window. Deliberately status-plus-one-action; management lives in the window.
///
/// It lists the last three folders the app was given, and any watched folder
/// besides, each with a Preview when there is something to look at. The
/// window is offered whatever is listed: a folder with nothing ready, or one
/// that can no longer be opened, offers no Preview, and while the window is
/// closed the app has no Dock icon — so this is the only way back to it.
struct MenuBarContentView: View {
    @Bindable var viewModel: MenuBarViewModel
    let openMainWindow: () -> Void
    let openFolder: (FolderID) -> Void
    let quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The product name, which is not translated.
            Label {
                Text(verbatim: "Sortbot")
            } icon: {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
            }
                .font(.headline)

            ForEach(viewModel.folders) { folder in
                HStack {
                    // Wrapped rather than cut short: a Polish summary runs
                    // longer than the English one it was laid out for.
                    VStack(alignment: .leading, spacing: 1) {
                        Text(folder.displayName)
                        if let summary = folder.summary {
                            Text(summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("menubar.summary.\(folder.displayName)")
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if folder.offersPreview {
                        Button { openFolder(folder.id) } label: {
                            Label("Preview…", systemImage: "eye")
                        }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .help(Text("Preview “\(folder.displayName)”…"))
                            // Read out of its row, "Preview…" alone does not
                            // say which of the folders listed it opens.
                            .accessibilityLabel(Text("Preview “\(folder.displayName)”…"))
                            .accessibilityIdentifier("menubar.preview.\(folder.displayName)")
                    }
                }
            }

            Divider()

            HStack {
                Button(action: openMainWindow) {
                    Label("Open Sortbot", systemImage: "macwindow")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help("Open Sortbot")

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
        .frame(width: 280)
    }
}
