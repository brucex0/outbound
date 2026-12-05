import XCTest

final class GarminAttributionUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testDirectGarminAttributionInHistoryDetailAndShareCard() {
        let app = launchFixtureApp(extraArguments: ["-OutboundDebugGarminAttribution", "-OutboundAPIBaseURL", "http://127.0.0.1:1/v1"])
        verifySurfaces(app, attribution: "Garmin Forerunner 910XT")
    }

    @MainActor
    func testUnknownDeviceFallbackAtLargeText() {
        let app = launchFixtureApp(extraArguments: ["-OutboundDebugGarminAttribution", "-OutboundAPIBaseURL", "http://127.0.0.1:1/v1", "-GarminAttributionUnknown", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        verifySurfaces(app, attribution: "Garmin")
    }

    @MainActor
    private func verifySurfaces(_ app: XCUIApplication, attribution: String) {
        for screen in ["History", "Detail", "Share card"] {
            let link = app.buttons[screen]
            XCTAssertTrue(link.waitForExistence(timeout: 15), app.debugDescription)
            link.tap()
            let source = app.staticTexts[attribution].firstMatch
            XCTAssertTrue(source.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertTrue(source.isHittable, app.debugDescription)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Garmin attribution \(screen) \(attribution)"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.navigationBars.buttons.firstMatch.tap()
        }
    }
}
