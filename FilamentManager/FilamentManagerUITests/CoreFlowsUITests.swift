import XCTest

@MainActor
final class CoreFlowsUITests: XCTestCase {
    func testLaunchShowsInventory() {
        let app = launchApp()

        XCTAssertTrue(app.navigationBars["库存"].waitForExistence(timeout: 3))
    }

    func testCreatesFilamentSpoolUsingClassicColor() {
        let app = launchApp()

        let addButton = app.buttons["add-spool"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 3))
        addButton.tap()

        let brand = app.textFields["spool-brand"]
        XCTAssertTrue(brand.waitForExistence(timeout: 3))
        brand.tap()
        brand.typeText("CFS")

        let blackPreset = app.buttons["color-preset-black"]
        XCTAssertTrue(blackPreset.waitForExistence(timeout: 3))
        blackPreset.tap()

        let save = app.buttons["save-spool"]
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertTrue(app.staticTexts["CFS"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["PLA · 黑色"].exists)
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        return app
    }
}
