import XCTest

/// Explicit local-fixture check; never connects to production or imports real user data.
final class GarminActivityImportUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testCanonicalGarminImportAppearsInHistoryAndDetailAfterRelaunch() throws {
        let environment = ProcessInfo.processInfo.environment
        let base = environment["OUTBOUND_GARMIN_UI_BASE_URL"]
            ?? environment["TEST_RUNNER_OUTBOUND_GARMIN_UI_BASE_URL"]
        guard let base, let url = URL(string: base),
              url.scheme == "http", ["localhost", "127.0.0.1"].contains(url.host ?? "") else {
            throw XCTSkip("Requires an explicitly enabled isolated loopback Garmin fixture")
        }
        let account = environment["OUTBOUND_GARMIN_UI_ACCOUNT"] ?? "garmin-activity-local-fixture"
        let title = environment["OUTBOUND_GARMIN_UI_TITLE"] ?? "Olathe RUNNING"
        let arguments = ["-OutboundAPIBaseURL", base, "-OutboundUITestDirectWorkoutAccount", account,
            "-measurement_unit_system_v1", "metric"]
        let app = launchFixtureApp(extraArguments: arguments)
        openGarminActivity(app, title: title)
        attach(app, name: "Garmin canonical activity detail")
        app.terminate()
        let restored = launchFixtureApp(extraArguments: arguments, resetRecording: false)
        openGarminActivity(restored, title: title)
        attach(restored, name: "Garmin canonical activity restored")
    }

    @MainActor
    private func openGarminActivity(_ app: XCUIApplication, title: String) {
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["today.conditions"].waitForExistence(timeout: 15), app.debugDescription)
        let me = app.buttons["tab.me"]
        XCTAssertTrue(me.waitForExistence(timeout: 15), app.debugDescription)
        // Native .tap() can calculate {-1,-1} during the initial map layout.
        // The shared helper waits for stable hittable bounds and taps their center.
        tapStableElement(me, in: app)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10), app.debugDescription)
        openAllActivityHistory(in: app)
        let activity = app.staticTexts[title].firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 15), app.debugDescription)
        reveal(activity, in: app)
        attach(app, name: "Garmin canonical activity in history")
        tapStableElement(activity, in: app)
        let source = app.staticTexts["Garmin Connect"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 10), app.debugDescription)
        reveal(source, in: app)
        XCTAssertTrue(source.isHittable, app.debugDescription)
        XCTAssertFalse(app.staticTexts["Garmin via Apple Health"].exists)
    }

    @MainActor
    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
