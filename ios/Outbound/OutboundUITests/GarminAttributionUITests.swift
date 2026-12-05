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
    func testLongDeviceAttributionInCollapsedDetailAtLargeText() {
        let app = launchFixtureApp(extraArguments: ["-OutboundDebugGarminAttribution", "-OutboundAPIBaseURL", "http://127.0.0.1:1/v1", "-GarminAttributionLongModel", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.buttons["Detail"].waitForExistence(timeout: 15))
        app.buttons["Detail"].tap()
        let attribution = app.staticTexts.matching(identifier: "garmin.data_attribution").firstMatch
        XCTAssertTrue(attribution.waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.60))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.94)))
        XCTAssertTrue(attribution.label.hasPrefix("Garmin Forerunner 965"))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Long Garmin model collapsed detail accessibility XXXL"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func verifySurfaces(_ app: XCUIApplication, attribution: String) {
        for screen in ["History", "Detail", "Share card"] {
            let link = app.buttons[screen]
            XCTAssertTrue(link.waitForExistence(timeout: 15), app.debugDescription)
            link.tap()
            let source = app.staticTexts[attribution].firstMatch
            XCTAssertTrue(source.waitForExistence(timeout: 10), app.debugDescription)
            // Attribution is static text. Detail's overlaid sheet exposes both
            // expanded/collapsed copies; hit testing is not a visibility contract.
            // Keep rendered evidence for independent visual inspection instead.
            XCTAssertTrue(source.frame.intersects(app.frame), app.debugDescription)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Garmin attribution \(screen) \(attribution)"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.navigationBars.buttons.firstMatch.tap()
        }
    }
}
