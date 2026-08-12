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

        let redPreset = app.buttons["color-preset-red"]
        XCTAssertTrue(redPreset.waitForExistence(timeout: 3))
        redPreset.tap()

        let save = app.buttons["save-spool"]
        XCTAssertTrue(save.isEnabled)
        save.tap()

        XCTAssertTrue(app.staticTexts["CFS"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["PLA · 红色"].exists)
    }

    func testTaskScreenOffersScreenshotImport() {
        let app = launchApp()

        let jobsTab = app.tabBars.buttons["任务"]
        XCTAssertTrue(jobsTab.waitForExistence(timeout: 3))
        jobsTab.tap()

        XCTAssertTrue(app.navigationBars["任务"].waitForExistence(timeout: 3))
        app.buttons["task-actions"].tap()
        XCTAssertTrue(app.buttons["import-task-screenshot"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["点击右上角“添加任务”，可以导入截图或手动添加记录。"].exists)
    }

    func testTaskScreenOffersManualEntry() {
        let app = launchApp(arguments: ["-ui-testing-manual-job"])

        let jobsTab = app.tabBars.buttons["任务"]
        XCTAssertTrue(jobsTab.waitForExistence(timeout: 3))
        jobsTab.tap()

        let actions = app.buttons["task-actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 3))
        actions.tap()
        let manualEntry = app.buttons["manual-job-entry"]
        XCTAssertTrue(manualEntry.waitForExistence(timeout: 3))
        manualEntry.tap()

        XCTAssertTrue(app.navigationBars["手动添加任务"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.textFields["manual-job-name"].exists)
        XCTAssertTrue(app.buttons["multi-color-mode"].exists)
        for _ in 0..<5 where !app.buttons["save-manual-job"].exists { app.swipeUp() }
        XCTAssertTrue(app.buttons["save-manual-job"].exists)
        XCTAssertTrue(app.buttons["confirm-manual-job"].exists)
    }

    func testScreenshotReviewSupportsMultiSpoolAllocation() {
        let app = launchApp(arguments: ["-ui-testing-screenshot-review"])

        let jobsTab = app.tabBars.buttons["任务"]
        XCTAssertTrue(jobsTab.waitForExistence(timeout: 3))
        jobsTab.tap()

        XCTAssertTrue(app.navigationBars["核对截图任务"].waitForExistence(timeout: 3))
        let multiColor = app.buttons["multi-color-mode"]
        for _ in 0..<4 where !multiColor.isHittable { app.swipeUp() }
        XCTAssertTrue(multiColor.waitForExistence(timeout: 3))
        XCTAssertTrue(multiColor.isHittable)
        multiColor.tap()

        let add = app.buttons["add-filament-allocation"]
        for _ in 0..<3 where !add.isHittable { app.swipeUp() }
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(app.staticTexts["已添加 2/16 卷"].waitForExistence(timeout: 3))

        let save = app.buttons["save-screenshot-import"]
        let confirm = app.buttons["confirm-screenshot-deduction"]
        for _ in 0..<4 where !save.exists || !confirm.exists { app.swipeUp() }
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
    }

    private func launchApp(arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"] + arguments
        app.terminate()
        app.launch()
        return app
    }
}
