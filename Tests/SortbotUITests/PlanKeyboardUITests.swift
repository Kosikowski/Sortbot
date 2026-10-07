import AppKit
import XCTest

/// Drives the real app — the Debug-Screenshots build, on the invented Mac of
/// `DemoMac` — through leaving a plan with the keyboard, in every layout.
///
/// What is pinned: Esc is Cancel's key. On a plan nobody has touched it goes
/// straight back; on one with a file unticked or a suggestion taken up it asks
/// first, and Esc in the question keeps the plan. It used to throw the plan
/// away unasked from three of the layouts, and then did nothing at all.
@MainActor
final class PlanKeyboardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    func testEscapeLeavesAnUntouchedPlanAndAsksAboutOneWithChoices() throws {
        for layout in ["ledger", "workbench", "beforeAfter", "classic"] {
            launch(in: layout)

            // Nothing chosen: Esc is Cancel, and nothing is lost by it.
            var plan = try openDownloads(layout)
            mainWindow.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(plan.waitForNonExistence(timeout: 5), "\(layout): Esc left an untouched plan up")

            // A choice made: Esc asks, and Esc again keeps the plan.
            plan = try openDownloads(layout)
            try makeAChoice(layout)
            mainWindow.typeKey(.escape, modifierFlags: [])
            let question = mainWindow.sheets.firstMatch
            XCTAssertTrue(question.waitForExistence(timeout: 5), "\(layout): Esc threw choices away unasked")
            XCTAssertTrue(question.staticTexts["Discard your changes to this plan?"].exists, layout)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(question.waitForNonExistence(timeout: 5), layout)
            XCTAssertTrue(plan.exists, "\(layout): keeping the plan lost it")

            // Asked again and answered: back to the start.
            mainWindow.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(question.waitForExistence(timeout: 5), layout)
            question.buttons["Discard Changes"].click()
            XCTAssertTrue(plan.waitForNonExistence(timeout: 5), "\(layout): Discard Changes kept the plan")
            app.terminate()
        }
    }

    // MARK: Driving the app

    private var mainWindow: XCUIElement {
        app.windows.matching(NSPredicate(format: "identifier BEGINSWITH 'tidy.main'")).firstMatch
    }

    private func launch(in layout: String) {
        app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_GB",
            "-ScreenshotAppearance", "light",
            "-ScreenshotWindowSize", "1100x720",
            "-mainWindowLayout", layout
        ]
        app.launch()
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 15), layout)
        app.activate()
    }

    /// Opens Downloads' plan from its chip, and returns the line every layout
    /// leads its plan with.
    private func openDownloads(_ layout: String) throws -> XCUIElement {
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Downloads'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), layout)
        chip.click()
        let plan = mainWindow.links["Using: every rule"]
        XCTAssertTrue(plan.waitForExistence(timeout: 10), "\(layout): no plan")
        return plan
    }

    /// Makes one choice on the plan: a file or a group unticked where the
    /// layout shows a box first, or a suggestion taken up where it shows that.
    private func makeAChoice(_ layout: String) throws {
        let box = mainWindow.checkBoxes.firstMatch
        if box.waitForExistence(timeout: 3), box.isHittable {
            box.click()
            return
        }
        let suggestion = mainWindow.buttons.matching(
            NSPredicate(format: "label == 'Move There' OR label BEGINSWITH 'Move to '")
        ).firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5), "\(layout): nothing to choose on the plan")
        suggestion.click()
        // Taking one up reads the plan again; the line comes back with it.
        XCTAssertTrue(mainWindow.links["Using: every rule"].waitForExistence(timeout: 10), layout)
    }
}
