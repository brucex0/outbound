import XCTest

final class PublicRoutesUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor func testPublicRoutePreviewCancelAndUsePreserveWorkout() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start()])
        selectLaunchSport("run", in: app)
        selectLaunchMode("time", in: app)
        let originalGoal = app.buttons["activity.goal.edit"].label
        openNearby(app)
        let entry = app.buttons["route.public.entry"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Nearby public routes entry")
        entry.tap()
        let trail = app.buttons.containing(.staticText, identifier: "Section of Synthetic riverside trail").firstMatch
        XCTAssertTrue(trail.waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Public named trail with distance and source")
        trail.tap()
        let use = app.buttons["Use this route"]
        XCTAssertTrue(use.waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Public trail mapped preview and Use")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(trail.waitForExistence(timeout: 10))
        trail.tap()
        XCTAssertTrue(use.waitForExistence(timeout: 10))
        use.tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        XCTAssertEqual(fixture.bodies("POST /routes/public-routes").first?["activityType"] as? String, "running")
    }

    @MainActor func testDisabledPublicRoutesHaveNoEntryOrFetch() throws {
        let fixture = try LoopPlannerFixture()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start()])
        openNearby(app)
        let capability = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !fixture.bodies("GET /routes/capabilities").isEmpty
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [capability], timeout: 10), .completed)
        XCTAssertFalse(app.buttons["route.public.entry"].exists)
        XCTAssertTrue(fixture.bodies("POST /routes/public-routes").isEmpty)
        capture(app, "Nearby with public routes disabled")
    }

    @MainActor private func openNearby(_ app: XCUIApplication) {
        let overflow = app.buttons["today.overflow"]
        XCTAssertTrue(overflow.waitForExistence(timeout: 20), app.debugDescription)
        let route = app.buttons["Route"]
        if !route.isHittable { overflow.tap() }
        XCTAssertTrue(route.waitForExistence(timeout: 5), app.debugDescription)
        route.tap()
        let nearby = app.buttons["Nearby"]
        XCTAssertTrue(nearby.waitForExistence(timeout: 10), app.debugDescription)
        nearby.tap()
    }
    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
