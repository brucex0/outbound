import XCTest

final class MapFirstRoutesUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor func testNearbyGenerateReturnAndUsePreserveWorkout() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: true)
        defer { fixture.stop() }
        let tips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "map-first-ui-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric",
            "-theme_discovery_tip_dismissed_v1", "YES"] + tips.flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] })
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let originalGoal = app.buttons["activity.goal.edit"].label
        let route = app.buttons["Route"]
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        let title = app.staticTexts["Synthetic riverside trail"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        XCTAssertFalse(app.buttons["route.public.entry"].exists)
        XCTAssertTrue(app.staticTexts["Synthetic public map source"].exists)
        XCTAssertLessThanOrEqual(app.buttons["loop.distance"].frame.maxY, app.buttons["loop.generate"].frame.minY + 1,
                                 "The input row must reserve height above Generate")
        capture(app, "Map first nearby whole public route")
        app.buttons["loop.generate"].tap()
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(title.exists)
        XCTAssertEqual(fixture.bodies("POST /routes/generate").count, 1)
        capture(app, "Generated only route comparison")
        app.buttons["loop.nearby"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["loop.use_route"].isEnabled)
        capture(app, "Nearby restored after generation")
        app.buttons["loop.use_route"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Synthetic riverside trail,")).firstMatch.exists)
        capture(app, "Whole route attached with time workout preserved")
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
