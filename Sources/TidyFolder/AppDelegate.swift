import AppKit
import PurchaseCore
import TidyDomain
import TidyFileSystem
import TidyNotifications
import TidyUI
import UserNotifications

/// `ObservableObject` so the `MenuBarExtra` scene is re-evaluated when the
/// composition root lands.
///
/// The scene body can be asked for before `applicationDidFinishLaunching` has
/// returned, and it reads `menuBarViewModel` — without a signal here, a menu bar
/// first drawn against the placeholder would keep showing an empty one for the
/// rest of the session.
@MainActor
final class AppDelegate:
    NSObject, NSApplicationDelegate, ObservableObject, UNUserNotificationCenterDelegate
{
    @Published private var composition: AppComposition? {
        didSet {
            guard let composition else { return }
            let waiting = compositionWaiters
            compositionWaiters = []
            for waiter in waiting { waiter.resume(returning: composition) }
        }
    }

    /// Callers that asked for the composition root before it existed.
    private var compositionWaiters: [CheckedContinuation<AppComposition, Never>] = []

    private var mainWindowController: MainWindowController?

    /// Folders handed over before the composition root existed.
    ///
    /// A Finder Open With that launches the app delivers its folders before
    /// `applicationDidFinishLaunching`, which is where the root is built.
    private var pendingOpenURLs: [URL] = []

    /// A placeholder until the composition root is built, so the menu bar scene
    /// can be described before the app has finished launching.
    private let placeholderMenuBar = MenuBarViewModel()

    var menuBarViewModel: MenuBarViewModel {
        composition?.menuBarViewModel ?? placeholderMenuBar
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Reading a dataless file materialises it, so a preview of a cloud-synced
        // folder could silently download gigabytes. Off for the whole process;
        // explicit downloads still work.
        DatalessMaterialization.preventImplicitMaterialization()

        do {
            let composition = try AppComposition()
            self.composition = composition
            IntentBridge.shared.register(composition)
        } catch {
            presentFatal(error)
            return
        }

        // A Shortcuts run needs the window brought forward; the intent itself
        // has no reference to the window controller.
        NotificationCenter.default.addObserver(
            forName: .tidyFolderShowMainWindow,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showMainWindow() }
        }

        // Tapping a reminder has to reach the app, so the delegate is installed
        // before any reminder can be delivered — and the Preview button with
        // it, since a category registered later is a category the reminder
        // already on screen was not filed under.
        UNUserNotificationCenter.current().delegate = self
        UserNotificationBackend.registerActions()
        composition?.startWatching()

        // A login launch stays hidden in the menu bar; a launch the user asked
        // for opens the window. A launch that brought folders with it is one
        // the user asked for, though AppKit does not call it a default launch.
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs = []
            showMainWindow()
            composition?.openFolders(urls)
        } else if !isLoginLaunch(notification) {
            showMainWindow()
        }

        Task { await self.reportDamagedSettingsIfAny() }
    }

    /// Says so when this launch found the settings file unreadable.
    ///
    /// Said out loud, because the alternative is a settings window that looks
    /// exactly like a first run to someone who had rules in it yesterday. The
    /// file itself is named, since it was kept rather than overwritten and may
    /// still be readable by hand.
    private func reportDamagedSettingsIfAny() async {
        guard let composition, let file = await composition.damagedSettingsFile() else { return }

        let alert = NSAlert()
        alert.messageText = String(localized: "Tidy Folders couldn\u{2019}t read your settings")
        alert.informativeText = String(
            localized: "Your rules, folders and exclusions have been started fresh. The file that could not be read was kept as \(file.lastPathComponent), in case it can still be recovered by hand. Your files have not been changed."
        )
        alert.alertStyle = .warning
        alert.runModal()
    }

    /// Clicking the Dock or app icon while the app is already running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let composition else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        showMainWindow()
        composition.openFolders(urls)
    }

    func showMainWindow() {
        guard let composition else { return }

        if mainWindowController == nil {
            mainWindowController = MainWindowController(
                viewModel: composition.mainViewModel,
                historyViewModel: composition.historyViewModel,
                purchaseStore: composition.purchaseStore,
                onClose: { [weak self] in self?.mainWindowDidClose() }
            )
        }
        mainWindowController?.show()
    }

    /// A reminder is an offer: tapping it opens the folder's preview, and never
    /// moves anything on its own.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let raw = userInfo[UserNotificationBackend.folderIdentifierKey] as? String,
              let uuid = UUID(uuidString: raw) else { return }

        await MainActor.run { self.openWatchedFolder(FolderID(rawValue: uuid)) }
    }

    /// Show the reminder even when TidyFolder is frontmost; the menu bar is easy
    /// to miss, and the reminder is the whole point of the schedule.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func openWatchedFolder(_ id: FolderID) {
        showMainWindow()
        Task { await composition?.openRecentFolder(id: id) }
    }

    /// Waits for the composition root rather than insisting it is already there.
    ///
    /// `SettingsLink` is live as soon as the menu bar renders, which can be
    /// before launch has finished building the root — and the settings window
    /// already shows a spinner until this returns, which is what a user should
    /// get instead of a crash. A root that never arrives is one the app has
    /// already put an alert up about and is terminating over.
    func makeSettingsViewModel() async -> SettingsViewModel {
        await compositionWhenReady().makeSettingsViewModel()
    }

    /// The store the settings window shows the unlock from, once there is one.
    func purchaseStore() async -> PurchaseStore {
        await compositionWhenReady().purchaseStore
    }

    /// Reads what is owned again when the app comes forward: the wall clock
    /// may have been changed while it was not, and a purchase made on another
    /// Mac may have arrived.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard let composition else { return }
        Task { await composition.purchaseStore.refresh() }
    }

    private func compositionWhenReady() async -> AppComposition {
        if let composition { return composition }
        return await withCheckedContinuation { continuation in
            compositionWaiters.append(continuation)
        }
    }

    /// Holds the quit until what has been moved has been written down.
    ///
    /// Files are moved before the journal records them, so a Quit landing in
    /// that window strands them with nothing saying where they came from. A
    /// preview does not count — nothing is on the move — so an idle app still
    /// quits immediately.
    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard let composition else { return .terminateNow }
        Task {
            // Shown, not left to look like a hang. A tidy of a large folder can
            // take a while, and an accessory app has no Dock tile to spin — so
            // the window comes forward on the "Tidying…" screen it is finishing.
            if await composition.isWorkInFlight { self.showMainWindow() }
            await composition.finishWorkBeforeQuitting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func mainWindowDidClose() {
        // Back to a menu-bar resident with no Dock icon.
        NSApp.setActivationPolicy(.accessory)
    }

    /// A "default launch" is the user opening the app; a login-item launch is not.
    private func isLoginLaunch(_ notification: Notification) -> Bool {
        notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool == false
    }

    /// The launch alert, worded by the same place every other failure is.
    ///
    /// `localizedDescription` was showing "(TidyPersistence.RecordStoreError
    /// error 0.)" here — untranslated, and at the one moment the user has
    /// nothing else to go on.
    private func presentFatal(_ error: any Error) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Tidy Folders can't start")
        alert.informativeText = FailureMessage.text(for: error)
        alert.alertStyle = .critical
        alert.runModal()
        NSApp.terminate(nil)
    }
}
