import XCTest

final class WeeklyStreakUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testTodayIntroProgressAndQualifyingVersusSameDayRecap() throws {
        let tips = ["theme_discovery", "today_sport_selector", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        let fixture = ["-OutboundUITestWeeklyStreak", "-theme_discovery_tip_dismissed_v1", "YES"]
            + tips.flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }
        var app = launchFixtureApp(extraArguments: fixture)
        let row = app.buttons["today.weekly_streak"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertTrue(row.label.contains("You’ve already built a 6-week streak"), row.label)
        attach("01-today-streak-intro", app: app)

        row.tap()
        let progress = app.navigationBars["Progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Current streak"].waitForExistence(timeout: 8))
        attach("02-progress-now", app: app)
        progress.buttons["Back"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue(row.label.contains("6-week streak · 1 of 2 active days"), row.label)
        attach("03-today-returning", app: app)
        app.terminate()

        app = launchFixtureApp(extraArguments: fixture)
        let relaunchedRow = app.buttons["today.weekly_streak"]
        XCTAssertTrue(relaunchedRow.waitForExistence(timeout: 15))
        XCTAssertFalse(relaunchedRow.label.contains("already built"), relaunchedRow.label)
        app.terminate()

        let recordingLaunch = Date()
        app = launchFixtureApp(extraArguments: fixture + ["-OutboundUITestLive10K"])
        saveSeededRecording(app)
        let highlight = app.descendants(matching: .any)["activity.weekly_streak.celebration"].firstMatch
        if recordingCanQualify(launchedAt: recordingLaunch) {
            XCTAssertTrue(highlight.waitForExistence(timeout: 8))
            XCTAssertTrue(highlight.label.contains("7 weeks in a row!"), highlight.label)
            attach("04-qualifying-recap", app: app)
        } else {
            XCTContext.runActivity(named: "Qualifying assertion skipped: the 10K fixture needs a second current-week recording day") { _ in
                XCTAssertFalse(highlight.exists)
            }
        }
        finishRecap(app)
        app.terminate()

        app = launchFixtureApp(extraArguments: fixture + ["-OutboundUITestLive10K"])
        saveSeededRecording(app)
        XCTAssertFalse(app.descendants(matching: .any)["activity.weekly_streak.celebration"].firstMatch.exists)
        attach("05-same-day-recap", app: app)
        finishRecap(app)
    }

    private func recordingCanQualify(launchedAt: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        let now = Date()
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now),
              let secondDay = calendar.date(byAdding: .day, value: 1, to: week.start) else { return false }
        // Live10K seeds 2,753 elapsed seconds. Keep both bounds on a day after
        // the planted Monday so startup latency around midnight is harmless.
        let earliestRecordingStart = launchedAt.addingTimeInterval(-2_753)
        return earliestRecordingStart >= secondDay
    }

    @MainActor
    private func saveSeededRecording(_ app: XCUIApplication) {
        let pause = app.buttons["Pause activity"]
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        app.activeRecordingControl("Pause activity").press(forDuration: 1.1)
        let finish = app.buttons["Finish activity"]
        XCTAssertTrue(finish.waitForExistence(timeout: 8))
        app.activeRecordingControl("Finish activity").tap()
        let save = app.buttons["SavePostRunSummaryButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 12))
        save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Activity saved"].waitForExistence(timeout: 15))
    }

    @MainActor
    private func finishRecap(_ app: XCUIApplication) {
        let done = app.buttons["Done"]
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func attach(_ name: String, app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
