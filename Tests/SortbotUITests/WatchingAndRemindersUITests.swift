import AppKit
import XCTest

/// Drives the real app — the Debug-Screenshots build, on the invented Mac of
/// `DemoMac` — through watching, reminders and forgetting a folder.
///
/// What is pinned is what each promises a person:
/// - "Leave new files alone for…" means a file that arrived inside the grace
///   period is not moved — the preview leaves it where it is, and says so —
///   and the menu bar counts it as still settling rather than ready;
/// - a reminder reads back as the sentence it is, and survives being switched
///   off and on;
/// - forgetting a folder does not take away the undo of its tidies.
///
/// The demo watches Downloads with an hour's grace, and Desktop with an hour
/// too — on whose Desktop three screenshots arrived within the last hour.
/// Downloads has a reminder every Friday at 17:00.
@MainActor
final class WatchingAndRemindersUITests: XCTestCase {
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

    // MARK: The menu bar

    func testTheMenuBarSaysWhatIsSettlingAndWhatIsReady() throws {
        let popover = try openMenuBar()

        let desktop = popover.staticTexts["menubar.summary.Desktop"]
        XCTAssertTrue(desktop.waitForExistence(timeout: 10))
        XCTAssertTrue(words(of: desktop).contains("3 still settling"), words(of: desktop))

        let downloads = popover.staticTexts["menubar.summary.Downloads"]
        XCTAssertTrue(downloads.waitForExistence(timeout: 10))
        XCTAssertTrue(words(of: downloads).contains("ready"), words(of: downloads))
        XCTAssertFalse(words(of: downloads).contains("settling"), words(of: downloads))
        app.typeKey(.escape, modifierFlags: [])
    }

    // MARK: The preview

    /// The heart of it: the menu bar counted three files as still settling,
    /// and the plan it opens leaves exactly those three alone.
    func testAWatchedFoldersPreviewLeavesSettlingFilesWhereTheyAre() throws {
        try previewFromMenuBar("Desktop")

        // A skipped row reads as one element — the file, then why it stays —
        // which is what VoiceOver says, and what is asked of it here.
        let skipped = mainWindow.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'ledger.skipped.'")
        )
        try scrollUntil(skipped.count >= 3, in: mainWindow)
        let settling = skipped.allElementsBoundByIndex.filter { words(of: $0).contains("Still settling") }
        XCTAssertEqual(settling.count, 3, skipped.allElementsBoundByIndex.map { self.words(of: $0) }.joined(separator: " | "))
        for row in settling {
            XCTAssertTrue(row.identifier.hasPrefix("ledger.skipped.Screenshot"), row.identifier)
        }
    }

    // MARK: Settings › Folders

    func testTheGracePeriodIsOfferedOnlyWhileTheFolderIsWatched() throws {
        let settings = try openSettings(tab: 2)
        let desktop = try openFolder("Desktop", in: settings)

        let watching = try reveal(desktop.switches["folder.watching"], in: desktop)
        XCTAssertEqual(watching.value as? Int, 1)
        let grace = desktop.popUpButtons["folder.gracePeriod"]
        XCTAssertTrue(grace.waitForExistence(timeout: 5))
        XCTAssertEqual(grace.value as? String, "1 hour")

        try toggle(watching)
        XCTAssertTrue(grace.waitForNonExistence(timeout: 5))

        try toggle(watching)
        XCTAssertTrue(grace.waitForExistence(timeout: 5))
        XCTAssertEqual(grace.value as? String, "1 hour")
        try close(desktop)
    }

    func testAReminderReadsBackAsASentenceAndSurvivesBeingSwitchedOffAndOn() throws {
        let settings = try openSettings(tab: 2)
        let downloads = try openFolder("Downloads", in: settings)

        let reminder = try reveal(downloads.switches["folder.reminder"], in: downloads)
        let summary = downloads.staticTexts["folder.reminder.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(words(of: summary), "Every Friday at 17:00")

        try toggle(reminder)
        XCTAssertTrue(wait(for: summary, toRead: "No reminder set"))

        try toggle(reminder)
        XCTAssertTrue(wait(for: summary, toRead: "Every Friday at 17:00"))
        try close(downloads)
    }

    // MARK: Forgetting a folder

    /// The trap this closes: History offered Undo for a forgotten folder's
    /// tidy, and the undo refused because the app no longer held the folder —
    /// advising the user to open it again, which could never have helped.
    func testAForgottenFoldersTidyCanStillBeUndone() throws {
        let settings = try openSettings(tab: 2)
        let forget = settings.buttons["folders.forget.Project Dump"]
        XCTAssertTrue(forget.waitForExistence(timeout: 5))
        forget.click()
        // Forgetting a folder asks first, naming what goes with it.
        let confirm = settings.buttons["Forget Folder"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        XCTAssertTrue(settings.buttons["folders.rules.Project Dump"].waitForNonExistence(timeout: 5))
        settings.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))

        try previewFromMenuBar("Downloads")
        let history = mainWindow.buttons["toolbar.history"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        history.click()
        let sheet = mainWindow.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))

        let undo = sheet.buttons["history.undo.Project Dump"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.click()

        // The undo went to the files — the demo's are long gone, so nothing
        // comes back — rather than being refused because the folder is out
        // of reach: the grant was kept for exactly this.
        let outcome = sheet.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Restored' OR label BEGINSWITH 'Nothing could be restored'")
        ).firstMatch
        XCTAssertTrue(outcome.waitForExistence(timeout: 10), "the undo said nothing about the files")
        let refusal = sheet.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'access to that folder'")
        ).firstMatch
        XCTAssertFalse(refusal.exists, refusal.label)

        // Files gone from where the tidy put them will be gone next time
        // too: the tidy stops offering an undo that can only say so again,
        // and is not called undone, since nothing came back.
        XCTAssertTrue(undo.waitForNonExistence(timeout: 10), "Undo is still offered for files that are gone")
        let settled = sheet.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'Nothing more to put back' OR value == 'Nothing more to put back'")
        ).firstMatch
        XCTAssertTrue(settled.waitForExistence(timeout: 5))
    }

    // MARK: Driving the app

    private var mainWindow: XCUIElement {
        app.windows.matching(NSPredicate(format: "identifier BEGINSWITH 'tidy.main'")).firstMatch
    }

    private func openSettings(tab: Int) throws -> XCUIElement {
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows.matching(NSPredicate(
            format: "identifier != 'tidy.main' AND identifier != 'tidy.main.simulated-store' AND identifier != 'tidy.backdrop'"
        )).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let tabs = settings.toolbars.buttons
        XCTAssertTrue(tabs.element(boundBy: tab).waitForExistence(timeout: 5))
        tabs.element(boundBy: tab).click()
        return settings
    }

    /// Opens one folder's settings from the Folders tab, and returns the sheet.
    private func openFolder(_ name: String, in settings: XCUIElement) throws -> XCUIElement {
        let rules = settings.buttons["folders.rules.\(name)"]
        XCTAssertTrue(rules.waitForExistence(timeout: 5), "no Rules… for \(name)")
        rules.click()
        let sheet = settings.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        return sheet
    }

    private func close(_ sheet: XCUIElement) throws {
        sheet.buttons["Done"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
    }

    /// The menu bar's window, opened from the status item on the display with
    /// the menu bar.
    private func openMenuBar() throws -> XCUIElement {
        let menuBarDisplay = CGRect(origin: .zero, size: NSScreen.screens.first?.frame.size ?? .zero)
        let items = app.descendants(matching: .statusItem).allElementsBoundByIndex
        let item = try XCTUnwrap(items.first { menuBarDisplay.contains($0.frame.origin) })
        item.click()
        let popover = app.dialogs.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 5))
        return popover
    }

    /// Opens a folder's plan from the menu bar's Preview… beside it.
    private func previewFromMenuBar(_ folder: String) throws {
        let popover = try openMenuBar()
        let preview = popover.buttons["menubar.preview.\(folder)"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10), "\(folder) offers no Preview in the menu bar")
        XCTAssertEqual(preview.label, "Preview “\(folder)”…")
        preview.click()
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10))
    }

    /// Scrolls the window's plan down until `condition` holds, or fails.
    private func scrollUntil(_ condition: @autoclosure () -> Bool, in window: XCUIElement) throws {
        let scroller = window.scrollViews.firstMatch
        XCTAssertTrue(scroller.waitForExistence(timeout: 10))
        for _ in 0 ..< 60 {
            if condition() { return }
            scroller.scroll(byDeltaX: 0, deltaY: -400)
        }
        XCTAssertTrue(condition(), "never found, however far the plan was scrolled")
    }

    /// Scrolls `sheet` until `element` sits inside it, clear of the bars along
    /// its top and bottom, and returns it.
    private func reveal(_ element: XCUIElement, in sheet: XCUIElement) throws -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(element) is not there")
        let scroller = sheet.scrollViews.firstMatch
        for _ in 0 ..< 40 {
            let visible = sheet.frame.insetBy(dx: 0, dy: 70)
            let frame = element.frame
            if visible.minY <= frame.minY, frame.maxY <= visible.maxY { return element }
            scroller.scroll(byDeltaX: 0, deltaY: frame.midY > visible.midY ? -100 : 100)
        }
        XCTFail("\(element) cannot be scrolled into view")
        return element
    }

    private func toggle(_ box: XCUIElement) throws {
        let before = box.value as? Int
        box.click()
        let changed = NSPredicate { _, _ in (box.value as? Int) != before }
        wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 5)
    }

    /// What a text says, whichever of its label or value carries the words.
    private func words(of element: XCUIElement) -> String {
        let value = element.value as? String ?? ""
        return value.isEmpty ? element.label : value
    }

    private func wait(for element: XCUIElement, toRead text: String) -> Bool {
        let reads = NSPredicate { _, _ in
            let value = element.value as? String ?? ""
            return (value.isEmpty ? element.label : value) == text
        }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: reads, object: nil)], timeout: 5) == .completed
    }
}
