#if SCREENSHOTS
import AppKit

/// How a screenshot run puts its windows on screen.
///
/// Everything that varies from one picture to the next arrives as a launch
/// argument — the appearance, the main window's size — because a full set is
/// many launches, and rebuilding for each would be absurd. The rest is fixed:
/// windows float, so nothing left open elsewhere can cover them, and are placed
/// from AppKit on the display with the menu bar, which is the one
/// `XCUIScreen.main` captures. A frame the window saved last time would
/// otherwise beat the size asked for, and a second display would put the
/// window outside the capture altogether.
@MainActor
enum ScreenshotStage {
    static let mainWindowIdentifier = "tidy.main"

    private static var observer: (any NSObjectProtocol)?

    static func begin() {
        switch UserDefaults.standard.string(forKey: "ScreenshotAppearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }

        // Settings is a SwiftUI scene, so its window is only met here.
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                // A sheet goes where its window does.
                guard let window = NSApp.keyWindow, window.sheetParent == nil,
                      window.identifier?.rawValue != mainWindowIdentifier else { return }
                if window.styleMask.contains(.titled) {
                    // Settings alone, so what shows at its corners is not the
                    // main window, whose white would survive the corner cut.
                    mainWindow?.orderOut(nil)
                    place(window, size: nil)
                } else {
                    // Key before it has been put under its status item.
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        slideMainWindow(under: window)
                    }
                }
            }
        }
    }

    /// Marks the main window for the tests, which find it by identifier and
    /// read from it whether the run is on the simulated store — said here
    /// rather than in the subtitle, which would be in every picture.
    static func mark(_ window: NSWindow, isSimulatedStore: Bool) {
        window.identifier = NSUserInterfaceItemIdentifier(mainWindowIdentifier)
        window.setAccessibilityIdentifier(
            isSimulatedStore ? "\(mainWindowIdentifier).simulated-store" : mainWindowIdentifier
        )
    }

    static func placeMainWindow(_ window: NSWindow) {
        place(window, size: requestedSize)
    }

    /// `ScreenshotWindowSize` as `1100x720`, in points.
    private static var requestedSize: NSSize? {
        guard let text = UserDefaults.standard.string(forKey: "ScreenshotWindowSize") else { return nil }
        let parts = text.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return NSSize(width: parts[0], height: parts[1])
    }

    /// The menu bar's window is glass, so whatever is behind it is in the
    /// picture — on the Mac taking it, other apps' windows. The main window is
    /// put there instead, hanging from the menu bar with the popover over its
    /// right-hand side, and the capture is the main window's rectangle.
    private static func slideMainWindow(under popover: NSWindow) {
        guard let screen = NSScreen.screens.first, let main = mainWindow else { return }
        let area = screen.visibleFrame
        let size = main.frame.size
        let x = min(max(popover.frame.maxX + 48 - size.width, area.minX), area.maxX - size.width)
        main.setFrame(NSRect(x: x, y: area.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == mainWindowIdentifier }
    }

    private static func place(_ window: NSWindow, size: NSSize?) {
        guard let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let frameSize = size ?? window.frame.size
        let origin = NSPoint(
            x: (area.midX - frameSize.width / 2).rounded(),
            y: (area.midY - frameSize.height / 2).rounded()
        )
        window.level = .floating
        window.setFrame(NSRect(origin: origin, size: frameSize), display: true)
        window.orderFrontRegardless()
    }
}
#endif
