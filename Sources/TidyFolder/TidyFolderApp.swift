import SwiftUI
import TidyUI

/// Application entry point.
///
/// No `WindowGroup` is declared — TidyFolder is a menu-bar resident
/// (`LSUIElement`). The only Scene is the `MenuBarExtra`; the main window is
/// presented imperatively by `MainWindowController`, which is what lets the app
/// raise its activation policy, front the window, and drop back to `.accessory`
/// when the window closes.
@main
struct TidyFolderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(
                openMainWindow: { appDelegate.showMainWindow() },
                quit: { NSApplication.shared.terminate(nil) }
            )
        } label: {
            Image(systemName: "folder")
                .accessibilityLabel("TidyFolder")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsHostView(makeViewModel: { await appDelegate.makeSettingsViewModel() })
        }
    }
}
