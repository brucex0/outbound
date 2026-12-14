import XCTest

final class GarminExportUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testExplicitWorkoutConfirmationAndConnectFeedback() {
        let app = XCUIApplication()
        app.launchArguments = ["-OutboundDebugGarminExport"]
        app.launch()
        let send = app.buttons["garmin.export.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        capture("garmin-export-controls")
        send.tap()
        let disclosure = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Send this workout and its planned date to Garmin Connect.")).firstMatch
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        XCTAssertTrue(disclosure.label.contains("Effort cues appear in the step instructions. Sync a compatible Garmin device to use it."))
        capture("garmin-export-confirmation")
        app.sheets.buttons["Send to Garmin"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Sent to Garmin Connect. Sync your compatible device to use it."].waitForExistence(timeout: 5))
        capture("garmin-export-success")
    }

    @MainActor
    func testUnknownResultRetainsRetryAndLargeTextMessage() {
        let app = XCUIApplication()
        app.launchArguments = ["-OutboundDebugGarminExport", "-GarminExportFixtureUnknown", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let send = app.buttons["garmin.export.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        send.tap()
        app.sheets.buttons["Send to Garmin"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Garmin's result is unconfirmed. Check Garmin Connect before trying again. A retry checks the existing send to avoid duplicates."].waitForExistence(timeout: 5))
        capture("garmin-export-large-unknown")
        XCTAssertTrue(send.isEnabled)
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
