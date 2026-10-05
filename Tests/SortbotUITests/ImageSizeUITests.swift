import AppKit
import XCTest

/// The Miniatures example, taken up in Settings, reaching a plan: the demo
/// Mac's Downloads holds a 512×512 logo and a 400×400 profile photo, which are
/// smaller than 800×600, beside photos and a banner that are not.
@MainActor
final class ImageSizeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_GB",
            "-ScreenshotAppearance", "light",
            "-ScreenshotWindowSize", "1100x720",
            "-mainWindowLayout", "ledger"
        ]
        app.launch()
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 15))
        app.activate()
    }

    override func tearDown() async throws {
        app.terminate()
    }

    func testTheMiniaturesExampleFilesSmallImagesBySize() throws {
        // Shipped switched off: Downloads' plan has no Miniatures.
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Downloads'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        chip.click()
        XCTAssertTrue(mainWindow.links["Using: every rule"].waitForExistence(timeout: 10))
        XCTAssertFalse(mentions("Miniatures").exists)

        // Taken up in the Rules tab, where it reads as the sentence it is.
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows.matching(NSPredicate(
            format: "identifier != 'tidy.main' AND identifier != 'tidy.main.simulated-store' AND identifier != 'tidy.backdrop'"
        )).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.toolbars.buttons.element(boundBy: 1).click()
        let rule = settings.checkBoxes["rules.rule.example.miniatures"]
        XCTAssertTrue(rule.waitForExistence(timeout: 5))
        try scrollIntoView(rule, in: settings)
        XCTAssertTrue(
            rule.label.contains("Move images narrower than 800 px and shorter than 600 px to Miniatures"),
            rule.label
        )
        XCTAssertEqual(rule.value as? Int, 0)
        rule.click()
        let switchedOn = NSPredicate { _, _ in (rule.value as? Int) == 1 }
        wait(for: [XCTNSPredicateExpectation(predicate: switchedOn, object: nil)], timeout: 5)
        settings.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))

        // Back on Downloads' plan, the small images have a group of their own.
        try previewFromMenuBar("Downloads")
        XCTAssertTrue(mentions("Miniatures").waitForExistence(timeout: 10))
    }

    // MARK: Driving the app

    /// Scrolls `window`'s list until `element` sits inside it, clear of the
    /// bars along its top and bottom.
    private func scrollIntoView(_ element: XCUIElement, in window: XCUIElement) throws {
        let scroller = window.scrollViews.firstMatch
        for _ in 0 ..< 40 {
            let visible = window.frame.insetBy(dx: 0, dy: 90)
            let frame = element.frame
            if visible.minY <= frame.minY, frame.maxY <= visible.maxY { return }
            scroller.scroll(byDeltaX: 0, deltaY: frame.midY > visible.midY ? -100 : 100)
        }
        XCTFail("\(element) cannot be scrolled into view")
    }

    private var mainWindow: XCUIElement {
        app.windows.matching(NSPredicate(format: "identifier BEGINSWITH 'tidy.main'")).firstMatch
    }

    /// A text in the main window that is exactly `text` — a group's heading.
    /// Matched whole rather than searched for: a plan of fifty files is a deep
    /// tree, and a substring search across all of it times out.
    private func mentions(_ text: String) -> XCUIElement {
        mainWindow.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", text, text)).firstMatch
    }

    /// Opens a watched folder's plan from the menu bar's Preview… beside it —
    /// the demo build shows Settings alone, so the window comes back this way.
    private func previewFromMenuBar(_ folder: String) throws {
        let menuBarDisplay = CGRect(origin: .zero, size: NSScreen.screens.first?.frame.size ?? .zero)
        let items = app.descendants(matching: .statusItem).allElementsBoundByIndex
        let item = try XCTUnwrap(items.first { menuBarDisplay.contains($0.frame.origin) })
        item.click()
        let popover = app.dialogs.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 5))
        let name = popover.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", folder, folder)).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let previews = popover.buttons.matching(NSPredicate(format: "label == 'Preview…'")).allElementsBoundByIndex
        let preview = try XCTUnwrap(previews.min { abs($0.frame.midY - name.frame.midY) < abs($1.frame.midY - name.frame.midY) })
        preview.click()
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10))
    }
}
