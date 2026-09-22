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
    private let onClose: () -> Void

    init(
        viewModel: MainViewModel,
        historyViewModel: HistoryViewModel,
        purchaseStore: PurchaseStore,
        isSimulatedStore: Bool,
        onClose: @escaping () -> Void
    ) {
        self.onClose = onClose

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Tidy Folders"
        // Said where it cannot be missed: a debug build left on a simulated
        // store sells nothing real, and never shows a paywall it should.
        // Always false in a release build.
        if isSimulatedStore {
            window.subtitle = "Simulated store"
        }
        window.titlebarAppearsTransparent = false
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 460)
        let hostingView = NSHostingView(
            rootView: MainWindowView(
                viewModel: viewModel,
                historyViewModel: historyViewModel,
                onLayoutChange: { [weak window] layout, isUserChoice in
                    window?.makeRoom(for: layout, growingToIdeal: isUserChoice)
                }
            )
            // The unlock is offered from this window, so the store it buys from
            // has to be in its environment.
            .purchaseStore(purchaseStore)
        )
        // Stop SwiftUI's intrinsic content size from overriding the window's
        // persisted frame every time it opens.
        hostingView.sizingOptions = []
        window.contentView = hostingView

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
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Centre on the first show, and only then hand the frame to autosave —
    /// setting the autosave name up front lets AppKit overwrite the centred
    /// frame with a saved one before the window is ever seen.
    private func installFrameAutosaveIfNeeded() {
        guard let window, window.frameAutosaveName.isEmpty else { return }
        window.center()
        window.setFrameAutosaveName("TidyFolderMainWindow")
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

private extension NSWindow {
    /// Never smaller than the layout works at. Grown to the size it was
    /// designed at only when the user has just picked it: on opening, a window
    /// the user made smaller on purpose is left as they made it.
    func makeRoom(for layout: MainWindowLayout, growingToIdeal: Bool) {
        let minimum = layout.minimumSize
        contentMinSize = minimum
        let target = growingToIdeal ? layout.idealSize : minimum
        let content = contentRect(forFrameRect: frame)
        guard content.width < target.width || content.height < target.height else { return }

        let width = max(content.width, target.width)
        let height = max(content.height, target.height)
        // Grown downwards and to the right, the way a window keeps its top-left
        // corner when it is resized from the bottom-right.
        let grown = NSRect(x: content.minX, y: content.maxY - height, width: width, height: height)
        setFrame(frameRect(forContentRect: grown), display: true, animate: isVisible)
    }
}
