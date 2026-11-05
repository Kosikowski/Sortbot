import AppKit
import XCTest

/// Walks the Debug-Screenshots build into every App Store panel and keeps each
/// picture as an attachment named `<scene>__<locale>__<appearance>`.
///
/// Attachments rather than files: the runner is sandboxed and cannot write into
/// the repository. `scripts/screenshots.sh` exports them from the result bundle
/// and composes the panels. Each scene is its own test, so one that breaks says
/// which, and `-only-testing` can re-shoot one.
///
/// The languages and appearances come from `SCREENSHOT_LOCALES` and
/// `SCREENSHOT_APPEARANCES` (passed to xcodebuild as `TEST_RUNNER_…`), so a
/// quick look can be one language in light only.
@MainActor
final class AppStoreScreenshots: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testDrop() throws {
        try shoot("drop") { _ in }
    }

    func testPreviewLedger() throws {
        try shoot("preview-ledger") { app in
            try self.openDownloads(in: app)
            self.waitForSuggestions(in: app)
        }
    }

    func testPreviewBeforeAfter() throws {
        try shoot("preview-before-after", layout: "beforeAfter", size: "1180x740") { app in
            try self.openDownloads(in: app)
            self.waitForSuggestions(in: app)
        }
    }

    func testPreviewWorkbench() throws {
        try shoot("preview-workbench", layout: "workbench", size: "1180x740") { app in
            try self.openDownloads(in: app)
            self.waitForSuggestions(in: app)
        }
    }

    func testReceipt() throws {
        try shoot("receipt") { app in
            try self.openDownloads(in: app)
            try self.tidy(app)
        }
    }

    /// For App Review, not a panel: 1280 x 800 points is 2560 x 1600 pixels, a
    /// size App Store Connect takes for an in-app purchase's review screenshot.
    func testUnlockForReview() throws {
        extraLaunchArguments = ["-ScreenshotUnlockOffer", "YES"]
        defer { extraLaunchArguments = [] }
        try shoot("unlock-review", size: "1280x800") { app in
            try self.openDownloads(in: app)
            try self.tidy(app)
        }
    }

    func testHistory() throws {
        // Smaller, so the sheet is most of the picture.
        try shoot("history", size: "880x620") { app in
            try self.openDownloads(in: app)
            try self.tidy(app)
            let history = app.buttons["toolbar.history"]
            XCTAssertTrue(history.waitForExistence(timeout: 5))
            history.click()
            XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 5))
            self.settle()
        }
    }

    /// The sentence builder, over the example rule for invoices — two
    /// conditions, so the picture shows a rule being narrowed. The examples
    /// head the list, so it is on screen without scrolling.
    func testRuleEditor() throws {
        try shootSettings("rule-editor", tab: 1) { settings, _ in
            let edit = settings.buttons["rules.edit.example.invoices"]
            XCTAssertTrue(edit.waitForExistence(timeout: 5))
            edit.click()
            XCTAssertTrue(settings.sheets.firstMatch.waitForExistence(timeout: 5))
        }
    }

    /// Downloads' own settings, with one rule of the list left out. The demo
    /// Mac gives Downloads every rule — the UI tests start from that — and
    /// then the line along the sheet's top says only that, which is no
    /// picture of a folder with rules of its own. Leaving Old installers out
    /// makes it say how many of the list Downloads uses.
    func testFolderProfile() throws {
        try shootSettings("folder-profile", tab: 2) { settings, _ in
            let rules = settings.buttons["folders.rules.Downloads"]
            XCTAssertTrue(rules.waitForExistence(timeout: 5))
            rules.click()
            let sheet = settings.sheets.firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            self.settle()
            let scroller = sheet.scrollViews.firstMatch

            // The rules are at the bottom of the sheet.
            let oldInstallers = sheet.checkBoxes["folder.rule.example.old-installers"]
            try self.scrollIntoView(oldInstallers, in: sheet)
            XCTAssertEqual(oldInstallers.value as? Int, 1)
            oldInstallers.click()
            let leftOut = NSPredicate { _, _ in (oldInstallers.value as? Int) == 0 }
            self.wait(for: [XCTNSPredicateExpectation(predicate: leftOut, object: nil)], timeout: 5)

            // Back to the top, then past where the files go, to watching and
            // the reminder — which the caption names. Measured against the
            // sheet as it now is: 330 went past watching once the sheet grew
            // to 600 x 480.
            self.scroll(scroller, by: 2_000)
            self.scroll(scroller, by: -180)
        }
    }

    func testMenuBar() throws {
        for run in runs {
            let app = launch(run, layout: "ledger", size: Self.mainSize)
            defer { app.terminate() }
            try assertOnSimulatedStore(app)
            // Under the popover, the preview whose files it counts.
            try openDownloads(in: app)

            // One status item per display; the one on the display with the menu
            // bar is the one XCUIScreen.main captures.
            let menuBarDisplay = CGRect(origin: .zero, size: Self.mainDisplaySize)
            let items = app.descendants(matching: .statusItem).allElementsBoundByIndex
            let item = try XCTUnwrap(items.first { menuBarDisplay.contains($0.frame.origin) })
            // Watching counts the folders after launch; the popover says what
            // is ready only once it has.
            settle(seconds: 2)
            item.click()

            let popover = app.dialogs.firstMatch
            XCTAssertTrue(popover.waitForExistence(timeout: 5))
            settle(seconds: 1.5)
            // The stage has slid the main window under the popover, so the
            // window's rectangle holds both, and the glass shows the app.
            attach(mainWindow(of: app).screenshot().pngRepresentation, named: "menu-bar", run)
            app.typeKey(.escape, modifierFlags: [])
        }
    }

    // MARK: Driving the app

    private func openDownloads(in app: XCUIApplication) throws {
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Downloads'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        chip.click()
        // Scanning shows a progress view; the plan is there when it is gone.
        let deadline = Date().addingTimeInterval(10)
        while app.progressIndicators.count > 0, Date() < deadline {
            settle(seconds: 0.2)
        }
    }

    /// The suggestions arrive after the plan. A run whose language the model
    /// does not speak has none to wait for.
    private func waitForSuggestions(in app: XCUIApplication) {
        settle(seconds: 1.5)
    }

    /// ⌘↩ is Tidy in every layout, and is not a label to be translated.
    private func tidy(_ app: XCUIApplication) throws {
        app.typeKey(.return, modifierFlags: .command)
        settle(seconds: 2)
    }

    private func scroll(_ element: XCUIElement, by deltaY: CGFloat) {
        guard element.waitForExistence(timeout: 5) else { return }
        element.scroll(byDeltaX: 0, deltaY: deltaY)
        settle()
    }

    /// Scrolls `sheet` until `element` sits inside it, clear of the bars along
    /// its top and bottom.
    private func scrollIntoView(_ element: XCUIElement, in sheet: XCUIElement) throws {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(element) is not there")
        let scroller = sheet.scrollViews.firstMatch
        for _ in 0 ..< 40 {
            let visible = sheet.frame.insetBy(dx: 0, dy: 70)
            let frame = element.frame
            if visible.minY <= frame.minY, frame.maxY <= visible.maxY { return }
            scroller.scroll(byDeltaX: 0, deltaY: frame.midY > visible.midY ? -100 : 100)
        }
        XCTFail("\(element) cannot be scrolled into view")
    }

    private func settle(seconds: TimeInterval = 0.8) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: Shooting

    private struct Run {
        let locale: String
        let appearance: String
    }

    private var runs: [Run] {
        let environment = ProcessInfo.processInfo.environment
        // English and light unless asked: that is what the first release
        // ships (scripts/screenshots.sh).
        let locales = environment["SCREENSHOT_LOCALES"]?.split(separator: " ").map(String.init) ?? ["en"]
        let appearances = environment["SCREENSHOT_APPEARANCES"]?.split(separator: " ").map(String.init)
            ?? ["light"]
        return locales.flatMap { locale in appearances.map { Run(locale: locale, appearance: $0) } }
    }

    private static let mainSize = "1100x720"
    private var extraLaunchArguments: [String] = []

    private static var mainDisplaySize: CGSize {
        NSScreen.screens.first?.frame.size ?? .zero
    }

    private func shoot(
        _ scene: String,
        layout: String = "ledger",
        size: String = mainSize,
        _ walk: (XCUIApplication) throws -> Void
    ) throws {
        for run in runs {
            let app = launch(run, layout: layout, size: size)
            defer { app.terminate() }
            try assertOnSimulatedStore(app)
            try walk(app)
            settle()
            attach(mainWindow(of: app).screenshot().pngRepresentation, named: scene, run)
        }
    }

    private func shootSettings(
        _ scene: String,
        tab: Int,
        _ walk: (XCUIElement, Run) throws -> Void
    ) throws {
        for run in runs {
            let app = launch(run, layout: "ledger", size: Self.mainSize)
            defer { app.terminate() }
            try assertOnSimulatedStore(app)

            app.typeKey(",", modifierFlags: .command)
            let settings = app.windows.matching(NSPredicate(
                format: "identifier != 'tidy.main' AND identifier != 'tidy.main.simulated-store' AND identifier != 'tidy.backdrop'"
            )).firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 5))
            let tabs = settings.toolbars.buttons
            XCTAssertTrue(tabs.element(boundBy: tab).waitForExistence(timeout: 5))
            tabs.element(boundBy: tab).click()
            settle()
            try walk(settings, run)
            settle()
            attach(try windowWithSheet(settings), named: scene, run)
        }
    }

    /// The window and any sheet it shows, whole.
    ///
    /// A window's own screenshot is the screen inside the window's frame, and a
    /// sheet taller or wider than its window reaches past that frame — which
    /// cut the rule editor off at its middle. This captures the screen and crops
    /// to the union of the two. `XCUIScreen` answers in pixels and element
    /// frames in points, so the crop is scaled by the display's own width.
    private func windowWithSheet(_ window: XCUIElement) throws -> Data {
        var frame = window.frame
        let sheet = window.sheets.firstMatch
        if sheet.exists {
            frame = frame.union(sheet.frame)
        }
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let screen = try XCTUnwrap(NSBitmapImageRep(data: png)?.cgImage)
        let points = try XCTUnwrap(NSScreen.screens.first?.frame.width)
        let scale = CGFloat(screen.width) / points
        let crop = CGRect(
            x: frame.minX * scale, y: frame.minY * scale,
            width: frame.width * scale, height: frame.height * scale
        ).integral
        let cropped = try XCTUnwrap(screen.cropping(to: crop))
        return try XCTUnwrap(NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:]))
    }

    private func launch(_ run: Run, layout: String, size: String) -> XCUIApplication {
        let app = XCUIApplication()
        let region = run.locale == "pl" ? "pl_PL" : "en_GB"
        // Never -ApplePersistenceIgnoreState: with it SwiftUI opens no window
        // for a scene at all.
        app.launchArguments = [
            "-AppleLanguages", "(\(run.locale))",
            "-AppleLocale", region,
            "-ScreenshotAppearance", run.appearance,
            "-ScreenshotWindowSize", size,
            "-mainWindowLayout", layout
        ] + extraLaunchArguments
        app.launch()
        XCTAssertTrue(mainWindow(of: app).waitForExistence(timeout: 15))
        // A launch from the test runner is not the user's, so the system does
        // not bring the app forward, and an inactive window draws its title
        // and controls in grey.
        app.activate()
        settle()
        return app
    }

    private func mainWindow(of app: XCUIApplication) -> XCUIElement {
        app.windows.matching(NSPredicate(format: "identifier BEGINSWITH 'tidy.main'")).firstMatch
    }

    /// A build that cannot honour the simulated store runs on the real one in
    /// silence, and every picture would be of the wrong thing.
    private func assertOnSimulatedStore(_ app: XCUIApplication) throws {
        XCTAssertEqual(
            mainWindow(of: app).identifier,
            "tidy.main.simulated-store",
            "This run is not on the simulated store, so it is not unlocked"
        )
    }

    private func attach(_ png: Data, named scene: String, _ run: Run) {
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "\(scene)__\(run.locale)__\(run.appearance)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
