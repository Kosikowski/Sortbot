import AppKit
import PurchaseCore
import PurchaseUI
import SwiftUI
import TidyUI

/// Owns the main window.
///
/// An `NSWindowController` rather than a SwiftUI `WindowGroup` because an
/// accessory app has to raise its activation policy *before* the window is
/// shown, and drop back when it closes — lifecycle control that `openWindow`
/// does not offer.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private static var unlockPriceInPictures: String? {
        #if SCREENSHOTS
        UserDefaults.standard.bool(forKey: "ScreenshotUnlockOffer") ? "£3.99" : nil
        #else
        nil
        #endif
    }

    private let onClose: () -> Void

    init(
        viewModel: MainViewModel,
        historyViewModel: HistoryViewModel,
        purchaseStore: PurchaseStore,
        settingsNavigator: SettingsNavigator,
        isSimulatedStore: Bool,
        onClose: @escaping () -> Void
    ) {
        self.onClose = onClose

        let window = FolderDropWindow(
            contentRect: NSRect(origin: .zero, size: MainWindowLayout.default.idealSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.onTargetedChange = { [weak viewModel] isTargeted in
            viewModel?.setDropTargeted(isTargeted)
        }
        window.onDrop = { [weak viewModel] urls in
            Task { await viewModel?.open(urls: urls, origin: .drop) }
        }
        window.acceptsDrops = { [weak viewModel] in
            viewModel?.isBusy == false
        }
        window.onRefused = { mask in
            AppLog.drops.notice("Refused a drag of files allowing only operations \(mask.rawValue, privacy: .public)")
        }
        window.title = "Sortbot"
        #if SCREENSHOTS
        ScreenshotStage.mark(window, isSimulatedStore: isSimulatedStore)
        #else
        // Said where it cannot be missed: a debug build left on a simulated
        // store sells nothing real, and never shows a paywall it should.
        // Always false in a release build.
        if isSimulatedStore {
            window.subtitle = "Simulated store"
        }
        #endif
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        let hostingView = NSHostingView(
            rootView: MainWindowView(
                viewModel: viewModel,
                historyViewModel: historyViewModel,
                onLayoutChosen: { [weak window] layout in
                    window?.makeRoom(for: layout)
                }
            )
            // The unlock is offered from this window, so the store it buys from
            // has to be in its environment.
            .purchaseStore(purchaseStore)
            // A rule in the plan opens in Settings, at the rule.
            .environment(settingsNavigator)
            .environment(\.unlockPriceInPictures, Self.unlockPriceInPictures)
        )
        // The window's minimum is SwiftUI's, with the toolbar's height added,
        // so the content is never squeezed under the toolbar. SwiftUI's
        // intrinsic size is left out: it would override the window's persisted
        // frame every time it opens.
        hostingView.sizingOptions = [.minSize]
        window.contentView = hostingView
        // The toolbar is in place by now, so the room under it can be set.
        window.makeRoom(for: .default)

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used — this controller is created in code")
    }

    /// The order matters: raise the policy first so the app can own a window,
    /// then show it, then activate. `activate(ignoringOtherApps:)` is deprecated
    /// on macOS 14+; `activate()` obeys the system's foreground-handoff rules,
    /// which is why fronting only succeeds for user-initiated actions.
    func show() {
        NSApp.setActivationPolicy(.regular)
        installFrameAutosaveIfNeeded()
        showWindow(nil)
        // A preview opened from the menu bar or a reminder loaded into a window
        // that stayed in the Dock, minimised, and looked as though nothing had
        // happened.
        if window?.isMiniaturized == true {
            window?.deminiaturize(nil)
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        #if SCREENSHOTS
        if let window { ScreenshotStage.placeMainWindow(window) }
        #endif
    }

    /// Centre on the first show, and only then hand the frame to autosave —
    /// setting the autosave name up front lets AppKit overwrite the centred
    /// frame with a saved one before the window is ever seen.
    private func installFrameAutosaveIfNeeded() {
        guard let window, window.frameAutosaveName.isEmpty else { return }
        window.center()
        window.setFrameAutosaveName("SortbotMainWindow")
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

private extension NSWindow {
    /// Grown, never shrunk, until the room under the toolbar is the size the
    /// layout was designed at. The minimum needs no help here: the hosting
    /// view holds the window to it.
    func makeRoom(for layout: MainWindowLayout) {
        let ideal = layout.idealSize
        let room = contentLayoutRect.size
        let extraWidth = max(0, ideal.width - room.width)
        let extraHeight = max(0, ideal.height - room.height)
        guard extraWidth > 0 || extraHeight > 0 else { return }

        // Grown downwards and to the right, the way a window keeps its top-left
        // corner when it is resized from the bottom-right.
        let grown = NSRect(
            x: frame.minX,
            y: frame.minY - extraHeight,
            width: frame.width + extraWidth,
            height: frame.height + extraHeight
        )
        setFrame(grown, display: true, animate: isVisible)
    }
}
