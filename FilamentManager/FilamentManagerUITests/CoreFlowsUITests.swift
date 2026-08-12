import XCTest

@MainActor
final class CoreFlowsUITests: XCTestCase {
    func testLaunchShowsInventory() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        XCTAssertTrue(app.navigationBars["库存"].waitForExistence(timeout: 3))
    }
}
