import AppKit
import Foundation
import Testing
import TidyUI
@testable import TidyFolder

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

        #expect(window.title == "Tidy Folders")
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
