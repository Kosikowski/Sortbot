import SwiftUI

/// The resident presence: proof the app is running, and the way back to the
/// window. Deliberately status-plus-one-action; management lives in the window.
struct MenuBarContentView: View {
    let openMainWindow: () -> Void
    let quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("TidyFolder", systemImage: "folder")
                .font(.headline)

            Text("Drop a folder in the window to tidy it.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Divider()

            Button("Open TidyFolder", action: openMainWindow)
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
