import XCTest

/// Drives the real app with an empty, isolated profile.
final class PaneHarborUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["PANEHARBOR_DATA_DIR"] = NSTemporaryDirectory() + "paneharbor-ui-\(UUID().uuidString)"
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        app.launch()
    }

    override func tearDownWithError() throws { app.terminate() }

    private func skipSetup() {
        let skip = app.buttons["Skip Setup"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20))
        skip.click()
    }

    func testOnboardingCreatesWorkspace() {
        let next = app.buttons["Continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 20))
        for _ in 0..<4 { next.click() }
        let field = app.sheets.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.click(); field.typeText("Coding")
        app.sheets.buttons["Create Workspace"].click()
        XCTAssertTrue(app.staticTexts["Coding"].firstMatch.waitForExistence(timeout: 10))
    }

    func testEveryPageOpens() {
        skipSetup()
        let height = app.windows.firstMatch.frame.height
        for page in ["Workspaces", "Temporary Sessions", "Clipboard Bridge", "Window Groups", "Layout History", "Window Parking", "Recipes", "Waiting Mode",
                     "Keyboard Shortcuts", "Settings", "Help and About", "Overview"] {
            let row = app.outlines.staticTexts[page].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), page)
            row.click()
            XCTAssertTrue(app.windows[page].waitForExistence(timeout: 5), "\(page) did not open")
            // Page content must never force the window to grow.
            XCTAssertLessThanOrEqual(app.windows[page].frame.height, height + 1, "\(page) resized the window")
        }
    }

    func testRecipeTemplateCanBeAdded() {
        skipSetup()
        app.outlines.staticTexts["Recipes"].firstMatch.click()
        XCTAssertTrue(app.buttons["New Recipe"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["New Recipe"].firstMatch.click()
        XCTAssertTrue(app.staticTexts["Add the first step."].waitForExistence(timeout: 5))
    }

    func testAppStaysOpenWithoutWindow() {
        skipSetup()
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(app.windows.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertNotEqual(app.state, .notRunning)
    }
}

private extension XCUIElement {
    func waitForNonExistence(timeout: Double) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: self)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }
}
