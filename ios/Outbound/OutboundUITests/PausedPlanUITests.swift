import XCTest

final class PausedPlanUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor func testPausedPlanMovesStatusToPlanTab() {
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPausedPlan",
            "-OutboundUITestPlannerCacheAccount", "paused-plan-" + UUID().uuidString,
            "-tooltip.today_sport_selector.presentations.v3", "3"])
        let plan = app.buttons["tab.plan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        let paused = NSPredicate(format: "label == %@", "Plan, paused")
        expectation(for: paused, evaluatedWith: plan)
        waitForExpectations(timeout: 15)
        XCTAssertFalse(app.staticTexts["Your plan is paused. Open Adjust plan in Plan Details when you’re ready to return. Missed workouts won’t be caught up."].exists)
        XCTAssertFalse(app.staticTexts["Today’s workout"].exists)
        XCTAssertTrue(app.buttons["tab.start"].isEnabled)
        capture(app, "Paused plan keeps Today map clear")
        plan.tap()
        XCTAssertTrue(app.buttons["Adjust plan"].waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Paused Plan tab preserves Adjust plan entry")
    }

    @MainActor func testPausedPlanRunStartsWithoutSettingManualGoal() {
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPausedPlan",
            "-OutboundUITestPlannerCacheAccount", "paused-run-" + UUID().uuidString,
            "-tooltip.today_sport_selector.presentations.v3", "3"])
        XCTAssertTrue(app.buttons["tab.plan"].waitForExistence(timeout: 15), app.debugDescription)
        let paused = NSPredicate(format: "label == %@", "Plan, paused")
        expectation(for: paused, evaluatedWith: app.buttons["tab.plan"])
        waitForExpectations(timeout: 15)
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, "Set goal", "Hydrated paused plan must clear a stale Planned launch")
        selectLaunchSport("run", in: app)
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, "Set goal")
        capture(app, "Paused plan leaves ordinary Run ready without target")
        tapStableElement(app.buttons["tab.start"], in: app)
        XCTAssertTrue(app.buttons["HoldToPause"].waitForExistence(timeout: 30), app.debugDescription)
        capture(app, "Ordinary Run records without a manual goal while plan stays paused")
    }

    @MainActor func testFuturePauseKeepsNormalPlanTab() {
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPausedPlan", "-OutboundUITestFuturePause",
            "-OutboundUITestPlannerCacheAccount", "future-pause-" + UUID().uuidString,
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "-tooltip.today_sport_selector.presentations.v3", "3"])
        let plan = app.buttons["tab.plan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(plan.label, "Plan")
        capture(app, "Future pause keeps normal Plan tab at large text")
    }

    @MainActor func testScheduledRestDayMovesStatusToPlanTab() {
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestRestDayPlan",
            "-OutboundUITestPlannerCacheAccount", "rest-day-" + UUID().uuidString,
            "-appearance_mode_v1", "dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "-tooltip.today_sport_selector.presentations.v3", "3"])
        let plan = app.buttons["tab.plan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 15), app.debugDescription)
        let restDay = NSPredicate(format: "label == %@", "Plan, rest day")
        expectation(for: restDay, evaluatedWith: plan)
        waitForExpectations(timeout: 15)
        XCTAssertFalse(app.staticTexts["Today’s workout"].exists)
        XCTAssertFalse(app.staticTexts["Rest today"].exists)
        XCTAssertTrue(app.buttons["tab.start"].isEnabled)
        capture(app, "Scheduled rest clears Today at large text in dark appearance")
        plan.tap()
        XCTAssertTrue(app.buttons["Adjust plan"].waitForExistence(timeout: 10))
        capture(app, "Scheduled rest keeps Plan navigation and moon badge")
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
