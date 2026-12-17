import XCTest

/// Real Today hit testing against the current icon dock, native menus and compact
/// goal chooser. These actions never call coordinator methods directly.
final class LaunchControlUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        if name.contains("testEveryGoalEditorPresetCustomCancelDoneAndPauseAtGoal") || name.contains("testActivityOptionsSheetEverySport") {
            // This method exercises all presets and the full draft lifecycle in
            // three editors; the default three-minute suite budget is too short.
            executionTimeAllowance = 300
        }
    }

    @MainActor
    func testSportTipAppearsOnceInEachOfThreeAppLaunches() {
        let app = launchSportTipFixture()
        let tip = app.buttons.matching(identifier: "activity.sport.tip").firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 10), app.debugDescription)
        capture(app, "Today sport tip anchored above selector")
        let selector = app.buttons["activity.launch.workouts"]
        XCTAssertEqual(tip.label, "Tap to change sports")
        let value = selector.value as? String
        tapStableElement(selector, in: app)
        XCTAssertTrue(app.buttons["Walk"].waitForExistence(timeout: 5), "One tap must open sport choices while the tip is visible")
        XCTAssertFalse(tip.exists)
        // Bike stays visible above the simulator’s native-menu keyboard overlay.
        tapStableElement(app.buttons["Bike"], in: app)
        XCTAssertEqual(selector.label, "Bike")
        XCTAssertNotNil(value, "Existing detailed accessibility state remains available")
        capture(app, "Sport selector open and Bike selected")
        app.buttons["tab.me"].tap(); app.buttons["tab.today"].tap()
        XCTAssertFalse(tip.waitForExistence(timeout: 6), "Returning to Today must not show it twice in one app process")
        XCUIDevice.shared.press(.home); app.activate()
        XCTAssertFalse(tip.waitForExistence(timeout: 6), "Backgrounding does not begin another app session")
        // Remove the fixture override so launches 2/3/4 use actual stored counts.
        if let index = app.launchArguments.firstIndex(of: "-tooltip.today_sport_selector.presentations.v3") {
            app.launchArguments.removeSubrange(index...index + 1)
        }
        for launch in 2...3 {
            app.terminate(); app.launch(); dismissFixturePermissionAlerts(app)
            XCTAssertTrue(tip.waitForExistence(timeout: 10), "Cold launch \(launch) should display the instruction")
            XCTAssertEqual(tip.label, "Tap to change sports")
            capture(app, "Sport instruction in qualifying app launch \(launch)")
        }
        app.terminate(); app.launch(); dismissFixturePermissionAlerts(app)
        XCTAssertTrue(selector.waitForExistence(timeout: 10))
        XCTAssertFalse(tip.waitForExistence(timeout: 10), "Cold launch 4 has exhausted the three-session budget")
        XCTAssertTrue(app.buttons["tab.start"].isEnabled)
    }

    @MainActor
    func testMoreTipOpensOptionsAndDogSettingsShowsOnceThenMovesToSettings() {
        let app = launchFixtureApp(extraArguments: [
            "-OutboundUITestLaunchControls",
            "-OutboundUITestPlannerCacheAccount", "dog-outing-ui-" + UUID().uuidString,
            "-OutboundAPIBaseURL", "http://127.0.0.1:1/v1",
            "-theme_discovery_tip_dismissed_v1", "YES",
            "-tooltip.today_sport_selector.presentations.v3", "3",
            "-tooltip.today_more_options.presentations.v1", "0"
        ])
        let tutorial = app.staticTexts["Speed up your typing by sliding your finger across the letters to compose a word."]
        if tutorial.waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        app.terminate()
        app.launch()
        dismissFixturePermissionAlerts(app)

        let tip = app.staticTexts["activity.more_options.tip"]
        XCTAssertTrue(tip.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(tip.label, "Tap for more options")
        XCTAssertFalse(app.buttons["activity.sport.tip"].exists)
        capture(app, "More tip at Today dock")
        tapStableElement(app.buttons["activity.launch.settings"], in: app)
        let companion = app.buttons["activity.options.companion"]
        XCTAssertTrue(companion.waitForExistence(timeout: 5))
        XCTAssertEqual(companion.label, "With dog")
        XCTAssertFalse(companion.isSelected)
        XCTAssertFalse(app.buttons["activity.options.dog_settings"].exists)
        XCTAssertFalse(tip.exists)
        capture(app, "Activity options with With dog")
        companion.tap()

        let name = app.textFields["activity.dog.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        let reminder = app.switches["activity.dog.reminder"]
        XCTAssertEqual(reminder.value as? String, "0")
        capture(app, "Dog settings on first With dog selection")
        returnToActivityOptions(in: app)
        expectSelected(companion)
        companion.tap()
        XCTAssertFalse(companion.isSelected)
        companion.tap()
        expectSelected(companion)
        XCTAssertFalse(name.exists, "The first settings visit counts even when leaving without saving")
        dismissMenu(app)

        app.terminate()
        app.launch()
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["activity.launch.settings"].waitForExistence(timeout: 8))
        XCTAssertFalse(tip.waitForExistence(timeout: 4), "Opening options retires the first-use tip")
        openLaunchSettings(in: app)
        XCTAssertTrue(companion.waitForExistence(timeout: 5))
        if companion.isSelected { companion.tap() }
        companion.tap()
        expectSelected(companion)
        XCTAssertFalse(name.exists, "The first-use decision persists across app launches")
        dismissMenu(app)

        tapStableElement(app.buttons["tab.me"], in: app)
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let dogSettings = app.buttons["settings.dog"]
        reveal(dogSettings, in: app)
        XCTAssertTrue(dogSettings.isHittable, app.debugDescription)
        capture(app, "Dog settings in Me Settings")
        dogSettings.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5), app.debugDescription)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in name.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        XCTAssertEqual(app.buttons["activity.dog.photo.picker"].label, "Add photo")
        let deleteDog = app.buttons["activity.dog.delete"]
        XCTAssertFalse(deleteDog.exists, "Only saved dogs can be deleted")
        name.tap()
        name.typeText(" Mochi ")
        tapStableElement(app.buttons["activity.dog.settings.save"], in: app)
        acknowledgeFirstDog(in: app, named: "Mochi", hasPhoto: false)
        let firstDog = app.otherElements["activity.dog.first_summary"]
        XCTAssertTrue(dogSettings.waitForExistence(timeout: 5))
        tapStableElement(dogSettings, in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Mochi")
        capture(app, "Saved dog name reopened from Settings")
        name.tap()
        name.typeText(" Jr")
        tapStableElement(app.buttons["activity.dog.settings.save"], in: app)
        XCTAssertTrue(dogSettings.waitForExistence(timeout: 5))
        XCTAssertFalse(firstDog.exists, "Renaming a dog skips the first-profile summary")

        tapStableElement(app.buttons["tab.today"], in: app)
        openLaunchSettings(in: app)
        XCTAssertTrue(companion.waitForExistence(timeout: 5))
        XCTAssertEqual(companion.label, "With Mochi Jr")
        expectSelected(companion)
        dismissMenu(app)

        _ = openDogSettings(in: app)
        XCTAssertTrue(deleteDog.waitForExistence(timeout: 5))
        XCTAssertEqual(deleteDog.label, "Delete dog")
        XCTAssertEqual(deleteDog.frame.midY, name.frame.midY, accuracy: 2)
        XCTAssertGreaterThanOrEqual(deleteDog.frame.width, 44)
        XCTAssertGreaterThanOrEqual(deleteDog.frame.height, 44)
        capture(app, "Delete dog beside the saved name")
        tapStableElement(deleteDog, in: app)
        let confirmation = app.alerts["Delete dog?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(Set(confirmation.buttons.allElementsBoundByIndex.map(\.label)), ["Cancel", "Delete dog"])
        XCTAssertTrue(confirmation.staticTexts["This removes your dog’s profile and photo and stops the dog outing reminder. Past outings keep your dog’s name."].exists)
        capture(app, "Delete dog confirmation")
        confirmation.buttons["Cancel"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Mochi Jr")
        if !name.isHittable { app.swipeDown() }
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Mochi Jr".count))
        tapStableElement(app.buttons["activity.dog.settings.save"], in: app)
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5), "Clearing the name requires the same delete confirmation")
        confirmation.buttons["Delete dog"].tap()
        XCTAssertTrue(dogSettings.waitForExistence(timeout: 5))

        tapStableElement(app.buttons["tab.today"], in: app)
        openLaunchSettings(in: app)
        XCTAssertTrue(companion.waitForExistence(timeout: 5))
        XCTAssertEqual(companion.label, "With dog")
        expectSelected(companion)
        companion.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let readyAfterDelete = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in name.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [readyAfterDelete], timeout: 10), .completed)
        XCTAssertEqual(name.value as? String, "Dog’s name")
        XCTAssertFalse(deleteDog.exists)
        capture(app, "Replacement dog setup after tapping With dog")
        returnToActivityOptions(in: app)
        expectSelected(companion)
        companion.tap()
        XCTAssertFalse(companion.isSelected)
        companion.tap()
        expectSelected(companion)
        XCTAssertFalse(name.exists, "Leaving replacement setup allows unnamed outings without repeatedly opening the form")
        dismissMenu(app)

        _ = openDogSettings(in: app)
        let readyForReplacement = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in name.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [readyForReplacement], timeout: 10), .completed)
        name.tap()
        name.typeText("Taro")
        tapStableElement(app.buttons["activity.dog.settings.save"], in: app)
        XCTAssertTrue(dogSettings.waitForExistence(timeout: 5))
        XCTAssertFalse(firstDog.exists, "Archived profiles count as prior creation")
        tapStableElement(dogSettings, in: app)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Taro")
    }

    @MainActor
    func testDogPhotoPicksSavesAndRemovesAcrossRelaunch() throws {
        // Opt in only on an isolated simulator seeded with a synthetic image
        // using simctl addmedia. The picker still performs the real transfer.
        try XCTSkipUnless(ProcessInfo.processInfo.environment["OUTBOUND_UI_TEST_DOG_PHOTO"] == "1",
                          "Seed the isolated simulator Photos library and opt in to the native picker test.")
        let app = launchControls(extraArguments: [
            "-OutboundUITestPlannerCacheAccount", "dog-photo-ui-" + UUID().uuidString,
            "-OutboundAPIBaseURL", "http://127.0.0.1:1/v1"
        ])
        let name = app.textFields["activity.dog.name"]
        let picker = app.buttons["activity.dog.photo.picker"]
        let remove = app.buttons["activity.dog.photo.remove"]
        let save = app.buttons["activity.dog.settings.save"]

        let dogSettings = openDogSettings(in: app)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in name.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        name.tap()
        name.typeText("Miso")
        tapStableElement(picker, in: app)

        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo,")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15), "The isolated Photos picker must contain the seeded asset.\n\(app.debugDescription)")
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let done = app.navigationBars.buttons["Done"].firstMatch
        if done.exists && done.isEnabled { done.tap() }

        XCTAssertTrue(remove.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertEqual(picker.label, "Change photo")
        capture(app, "Local preview of selected dog photo before Save")
        tapStableElement(save, in: app)
        acknowledgeFirstDog(in: app, named: "Miso", hasPhoto: true)
        let firstDog = app.otherElements["activity.dog.first_summary"]
        XCTAssertTrue(dogSettings.waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        dismissFixturePermissionAlerts(app)
        _ = openDogSettings(in: app)
        XCTAssertEqual(name.value as? String, "Miso")
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        XCTAssertEqual(picker.label, "Change photo")
        capture(app, "Dog photo restored while offline after relaunch")

        tapStableElement(remove, in: app)
        XCTAssertEqual(picker.label, "Add photo")
        tapStableElement(save, in: app)
        XCTAssertTrue(dogSettings.waitForExistence(timeout: 5))
        XCTAssertFalse(firstDog.exists)
        tapStableElement(dogSettings, in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(picker.label, "Add photo")
        XCTAssertFalse(remove.exists)
        capture(app, "Saved dog settings after removing the photo")
    }

    @MainActor
    private func acknowledgeFirstDog(in app: XCUIApplication, named name: String, hasPhoto: Bool) {
        let summary = app.otherElements["activity.dog.first_summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(summary.staticTexts[name].exists)
        XCTAssertTrue(summary.staticTexts["Update your dog’s profile in Me → Settings → Dog settings."].exists)
        XCTAssertEqual(summary.images["activity.dog.first_summary.photo"].exists, hasPhoto)
        XCTAssertEqual(summary.buttons.count, 1)
        capture(app, hasPhoto ? "First dog created with its photo" : "First dog created without a photo")
        summary.buttons["OK"].tap()
    }

    @MainActor
    private func openDogSettings(in app: XCUIApplication) -> XCUIElement {
        tapStableElement(app.buttons["tab.me"], in: app)
        let settings = app.buttons["Settings"]
        let settingsScreen = app.navigationBars["Settings"]
        let dogSettings = app.buttons["settings.dog"]
        let meIsReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            settingsScreen.exists || dogSettings.exists || settings.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [meIsReady], timeout: 5), .completed, app.debugDescription)
        if !settingsScreen.exists && !dogSettings.exists {
            tapStableElement(settings, in: app)
        }
        reveal(dogSettings, in: app)
        tapStableElement(dogSettings, in: app)
        XCTAssertTrue(app.textFields["activity.dog.name"].waitForExistence(timeout: 5))
        return dogSettings
    }

    @MainActor
    func testSportTipTapAwayPreservesTodayGoalAction() {
        let app = launchSportTipFixture()
        XCTAssertTrue(app.buttons.matching(identifier: "activity.sport.tip").firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        tapStableElement(app.buttons["activity.goal.edit"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.mode.freestyle"].waitForExistence(timeout: 5), "Tap-away must also perform the tapped Today action")
        XCTAssertFalse(app.buttons.matching(identifier: "activity.sport.tip").firstMatch.exists)
        capture(app, "Tip tap-away opens existing goal choices")
    }

    @MainActor
    func testSportTipFitsLargestAccessibilityText() {
        let app = launchSportTipFixture(largeText: true)
        let tip = app.descendants(matching: .any)["activity.sport.tip"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 10), app.debugDescription)
        verifySportTipOverlayGeometry(in: app)
    }

    @MainActor
    func testSportTipOverlayPreservesTodayGeometry() {
        let app = launchSportTipFixture()
        verifySportTipOverlayGeometry(in: app)
    }

    @MainActor
    func testSportTipOverlayPreservesDarkTodayGeometry() {
        let app = launchSportTipFixture(dark: true)
        verifySportTipOverlayGeometry(in: app)
    }

    @MainActor private func verifySportTipOverlayGeometry(in app: XCUIApplication) {
        let tip = app.buttons.matching(identifier: "activity.sport.tip").firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 10), app.debugDescription)
        let goal = app.buttons["activity.goal.edit"]
        let selector = app.buttons["activity.launch.workouts"]
        let start = app.buttons["tab.start"]
        let map = app.maps.firstMatch
        let beforeGoal = goal.frame, beforeSelector = selector.frame, beforeStart = start.frame
        let beforeMap = map.exists ? map.frame : nil
        XCTAssertEqual(tip.frame.midX, selector.frame.midX, accuracy: 1, "Tip pointer must center on the sport selector")
        XCTAssertEqual(tip.frame.maxY, selector.frame.minY - 8, accuracy: 1, "Tip must stay immediately above the selector at every text size")
        XCTAssertGreaterThanOrEqual(tip.frame.minX, 0)
        XCTAssertLessThanOrEqual(tip.frame.maxX, app.frame.maxX)
        XCTAssertTrue(start.isEnabled)
        capture(app, "Sport tip immediately above unchanged selector")
        tapStableElement(tip, in: app)
        XCTAssertTrue(tip.waitForNonExistence(timeout: 5))
        XCTAssertEqual(goal.frame, beforeGoal, "Tip dismissal cannot move goal")
        XCTAssertEqual(selector.frame, beforeSelector, "Tip dismissal cannot move launch dock")
        XCTAssertEqual(start.frame, beforeStart, "Tip dismissal cannot move Start")
        if let beforeMap { XCTAssertEqual(map.frame, beforeMap, "Tip dismissal cannot resize map") }
        capture(app, "Today after tip dismissal with identical layout")
    }

    @MainActor private func launchSportTipFixture(largeText: Bool = false, dark: Bool = false, overrideLaunchPreferences: Bool = true) -> XCUIApplication {
        let otherTips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        let size = largeText ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryL"
        let date = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let todayStamp = "\(date.year!)-\(date.month!)-\(date.day!)"
        let app = launchFixtureApp(extraArguments: ["-UIPreferredContentSizeCategoryName", size, "-appearance_mode_v1", dark ? "dark" : "light"] + otherTips.flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] } + [
            "-OutboundUITestLaunchControls", "-theme_discovery_tip_dismissed_v1", "YES",
            "-OutboundUITestPlannerCacheAccount", "today-sport-tip-" + UUID().uuidString,
            "-tooltip.today_sport_selector.presentations.v3", "3",
            "-tooltip.today_sport_selector.dismissed.v2", "YES",
            "-tooltip.today_sport_selector.presentations.v2", "1",
            // Simulate an existing installation that missed the first trial and
            // has already spent today's discovery allowance.
            "-tooltip.today_sport_selector.dismissed.v1", "YES",
            "-tooltip.today_sport_selector.presentations.v1", "1",
            "-tooltip.daily.stamp.v1", todayStamp,
            "-tooltip.daily.count.v1", "1"
        ], overrideLaunchPreferences: overrideLaunchPreferences)
        // Clear the simulator's first-keyboard tutorial while the tip is suppressed.
        let tutorial = app.staticTexts["Speed up your typing by sliding your finger across the letters to compose a word."]
        if tutorial.waitForExistence(timeout: 3) { app.buttons["Continue"].tap() }
        // Settle first-launch fixture setup before exercising native menu hit targets.
        app.terminate(); app.launch(); dismissFixturePermissionAlerts(app)
        if tutorial.waitForExistence(timeout: 1) { app.buttons["Continue"].tap() }
        if app.keyboards.firstMatch.exists {
            let returnKey = app.keyboards.buttons["Return"]
            if returnKey.exists { returnKey.tap() }
        }
        app.terminate()
        let countIndex = app.launchArguments.firstIndex(of: "-tooltip.today_sport_selector.presentations.v3")!
        app.launchArguments[countIndex + 1] = "0"
        app.launch(); dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5),
                      "Fixture keyboard must clear before Today menu interactions")
        return app
    }

    @MainActor
    func testRunWithoutPlanDefaultsToFreeAndKeepsStartReady() {
        let app = launchControls()
        // Clear the fixture authentication keyboard before testing dock hit targets.
        app.terminate(); app.launch(); dismissFixturePermissionAlerts(app)
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, "Set goal")
        XCTAssertTrue(app.buttons["tab.start"].isEnabled)
        tapStableElement(app.buttons["activity.goal.edit"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.mode.freestyle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["activity.goal.mode.freestyle"].isSelected)
        XCTAssertFalse(app.buttons["activity.goal.mode.planned"].exists, "No empty Planned goal")
        tapStableElement(app.buttons["activity.goal.mode.time"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.done"].waitForExistence(timeout: 5))
        commitLaunchGoal(in: app)
        selectLaunchMode("freestyle", in: app)
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, "Set goal")
        capture(app, "Run without a scheduled workout remains ready to start")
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
        app.buttons["activity.options.watch"].tap()
        let watch = app.buttons["activity.options.watch.available"]
        XCTAssertTrue(watch.waitForExistence(timeout: 5))
        let watchWasSelected = watch.isSelected
        app.buttons[watchWasSelected ? "activity.options.watch.phone" : "activity.options.watch.available"].tap()
        returnToActivityOptions(in: app)
        dismissMenu(app)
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
        let app = launchControls(extraArguments: ["-OutboundUITestPlannerCacheAccount", "dog-sports-ui-" + UUID().uuidString])
        for sport in ["run", "walk", "hike", "bike"] {
            selectLaunchSport(sport, in: app)
            XCTAssertEqual(app.buttons["activity.launch.workouts"].label.lowercased(), sport)
            openLaunchSettings(in: app)
            XCTAssertFalse(app.buttons["Auto Pause"].exists, "Motion auto-pause uses internal sport defaults")
            let dog = app.buttons["activity.options.companion"]
            XCTAssertTrue(dog.waitForExistence(timeout: 5), sport)
            let selected = dog.isSelected
            dog.tap()
            if sport == "run" {
                XCTAssertTrue(app.textFields["activity.dog.name"].waitForExistence(timeout: 5))
                returnToActivityOptions(in: app)
            }
            XCTAssertEqual(dog.isSelected, !selected)
            dog.tap(); dismissMenu(app)
        }
        openLaunchSettings(in: app)
        app.segmentedControls["activity.options.environment"].buttons["Indoor"].tap()
        XCTAssertTrue(app.segmentedControls["activity.options.environment"].buttons["Indoor"].isSelected)
        app.segmentedControls["activity.options.environment"].buttons["Outdoor"].tap()
        dismissMenu(app)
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
    func testBikeRouteDisabledAndRunRouteRemainsAvailable() {
        let app = launchSportTipFixture()
        let tip = app.buttons.matching(identifier: "activity.sport.tip").firstMatch
        if tip.waitForExistence(timeout: 5) { tapStableElement(tip, in: app) }
        selectLaunchSport("bike", in: app)
        let route = app.buttons["activity.launch.route"]
        XCTAssertTrue(route.exists)
        XCTAssertFalse(route.isEnabled, "Bike keeps Route visible and unavailable")
        capture(app, "Bike with disabled Route")
        // A tap on the disabled control cannot open route selection.
        route.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertFalse(app.navigationBars["Route"].exists)
        XCTAssertFalse(app.buttons["loop.close"].exists)
        selectLaunchSport("run", in: app)
        XCTAssertTrue(route.isEnabled, "Run route entry remains available")
        capture(app, "Run Route remains enabled")
        route.tap()
        let destination = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.navigationBars["Route"].exists || app.buttons["loop.close"].exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [destination], timeout: 8), .completed)
    }

    @MainActor
    func testActivityOptionsSheetEverySportAppliesImmediatelyAndRetainsDone() {
        let app = launchOptionsFixture()
        for sport in ["run", "walk", "hike", "bike"] {
            selectLaunchSport(sport, in: app)
            openLaunchSettings(in: app)
            let environment = app.segmentedControls["activity.options.environment"]
            let outdoor = environment.buttons["Outdoor"]
            let indoor = environment.buttons["Indoor"]
            XCTAssertTrue(outdoor.waitForExistence(timeout: 5))
            let pause = app.buttons["activity.options.pause_at_goal"]
            XCTAssertTrue(pause.isHittable, "Pause at goal stays editable before choosing a goal")
            let pauseWasSelected = pause.isSelected
            pause.tap()
            let pauseToggled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in pause.isSelected != pauseWasSelected }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [pauseToggled], timeout: 5), .completed)
            pause.tap()
            let pauseRestored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in pause.isSelected == pauseWasSelected }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [pauseRestored], timeout: 5), .completed)
            let aiCoach = app.buttons["activity.options.ai_coach"]
            if sport == "run" {
                XCTAssertTrue(aiCoach.isHittable, "Running keeps AI Coach available in the root settings group")
                let wasSelected = aiCoach.isSelected
                aiCoach.tap()
                let toggled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in aiCoach.isSelected != wasSelected }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [toggled], timeout: 5), .completed)
                aiCoach.tap()
                let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in aiCoach.isSelected == wasSelected }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed)
                capture(app, "Running Activity options retains AI Coach")
            } else {
                XCTAssertFalse(aiCoach.exists, "AI Coach retains running-only eligibility")
            }
            XCTAssertEqual(outdoor.frame.midY, indoor.frame.midY, accuracy: 1)
            for choice in [indoor, indoor, outdoor] {
                choice.tap()
                expectSelected(choice)
                XCTAssertTrue(app.buttons["activity.options.done"].exists)
            }
            capture(app, "Compact Activity options \(sport)")
            indoor.tap()
            app.buttons["activity.options.done"].tap()
            XCTAssertTrue(app.buttons["activity.options.done"].waitForNonExistence(timeout: 5))
            openLaunchSettings(in: app)
            expectSelected(indoor)
            outdoor.tap()
            app.buttons["activity.options.done"].tap()
        }
    }

    @MainActor
    func testActivityOptionsFittedGroupsChildExpansionAndPinnedDone() {
        let app = launchOptionsFixture()
        selectLaunchSport("run", in: app)
        openLaunchSettings(in: app)
        let done = app.buttons["activity.options.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let simulation = app.buttons["activity.options.simulation"]
        let fitted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            simulation.isHittable && app.frame.maxY - simulation.frame.maxY < 100
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [fitted], timeout: 10), .completed, "The root should fit its content without a blank half-sheet")
        XCTAssertLessThanOrEqual(simulation.frame.maxY, app.scrollViews["activity.options.sheet"].frame.maxY + 1, "Fitted content must clear the viewport edge")
        let rootHeaderY = done.frame.minY
        let environment = app.segmentedControls["activity.options.environment"]
        let shoes = app.buttons["activity.options.shoes"]
        let watch = app.buttons["activity.options.watch"]
        let challenge = app.buttons["activity.options.challenge"]
        let group = app.buttons["activity.options.group"]
        XCTAssertEqual(shoes.frame.minX, environment.frame.minX, accuracy: 2)
        XCTAssertEqual(challenge.frame.minX, shoes.frame.minX, accuracy: 2)
        XCTAssertEqual(watch.frame.minX - shoes.frame.maxX, 8, accuracy: 2)
        XCTAssertGreaterThan(shoes.frame.minY, max(environment.frame.maxY, app.buttons["activity.options.companion"].frame.maxY))
        capture(app, "Two leading groups with content-fitted root")
        watch.tap()
        XCTAssertTrue(app.navigationBars["Apple Watch"].waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable, "Done remains pinned on child screens")
        XCTAssertLessThan(done.frame.minY, rootHeaderY - 80, "Child navigation expands beyond the compact root")
        capture(app, "Expanded Watch child with pinned Done")
        returnToActivityOptions(in: app)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in abs(done.frame.minY - rootHeaderY) < 4 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 8), .completed)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(done.isHittable)
        capture(app, "Options retained after orientation request")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(environment.waitForExistence(timeout: 5))
        group.tap()
        XCTAssertTrue(app.navigationBars["Join group run"].waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        app.navigationBars["Join group run"].swipeDown()
        XCTAssertTrue(app.navigationBars["Join group run"].exists)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "Done on a child closes the options sheet")
    }

    @MainActor
    func testActivityOptionsWatchExplicitChoicesPersistAcrossRelaunch() {
        let app = launchOptionsFixture()
        for enabled in [false, true] {
            openLaunchSettings(in: app)
            app.buttons["activity.options.watch"].tap()
            let choice = app.buttons[enabled ? "activity.options.watch.available" : "activity.options.watch.phone"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
            expectSelected(choice)
            choice.tap()
            expectSelected(choice)
            capture(app, "Explicit Watch preference \(enabled)")
            returnToActivityOptions(in: app)
            XCTAssertTrue(app.buttons["activity.options.watch"].label.contains(enabled ? "Use when available" : "iPhone only"))
            app.buttons["activity.options.done"].tap()
            app.terminate(); app.launch(); dismissFixturePermissionAlerts(app)
            openLaunchSettings(in: app)
            app.buttons["activity.options.watch"].tap()
            expectSelected(choice)
            capture(app, "Watch preference persisted after cold launch \(enabled)")
            returnToActivityOptions(in: app)
            app.buttons["activity.options.done"].tap()
        }
    }

    @MainActor
    func testActivityOptionsShoesChallengeAndGroupReturnToSheet() {
        let app = launchOptionsFixture()
        openLaunchSettings(in: app)
        app.buttons["activity.options.shoes"].tap()
        let names = ["Options Shoe One", "Options Shoe Two"]
        app.buttons["New Shoe"].tap()
        XCTAssertTrue(app.navigationBars["Add Shoe"].waitForExistence(timeout: 5))
        app.navigationBars["Add Shoe"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Shoes"].waitForExistence(timeout: 5))
        for name in names {
            app.buttons["New Shoe"].tap()
            XCTAssertTrue(app.navigationBars["Add Shoe"].waitForExistence(timeout: 5))
            let search = app.textFields["Search brand or model"]
            search.tap(); search.typeText(name)
            app.navigationBars["Add Shoe"].buttons["Add"].tap()
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5))
            app.buttons[name].tap()
            expectSelected(app.buttons[name])
        }
        capture(app, "Compact options shoes reflect live additions and selection")
        returnToActivityOptions(in: app)
        XCTAssertTrue(app.buttons["activity.options.shoes"].label.contains(names[1]))
        app.buttons["activity.options.challenge"].tap()
        XCTAssertTrue(app.navigationBars["Live challenge"].waitForExistence(timeout: 5))
        app.buttons["2-minute lift"].tap()
        expectSelected(app.buttons["2-minute lift"])
        capture(app, "Direct Live challenge options")
        returnToActivityOptions(in: app)
        app.buttons["activity.options.group"].tap()
        XCTAssertTrue(app.navigationBars["Join group run"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Invite link or token"].isHittable)
        XCTAssertFalse(app.buttons["Review invite"].isEnabled)
        XCTAssertTrue(app.buttons["Scan code"].isHittable)
        XCTAssertFalse(app.buttons["Run together now"].exists)
        capture(app, "Join group run directly opens existing invite form")
        let invite = app.textFields["Invite link or token"]
        invite.tap()
        invite.typeText("invalid-test-invite")
        app.buttons["Review invite"].tap()
        XCTAssertTrue(app.buttons["Join and share live map"].waitForExistence(timeout: 5))
        capture(app, "Existing consent required before submitting an invite")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(invite.waitForExistence(timeout: 5))
        XCTAssertEqual(invite.value as? String, "invalid-test-invite")
        swipeOptionsDown(from: app.navigationBars["Join group run"], in: app)
        XCTAssertTrue(app.buttons["activity.options.done"].waitForNonExistence(timeout: 5), "Idle Group child can swipe-dismiss Activity options")
    }

    @MainActor
    func testActivityOptionsOutsideTapAndNativeSwipeDismissWithoutChangingPreferences() {
        let app = launchOptionsFixture()
        selectLaunchSport("run", in: app)
        openLaunchSettings(in: app)
        let done = app.buttons["activity.options.done"]
        let indoor = app.segmentedControls["activity.options.environment"].buttons["Indoor"]
        indoor.tap()
        expectSelected(indoor)
        capture(app, "Fitted Activity options before outside dismissal")
        let outside = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: max(100, done.frame.minY - 100)))
        XCTAssertGreaterThan(done.frame.minY, 200, "Fitted sheet exposes a real backdrop")
        outside.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        capture(app, "Today after outside tap is consumed by options backdrop")
        openLaunchSettings(in: app)
        expectSelected(indoor)
        swipeOptionsDown(from: app.navigationBars["Activity options"], in: app)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "Native swipe dismisses from fitted height")
        openLaunchSettings(in: app)
        app.buttons["activity.options.shoes"].tap()
        XCTAssertTrue(app.buttons["New Shoe"].waitForExistence(timeout: 5))
        capture(app, "Expanded Shoes before native swipe dismissal")
        swipeOptionsDown(from: app.navigationBars["Shoes"], in: app)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "Native swipe dismisses full-height child")
        openLaunchSettings(in: app)
        expectSelected(indoor)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testActivityOptionsPreservesActionRailAcrossDismissalPaths() {
        let app = launchOptionsFixture()
        let toggle = app.buttons["today.overflow"]
        let photo = app.buttons["today.action_rail.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        let toggleFrame = toggle.frame
        let photoFrame = photo.frame
        capture(app, "Expanded action rail before Activity options")

        for dismissal in ["Done", "Backdrop", "Swipe"] {
            openLaunchSettings(in: app)
            let done = app.buttons["activity.options.done"]
            XCTAssertTrue(done.isHittable)
            // Native sheets isolate background accessibility. Inspect the rail in
            // these screenshots rather than exposing background modal actions.
            capture(app, "Action rail behind Activity options before \(dismissal)")
            switch dismissal {
            case "Done": done.tap()
            case "Backdrop":
                XCTAssertGreaterThan(done.frame.minY, 200)
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                    dx: app.frame.midX, dy: max(100, done.frame.minY - 100))).tap()
            default:
                swipeOptionsDown(from: app.navigationBars["Activity options"], in: app)
            }
            XCTAssertTrue(done.waitForNonExistence(timeout: 5))
            XCTAssertTrue(photo.waitForExistence(timeout: 5))
            XCTAssertEqual(toggle.value as? String, "Expanded")
            XCTAssertEqual(toggle.frame, toggleFrame, "Options dismissal preserves the rail anchor")
            XCTAssertEqual(photo.frame, photoFrame, "Options dismissal preserves action positions")
            capture(app, "Unchanged expanded rail after \(dismissal)")
        }

        toggle.tap()
        XCTAssertTrue(photo.waitForNonExistence(timeout: 5))
        openLaunchSettings(in: app)
        capture(app, "Collapsed action rail behind Activity options")
        app.buttons["activity.options.done"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "Collapsed")
        XCTAssertFalse(photo.exists)
        XCTAssertEqual(toggle.frame, toggleFrame)
    }

    @MainActor
    func testActivityOptionsAtAccessibilityTextSize() {
        let app = launchOptionsFixture(largeText: true)
        openLaunchSettings(in: app)
        let environment = app.segmentedControls["activity.options.environment"]
        let outdoor = environment.buttons["Outdoor"]
        let indoor = environment.buttons["Indoor"]
        XCTAssertTrue(indoor.waitForExistence(timeout: 5))
        XCTAssertEqual(outdoor.frame.midY, indoor.frame.midY, accuracy: 1)
        XCTAssertLessThanOrEqual(environment.frame.maxX, app.frame.maxX)
        XCTAssertTrue(outdoor.isHittable)
        XCTAssertTrue(indoor.isHittable)
        indoor.tap()
        expectSelected(indoor)
        let done = app.buttons["activity.options.done"]
        XCTAssertTrue(done.isHittable)
        XCTAssertLessThan(done.frame.minY, 150, "Largest text expands to the available presentation height")
        let headerFrame = done.frame
        capture(app, "Two groups at largest accessibility text")
        reveal(app.buttons["activity.options.group"], in: app)
        XCTAssertTrue(app.buttons["activity.options.group"].isHittable)
        XCTAssertEqual(done.frame, headerFrame, "Done stays pinned while options scroll")
        done.tap()
    }

    @MainActor private func swipeOptionsDown(from header: XCUIElement, in app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: header.frame.midX, dy: header.frame.midY))
        let end = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: header.frame.midX, dy: app.frame.maxY - 24))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    @MainActor private func launchOptionsFixture(largeText: Bool = false) -> XCUIApplication {
        let app = launchSportTipFixture(largeText: largeText, overrideLaunchPreferences: false)
        let tip = app.buttons.matching(identifier: "activity.sport.tip").firstMatch
        if tip.waitForExistence(timeout: 5) { tapStableElement(tip, in: app) }
        return app
    }

    @MainActor private func returnToActivityOptions(in app: XCUIApplication) {
        let back = app.navigationBars.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Activity options", "Back")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.segmentedControls["activity.options.environment"].waitForExistence(timeout: 5))
    }

    @MainActor private func expectSelected(_ element: XCUIElement) {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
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
            let pause = app.buttons["activity.options.pause_at_goal"]
            XCTAssertTrue(pause.waitForExistence(timeout: 5))
            let selected = pause.isSelected
            pause.tap(); openLaunchSettings(in: app)
            XCTAssertEqual(pause.isSelected, !selected)
            pause.tap()
            dismissMenu(app)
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
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Shoes")).firstMatch.tap()
        if app.buttons["New Shoe"].waitForExistence(timeout: 1) { app.buttons["New Shoe"].tap() }
        XCTAssertTrue(app.navigationBars["Add Shoe"].waitForExistence(timeout: 5))
        app.navigationBars["Add Shoe"].buttons["Cancel"].tap()
        returnToActivityOptions(in: app)
        dismissMenu(app)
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
        openLaunchSettings(in: app)
        app.buttons["activity.options.group"].tap()
        XCTAssertTrue(app.navigationBars["Join group run"].waitForExistence(timeout: 5))
        returnToActivityOptions(in: app)
        dismissMenu(app)
        app.buttons["today.action_rail.photo"].tap()
        let close = app.buttons["activity.photo.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Take photo"].isHittable)
        close.tap()
        XCTAssertTrue(app.buttons["today.overflow"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTodayActionRailToggleOutsidePhotoAndRestart() {
        let app = launchControls()
        let toggle = app.buttons["today.overflow"]
        let photo = app.buttons["today.action_rail.photo"]
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "Expanded")
        XCTAssertTrue(photo.isHittable, "New preferences default expanded")
        XCTAssertTrue(app.buttons["today.conditions"].isHittable)
        XCTAssertTrue(app.buttons["today.inbox"].isHittable)
        let initialToggleFrame = toggle.frame
        let initialPhotoFrame = photo.frame
        XCTAssertEqual(initialToggleFrame.midY, app.buttons["today.inbox"].frame.midY, accuracy: 2,
            "Rail toggle stays aligned with the independent weather/inbox capsule")
        XCTAssertGreaterThan(initialToggleFrame.minX, app.buttons["today.inbox"].frame.maxX,
            "The native toolbar reserves trailing space for the rail")
        let stretch = app.buttons["today.stretch"]
        XCTAssertTrue(stretch.isHittable)
        XCTAssertGreaterThan(stretch.frame.minY, toggle.frame.maxY)
        XCTAssertLessThan(stretch.frame.maxY, photo.frame.minY)
        capture(app, "Today bare rail initially expanded with Stretch")
        stretch.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        capture(app, "Moved Stretch opens existing standalone flow")
        app.buttons["Done"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "Expanded")
        Thread.sleep(forTimeInterval: 3.6)
        XCTAssertEqual(photo.frame, initialPhotoFrame, "Hints must not move icon actions")
        capture(app, "Today rail icons after hint timeout")
        let mapStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.3))
        mapStart.tap()
        mapStart.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.4)))
        XCTAssertTrue(photo.isHittable, "Map taps and drags never dismiss persistent tools")
        capture(app, "Today map after drag with expanded rail")
        toggle.tap()
        XCTAssertTrue(photo.waitForNonExistence(timeout: 3))
        XCTAssertFalse(stretch.exists)
        XCTAssertEqual(toggle.frame, initialToggleFrame, "Chevron remains fixed while collapsing")
        capture(app, "Today collapsed rail fixed top anchor")
        app.terminate(); app.launch()
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "Collapsed")
        XCTAssertFalse(photo.exists)
        toggle.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertEqual(toggle.value as? String, "Expanded")
        XCTAssertTrue(photo.isHittable)
        // Rapid toggles cancel prior hint timers without changing final preference.
        toggle.tap(); toggle.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        photo.tap()
        XCTAssertTrue(app.buttons["activity.photo.close"].waitForExistence(timeout: 5))
        app.buttons["activity.photo.close"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "Expanded")
        app.buttons["tab.me"].tap(); app.buttons["tab.today"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        app.buttons["today.action_rail.group"].tap()
        XCTAssertTrue(app.navigationBars["Run together"].waitForExistence(timeout: 5))
        capture(app, "Rail group action opens existing setup")
        app.buttons["group.setup.close"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "Expanded")
        capture(app, "Expanded preference restored after group return")
    }

    @MainActor
    func testTodayActionRailPhotoCapturePreviewRetakeRemove() {
        let app = launchControls()
        app.terminate()
        app.launchArguments.append("-OutboundUITestPhotoEditing")
        app.launch()
        let toggle = app.buttons["today.overflow"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        app.buttons["today.action_rail.photo"].tap()
        XCTAssertTrue(app.buttons["Take photo"].waitForExistence(timeout: 5))
        app.buttons["Take photo"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let photo = app.buttons["today.action_rail.photo"]
        XCTAssertEqual(photo.label, "View photo")
        XCTAssertEqual(photo.value as? String, "Photo added")
        capture(app, "Retained photo thumbnail in rail")
        photo.tap()
        XCTAssertTrue(app.navigationBars["Activity photo"].waitForExistence(timeout: 5))
        capture(app, "Retained pre-activity preview")
        app.buttons["Retake"].tap()
        XCTAssertTrue(app.buttons["Take photo"].waitForExistence(timeout: 5))
        app.buttons["Take photo"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        photo.tap()
        XCTAssertTrue(app.buttons["Remove"].waitForExistence(timeout: 5))
        app.buttons["Remove"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(photo.label, "Take photo")
        capture(app, "Removed photo restores camera icon")
    }

    @MainActor
    func testTodayActionRailReduceTransparency() throws {
        let app = launchControls()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let accessibility = settings.cells["Accessibility"]
        for _ in 0..<6 where !accessibility.isHittable { settings.swipeUp() }
        guard accessibility.exists else {
            throw XCTSkip("Simulator Settings exposes no Accessibility entry; system transparency fallback check was not performed")
        }
        XCTAssertTrue(accessibility.isHittable)
        accessibility.tap()
        settings.cells["Display & Text Size"].tap()
        let reduceTransparency = settings.switches["Reduce Transparency"]
        for _ in 0..<4 where !reduceTransparency.isHittable { settings.swipeUp() }
        XCTAssertTrue(reduceTransparency.isHittable)
        let original = reduceTransparency.value as? String
        if original != "1" { reduceTransparency.tap() }
        XCTAssertEqual(reduceTransparency.value as? String, "1")
        capture(settings, "System Reduce Transparency enabled")
        app.activate()
        XCTAssertTrue(app.buttons["today.action_rail.photo"].waitForExistence(timeout: 5))
        capture(app, "Opaque action rail under Reduce Transparency")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.3)).tap()
        settings.activate()
        if original != "1" { reduceTransparency.tap() }
        settings.terminate()
        app.activate()
    }

    @MainActor private func environmentRoot(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", title, "\(title) ›")).firstMatch
    }

    @MainActor private func selectedEnvironment(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND selected == true", title)).firstMatch
    }

    @MainActor
    func testTodayActivityCardThreeContexts() throws {
        continueAfterFailure = false
        for linked in [true, false] {
            let fixture = try GroupRecoveryFixture()
            defer { fixture.stop() }
            let app = launchControls(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(),
                "-OutboundTodayGroupJoinUITest"] + (linked ? [] : ["-OutboundTodayUnlinkedCardUITest"]))
            let card = app.buttons["today.group.card"]
            XCTAssertTrue(card.waitForExistence(timeout: 15), app.debugDescription)
            XCTAssertTrue(app.buttons["today.group.join"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["tab.start"].isEnabled)
            XCTAssertEqual(app.staticTexts["Golden Gate Community"].exists, linked)
            capture(app, linked ? "Today scheduled linked group" : "Today scheduled no linked group")
            card.tap()
            XCTAssertTrue(app.navigationBars["Recovery group run"].waitForExistence(timeout: 8), app.debugDescription)
            app.terminate()
        }
        let fixture = try GroupRecoveryFixture(adhocLobby: true)
        defer { fixture.stop() }
        let app = launchControls(extraArguments: ["-OutboundAPIBaseURL", try fixture.start()])
        let overflow = app.buttons["today.overflow"]
        XCTAssertTrue(overflow.waitForExistence(timeout: 10))
        if !app.buttons["today.action_rail.group"].isHittable { overflow.tap() }
        app.buttons["today.action_rail.group"].tap()
        let create = app.buttons["group.setup.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 8))
        create.tap()
        XCTAssertTrue(app.buttons["group.setup.invite"].waitForExistence(timeout: 10))
        app.buttons["group.setup.close"].tap()
        let card = app.buttons["today.group.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.buttons["today.group.join"].exists)
        XCTAssertTrue(app.buttons["tab.start"].isEnabled)
        XCTAssertTrue(app.buttons["today.group.invite"].exists)
        capture(app, "Today ad hoc run together")
        app.buttons["today.group.invite"].tap()
        XCTAssertTrue(app.navigationBars["Run together"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.images["Run invitation QR code"].exists)
        app.buttons["group.setup.close"].tap()
        card.tap()
        XCTAssertTrue(app.navigationBars["Run together"].waitForExistence(timeout: 5))
        XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), 1)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
    }

    @MainActor
    func testTodayStandaloneScheduledRunWithPausedPlan() throws {
        // The older three-context preset is already active and bypasses the
        // calendar-day branch. Exercise scheduled direct-event network inputs.
        let now = Date()
        let day = try XCTUnwrap(Calendar.current.dateInterval(of: .day, for: now))
        let scheduledStart = now.addingTimeInterval(min(30 * 60, day.end.timeIntervalSince(now) / 2))
        let fixture = try GroupImprovementsFixture(standaloneActivity: true, scheduledStart: scheduledStart)
        defer { fixture.stop() }
        let account = "paused-standalone-" + UUID().uuidString
        let app = launchControls(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundGroupNetworkUITest", "-OutboundUITestPausedPlan",
            "-OutboundUITestPlannerCacheAccount", account,
            // Argument-domain defaults survive the fixture's persistent reset,
            // reproducing the legacy Finish-before-Save marker for this account.
            "-group.recording.completed.\(account)", "(fixture-event)"])
        let paused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Plan, paused"),
            object: app.buttons["tab.plan"])
        XCTAssertEqual(XCTWaiter.wait(for: [paused], timeout: 15), .completed)
        let card = app.buttons["today.group.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Golden Gate Community"].exists)
        XCTAssertTrue(app.buttons["tab.start"].isEnabled)
        let goal = app.buttons["activity.goal.edit"]
        XCTAssertEqual(goal.label, "Set goal")
        capture(app, "Today future scheduled standalone run with paused plan")

        card.tap()
        XCTAssertTrue(app.navigationBars["Weekly fixture activity"].waitForExistence(timeout: 8), app.debugDescription)
        capture(app, "Standalone Today card opens existing scheduled activity details")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(goal.label, "Set goal")

        selectLaunchMode("distance", in: app)
        let custom = app.textFields["activity.goal.custom"]
        tapStableElement(custom, in: app)
        if let value = custom.value as? String {
            custom.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        custom.typeText("7")
        commitLaunchGoal(in: app)
        let distanceGoal = goal.label
        XCTAssertTrue(distanceGoal.contains("7"), distanceGoal)
        XCTAssertTrue(card.exists)
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.staticTexts["Weekly fixture activity"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["tab.today"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(goal.label, distanceGoal)
        XCTAssertTrue(app.buttons["tab.start"].isEnabled)
        capture(app, "Standalone event survives Social return with independent distance goal")
    }

    @MainActor
    func testTodayGroupParticipationKeepsFreeAndDistanceGoals() throws {
        let fixture = try GroupRecoveryFixture()
        defer { fixture.stop() }
        let app = launchControls(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(), "-OutboundTodayGroupJoinUITest"])
        let join = app.buttons["today.group.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 15))
        XCTAssertEqual(join.value as? String, "1")
        XCTAssertEqual(join.label, "Leave")
        let goal = app.buttons["activity.goal.edit"]
        XCTAssertEqual(goal.label, "Set goal", "Joining an RSVP group must not create an event-title goal")
        XCTAssertEqual(app.buttons["tab.start"].label, "Start with Recovery group run")
        capture(app, "Joined group with independent Free goal")
        join.tap()
        XCTAssertEqual(join.label, "Join")
        XCTAssertEqual(goal.label, "Set goal")
        XCTAssertEqual(app.buttons["tab.start"].label, "Start")
        join.tap()
        XCTAssertEqual(goal.label, "Set goal")
        selectLaunchMode("distance", in: app)
        let custom = app.textFields["activity.goal.custom"]
        tapStableElement(custom, in: app)
        if let value = custom.value as? String {
            custom.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        custom.typeText("10")
        commitLaunchGoal(in: app)
        let distanceGoal = goal.label
        XCTAssertTrue(distanceGoal.contains("10"), distanceGoal)
        XCTAssertFalse(distanceGoal.contains("Recovery group run"))
        join.tap()
        XCTAssertEqual(goal.label, distanceGoal)
        join.tap()
        XCTAssertEqual(goal.label, distanceGoal)
        app.buttons["today.group.minimize"].tap()
        let chip = app.buttons["today.group.restore"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertEqual(chip.label, "Joined · Recovery group run")
        XCTAssertEqual(goal.label, distanceGoal)
        capture(app, "Joined group and independent 10K goal in existing dock")
        chip.tap()
        XCTAssertEqual(join.label, "Leave")
        XCTAssertEqual(goal.label, distanceGoal)
    }

    @MainActor
    func testTodayGroupCardMinimizeRestoreWithCollapsedRail() throws {
        continueAfterFailure = false
        for (linked, largeText) in [(true, false), (false, false), (true, true)] {
            let fixture = try GroupRecoveryFixture()
            defer { fixture.stop() }
            let app = launchControls(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(),
                "-OutboundTodayGroupJoinUITest"] + (linked ? [] : ["-OutboundTodayUnlinkedCardUITest"])
                + (largeText ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"] : []))
            XCTAssertTrue(app.buttons["today.group.card"].waitForExistence(timeout: 15))
            let join = app.buttons["today.group.join"]
            XCTAssertTrue(join.waitForExistence(timeout: 5))
            let joinValue = join.value as? String
            let sharing = app.switches["today.group.shareLocation"]
            XCTAssertTrue(sharing.waitForExistence(timeout: 5))
            XCTAssertTrue(waitForValue("1", element: sharing))
            sharing.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            XCTAssertTrue(waitForValue("0", element: sharing))
            let sharingRequests = fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event")
            if !app.buttons["today.action_rail.group"].isHittable { app.buttons["today.overflow"].tap() }
            capture(app, largeText ? "Large text linked group with expanded rail" : (linked ? "Linked group with expanded rail" : "Unlinked group with expanded rail"))
            XCTAssertTrue(app.buttons["today.group.minimize"].isHittable)
            app.buttons["today.group.minimize"].tap()
            if app.buttons["today.action_rail.group"].isHittable { app.buttons["today.overflow"].tap() }
            let restore = app.buttons["today.group.restore"]
            XCTAssertTrue(restore.waitForExistence(timeout: 5))
            XCTAssertTrue(restore.isHittable)
            XCTAssertFalse(app.buttons["today.group.card"].exists)
            XCTAssertFalse(app.buttons["today.action_rail.group"].isHittable)
            XCTAssertTrue(app.buttons["tab.start"].isEnabled)
            capture(app, linked ? "Minimized linked group with collapsed rail" : "Minimized unlinked group with collapsed rail")
            restore.tap()
            XCTAssertTrue(app.buttons["today.group.card"].waitForExistence(timeout: 5))
            XCTAssertEqual(join.value as? String, joinValue)
            XCTAssertEqual(sharing.value as? String, "0")
            XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), sharingRequests)
            XCTAssertTrue(app.buttons["tab.start"].isEnabled)
            capture(app, linked ? "Restored linked group" : "Restored unlinked group")
            if linked && !largeText {
                app.buttons["today.group.minimize"].tap()
                app.terminate()
                app.launchArguments.removeAll { $0 == "-OutboundUITestResetRecording" }
                app.launch()
                dismissFixturePermissionAlerts(app)
                XCTAssertTrue(app.buttons["today.group.card"].waitForExistence(timeout: 15), "A new Today presentation starts expanded")
                XCTAssertFalse(app.buttons["today.group.restore"].exists)
                XCTAssertEqual(app.switches["today.group.shareLocation"].value as? String, "0")
            }
            app.terminate()
        }
        let fixture = try GroupRecoveryFixture(adhocLobby: true)
        defer { fixture.stop() }
        let app = launchControls(extraArguments: ["-OutboundAPIBaseURL", try fixture.start()])
        if !app.buttons["today.action_rail.group"].isHittable { app.buttons["today.overflow"].tap() }
        app.buttons["today.action_rail.group"].tap()
        XCTAssertTrue(app.buttons["group.setup.create"].waitForExistence(timeout: 8))
        app.buttons["group.setup.create"].tap()
        XCTAssertTrue(app.buttons["group.setup.invite"].waitForExistence(timeout: 10))
        app.buttons["group.setup.close"].tap()
        XCTAssertTrue(app.buttons["today.group.minimize"].waitForExistence(timeout: 5))
        app.buttons["today.group.minimize"].tap()
        XCTAssertTrue(app.buttons["today.group.restore"].waitForExistence(timeout: 5))
        if !app.buttons["today.action_rail.group"].isHittable { app.buttons["today.overflow"].tap() }
        app.buttons["today.action_rail.group"].tap()
        XCTAssertTrue(app.navigationBars["Run together"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.images["Run invitation QR code"].exists)
        app.buttons["group.setup.close"].tap()
        XCTAssertTrue(app.buttons["today.group.restore"].waitForExistence(timeout: 5))
        if app.buttons["today.action_rail.group"].isHittable { app.buttons["today.overflow"].tap() }
        capture(app, "Minimized ad hoc room keeps separate restore chip")
        app.buttons["today.group.restore"].tap()
        XCTAssertTrue(app.buttons["today.group.invite"].waitForExistence(timeout: 5))
        XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), 1)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
    }

    @MainActor
    func testTodayRunningTogetherCardReopensExistingLocalLobby() throws {
        let fixture = try GroupRecoveryFixture(adhocLobby: true)
        fixture.setRoomClosed(true)
        let baseURL = try fixture.start()
        defer { fixture.stop() }
        for (index, appearance) in ["light", "dark"].enumerated() {
            let app = launchControls(extraArguments: [
                "-OutboundAPIBaseURL", baseURL,
                "-outbound_theme_v1", "electricLime",
                "-appearance_mode_v1", appearance,
                "-UIPreferredContentSizeCategoryName", index == 1 ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryL",
            ])
            let overflow = app.buttons["today.overflow"]
            XCTAssertTrue(overflow.waitForExistence(timeout: 10))
            if !app.buttons["today.action_rail.group"].isHittable { overflow.tap() }
            app.buttons["today.action_rail.group"].tap()
            let lobby = app.navigationBars["Run together"]
            XCTAssertTrue(lobby.waitForExistence(timeout: 5))
            let create = app.buttons["group.setup.create"]
            XCTAssertTrue(create.waitForExistence(timeout: 5))
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), index * 2)
            capture(app, "Group setup before Start now \(appearance)")
            let planLater = app.buttons["group.setup.plan_later"]
            for _ in 0..<6 where !planLater.isHittable { app.scrollViews["group.setup.scroll"].swipeUp() }
            XCTAssertTrue(planLater.isHittable)
            XCTAssertTrue(create.isHittable)
            capture(app, "Group setup reachable actions \(appearance)")
            planLater.tap()
            XCTAssertTrue(app.textFields["group.activity.title"].waitForExistence(timeout: 5))
            capture(app, "Group setup Plan for later \(appearance)")
            app.navigationBars["Plan an activity"].buttons["Close"].tap()
            XCTAssertTrue(create.waitForExistence(timeout: 5))
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), index * 2, "Planning and cancelling do not create a spontaneous room")
            let locationChoice = app.buttons["group.setup.share_map"]
            XCTAssertEqual(locationChoice.value as? String, "Off", "Sharing requires an explicit opt-in")
            for _ in 0..<8 where !locationChoice.isHittable || locationChoice.frame.minY < lobby.frame.maxY {
                app.scrollViews["group.setup.scroll"].swipeDown()
            }
            XCTAssertTrue(locationChoice.isHittable)
            XCTAssertGreaterThanOrEqual(locationChoice.frame.minY, lobby.frame.maxY)
            capture(app, "Group setup default location off \(appearance)")
            XCTAssertEqual(locationChoice.value as? String, "Off")
            fixture.setCreationFailure(true)
            create.tap()
            let errorToast = app.staticTexts.matching(NSPredicate(format: "label == %@", "Couldn’t start the group run. Try again."))
            XCTAssertTrue(errorToast.firstMatch.waitForExistence(timeout: 10))
            XCTAssertEqual(errorToast.count, 1, "Only the direct sheet presents failure feedback")
            for _ in 0..<6 where !create.isHittable || create.frame.maxY > errorToast.firstMatch.frame.minY {
                app.scrollViews["group.setup.scroll"].swipeUp()
            }
            XCTAssertTrue(create.isHittable)
            XCTAssertLessThanOrEqual(create.frame.maxY, errorToast.firstMatch.frame.minY, "Retry label must remain above transient feedback")
            XCTAssertTrue(errorToast.firstMatch.exists, "Retry remains reachable while failure feedback is visible")
            capture(app, "Group setup Create failure \(appearance)")
            fixture.setCreationFailure(false)
            create.tap()
            let invite = app.buttons["group.setup.invite"]
            XCTAssertTrue(invite.waitForExistence(timeout: 10))
            XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), index, "Even a newly created room requires explicit live-map opt-in")
            XCTAssertTrue(app.staticTexts["Location sharing is off. Close and tap Start to record your run."].exists)
            XCTAssertFalse(app.buttons["HoldToPause"].exists, "Opening a room does not start the personal recorder")
            XCTAssertTrue(app.scrollViews["group.setup.scroll"].staticTexts["Run together"].exists, "The saved canonical room title is visible")
            XCTAssertTrue(app.staticTexts["Participants"].exists)
            XCTAssertFalse(app.buttons["group.setup.coach"].exists, "The fixture account is not the event creator")
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), (index + 1) * 2)
            let invitationQR = app.images["Run invitation QR code"]
            XCTAssertTrue(invitationQR.isHittable, "Creation reveals the invitation rather than retaining the setup's scrolled action position")
            XCTAssertGreaterThanOrEqual(invitationQR.frame.minY, lobby.frame.maxY)
            capture(app, "Group setup invitation \(appearance)")
            if index == 1 {
                let grabber = lobby.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -8))
                grabber.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)))
                capture(app, "Group setup expanded large text QR")
            }
            app.buttons["live.group.activity"].tap()
            XCTAssertTrue(app.staticTexts["Alice Chen"].waitForExistence(timeout: 5))
            app.buttons["live.group.activity"].tap()
            invite.tap()
            let shareClose = app.buttons["Close"].firstMatch
            XCTAssertTrue(shareClose.waitForExistence(timeout: 5))
            capture(app, "Group setup native Invite share \(appearance)")
            shareClose.tap()
            app.buttons["group.setup.close"].tap()
            let chip = app.buttons["today.group.card"]
            XCTAssertTrue(chip.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(chip.frame.height, 44)
            chip.tap()
            XCTAssertTrue(lobby.waitForExistence(timeout: 5))
            XCTAssertTrue(invite.waitForExistence(timeout: 5))
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), (index + 1) * 2, "Reopening retains the existing room")
            let shareMap = app.buttons["group.setup.share_map"]
            for _ in 0..<4 where !shareMap.isHittable { app.scrollViews["group.setup.scroll"].swipeUp() }
            XCTAssertTrue(shareMap.isHittable)
            shareMap.tap()
            XCTAssertTrue(app.staticTexts["You’re ready. Close this and tap Start whenever you want to run."].waitForExistence(timeout: 10))
            XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), index + 1, "Only explicit map opt-in joins live sharing")
            XCTAssertFalse(app.buttons["HoldToPause"].exists)
            capture(app, "Group setup explicit map opt-in \(appearance)")
            lobby.buttons["End"].tap()
            XCTAssertTrue(app.alerts["End group run?"].waitForExistence(timeout: 5))
            app.alerts.buttons["Cancel"].tap()
            XCTAssertTrue(invite.exists)
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/ui-recovery-event/close"), index)
            lobby.buttons["End"].tap()
            app.alerts.buttons["End group run"].tap()
            XCTAssertTrue(app.staticTexts["This group run is closed. You can close this page and continue your activity."].waitForExistence(timeout: 5))
            XCTAssertFalse(create.exists, "Ending cannot create another room during this opening")
            capture(app, "Group setup ended \(appearance)")
            app.buttons["group.setup.close"].tap()
            app.terminate()
        }
    }

    @MainActor private func waitForValue(_ value: String, element: XCUIElement) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)], timeout: 10) == .completed
    }

    @MainActor private func launchControls(extraArguments: [String] = []) -> XCUIApplication {
        let tips = ["today_sport_selector", "theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        let app = launchFixtureApp(extraArguments: tips.flatMap { $0 == "today_sport_selector"
            ? ["-tooltip.\($0).presentations.v3", "3"]
            : ["-tooltip.\($0).dismissed.v1", "YES"] }
            + ["-OutboundUITestWeather", "-OutboundUITestResetActionRailPreferences", "-OutboundUITestLaunchControls", "-theme_discovery_tip_dismissed_v1", "YES", "-measurement_unit_system_v1", "metric"] + extraArguments,
            overrideLaunchPreferences: false)
        app.launchArguments.removeAll { $0 == "-OutboundUITestResetActionRailPreferences" }
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor private func verifyWatchSelection(_ selected: Bool, in app: XCUIApplication) {
        openLaunchSettings(in: app)
        app.buttons["activity.options.watch"].tap()
        XCTAssertEqual(app.buttons["activity.options.watch.available"].isSelected, selected)
        returnToActivityOptions(in: app)
        dismissMenu(app)
    }
    @MainActor private func dismissMenu(_ app: XCUIApplication) {
        let done = app.buttons["activity.options.done"]
        if done.exists { done.tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.3)).tap() }
    }
    @MainActor private func expectValue(_ button: XCUIElement, _ value: String) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }
    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
