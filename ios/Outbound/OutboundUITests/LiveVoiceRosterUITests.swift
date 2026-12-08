import XCTest

/// Named, simulator-only check of the shared map/camera/follower roster menu.
final class LiveVoiceRosterUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor
    func testRosterAndLeadersRemainOpenAcrossLiveRefreshes() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-OutboundDebugInlineVoice", "-InlineVoiceRoster", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let roster = app.buttons["Choose an active runner"]
        XCTAssertTrue(roster.waitForExistence(timeout: 10), app.debugDescription)
        roster.tap()
        let peer = app.collectionViews.buttons["Rina He"].firstMatch
        XCTAssertTrue(peer.waitForExistence(timeout: 5), app.debugDescription)
        capture(app, "Roster before live refresh")
        waitForRefreshes(app, count: 5)
        XCTAssertTrue(peer.exists, "Roster must remain open through repeated parent refreshes")
        capture(app, "Roster retained after live refresh")
        let leaders = app.collectionViews.buttons["Leaders"].firstMatch
        XCTAssertTrue(leaders.exists, app.debugDescription)
        leaders.tap()
        XCTAssertTrue(peer.waitForExistence(timeout: 5), app.debugDescription)
        capture(app, "Leaders submenu before live refresh")
        waitForRefreshes(app, count: 3)
        XCTAssertTrue(peer.exists, "Native Leaders submenu must remain open during live updates")
        capture(app, "Leaders submenu retained after live refresh")
        peer.tap()
        XCTAssertTrue(app.staticTexts["leader"].waitForExistence(timeout: 5), app.debugDescription)
        roster.tap()
        app.collectionViews.buttons["Leaders"].firstMatch.tap()
        XCTAssertTrue(app.collectionViews.buttons["Rina He ✓"].firstMatch.waitForExistence(timeout: 5), "Next open must reflect updated leader state")
        app.collectionViews.buttons["Rina He ✓"].firstMatch.tap()
        roster.tap()
        app.collectionViews.buttons["Rina He"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["private:rina"].waitForExistence(timeout: 5), "Participant action must retain its private target")
        roster.tap()
        let broadcast = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Broadcast")).firstMatch
        XCTAssertTrue(broadcast.waitForExistence(timeout: 5), app.debugDescription)
        broadcast.tap()
        XCTAssertTrue(app.staticTexts["broadcast"].waitForExistence(timeout: 5), "Broadcast must remain an explicit separate action")
        capture(app, "Roster actions retain their targets")
    }

    @MainActor
    private func waitForRefreshes(_ app: XCUIApplication, count: Int) {
        let counter = app.staticTexts["fixture.roster.refresh"]
        let initial = Int(counter.label) ?? 0
        let updates = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in (Int(counter.label) ?? 0) >= initial + count }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [updates], timeout: TimeInterval(count + 5)), .completed)
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
}
