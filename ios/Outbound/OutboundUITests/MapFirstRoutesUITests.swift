import XCTest

final class MapFirstRoutesUITests: XCTestCase {
    private let dismissedTips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        .flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor func testNamedRaceSearchPreviewSaveAndUsePreserveWorkout() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: true, routeFindFixture: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "named-find-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric"] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let goal = app.buttons["activity.goal.edit"].label
        if !app.buttons["Route"].isHittable { app.buttons["today.overflow"].tap() }
        app.buttons["Route"].tap()
        XCTAssertTrue(app.buttons["route.find.open"].waitForExistence(timeout: 20))
        app.buttons["route.find.open"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("Tokyo\n")
        let submitted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.bodies("POST /routes/find").contains { $0["q"] as? String == "Tokyo" && $0["near"] == nil && $0["targetDistanceM"] == nil }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [submitted], timeout: 10), .completed)
        XCTAssertTrue(app.staticTexts["Tokyo Marathon 2026"].waitForExistence(timeout: 10))
        capture(app, "Named race search independent of nearby GPS and workout distance")
        app.staticTexts["Tokyo Half 2026"].tap()
        XCTAssertTrue(app.staticTexts["Race-day access only"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["route.find.use"].isEnabled)
        XCTAssertTrue(app.descendants(matching: .any)["route.find.organizer"].firstMatch.isHittable)
        capture(app, "Race-day course preview gates navigation")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.staticTexts["Tokyo Marathon 2026"].tap()
        XCTAssertTrue(app.buttons["route.find.use"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["route.find.use"].isEnabled)
        XCTAssertTrue(fixture.bodies("PUT /routes/race-courses/tokyo-marathon/bookmark").isEmpty)
        app.buttons["route.find.save"].tap()
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.bodies("PUT /routes/race-courses/tokyo-marathon/bookmark").contains { $0["revisionId"] as? String == "revision-2026" }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 10), .completed)
        XCTAssertTrue(app.staticTexts["Route saved"].waitForExistence(timeout: 5))
        capture(app, "Verified course with separate Save and Use")
        app.buttons["route.find.use"].tap()
        // Explicit Use dismisses the finder and retains the existing workout goal.
        if app.buttons["loop.close"].waitForExistence(timeout: 3) { app.buttons["loop.close"].tap() }
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, goal)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        XCTAssertEqual(fixture.bodies("PUT /routes/race-courses/tokyo-marathon/bookmark").count, 1)
        capture(app, "Named race attached without changing workout or auto-bookmarking")
    }

    @MainActor func testSharedModesCustomizeAndWaypointDraftPreserveNearbyAndWorkout() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "shared-finder-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric"] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let originalGoal = app.buttons["activity.goal.edit"].label
        let route = app.buttons["Route"]
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Find"].exists)
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Create"].exists)
        XCTAssertTrue(app.buttons["route.find.open"].exists)
        XCTAssertTrue(app.buttons["route.find.saved"].exists)
        XCTAssertTrue(app.buttons["route.find.races"].exists)
        capture(app, "Shared Nearby map and persistent modes")
        app.buttons["loop.customize"].tap()
        XCTAssertTrue(app.buttons["loop.add_waypoint"].waitForExistence(timeout: 5))
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        XCTAssertFalse(app.buttons["Try again"].exists, "An unsearched Create draft uses Generate, including its spoken label")
        XCTAssertFalse(app.scrollViews["loop.cards"].exists, "An empty private draft reserves no comparison panel")
        XCTAssertTrue(app.buttons["loop.generate"].isHittable)
        let draftMap = app.descendants(matching: .any).matching(identifier: "loop.map").firstMatch
        XCTAssertGreaterThan(draftMap.frame.height, app.frame.height * 0.4)
        capture(app, "Private customization draft before generation")
        app.buttons["loop.add_waypoint"].tap()
        XCTAssertTrue(app.buttons["loop.waypoint_map"].waitForExistence(timeout: 5))
        app.buttons["loop.waypoint_map"].tap()
        let map = app.descendants(matching: .any).matching(identifier: "loop.map").firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["loop.settings"].exists)
        XCTAssertFalse(app.textFields["loop.start"].exists)
        XCTAssertFalse(app.buttons["loop.add_waypoint"].exists)
        XCTAssertTrue(app.buttons["loop.placement_cancel"].isHittable)
        capture(app, "Waypoint placement gives the map its controls space")
        app.buttons["loop.placement_cancel"].tap()
        XCTAssertTrue(app.buttons["Add waypoint"].waitForExistence(timeout: 5))
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        app.buttons["Add waypoint"].tap()
        app.buttons["loop.waypoint_map"].tap()
        XCTAssertTrue(app.buttons["loop.placement_cancel"].waitForExistence(timeout: 5))
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.35)).tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        capture(app, "Ordered waypoint draft chosen on map")
        app.buttons["Done"].tap()
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        app.buttons["Search places"].tap()
        XCTAssertTrue(app.buttons["Choose on map"].waitForExistence(timeout: 5))
        app.buttons["Choose on map"].tap()
        XCTAssertTrue(app.buttons["loop.placement_cancel"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["loop.settings"].exists)
        XCTAssertFalse(app.textFields["loop.start"].exists)
        capture(app, "Start placement keeps only its instruction and Cancel")
        app.buttons["loop.placement_cancel"].tap()
        XCTAssertTrue(app.textFields["loop.start"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["loop.waypoint"].firstMatch.exists, "Cancel preserves the committed waypoint")
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        chooseFinderMode("Nearby", in: app)
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        chooseFinderMode("Saved", in: app)
        XCTAssertTrue(app.buttons["route.find.filter.saved"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        XCTAssertFalse(app.buttons["Generate"].exists, "Saved never exposes generation")
        XCTAssertFalse(app.buttons["Try again"].exists)
        capture(app, "Saved mode retains library management")
        chooseFinderMode("Nearby", in: app)
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        app.buttons["loop.close"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Routes"].waitForExistence(timeout: 5))
        app.buttons["Routes"].tap()
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].waitForExistence(timeout: 20))
        chooseFinderMode("Create", in: app)
        app.buttons["loop.generate"].tap()
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 20))
        assertSettledCard(in: app, position: "1 of 3", title: "Loop 1")
        XCTAssertEqual(app.buttons["loop.use_route"].label, "Save")
        capture(app, "Social Create preview with private Save")
        app.buttons["loop.use_route"].tap()
        XCTAssertTrue(app.staticTexts["Route saved."].waitForExistence(timeout: 5))
        chooseFinderMode("Saved", in: app)
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 10))
        capture(app, "Social Saved private route without attachment")
        let generatedRequests = fixture.bodies("POST /routes/generate").count
        chooseFinderMode("Create", in: app)
        assertSettledCard(in: app, position: "1 of 3", title: "Loop 1")
        XCTAssertEqual(fixture.bodies("POST /routes/generate").count, generatedRequests)
        capture(app, "Create preview retained after Saved without generation")
        app.buttons["tab.today"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
    }

    @MainActor func testNearbyGenerateReturnAndUsePreserveWorkout() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "map-first-ui-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric",
            "-theme_discovery_tip_dismissed_v1", "YES"] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let originalGoal = app.buttons["activity.goal.edit"].label
        let route = app.buttons["Route"]
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        let title = app.staticTexts["Synthetic riverside trail"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), app.debugDescription)
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        XCTAssertEqual(app.staticTexts["loop.position"].label, "1 of 10", "Compact visible ordinal keeps its localized spoken position")
        XCTAssertFalse(app.buttons["More routes"].exists)
        XCTAssertLessThan(title.frame.maxX, app.staticTexts["loop.position"].frame.minX)
        XCTAssertFalse(app.buttons["Previous route"].exists)
        XCTAssertFalse(app.buttons["Next route"].exists)
        XCTAssertLessThanOrEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "loop.nearby_marker.")).count, 8)
        capture(app, "Selected whole Nearby route with quiet capped markers")
        let stableBoundary = app.textFields["loop.start"].frame.minY
        let searchBeforeSwipe = app.textFields["loop.start"].frame
        let pager = app.scrollViews["loop.cards"]
        let headerY = (title.frame.midY - pager.frame.minY) / pager.frame.height
        pager.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: headerY))
            .press(forDuration: 0.05, thenDragTo: pager.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: headerY)))
        assertSettledCard(in: app, position: "2 of 10", title: "Synthetic alternative 1")
        XCTAssertEqual(app.textFields["loop.start"].frame, searchBeforeSwipe, "The pinned search row must not page with the card")
        XCTAssertEqual(app.buttons.matching(identifier: "loop.use_route").count, 1, "Only the settled card exposes an actionable Use")
        XCTAssertEqual(app.staticTexts["loop.position"].label, "2 of 10")
        XCTAssertEqual(app.textFields["loop.start"].frame.minY, stableBoundary, accuracy: 2, "Extra start-offset detail must stay inside the stable card")
        capture(app, "Selected alternate whole route refocused")
        app.scrollViews["loop.candidate.1"].swipeRight()
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        XCTAssertEqual(app.staticTexts["loop.position"].label, "1 of 10")
        XCTAssertFalse(app.buttons["route.public.entry"].exists)
        XCTAssertTrue(app.staticTexts["Synthetic public map source"].exists)
        XCTAssertLessThan(app.buttons["loop.settings"].frame.maxY, app.textFields["loop.start"].frame.minY)
        app.buttons["loop.settings"].tap()
        app.buttons["Distance"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertEqual(app.textFields["loop.start"].frame.midY, app.buttons["loop.generate"].frame.midY, accuracy: 2)
        XCTAssertLessThan(app.textFields["loop.start"].frame.maxX, app.buttons["loop.generate"].frame.minX)
        XCTAssertFalse(app.navigationBars["Route"].exists)
        XCTAssertGreaterThanOrEqual(app.buttons["loop.generate"].frame.width, 44)
        XCTAssertGreaterThanOrEqual(app.buttons["loop.nearby"].frame.width, 44)
        XCTAssertTrue(app.buttons["loop.close"].exists)
        XCTAssertEqual(app.buttons["loop.generate"].label, "Generate")
        XCTAssertEqual(app.buttons["loop.nearby"].label, "Nearby routes")
        let priorDiscoveryCount = fixture.bodies("POST /routes/public-routes").count
        chooseRadius("5 km", in: app)
        capture(app, "Nearby radius draft in Route Options")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["1 of 10"].exists)
        XCTAssertEqual(fixture.bodies("POST /routes/public-routes").count, priorDiscoveryCount)
        let card = app.scrollViews["loop.candidate.0"]
        fixture.delayPublicRoutes(3)
        let before = title.frame
        app.buttons["loop.my_location"].tap()
        XCTAssertFalse(app.buttons["loop.use_route"].isEnabled)
        XCTAssertTrue(title.exists, "Current Location must retain the visible route card")
        XCTAssertEqual(title.frame.minY, before.minY, accuracy: 2, "Current Location must not shift the card")
        capture(app, "Current location retains route card during replacement")
        XCTAssertTrue(app.buttons["loop.use_route"].waitForExistence(timeout: 10))
        let usable = NSPredicate(format: "enabled == true")
        expectation(for: usable, evaluatedWith: app.buttons["loop.use_route"])
        waitForExpectations(timeout: 10)
        XCTAssertTrue(card.exists)
        XCTAssertEqual(title.frame.minY, before.minY, accuracy: 2)
        capture(app, "Current location route card after replacement")
        capture(app, "Map first nearby whole public route")
        fixture.delayGeneration(6)
        let generationCardFrame = card.frame
        let generationTitleFrame = title.frame
        app.buttons["loop.generate"].tap()
        XCTAssertTrue(title.exists, "Generate keeps the prior Nearby card until results settle")
        XCTAssertTrue(app.staticTexts["Synthetic public map source"].exists, "Nearby credit stays with its retained preview")
        XCTAssertFalse(app.buttons["loop.use_route"].isEnabled, "The retained preview is read-only during generation")
        XCTAssertEqual(card.frame.minY, generationCardFrame.minY, accuracy: 2)
        XCTAssertEqual(card.frame.height, generationCardFrame.height, accuracy: 2)
        XCTAssertEqual(title.frame.minY, generationTitleFrame.minY, accuracy: 2)
        XCTAssertEqual(app.textFields["loop.start"].frame.minY, stableBoundary, accuracy: 2)
        capture(app, "Generate retains Nearby sheet and source while loading")
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 20), app.debugDescription)
        assertSettledCard(in: app, position: "1 of 3", title: "Loop 1")
        XCTAssertFalse(title.exists)
        XCTAssertEqual(app.textFields["loop.start"].frame.minY, stableBoundary, accuracy: 2, "Removing public attribution must not move card/control boundary")
        XCTAssertEqual(fixture.bodies("POST /routes/generate").count, 1)
        XCTAssertEqual(card.frame.minY, generationCardFrame.minY, accuracy: 2)
        XCTAssertEqual(card.frame.height, generationCardFrame.height, accuracy: 2)
        capture(app, "Generated only route comparison")
        XCTAssertFalse(app.buttons["More routes"].exists)
        let generate = app.buttons["loop.generate"]
        XCTAssertTrue(generate.isEnabled)
        fixture.failGeneration()
        generate.tap()
        XCTAssertEqual(app.staticTexts["loop.card_title"].label, "Loop 1", "Generate keeps the displayed Generated card")
        XCTAssertFalse(app.buttons["loop.use_route"].isEnabled)
        XCTAssertEqual(card.frame.minY, generationCardFrame.minY, accuracy: 2)
        XCTAssertEqual(app.textFields["loop.start"].frame.minY, stableBoundary, accuracy: 2)
        capture(app, "Generate refresh retains Generated sheet while loading")
        expectation(for: usable, evaluatedWith: app.buttons["loop.use_route"])
        waitForExpectations(timeout: 20)
        assertSettledCard(in: app, position: "1 of 3", title: "Loop 1")
        XCTAssertFalse(title.exists, "A failed generation must not revive a Nearby route as Generated")
        XCTAssertEqual(card.frame.minY, generationCardFrame.minY, accuracy: 2)
        capture(app, "Failed Generate refresh settles on safe Generated fallback without sheet jump")
        fixture.delayGeneration(2)
        let generatedRequests = fixture.bodies("POST /routes/generate").count
        chooseRadius("5 km", in: app)
        app.buttons["Done"].tap()
        assertSettledCard(in: app, position: "1 of 3", title: "Loop 1")
        XCTAssertTrue(app.buttons["loop.use_route"].isEnabled)
        XCTAssertEqual(fixture.bodies("POST /routes/generate").count, generatedRequests)
        chooseFinderMode("Nearby", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["1 of 9"].exists, "The smaller radius excludes the whole trail about 7.5 km from Start")
        XCTAssertTrue(app.buttons["loop.use_route"].isEnabled)
        capture(app, "Nearby restored after generation")
        app.buttons["loop.use_route"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Synthetic riverside trail,")).firstMatch.exists)
        capture(app, "Whole route attached with time workout preserved")
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        app.buttons["loop.generate"].tap()
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 20))
        app.buttons["loop.use_route"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].exists)
        chooseFinderMode("Nearby", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Reopening an attached generated route must still discover actual Nearby routes")
        let reopenedPosition = app.staticTexts["loop.position"]
        XCTAssertTrue(reopenedPosition.waitForExistence(timeout: 5))
        let reopenedTotal = try XCTUnwrap(reopenedPosition.label.split(separator: " ").last)
        capture(app, "Nearby discovery after reopening generated attachment")
        app.scrollViews["loop.candidate.0"].swipeLeft()
        assertSettledCard(in: app, position: "2 of \(reopenedTotal)")
        app.scrollViews["loop.candidate.1"].swipeRight()
        assertSettledCard(in: app, position: "1 of \(reopenedTotal)", title: "Synthetic riverside trail")
        openFinderOptions(in: app)
        let reopenedRadius = app.buttons["loop.nearby_radius"]
        XCTAssertTrue(reopenedRadius.waitForExistence(timeout: 5))
        XCTAssertTrue(reopenedRadius.label.contains("10 km") || reopenedRadius.value as? String == "10 km", reopenedRadius.debugDescription)
        app.buttons["Cancel"].tap()
        let startInput = app.textFields["loop.start"]
        startInput.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        startInput.typeText("Bellevue")
        let typedDraft = startInput.value as? String
        let keyboardScreenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        keyboardScreenshot.name = "Map first start input with keyboard and compact leading inset"
        keyboardScreenshot.lifetime = .keepAlways
        add(keyboardScreenshot)
        let map = app.descendants(matching: .any)["loop.map"].firstMatch
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.3)).tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(startInput.value as? String, typedDraft, "Background dismissal preserves the search draft")
        startInput.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.scrollViews["loop.candidate.0"].swipeDown()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(startInput.value as? String, typedDraft, "Downward card scrolling preserves the search draft")
        capture(app, "Route keyboard dismissed by downward card scrolling")
        startInput.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        submitStartSearch(in: app)
        XCTAssertTrue(app.buttons["Choose on map"].waitForExistence(timeout: 5), "Keyboard Search retains the existing place-picker submission")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.navigationBars["Start"].buttons["Close"].tap()
        app.buttons["loop.close"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
        XCTAssertEqual(route.value as? String, "Loop 1", "Browsing Nearby and Close preserve the existing attachment")
    }

    @MainActor func testAttachedSingleRouteEmptyStartKeyboardDismissesFromSheet() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundUITestPlannerCacheAccount", "attached-keyboard-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric",
            "-appearance_mode_v1", "dark", "-theme_discovery_tip_dismissed_v1", "YES"] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let originalGoal = app.buttons["activity.goal.edit"].label
        let route = app.buttons["Route"]
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        XCTAssertTrue(app.staticTexts["Synthetic riverside trail"].waitForExistence(timeout: 20))
        app.buttons["loop.generate"].tap()
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 20))
        app.buttons["loop.use_route"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        XCTAssertTrue(app.staticTexts["1 of 1"].waitForExistence(timeout: 10), "Test must use the sole restored attachment before Nearby")
        let requests = fixture.bodies("POST /routes/generate").count
        let start = app.textFields["loop.start"]
        let emptyDraft = start.value as? String // Native accessibility exposes the placeholder for an empty draft.
        func focus(_ name: String) {
            start.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            image.name = name; image.lifetime = .keepAlways; add(image)
        }
        func assertDismissed() {
            expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.keyboards.firstMatch)
            waitForExpectations(timeout: 5)
            XCTAssertEqual(start.value as? String, emptyDraft)
            XCTAssertTrue(app.staticTexts["1 of 1"].exists)
        }
        func sheetPoint(_ distanceAboveKeyboard: CGFloat, x: CGFloat? = nil) -> XCUICoordinate {
            // The summary's accessibility frame can extend through the keyboard
            // during avoidance. Target the visible sheet above the native keys.
            let keyboard = app.keyboards.firstMatch.frame
            let screen = app.frame
            XCTAssertGreaterThan(keyboard.height, 100)
            return app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: (x ?? screen.midX) - screen.minX,
                dy: keyboard.minY - screen.minY - distanceAboveKeyboard
            ))
        }
        focus("Attached single route empty Start with native keyboard")
        sheetPoint(35).tap()
        assertDismissed()
        focus("Attached single route before short downward summary swipe")
        let summaryPoint = sheetPoint(55)
        summaryPoint.press(forDuration: 0.05, thenDragTo: summaryPoint.withOffset(CGVector(dx: 0, dy: 50)))
        assertDismissed()
        focus("Attached single route before inactive header tap")
        sheetPoint(77, x: app.staticTexts["1 of 1"].frame.midX).tap()
        assertDismissed()
        focus("Attached single route before inactive header swipe")
        let header = sheetPoint(77, x: app.staticTexts["1 of 1"].frame.midX)
        header.press(forDuration: 0.05, thenDragTo: header.withOffset(CGVector(dx: 0, dy: 50)))
        assertDismissed()
        focus("Attached single route before map dismissal")
        app.descendants(matching: .any)["loop.map"].firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.3)).tap()
        assertDismissed()
        focus("Attached single route before native Search submit")
        submitStartSearch(in: app)
        XCTAssertTrue(app.buttons["Choose on map"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.navigationBars["Start"].buttons["Close"].tap()
        XCTAssertEqual(fixture.bodies("POST /routes/generate").count, requests, "Dismissal and empty Search must not generate")
        app.buttons["loop.close"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
        XCTAssertEqual(route.value as? String, "Loop 1")
        capture(app, "Attached route and workout goal preserved after keyboard dismissal")
    }

    @MainActor private func assertSettledCard(in app: XCUIApplication, position: String, title: String? = nil,
                                            file: StaticString = #filePath, line: UInt = #line) {
        let ordinal = app.staticTexts["loop.position"]
        let ready = NSPredicate(format: "exists == true AND label == %@", position)
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: ordinal)], timeout: 10) == .completed,
                      "The visible card must finish native paging", file: file, line: line)
        let use = app.buttons["loop.use_route"]
        let enabled = NSPredicate(format: "exists == true AND enabled == true AND hittable == true")
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: use)], timeout: 5) == .completed,
                      "Only the settled card becomes usable", file: file, line: line)
        XCTAssertEqual(app.buttons.matching(identifier: "loop.use_route").count, 1, file: file, line: line)
        XCTAssertEqual(app.staticTexts.matching(identifier: "loop.position").count, 1, file: file, line: line)
        if let title { XCTAssertEqual(app.staticTexts["loop.card_title"].label, title, file: file, line: line) }
        XCTAssertTrue(app.staticTexts["loop.card_title"].isHittable, file: file, line: line)
    }

    @MainActor private func chooseFinderMode(_ title: String, in app: XCUIApplication) {
        if app.buttons["route.find.filter.saved"].exists {
            app.navigationBars.buttons["Close"].tap()
        }
        let picker = app.segmentedControls["loop.route_mode"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        if title == "Saved" {
            picker.buttons["Find"].tap()
            app.buttons["route.find.saved"].tap()
        } else { picker.buttons[title == "Nearby" ? "Find" : title].tap() }
    }

    @MainActor private func openFinderOptions(in app: XCUIApplication) {
        app.buttons["loop.settings"].tap()
        let action = menuAction("Route options", excluding: "loop.settings", in: app)
        XCTAssertTrue(action.waitForExistence(timeout: 5))
        action.tap()
    }

    @MainActor private func menuAction(_ title: String, excluding anchor: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", title, anchor)).firstMatch
    }

    @MainActor private func chooseRadius(_ radius: String, in app: XCUIApplication) {
        openFinderOptions(in: app)
        let picker = app.buttons["loop.nearby_radius"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), app.debugDescription)
        picker.tap()
        let choice = app.buttons[radius]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), app.debugDescription)
        choice.tap()
    }

    @MainActor private func submitStartSearch(in app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        let search = keyboard.buttons["Search"]
        let submit = search.exists ? search : keyboard.buttons["Go"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5), keyboard.debugDescription)
        submit.tap()
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
