import AppKit
import XCTest

/// Drives the real app — the Debug-Screenshots build, on the invented Mac of
/// `DemoMac` — through Before & After's two ways into a file: a click on its
/// tile in the Now pane, and the comparison of a name clash in the tree.
///
/// What is pinned: a tile anywhere in the field, whatever folds hide its row,
/// takes the tree to that row and picks it, in view; and the clash between
/// Downloads' loose logo.png and the one already in Images opens side by side,
/// says what each is, and is settled from there.
@MainActor
final class BeforeAfterFindAndCompareUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    func testClickingATileTakesTheTreeToItsFile() throws {
        launch()
        try openDownloads()
        let field = mainWindow.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS ' items, ' AND label CONTAINS ' will move'"))
            .firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no tile field")
        let count = try XCTUnwrap(Int(field.label.prefix { $0.isNumber }), field.label)
        XCTAssertGreaterThan(count, 3)

        // The last tile, one in the middle and the first: by name, so the
        // last is deep in what stays and the middle one somewhere in a group.
        var found: [String] = []
        for index in [count - 1, count / 2, 0] {
            tile(index, of: count, in: field).click()

            // The row's name, picked: a skipped file's row is one element
            // that starts with it.
            let picked = mainWindow.staticTexts.matching(NSPredicate(format: "selected == true")).firstMatch
            XCTAssertTrue(picked.waitForExistence(timeout: 5), "tile \(index): no row picked")
            let name = (picked.value as? String) ?? picked.label
            XCTAssertTrue(waitUntilHittable(picked), "tile \(index): “\(name)” picked out of view")
            found.append(name)
        }
        XCTAssertEqual(Set(found).count, 3, "three tiles, but rows \(found)")
    }

    func testComparingAClashShowsBothFilesAndSettlesIt() throws {
        launch()
        try openDownloads()

        // Kept both, the loose logo.png lands numbered: its row says so.
        let name = mainWindow.staticTexts.matching(NSPredicate(format: "value == 'logo 2.png'")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "no row for logo.png")
        let compare = compareButton(besides: name)
        compare.click()

        let popover = app.popovers.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 5), "Compare opened nothing")
        // Each card is read as one: what it is, then the file's name.
        for text in [
            "“logo.png” is already in “Images”", "Moving in, logo.png", "Already there, logo.png",
            "Dimensions", "512 × 512", "86 kB", "91 kB"
        ] {
            let said = popover.staticTexts.matching(NSPredicate(format: "value == %@", text)).firstMatch
            XCTAssertTrue(said.waitForExistence(timeout: 5), "the comparison should say “\(text)”")
        }
        for choice in ["Keep Both", "Skip", "Replace"] {
            XCTAssertTrue(popover.buttons[choice].exists, "the comparison should offer “\(choice)”")
        }
        // Two sizes, so never said to be the same file.
        XCTAssertFalse(popover.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Identical copies'")).firstMatch.exists)
        // The choice in force is the one marked.
        XCTAssertTrue(popover.buttons["Keep Both"].isSelected)

        popover.buttons["Skip"].click()

        XCTAssertTrue(popover.waitForNonExistence(timeout: 5), "choosing left the comparison open")
        let settled = mainWindow.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Name taken: Skip'"))
            .firstMatch
        XCTAssertTrue(settled.waitForExistence(timeout: 5), "the clash was not settled as Skip")
        // Skipped, it stays under its own name.
        let ownName = mainWindow.staticTexts.matching(NSPredicate(format: "value == 'logo.png'")).firstMatch
        XCTAssertTrue(ownName.waitForExistence(timeout: 5), "a skipped file should keep its own name")
    }

    // MARK: Driving the app

    private var mainWindow: XCUIElement {
        app.windows.matching(NSPredicate(format: "identifier BEGINSWITH 'tidy.main'")).firstMatch
    }

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_GB",
            "-ScreenshotAppearance", "light",
            "-ScreenshotWindowSize", "1100x720",
            "-mainWindowLayout", "beforeAfter"
        ]
        app.launch()
        XCTAssertTrue(mainWindow.waitForExistence(timeout: 15))
        app.activate()
    }

    private func openDownloads() throws {
        let chip = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Downloads'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        chip.click()
        XCTAssertTrue(mainWindow.links["Using: every rule"].waitForExistence(timeout: 10), "no plan")
    }

    /// Where tile `index` is drawn: the field lays its tiles out in rows from
    /// its top left, as `BeforeAfterTileMetrics` sizes them for `count`.
    private func tile(_ index: Int, of count: Int, in field: XCUIElement) -> XCUICoordinate {
        let (size, spacing): (CGFloat, CGFloat) = switch count {
        case ..<241: (18, 4)
        case ..<801: (11, 3)
        default: (7, 2)
        }
        let inset: CGFloat = 12
        let columns = max(1, Int((field.frame.width - 2 * inset + spacing) / (size + spacing)))
        let column = CGFloat(index % columns)
        let row = CGFloat(index / columns)
        return field.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: inset + column * (size + spacing) + size / 2,
            dy: inset + row * (size + spacing) + size / 2
        ))
    }

    /// The Compare button on the same row as `name`, scrolled into view.
    private func compareButton(besides name: XCUIElement) -> XCUIElement {
        let buttons = mainWindow.buttons.matching(NSPredicate(format: "label == 'Compare with the file already there'"))
        for _ in 0 ..< 12 {
            if name.isHittable {
                let row = name.frame.midY
                if let button = buttons.allElementsBoundByIndex.first(where: { abs($0.frame.midY - row) < 12 }),
                   button.isHittable {
                    return button
                }
            }
            mainWindow.scroll(byDeltaX: 0, deltaY: -120)
        }
        XCTFail("no Compare button beside “\(name.label)”")
        return buttons.firstMatch
    }

    /// Scrolling to a row is animated: it comes into view over a moment.
    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isHittable { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return element.isHittable
    }
}
