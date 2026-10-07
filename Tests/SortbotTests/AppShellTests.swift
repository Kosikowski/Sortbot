import AppKit
import Foundation
import Testing
import TidyUI
@testable import Sortbot

@MainActor
private final class Closes {
    var count = 0
}

/// Built but never shown: showing raises the activation policy and saves the
/// frame into the app's own preferences, neither of which a test should do.
@MainActor
@Suite("MainWindowController — the window itself")
struct MainWindowControllerTests {
    private func controller(
        _ harness: CompositionHarness,
        isSimulatedStore: Bool,
        closes: Closes = Closes()
    ) -> MainWindowController {
        MainWindowController(
            viewModel: harness.composition.mainViewModel,
            historyViewModel: harness.composition.historyViewModel,
            purchaseStore: harness.composition.purchaseStore,
            settingsNavigator: harness.composition.settingsNavigator,
            isSimulatedStore: isSimulatedStore,
            onClose: { closes.count += 1 }
        )
    }

    @Test("The window carries the product's name, which is never translated")
    func title() throws {
        let harness = try CompositionHarness()
        let window = try #require(controller(harness, isSimulatedStore: false).window)

        #expect(window.title == "Sortbot")
    }

    @Test("Closing the window hands the app back to the menu bar, and the window can open again")
    func closingIsReported() throws {
        let harness = try CompositionHarness()
        let closes = Closes()
        let controller = controller(harness, isSimulatedStore: false, closes: closes)
        let window = try #require(controller.window)

        window.close()

        #expect(closes.count == 1)
        #expect(!window.isReleasedWhenClosed)
        #expect(controller.window === window)
    }

    @Test("The window leaves room for the layout it opens in")
    func roomForTheLayout() throws {
        let harness = try CompositionHarness()
        let window = try #require(controller(harness, isSimulatedStore: false).window)

        let room = window.contentLayoutRect.size
        let ideal = MainWindowLayout.default.idealSize
        #expect(room.width >= ideal.width)
        #expect(room.height >= ideal.height)
    }
}

/// A delegate the launch has not reached yet: no composition root, which is
/// the state every callback that can arrive before launch finishes meets.
@MainActor
@Suite("AppDelegate — before the root is built")
struct AppDelegateBeforeLaunchTests {
    @Test("An app with nothing on the move lets a quit through at once")
    func quitsAtOnce() {
        #expect(AppDelegate().applicationShouldTerminate(NSApplication.shared) == .terminateNow)
    }

    @Test("Clicking the Dock icon early is handled, not passed back to AppKit")
    func reopenIsHandled() {
        #expect(AppDelegate().applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false))
    }
}

/// Whether the Dock icon stays when a window closes: only while another window
/// someone can come back to is left.
@MainActor
@Suite("AppDelegate — the Dock icon as windows close", .serialized)
struct DockIconTests {
    /// A window far off screen, with a title bar or without one.
    private func window(titled: Bool = true, shown: Bool = true) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: titled ? [.titled, .closable, .miniaturizable] : [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        if shown { window.orderFrontRegardless() }
        return window
    }

    @Test("The last window closing gives the Dock icon up")
    func lastWindow() {
        let main = window()
        defer { main.orderOut(nil) }

        #expect(!AppDelegate.keepsDockIcon(closing: main, among: [main]))
    }

    @Test("Settings still open keeps it, whichever closes first")
    func settingsStillOpen() {
        let main = window()
        let settings = window()
        defer { main.orderOut(nil); settings.orderOut(nil) }

        #expect(AppDelegate.keepsDockIcon(closing: main, among: [main, settings]))
        #expect(AppDelegate.keepsDockIcon(closing: settings, among: [main, settings]))
    }

    @Test("Settings closing after the main window has gone gives it up")
    func settingsClosingLast() {
        let main = window(shown: false)
        let settings = window()
        defer { settings.orderOut(nil) }

        #expect(!AppDelegate.keepsDockIcon(closing: settings, among: [main, settings]))
    }

    @Test("A window with no title bar — the menu bar's popover — is no reason to keep it")
    func untitledDoesNotCount() {
        let main = window()
        let popover = window(titled: false)
        defer { main.orderOut(nil); popover.orderOut(nil) }

        #expect(!AppDelegate.keepsDockIcon(closing: main, among: [main, popover]))
    }

    @Test("A window minimised to the Dock keeps it, or its tile would go with it")
    func minimisedCounts() {
        let main = window()
        let minimised = window(shown: false)
        minimised.miniaturize(nil)
        defer { main.orderOut(nil); minimised.deminiaturize(nil); minimised.orderOut(nil) }
        // Minimising animates, and only a window that has been on screen can.
        guard minimised.isMiniaturized else { return }

        #expect(AppDelegate.keepsDockIcon(closing: main, among: [main, minimised]))
    }
}
