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
    private func verifyIndoorPost(hasArea: Bool) {
        var arguments = ["-OutboundIndoorSocialUITest"]
        if !hasArea { arguments.append("-OutboundIndoorSocialNoAreaUITest") }
        let app = launchFixtureApp(extraArguments: arguments)
        XCTAssertTrue(app.buttons["tab.social"].waitForExistence(timeout: 15))
        app.buttons["tab.social"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 8))
        app.buttons["Feed"].tap()
        let title = app.staticTexts["Presidio Morning Run"].firstMatch
        reveal(title, in: app)
        XCTAssertTrue(app.staticTexts["Indoor run"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Approximate area")).firstMatch.exists, hasArea)
        capture(app, name: hasArea ? "Indoor area feed" : "Historical indoor label feed")
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Presidio Morning Run"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Indoor run"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Approximate area")).firstMatch.exists, hasArea)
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
