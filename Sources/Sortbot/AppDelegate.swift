import AppKit
import PurchaseCore
import TidyDomain
import TidyFileSystem
import TidyNotifications
import TidyUI
import UserNotifications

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

    /// Made here and handed to the composition root, so there is only ever one.
    ///
    /// The menu bar scene is described before `applicationDidFinishLaunching`,
    /// which is where the root is built, and it keeps the view model it was
    /// first given. It used to be given a placeholder until the root landed,
    /// and publishing the root did not make the scene read it again: the menu
    /// bar showed no watched folder, and no badge, for the whole session.
    let menuBarViewModel = MenuBarViewModel()

    /// What the Mac tells every app that changes what a watched folder holds
    /// without the folder itself changing: waking from sleep, a disk mounting,
    /// the clock being set.
    private var systemObservers: [any NSObjectProtocol] = []
    /// The catch-up a burst of those asks for, run once the burst is over.
    private var pendingCatchUp: Task<Void, Never>?
    /// The catch-up reading now, past its wait. Only a catch-up still waiting
    /// is called off by a later notification; one already reading finishes,
    /// and the next waits for it. Called off mid-read, a wake's read of every
    /// folder was lost to the mount that followed it, whose own read looks
    /// only at folders that could not be read.
    private var runningCatchUp: Task<Void, Never>?
    /// Whether anything in the burst asked for every folder to be read again,
    /// rather than only those a mounted disk could bring back.
    private var catchUpReadsEverything = false
    /// How long a burst of system changes is let settle: waking brings disks
    /// and the network back one after another, and one look is enough.
    private static let catchUpDelay: Duration = .seconds(2)

    /// Installs the notification delegate and the reminder's button before
    /// launch finishes, as Apple requires.
    ///
    /// A click on a reminder that launches the app is delivered to the delegate
    /// as launch finishes. Installed in `applicationDidFinishLaunching`, after
    /// the composition root was built, the delegate could arrive too late for
    /// it — and since a launch from a notification is not a "default" launch,
    /// the app then stayed hidden in the menu bar with nothing opened. The
    /// delegate waits for the root itself, so nothing here depends on it.
    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        UserNotificationBackend.registerActions()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if SCREENSHOTS
        ScreenshotStage.begin()
        #endif

        // Reading a dataless file materialises it, so a preview of a cloud-synced
        // folder could silently download gigabytes. Off for the whole process;
        // explicit downloads still work.
        DatalessMaterialization.preventImplicitMaterialization()

        do {
            let composition = try AppComposition(
                adapters: .forThisLaunch(),
                menuBarViewModel: menuBarViewModel
            )
            self.composition = composition
            IntentBridge.shared.register(composition)
            AppLog.launch.notice("Bootstrapped")
        } catch {
            presentFatal(error)
            return
        }

        // A Shortcuts run needs the window brought forward; the intent itself
        // has no reference to the window controller.
        NotificationCenter.default.addObserver(
            forName: .sortbotShowMainWindow,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.showMainWindow() }
        }

        // Every window's close, not only the main window's: Settings closed
        // after it, last of all, left the Dock icon behind with nothing to
        // show for it until the app quit.
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated { self?.windowWillClose(window) }
        }

        composition?.startWatching()
        observeSystemChanges()

        // A login launch stays hidden in the menu bar; a launch the user asked
        // for opens the window. A launch that brought folders with it is one
        // the user asked for, though AppKit does not call it a default launch.
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs = []
            showMainWindow()
            composition?.openFolders(urls, origin: .finder)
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
        alert.messageText = String(localized: "Sortbot couldn\u{2019}t read your settings")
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
        composition.openFolders(urls, origin: .finder)
    }

    func showMainWindow() {
        guard let composition else { return }

        if mainWindowController == nil {
            mainWindowController = MainWindowController(
                viewModel: composition.mainViewModel,
                historyViewModel: composition.historyViewModel,
                purchaseStore: composition.purchaseStore,
                settingsNavigator: composition.settingsNavigator,
                isSimulatedStore: composition.storeLaunch.isSimulated,
                onClose: { [weak self] in self?.mainWindowDidClose() }
            )
        }
        mainWindowController?.show()
    }

    /// Looks at every watched folder again when the Mac wakes, a disk mounts,
    /// or the clock or time zone is changed.
    ///
    /// None of those is a change any watch reports. A file that settled while
    /// the lid was closed is ready, and the folders on a disk that has just
    /// mounted have had no watch since it went.
    private func observeSystemChanges() {
        let workspace = NSWorkspace.shared.notificationCenter
        // Whether each asks for every folder to be looked at, or only for the
        // ones a disk coming back could bring back.
        let reasons: [(NotificationCenter, Notification.Name, readsEverything: Bool)] = [
            (workspace, NSWorkspace.didWakeNotification, true),
            (workspace, NSWorkspace.didMountNotification, false),
            (NotificationCenter.default, .NSSystemClockDidChange, true),
            (NotificationCenter.default, .NSSystemTimeZoneDidChange, true)
        ]
        systemObservers = reasons.map { center, name, readsEverything in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.catchUp(readingEverything: readsEverything) }
            }
        }
    }

    /// Queues one catch-up for a burst of system changes.
    private func catchUp(readingEverything: Bool) {
        catchUpReadsEverything = catchUpReadsEverything || readingEverything
        pendingCatchUp?.cancel()
        pendingCatchUp = Task { [weak self] in
            try? await Task.sleep(for: Self.catchUpDelay)
            guard !Task.isCancelled, let self else { return }
            // A read already under way is let finish, not called off.
            await self.runningCatchUp?.value
            guard !Task.isCancelled, let composition = self.composition else { return }
            let everything = self.catchUpReadsEverything
            self.catchUpReadsEverything = false
            // Its own task, so calling off the wait above never reaches it.
            let reading = Task {
                if everything {
                    await composition.systemDidChange()
                } else {
                    await composition.volumeDidMount()
                }
            }
            self.runningCatchUp = reading
            await reading.value
        }
    }

    /// A reminder is an offer: tapping it opens the folder's preview, and never
    /// moves anything on its own.
    ///
    /// Waits for the composition root rather than requiring it: a tap that
    /// launched the app arrives while launch is still building it.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let raw = userInfo[UserNotificationBackend.folderIdentifierKey] as? String,
              let uuid = UUID(uuidString: raw) else { return }

        let composition = await compositionWhenReady()
        await MainActor.run { self.showMainWindow() }
        await composition.openRecentFolder(id: FolderID(rawValue: uuid))
    }

    /// Show the reminder even when Sortbot is frontmost; the menu bar is easy
    /// to miss, and the reminder is the whole point of the schedule.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func openRememberedFolder(_ id: FolderID) {
        showMainWindow()
        Task { await composition?.openRecentFolder(id: id) }
    }

    /// Reads what is owned again when the app comes forward: the wall clock
    /// may have been changed while it was not, and a purchase made on another
    /// Mac may have arrived.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard let composition else { return }
        Task { await composition.purchaseStore.refresh() }
    }

    /// Waits for the composition root rather than insisting it is already there.
    ///
    /// `SettingsLink` is live as soon as the menu bar renders, which can be
    /// before launch has finished building the root — and the settings window
    /// already shows a spinner until this returns, which is what a user should
    /// get instead of a crash. A root that never arrives is one the app has
    /// already put an alert up about and is terminating over.
    func compositionWhenReady() async -> AppComposition {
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
            // the window comes forward on the "Sorting…" screen it is finishing.
            if await composition.isWorkInFlight { self.showMainWindow() }
            await composition.finishWorkBeforeQuitting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func mainWindowDidClose() {
        windowWillClose(mainWindowController?.window)
    }

    /// Back to a menu-bar resident with no Dock icon — once nothing else is
    /// open. Settings left open on its own lost its Dock icon and menu bar
    /// from under it, and could only be found again by hunting for it.
    private func windowWillClose(_ closing: NSWindow?) {
        guard NSApp.activationPolicy() == .regular,
              !Self.keepsDockIcon(closing: closing, among: NSApp.windows)
        else { return }
        NSApp.setActivationPolicy(.accessory)
    }

    /// Whether the app still has a window someone can come back to once
    /// `closing` has gone: one with a title bar, on screen or in the Dock.
    ///
    /// A window without a title bar — the menu bar's popover, a tooltip — is
    /// not one; a minimised one is, and dropping the Dock icon under it would
    /// take its tile away with it.
    static func keepsDockIcon(closing: NSWindow?, among windows: [NSWindow]) -> Bool {
        windows.contains {
            $0 !== closing
                && $0.styleMask.contains(.titled)
                && ($0.isVisible || $0.isMiniaturized)
        }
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
        alert.messageText = String(localized: "Sortbot can't start")
        alert.informativeText = FailureMessage.text(for: error)
        alert.alertStyle = .critical
        alert.runModal()
        NSApp.terminate(nil)
    }
}
