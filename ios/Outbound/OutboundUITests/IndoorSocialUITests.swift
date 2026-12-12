import XCTest

final class IndoorSocialUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testIndoorAreaFeedAndDetail() {
        verifyIndoorPost(hasArea: true)
    }

    @MainActor
    func testHistoricalIndoorLabelWithoutArea() {
        verifyIndoorPost(hasArea: false)
    }

    @MainActor
    func testFailedIndoorPhotoRetainsPublicArea() {
        verifyIndoorPost(hasArea: true, missingPhoto: true)
    }

    @MainActor
    private func verifyIndoorPost(hasArea: Bool, missingPhoto: Bool = false) {
        var arguments = ["-OutboundIndoorSocialUITest",
                         "-OutboundUITestDirectWorkoutAccount", "indoor-social-fixture",
                         "-OutboundAPIBaseURL", "http://127.0.0.1:9/v1"]
        arguments += ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
            .flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }
        if !hasArea { arguments.append("-OutboundIndoorSocialNoAreaUITest") }
        if missingPhoto { arguments.append("-OutboundIndoorSocialMissingPhotoUITest") }
        let app = launchFixtureApp(extraArguments: arguments)
        let social = app.buttons["tab.social"]
        let feed = app.buttons["Feed"]
        XCTAssertTrue(social.waitForExistence(timeout: 15))
        tapStableElement(social, in: app)
        if !feed.waitForExistence(timeout: 3) { tapStableElement(social, in: app) }
        XCTAssertTrue(feed.waitForExistence(timeout: 8))
        feed.tap()
        let title = app.staticTexts["Presidio Morning Run"].firstMatch
        reveal(title, in: app)
        XCTAssertTrue(app.staticTexts["Indoor run"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Approximate area")).firstMatch.exists, hasArea)
        let preview = app.descendants(matching: .any)[hasArea ? "socialIndoorAreaMap" : "indoorWorkoutPlaceholder"].firstMatch
        for _ in 0..<6 {
            if preview.exists && preview.frame.midY > 120 && preview.frame.midY < app.frame.height - 140 { break }
            app.swipeUp()
        }
        XCTAssertTrue(preview.exists)
        XCTAssertGreaterThan(preview.frame.midY, 120)
        XCTAssertLessThan(preview.frame.midY, app.frame.height - 140)
        XCTAssertEqual(app.descendants(matching: .any)["indoorWorkoutPlaceholder"].firstMatch.exists, !hasArea)
        XCTAssertFalse(app.staticTexts["No route data"].exists)
        capture(app, name: hasArea ? "Indoor area feed" : "Historical indoor label feed")
        preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Presidio Morning Run"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Indoor run"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Approximate area")).firstMatch.exists, hasArea)
        XCTAssertEqual(app.descendants(matching: .any)["indoorWorkoutPlaceholder"].firstMatch.exists, !hasArea)
        XCTAssertFalse(app.staticTexts["No route data"].exists)
        capture(app, name: hasArea ? "Indoor area Social detail" : "Historical indoor label Social detail")
    }

    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
