import SwiftUI
import TidyDomain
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
                viewModel: appDelegate.menuBarViewModel,
                openMainWindow: { appDelegate.showMainWindow() },
                openFolder: { appDelegate.openWatchedFolder($0) },
                quit: { NSApplication.shared.terminate(nil) }
            )
        } label: {
            // The badge is the only thing the icon ever says on its own, and
            // only when a folder actually has files ready.
            Image(systemName: appDelegate.menuBarViewModel.hasWorkReady
                ? "folder.badge.plus"
                : "folder")
                .accessibilityLabel(
                    appDelegate.menuBarViewModel.badgeSummary ?? "Tidy Folders"
                )
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsHostView(
                makeViewModel: { await appDelegate.makeSettingsViewModel() },
                purchaseStore: { await appDelegate.purchaseStore() }
            )
        }
    }
}
