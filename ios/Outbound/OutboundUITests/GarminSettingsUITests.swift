import XCTest

final class GarminSettingsUITests: XCTestCase {
    @MainActor
    func testConnectionStatesAndOfflineRetryAtLargeText() {
        let cases: [(String, [String], String)] = [
            ("disconnected", [], "Not connected"),
            ("connected", ["-GarminFixtureConnected"], "Connected · automatic import on"),
            ("paused", ["-GarminFixtureConnected", "-GarminFixturePaused"], "Connected · import paused"),
            ("unavailable", ["-GarminFixtureUnavailable"], "Garmin is not available yet"),
            ("offline-large-text", ["-GarminFixtureFailure", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"], "Connection status unavailable"),
        ]
        for (name, flags, title) in cases {
            let app = launchFixtureApp(extraArguments: [
                "-OutboundDebugGarminSettings", "-OutboundUITestDirectWorkoutAccount", "garmin-settings-fixture",
                "-OutboundAPIBaseURL", "http://127.0.0.1:9/v1",
            ] + flags)
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10), app.debugDescription)
            if name == "disconnected" {
                XCTAssertTrue(app.buttons["garmin.connect"].exists)
                app.buttons["garmin.connect"].tap()
                XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 5))
            }
            if name == "connected" {
                app.buttons["garmin.disconnect"].tap()
                XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
                app.buttons["Cancel"].tap()
                XCTAssertTrue(app.staticTexts[title].exists)
            }
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "garmin-settings-\(name)"
            shot.lifetime = .keepAlways
            add(shot)
            if name == "offline-large-text" {
                app.buttons["Try again"].tap()
                XCTAssertTrue(app.staticTexts[title].exists)
            }
            app.terminate()
        }
    }
}
