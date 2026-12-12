import XCTest

/// Runs entirely on an unpaired iPhone simulator. Watch scenarios use encoded
/// mirroring messages, not fabricated UI results or real HealthKit sensor data.
final class WatchWorkoutFlowUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testUnavailableWatchStillRecordsAndSavesOnPhone() throws {
        let app = launch("unavailable")
        expect(app, "connection=unavailable")
        expect(app, "ownership=phone_write_back")
        expect(app, "launches=1")
        try pauseResumeFinishAndSave(app)
    }

    @MainActor
    func testWatchPreparationTimeoutFallsBackWithoutStoppingRecording() throws {
        let app = launch("timeout")
        expect(app, "connection=unavailable", timeout: 10)
        expect(app, "ownership=phone_write_back")
        XCTAssertTrue(app.buttons["Pause activity"].exists)
        try pauseResumeFinishAndSave(app)
    }

    @MainActor
    func testConnectedWatchKeepsHealthOwnershipThroughPhoneControlsAndSave() throws {
        let app = launch("connected")
        expect(app, "connection=connected")
        expect(app, "ownership=apple_watch_primary")
        expect(app, "heart=166")
        expect(app, "phone_heart=166")
        try pauseResumeFinish(app)
        expect(app, "outbound=pause,resume,pause,finishRequest")
        expect(app, "reference=saved")
        expect(app, "ownership=apple_watch_primary")
        try saveAndExit(app, ownership: "apple_watch_primary", reference: "saved")
    }

    @MainActor
    func testRemoteControlsDisconnectReconnectAndStaleMessages() throws {
        let app = launch("connected")
        app.buttons["WatchFixture-pause"].tap()
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 5))
        app.buttons["WatchFixture-resume"].tap()
        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 5))
        app.buttons["WatchFixture-disconnect"].tap()
        expect(app, "connection=disconnected")
        XCTAssertTrue(app.buttons["Pause activity"].exists, "Losing Watch transport must not stop phone recording")
        app.buttons["WatchFixture-reconnect"].tap()
        expect(app, "connection=connected")
        app.buttons["WatchFixture-stale"].tap()
        expect(app, "lifecycle=active")
        XCTAssertTrue(app.buttons["Pause activity"].exists, "Duplicate or unrelated-session pause messages must be ignored")
        try pauseResumeFinish(app)
        expect(app, "reference=saved")
        try saveAndExit(app, ownership: "apple_watch_primary", reference: "saved")
    }

    @MainActor
    func testPhoneOnlyModeNeverLaunchesPlainstrideWatch() throws {
        let app = launch("phone_only")
        expect(app, "ownership=phone_write_back")
        expect(app, "launches=0")
        expect(app, "heart=0")
        try pauseResumeFinish(app)
        try saveAndExit(app)
    }

    @MainActor
    func testWatchSaveFailureRestoresPhoneWriteBack() throws {
        let app = launch("save_failure")
        expect(app, "ownership=apple_watch_primary")
        try pauseResumeFinish(app)
        expect(app, "ownership=phone_write_back")
        expect(app, "reference=none")
        try saveAndExit(app)
    }

    @MainActor
    func testWatchFirstStartWhileTodayIsVisiblePresentsLiveAndSaves() throws {
        try verifyWatchFirstStart(isIndoor: false)
    }

    @MainActor
    func testIndoorWatchFirstPreservesEnvironmentThroughSave() throws {
        try verifyWatchFirstStart(isIndoor: true)
    }

    @MainActor
    private func verifyWatchFirstStart(isIndoor: Bool) throws {
        var arguments = ["-OutboundUITestWatchScenario", "watch_first",
                         "-OutboundUITestDirectWorkoutAccount", "indoor-watch-fixture",
                         "-OutboundAPIBaseURL", "http://127.0.0.1:9/v1",
                         "-auto_pause_running_enabled_v1", "YES"]
        arguments += ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
            .flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }
        if isIndoor { arguments.append("-OutboundUITestWatchIndoor") }
        let app = launchFixtureApp(extraArguments: arguments)
        let start = app.buttons["WatchFixture-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["Pause activity"].exists)
        XCTAssertTrue(start.isHittable, app.debugDescription)
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 8),
                      "An incoming Watch workout must present live controls without recreating Today")
        expect(app, "ownership=apple_watch_primary")
        expect(app, "launches=0")
        expect(app, "intent_sport=run")
        expect(app, "intent_goal=open")
        expect(app, "phone_heart=166")
        expect(app, "indoor=\(isIndoor)")
        expect(app, "auto_pause=\(!isIndoor)")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = isIndoor ? "Indoor Watch-first live recording" : "Watch-first live recording"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["WatchFixture-pause"].tap()
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 5))
        app.buttons["WatchFixture-resume"].tap()
        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 5))
        app.buttons["WatchFixture-stale"].tap()
        expect(app, "lifecycle=active")
        try pauseResumeFinish(app)
        try saveAndExit(app, ownership: "apple_watch_primary", reference: "saved", tapSaveCenter: true, expectedIndoor: isIndoor)
    }

    @MainActor
    func testOverlappingWatchStartKeepsPhoneGoalAndSavesOnce() throws {
        let app = launch("overlap")
        expect(app, "ownership=phone_write_back")
        expect(app, "intent_goal=distance")
        app.buttons["WatchFixture-start"].tap()
        expect(app, "ownership=apple_watch_primary")
        expect(app, "route_preserved=true")
        expect(app, "intent_goal=distance")
        expect(app, "phone_heart=166")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Overlap adopted in existing phone recording"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        try pauseResumeFinish(app)
        expect(app, "reference=saved")
        try saveAndExit(app, ownership: "apple_watch_primary", reference: "saved", tapSaveCenter: true)
    }

    @MainActor
    private func launch(_ scenario: String) -> XCUIApplication {
        let app = launchFixtureApp(extraArguments: [
            "-OutboundUITestLive10K",
            "-OutboundUITestWatchScenario", scenario,
            "-measurement_unit_system_v1", "metric",
        ], resetRecording: false, overrideLaunchPreferences: false)
        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 12))
        _ = app.activeRecordingControl("Pause activity")
        XCTAssertTrue(app.staticTexts["WatchFlowProbe"].exists)
        return app
    }

    @MainActor
    private func expect(_ app: XCUIApplication, _ fragment: String, timeout: TimeInterval = 5,
                        file: StaticString = #filePath, line: UInt = #line) {
        let probe = app.staticTexts["WatchFlowProbe"]
        let predicate = NSPredicate(format: "value CONTAINS %@", fragment)
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: probe)], timeout: timeout) == .completed,
                      "Expected \(fragment); got \(probe.value ?? "missing")", file: file, line: line)
    }

    @MainActor
    private func pauseResumeFinish(_ app: XCUIApplication) throws {
        app.activeRecordingControl("Pause activity").press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 5))
        app.activeRecordingControl("Resume activity").tap()
        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 5))
        app.activeRecordingControl("Pause activity").press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Finish activity"].waitForExistence(timeout: 5))
        app.activeRecordingControl("Finish activity").tap()
        XCTAssertTrue(app.buttons["Save activity"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func pauseResumeFinishAndSave(_ app: XCUIApplication) throws {
        try pauseResumeFinish(app)
        try saveAndExit(app)
    }

    @MainActor
    private func saveAndExit(_ app: XCUIApplication, ownership: String = "phone_write_back", reference: String = "none", tapSaveCenter: Bool = false, expectedIndoor: Bool? = nil) throws {
        expect(app, "phase=review")
        let save = app.buttons["SavePostRunSummaryButton"]
        if tapSaveCenter {
            XCTAssertTrue(save.isEnabled)
            XCTAssertTrue(save.isHittable)
            // XCTest picked the 10%/10% corner outside this existing Capsule
            // hit shape. Exercise the visible button center in the overlap probe.
            save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        } else { save.tap() }
        let message = app.staticTexts["You made time for this today."]
        XCTAssertTrue(message.waitForExistence(timeout: 15), "Local save must reach the celebration without a Watch or server response")
        expect(app, "saved_count=1")
        if let expectedIndoor { expect(app, "saved_indoor=\(expectedIndoor)") }
        if app.launchArguments.contains("watch_first") {
            expect(app, "saved_sport=running")
            expect(app, "saved_stale_event_title=false")
        }
        expect(app, "saved_ownership=" + ownership)
        expect(app, "saved_reference=" + reference)
        let done = app.buttons["Done"]
        for _ in 0..<5 where !done.isHittable { app.swipeUp() }
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: message)], timeout: 5) == .completed)
        XCTAssertFalse(app.buttons["Save activity"].exists, "Done must close the saved review")
        XCTAssertFalse(app.buttons["Pause activity"].exists, "Leaving the celebration must not start another recording")
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
