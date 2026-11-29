import XCTest

/// Real Today hit testing against the current icon dock, native menus and compact
/// goal chooser. These actions never call coordinator methods directly.
final class LaunchControlUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        if name.contains("testEveryGoalEditorPresetCustomCancelDoneAndPauseAtGoal") {
            // This method exercises all presets and the full draft lifecycle in
            // three editors; the default three-minute suite budget is too short.
            executionTimeAllowance = 300
        }
    }

    @MainActor
    func testPreferencePillsToggleRepeatedlyAndSurviveNavigationAndRelaunch() {
        let app = launchControls()
        selectLaunchSport("run", in: app)
        let voice = app.buttons["Voice"]
        let original = voice.value as! String
        let changed = original == "On" ? "Off" : "On"
        for expected in [changed, original, changed] { voice.tap(); expectValue(voice, expected) }
        openLaunchSettings(in: app)
        let watch = app.buttons["Watch app"]
        XCTAssertTrue(watch.waitForExistence(timeout: 5))
        let watchWasSelected = watch.isSelected
        watch.tap()
        app.buttons["tab.me"].tap(); app.buttons["tab.today"].tap()
        expectValue(voice, changed)
        verifyWatchSelection(!watchWasSelected, in: app)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 10))
        expectValue(voice, changed)
        verifyWatchSelection(!watchWasSelected, in: app)
        capture(app, "Persisted Voice and Watch settings")
    }

    @MainActor
    func testEverySportAndPerSportAutoPauseAndOtherTogglePills() {
        let app = launchControls()
        for sport in ["run", "walk", "hike", "bike"] {
            selectLaunchSport(sport, in: app)
            XCTAssertEqual(app.buttons["activity.launch.workouts"].label.lowercased(), sport)
            openLaunchSettings(in: app)
            XCTAssertFalse(app.buttons["Auto Pause"].exists, "Motion auto-pause uses internal sport defaults")
            let dog = app.buttons["With dog"]
            XCTAssertTrue(dog.waitForExistence(timeout: 5), sport)
            let selected = dog.isSelected
            dog.tap(); openLaunchSettings(in: app)
            XCTAssertEqual(app.buttons["With dog"].isSelected, !selected)
            app.buttons["With dog"].tap()
        }
        openLaunchSettings(in: app)
        let environment = app.buttons["Outdoor"].exists ? app.buttons["Outdoor"] : app.buttons["Indoor"]
        let original = environment.label
        environment.tap(); openLaunchSettings(in: app)
        let changed = app.buttons[original == "Outdoor" ? "Indoor" : "Outdoor"]
        XCTAssertTrue(changed.waitForExistence(timeout: 5)); changed.tap()
        selectLaunchSport("planned", in: app)
        let planBuilder = app.navigationBars["Plan setup"]
        XCTAssertTrue(planBuilder.waitForExistence(timeout: 5), "Planned without an active plan opens setup")
        XCTAssertEqual(planBuilder.buttons.matching(identifier: "Finish later").count, 1)
        planBuilder.buttons["Finish later"].tap()
        XCTAssertTrue(planBuilder.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["activity.launch.workouts"].label, "Bike", "Leaving setup preserves the manual workout")
        app.buttons["tab.plan"].tap()
        XCTAssertTrue(app.buttons["tab.plan"].isSelected)
        XCTAssertFalse(app.buttons["activity.launch.settings"].exists)
        app.buttons["tab.today"].tap()
        selectLaunchSport("run", in: app)
        selectLaunchMode("freestyle", in: app)
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, "Set goal")
        capture(app, "Sport and environment choices")
    }

    @MainActor
    func testEveryGoalEditorPresetCustomCancelDoneAndPauseAtGoal() {
        let app = launchControls()
        selectLaunchSport("run", in: app)
        for mode in ["distance", "time", "calories"] {
            selectLaunchMode(mode, in: app)
            let custom = app.textFields["activity.goal.custom"]
            XCTAssertTrue(custom.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["activity.goal.pauseAtGoal"].exists, "Target editors contain target editing only")
            let original = custom.value as? String
            let presets = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "activity.goal.preset."))
            XCTAssertGreaterThan(presets.count, 0)
            for index in 0..<presets.count {
                let preset = presets.element(boundBy: index)
                reveal(preset, in: app)
                preset.tap()
                XCTAssertTrue(preset.isSelected)
            }
            app.buttons["activity.goal.cancel"].tap()
            selectLaunchMode(mode, in: app)
            XCTAssertTrue(custom.waitForExistence(timeout: 5))
            XCTAssertEqual(custom.value as? String, original, "Cancel preserves target")
            custom.tap()
            if let value = custom.value as? String, value != "0" {
                custom.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
            }
            let value = mode == "distance" ? "7" : mode == "time" ? "37" : "370"
            custom.typeText(value)
            XCTAssertEqual(custom.value as? String, value, "The selected editor must keep the complete custom value")
            commitLaunchGoal(in: app)
            XCTAssertTrue(custom.waitForNonExistence(timeout: 5))
            let applied = mode == "calories" ? "375" : value
            let committed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", applied), object: app.buttons["activity.goal.edit"])
            XCTAssertEqual(XCTWaiter.wait(for: [committed], timeout: 5), .completed, app.debugDescription)
            openLaunchSettings(in: app)
            let pause = app.buttons["Pause at goal"]
            XCTAssertTrue(pause.waitForExistence(timeout: 5))
            let selected = pause.isSelected
            pause.tap(); openLaunchSettings(in: app)
            XCTAssertEqual(app.buttons["Pause at goal"].isSelected, !selected)
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "More options", "activity.launch.settings")).element(boundBy: 0).tap()
            let toggle = app.switches["activity.more.pause_at_goal"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.value as? String, selected ? "0" : "1")
            toggle.tap()
            app.navigationBars["More"].buttons["Done"].tap()
            selectLaunchMode(mode, in: app)
            XCTAssertTrue(custom.waitForExistence(timeout: 5))
            XCTAssertEqual(custom.value as? String, applied)
            app.buttons["activity.goal.cancel"].tap()
        }
        capture(app, "Goal drafts and shared Pause at goal")
    }

    @MainActor
    func testUtilityPillsOpenAndDismissTheirDestinations() {
        let app = launchControls()
        app.buttons["Music"].tap()
        XCTAssertTrue(app.navigationBars["Music"].waitForExistence(timeout: 5))
        app.buttons.containing(.staticText, identifier: "No music").firstMatch.tap()
        app.navigationBars["Music"].buttons["Done"].tap()
        app.buttons["Cheer me on"].tap()
        XCTAssertTrue(app.navigationBars["Cheer me on"].waitForExistence(timeout: 5))
        app.navigationBars["Cheer me on"].buttons["Cancel"].tap()
        app.buttons["Cheer me on"].tap()
        app.navigationBars["Cheer me on"].buttons["Done"].tap()
        openLaunchSettings(in: app)
        app.buttons["Shoes"].tap()
        if app.buttons["New Shoe"].waitForExistence(timeout: 1) { app.buttons["New Shoe"].tap() }
        XCTAssertTrue(app.navigationBars["Add Shoe"].waitForExistence(timeout: 5))
        app.navigationBars["Add Shoe"].buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["today.overflow"].isHittable)
    }

    @MainActor
    func testCuratedRaceAndOverflowDestinations() {
        let app = launchControls()
        selectLaunchSport("run", in: app)
        selectLaunchMode("curated", in: app)
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 5))
        app.navigationBars["Workouts"].buttons["Close"].tap()
        selectLaunchMode("race", in: app)
        XCTAssertTrue(app.navigationBars["Plan this race"].waitForExistence(timeout: 5))
        app.navigationBars["Plan this race"].buttons["Cancel"].tap()
        selectLaunchMode("race", in: app)
        app.navigationBars["Plan this race"].buttons["Use race plan"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 5))
        selectLaunchMode("race", in: app)
        XCTAssertTrue(app.navigationBars["Plan this race"].waitForExistence(timeout: 5))
        app.navigationBars["Plan this race"].buttons["Cancel"].tap()
        app.buttons["Route"].tap()
        XCTAssertTrue(app.navigationBars["Find a route"].waitForExistence(timeout: 5))
        app.navigationBars["Find a route"].buttons["Back"].tap()
        openLaunchSettings(in: app); app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "More options", "activity.launch.settings")).element(boundBy: 0).tap()
        reveal(app.staticTexts["Group run"], in: app)
        app.navigationBars["More"].buttons["Done"].tap()
        app.buttons["today.overflow"].tap(); app.buttons["Take photo"].tap()
        let close = app.buttons["activity.photo.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Take photo"].isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["today.overflow"].waitForExistence(timeout: 5))
    }

    @MainActor private func launchControls() -> XCUIApplication {
        let tips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        let app = launchFixtureApp(extraArguments: tips.flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }
            + ["-OutboundUITestLaunchControls", "-theme_discovery_tip_dismissed_v1", "YES", "-measurement_unit_system_v1", "metric"],
            overrideLaunchPreferences: false)
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor private func verifyWatchSelection(_ selected: Bool, in app: XCUIApplication) {
        openLaunchSettings(in: app)
        XCTAssertEqual(app.buttons["Watch app"].isSelected, selected)
        dismissMenu(app)
    }
    @MainActor private func dismissMenu(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.3)).tap()
    }
    @MainActor private func expectValue(_ button: XCUIElement, _ value: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }
    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
