import AppKit
import XCTest

/// Drives the real app — the Debug-Screenshots build, on the invented Mac of
/// `DemoMac`, which starts from the same state on every launch — through
/// giving rules to folders and taking them away.
///
/// What is pinned is the promise the feature makes: a rule is one rule,
/// assigned to folders. Ticking it for one folder never changes it for
/// another, editing it changes it everywhere it applies, and the screens that
/// show it all say the same thing about where it applies.
///
/// The demo list is the shipped one, with "Bank statements" at its top given
/// to Downloads alone. The remembered folders, most recently used first, are
/// Downloads, Desktop, Screenshots and Project Dump.
@MainActor
final class RuleScopeUITests: XCTestCase {
    private var app: XCUIApplication!

    private let statements = "demo.bank-statements"
    private let images = "builtin.images"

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

    // MARK: The tests

    func testEveryRuleSaysWhichFoldersItAppliesTo() throws {
        let settings = try openSettings(tab: 1)

        let statementsRow = try rule(statements, in: settings)
        XCTAssertTrue(statementsRow.label.contains("Downloads"), statementsRow.label)
        XCTAssertFalse(statementsRow.label.contains("Every folder"), statementsRow.label)

        let imagesRow = try rule(images, in: settings)
        XCTAssertTrue(imagesRow.label.contains("Every folder"), imagesRow.label)
    }

    func testAFolderShowsTheRulesItUsesTicked() throws {
        let settings = try openSettings(tab: 2)

        let downloads = try openFolder("Downloads", in: settings)
        XCTAssertEqual(try checkbox("folder.rule.\(statements)", in: downloads), true)
        XCTAssertEqual(try checkbox("folder.rule.\(images)", in: downloads), true)
        try close(downloads)

        let desktop = try openFolder("Desktop", in: settings)
        XCTAssertEqual(try checkbox("folder.rule.\(statements)", in: desktop), false)
        XCTAssertEqual(try checkbox("folder.rule.\(images)", in: desktop), true)
        try close(desktop)
    }

    /// The heart of it: one folder's tick reaches that folder and no other.
    func testTickingARuleForOneFolderLeavesTheOthersAlone() throws {
        let settings = try openSettings(tab: 2)

        let desktop = try openFolder("Desktop", in: settings)
        try toggle("folder.rule.\(statements)", in: desktop)
        XCTAssertEqual(try checkbox("folder.rule.\(statements)", in: desktop), true)
        try close(desktop)

        // Downloads still has it, and a folder never ticked still does not.
        let downloads = try openFolder("Downloads", in: settings)
        XCTAssertEqual(try checkbox("folder.rule.\(statements)", in: downloads), true)
        try close(downloads)
        let screenshots = try openFolder("Screenshots", in: settings)
        XCTAssertEqual(try checkbox("folder.rule.\(statements)", in: screenshots), false)
        try close(screenshots)

        // And the list says where it now applies, the two folders by name.
        try selectTab(1, in: settings)
        let row = try rule(statements, in: settings)
        XCTAssertTrue(row.label.contains("Downloads and Desktop"), row.label)
    }

    func testUntickingARuleForEveryFolderLeavesItOnTheOthers() throws {
        let settings = try openSettings(tab: 2)

        let downloads = try openFolder("Downloads", in: settings)
        try toggle("folder.rule.\(images)", in: downloads)
        XCTAssertEqual(try checkbox("folder.rule.\(images)", in: downloads), false)
        try close(downloads)

        let desktop = try openFolder("Desktop", in: settings)
        XCTAssertEqual(try checkbox("folder.rule.\(images)", in: desktop), true)
        try close(desktop)

        try selectTab(1, in: settings)
        let row = try rule(images, in: settings)
        XCTAssertTrue(row.label.contains("Desktop, Screenshots and Project Dump"), row.label)
    }

    func testARuleAddedInAFolderIsGivenToThatFolderAlone() throws {
        let settings = try openSettings(tab: 2)

        let desktop = try openFolder("Desktop", in: settings)
        let add = desktop.buttons["folder.rules.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let editor = desktop.sheets.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(text("Applies to Desktop only.", in: editor).waitForExistence(timeout: 5))

        try type("wallpaper", into: editor.textFields["value"], in: editor)
        try type("Wallpapers", into: editor.textFields["Folder, e.g. Finance/Invoices"], in: editor)
        editor.buttons["Add Rule"].click()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        try close(desktop)

        // First in the list, given to Desktop alone.
        try selectTab(1, in: settings)
        let first = settings.checkBoxes.matching(NSPredicate(format: "identifier BEGINSWITH 'rules.rule.'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("Wallpapers"), first.label)
        XCTAssertTrue(first.label.contains("Desktop"), first.label)
        XCTAssertFalse(first.label.contains("Every folder"), first.label)

        try selectTab(2, in: settings)
        let downloads = try openFolder("Downloads", in: settings)
        let wallpapers = downloads.checkBoxes.matching(NSPredicate(format: "label BEGINSWITH 'Wallpapers'")).firstMatch
        XCTAssertTrue(wallpapers.waitForExistence(timeout: 5))
        XCTAssertEqual(wallpapers.value as? Int, 0)
        try close(downloads)
    }

    /// Edited from one folder, a shared rule is changed for every folder that
    /// uses it — the editor says so first, and there is still one rule.
    func testEditingASharedRuleChangesItEverywhere() throws {
        let settings = try openSettings(tab: 2)

        let downloads = try openFolder("Downloads", in: settings)
        let edit = downloads.buttons["rules.edit.\(images)"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        let editor = downloads.sheets.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(text("Changes reach every folder this rule applies to.", in: editor).waitForExistence(timeout: 5))

        try type("Pictures", into: editor.textFields["Folder, e.g. Finance/Invoices"], in: editor)
        editor.buttons["Save Changes"].click()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        try close(downloads)

        let desktop = try openFolder("Desktop", in: settings)
        let row = try reveal("folder.rule.\(images)", in: desktop)
        XCTAssertTrue(row.label.contains("to Pictures"), row.label)
        try close(desktop)
    }

    func testDeletingARuleSaysWhichFoldersLoseIt() throws {
        let settings = try openSettings(tab: 1)

        let delete = settings.buttons["rules.delete.\(statements)"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.click()
        let dialog = settings.sheets.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 5))
        XCTAssertTrue(text("It goes from Downloads.", in: dialog).waitForExistence(timeout: 5))

        dialog.buttons["Cancel"].click()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 5))
        XCTAssertTrue(try rule(statements, in: settings).exists)
    }

    /// The plan says how much of the list made it, and changes when a rule is
    /// taken from the folder.
    func testThePlanSaysHowManyRulesTheFolderUses() throws {
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Downloads'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        chip.click()
        // The line is a link: it opens the rules that made the plan.
        let everyRule = mainWindow.links["Using: every rule"]
        XCTAssertTrue(everyRule.waitForExistence(timeout: 10))

        let settings = try openSettings(tab: 2)
        let downloads = try openFolder("Downloads", in: settings)
        try toggle("folder.rule.\(images)", in: downloads)
        try close(downloads)
        // Back to Downloads' plan. The demo build puts Settings on screen alone,
        // so the window comes back the way a person brings it back: Preview…
        // beside the folder in the menu bar.
        settings.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(settings.waitForNonExistence(timeout: 5))
        try previewFromMenuBar("Downloads")

        let counted = mainWindow.links.matching(NSPredicate(format: "label BEGINSWITH 'Rules used for Downloads:'")).firstMatch
        XCTAssertTrue(counted.waitForExistence(timeout: 10))
        XCTAssertFalse(mainWindow.links["Using: every rule"].exists)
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
        try selectTab(tab, in: settings)
        return settings
    }

    private func selectTab(_ index: Int, in settings: XCUIElement) throws {
        let tabs = settings.toolbars.buttons
        XCTAssertTrue(tabs.element(boundBy: index).waitForExistence(timeout: 5))
        tabs.element(boundBy: index).click()
    }

    /// Opens a watched folder's plan from the menu bar's Preview… beside it.
    private func previewFromMenuBar(_ folder: String) throws {
        let menuBarDisplay = CGRect(origin: .zero, size: NSScreen.screens.first?.frame.size ?? .zero)
        let items = app.descendants(matching: .statusItem).allElementsBoundByIndex
        let item = try XCTUnwrap(items.first { menuBarDisplay.contains($0.frame.origin) })
        item.click()
        let popover = app.dialogs.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 5))
        let name = popover.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", folder, folder)).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "\(folder) is not in the menu bar")
        let previews = popover.buttons.matching(NSPredicate(format: "label == 'Preview…'")).allElementsBoundByIndex
        let preview = try XCTUnwrap(previews.min { abs($0.frame.midY - name.frame.midY) < abs($1.frame.midY - name.frame.midY) })
        preview.click()
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 10))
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

    /// A rule's row in the Rules tab: its checkbox, whose label is everything
    /// the row says — the name, the sentence and the folders.
    private func rule(_ id: String, in settings: XCUIElement) throws -> XCUIElement {
        let row = settings.checkBoxes["rules.rule.\(id)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no row for \(id)")
        return row
    }

    /// Whether a checkbox is ticked, found by its identifier, scrolled to if
    /// the sheet keeps it below the fold.
    private func checkbox(_ identifier: String, in sheet: XCUIElement) throws -> Bool {
        let box = try reveal(identifier, in: sheet)
        return (box.value as? Int) == 1
    }

    private func toggle(_ identifier: String, in sheet: XCUIElement) throws {
        let box = try reveal(identifier, in: sheet)
        let before = box.value as? Int
        box.click()
        let changed = NSPredicate { _, _ in (box.value as? Int) != before }
        wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: 5)
    }

    /// Scrolls the sheet until the checkbox sits inside it, clear of the bar
    /// along its bottom, and returns it.
    private func reveal(_ identifier: String, in sheet: XCUIElement) throws -> XCUIElement {
        let box = sheet.checkBoxes[identifier]
        try scrollIntoView(box, in: sheet)
        return box
    }

    /// Scrolls `sheet` until `element` sits inside it, clear of the bars along
    /// its top and bottom. Asked of frames rather than of `isHittable`, which
    /// is slow and answers yes for a control a bar is drawn over.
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

    /// A text on screen, whichever of its label or value carries the words.
    private func text(_ words: String, in element: XCUIElement) -> XCUIElement {
        element.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", words, words)).firstMatch
    }

    /// Replaces what a field holds with `text`, typed as a person would.
    private func type(_ text: String, into field: XCUIElement, in sheet: XCUIElement) throws {
        try scrollIntoView(field, in: sheet)
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(text)
    }
}
