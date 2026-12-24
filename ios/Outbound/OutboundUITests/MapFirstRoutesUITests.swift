import XCTest

final class MapFirstRoutesUITests: XCTestCase {
    private let dismissedTips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        .flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor func testFindRoutesNearDestinationKeepsSearchInSameList() throws {
        let fixture = try LoopPlannerFixture(mapFirstEnabled: true, routeFindNearFixture: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundUITestPlannerCacheAccount", "near-find-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-OutboundUITestRouteFindNearPlaces",
            "-OutboundUITestRouteImportFixture", UUID().uuidString
        ] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let goal = app.buttons["activity.goal.edit"].label
        if !app.buttons["Route"].isHittable { app.buttons["today.overflow"].tap() }
        app.buttons["Route"].tap()
        let open = app.buttons["route.find.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()

        let finder = app.navigationBars["Find"]
        let near = app.buttons["route.find.near"]
        let clear = app.buttons["route.find.near.clear"]
        let search = app.textFields["route.find.query"]
        let clearSearch = app.buttons["route.find.query.clear"]
        let reset = app.buttons["route.find.reset"]
        let home = app.staticTexts["Home loop"]
        let beach = app.staticTexts["Beach boardwalk loop"]
        let dunes = app.staticTexts["Dunes trail"]
        let river = app.staticTexts["River loop"]
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        XCTAssertTrue(search.isHittable)
        XCTAssertTrue(near.label.contains("City, hotel, or address"))
        XCTAssertFalse(reset.exists)
        capture(app, "Find offers distinct route and location inputs")

        func selectPlace(_ name: String, detail: String, captureTitle: String? = nil) {
            tapStableElement(near, in: app)
            let placeSearch = app.textFields["route.find.near.search"]
            XCTAssertTrue(placeSearch.waitForExistence(timeout: 5))
            placeSearch.tap()
            placeSearch.typeText(name)
            let results = app.buttons.matching(identifier: "route.find.near.place")
            let place = results.matching(NSPredicate(format: "label CONTAINS %@", detail)).firstMatch
            XCTAssertTrue(place.waitForExistence(timeout: 5))
            if name == "Long Beach" {
                XCTAssertEqual(results.count, 2)
                XCTAssertTrue(results.matching(NSPredicate(format: "label CONTAINS %@", "California")).firstMatch.exists)
            }
            if let captureTitle { capture(app, captureTitle) }
            tapStableElement(place, in: app)
            XCTAssertTrue(finder.waitForExistence(timeout: 5))
            XCTAssertTrue(clear.waitForExistence(timeout: 5))
            XCTAssertTrue(near.label.contains(name))
        }

        func expectSearch(_ query: String?, latitude: Double?, longitude: Double?, saved: Bool = false) {
            let matched = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                fixture.bodies("POST /routes/find").contains { body in
                    let center = body["near"] as? [String: Double]
                    return body["q"] as? String == query && center?["latitude"] == latitude &&
                        center?["longitude"] == longitude && center?["radiusKm"] == (latitude == nil ? nil : 10) &&
                        (body["savedOnly"] as? Bool == true) == saved && body["targetDistanceM"] == nil
                }
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [matched], timeout: 10), .completed)
        }

        app.buttons["route.find.filter.saved"].tap()
        selectPlace("Long Beach", detail: "Washington", captureTitle: "Destination results include geography")
        expectSearch(nil, latitude: 46.3523, longitude: -124.0549, saved: true)
        XCTAssertTrue(beach.waitForExistence(timeout: 10))
        XCTAssertFalse(dunes.exists)
        app.buttons["route.find.filter.all"].tap()
        XCTAssertTrue(dunes.waitForExistence(timeout: 10))
        XCTAssertFalse(home.exists)
        capture(app, "Find lists routes near Long Beach of different lengths")

        tapStableElement(near, in: app)
        app.navigationBars["Search near"].buttons["Cancel"].tap()
        XCTAssertTrue(finder.waitForExistence(timeout: 5))
        XCTAssertTrue(near.label.contains("Long Beach"))

        func enterRouteQuery() {
            search.tap()
            search.typeText("loop\n")
        }

        enterRouteQuery()
        expectSearch("loop", latitude: 46.3523, longitude: -124.0549)
        XCTAssertTrue(dunes.waitForNonExistence(timeout: 10))
        XCTAssertTrue(beach.exists)

        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        tapStableElement(clearSearch, in: app)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "Clearing the route query keeps the field focused")
        XCTAssertTrue(dunes.waitForExistence(timeout: 10))
        XCTAssertTrue(near.label.contains("Long Beach"))
        XCTAssertFalse(reset.exists)
        enterRouteQuery()
        XCTAssertTrue(dunes.waitForNonExistence(timeout: 10))

        selectPlace("Bend", detail: "Oregon")
        expectSearch("loop", latitude: 44.0582, longitude: -121.3153)
        XCTAssertTrue(river.waitForExistence(timeout: 10))
        XCTAssertFalse(beach.exists)
        capture(app, "Bend results retain the route text query")
        tapStableElement(clear, in: app)
        expectSearch("loop", latitude: nil, longitude: nil)
        XCTAssertTrue(home.waitForExistence(timeout: 10))

        selectPlace("Bend", detail: "Oregon")
        tapStableElement(reset, in: app)
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        XCTAssertFalse(clear.exists)
        XCTAssertFalse(clearSearch.exists)
        XCTAssertFalse(reset.exists)

        selectPlace("Bend", detail: "Oregon")
        app.buttons["route.find.filter.saved"].tap()
        let importFile = app.buttons["route.import.empty_saved"]
        XCTAssertTrue(importFile.waitForExistence(timeout: 10))
        tapStableElement(importFile, in: app)
        app.buttons["route.import.file"].tap()
        let save = app.buttons["route.import.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        app.navigationBars["Route preview"].buttons["Cancel"].tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertTrue(near.label.contains("Bend"))
        tapStableElement(importFile, in: app)
        app.buttons["route.import.file"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
        XCTAssertTrue(app.staticTexts["Synthetic Lakeside"].waitForExistence(timeout: 10))
        XCTAssertFalse(clear.exists, "Save reveals the route even though it starts outside the active area")
        finder.buttons["Close"].tap()
        app.buttons["loop.close"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, goal)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
    }

    @MainActor func testNamedRaceSearchPreviewUseWithoutBookmarkPreservesWorkout() throws {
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
        let search = app.textFields["route.find.query"]
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("Tokyo\n")
        let submitted = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.bodies("POST /routes/find").contains { $0["q"] as? String == "Tokyo" && $0["near"] == nil && $0["targetDistanceM"] == nil }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [submitted], timeout: 10), .completed)
        XCTAssertTrue(app.staticTexts["Tokyo Marathon 2026"].waitForExistence(timeout: 10))
        capture(app, "Named race search independent of nearby GPS and workout distance")
        app.staticTexts["Tokyo Half 2026"].tap()
        XCTAssertTrue(app.staticTexts["Race-day access only"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["route.find.use"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["route.find.organizer"].firstMatch.isHittable)
        capture(app, "Race-day course preview gates navigation")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.staticTexts["Tokyo Marathon 2026"].tap()
        XCTAssertTrue(app.buttons["route.find.use"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["route.find.use"].isEnabled)
        XCTAssertTrue(fixture.bodies("PUT /routes/race-courses/tokyo-marathon/bookmark").isEmpty)
        XCTAssertFalse(app.buttons["route.find.save"].exists)
        XCTAssertFalse(app.buttons["route.find.customize"].exists)
        capture(app, "Verified course preview offers Use")
        app.buttons["route.find.use"].tap()
        // Explicit Use dismisses the finder and retains the existing workout goal.
        if app.buttons["loop.close"].waitForExistence(timeout: 3) { app.buttons["loop.close"].tap() }
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, goal)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        XCTAssertTrue(fixture.bodies("PUT /routes/race-courses/tokyo-marathon/bookmark").isEmpty)
        capture(app, "Named race attached without changing workout or auto-bookmarking")
    }

    @MainActor func testHistoricalSavedRaceCanBeRemovedWithoutOfferingSave() throws {
        let fixture = try LoopPlannerFixture(mapFirstEnabled: true, routeFindFixture: true)
        fixture.seedHistoricalRaceBookmark()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "historical-race-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start()] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        if !app.buttons["Route"].isHittable { app.buttons["today.overflow"].tap() }
        app.buttons["Route"].tap()
        XCTAssertTrue(app.buttons["route.find.open"].waitForExistence(timeout: 10))
        app.buttons["route.find.open"].tap()
        let saved = app.buttons["route.find.filter.saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5)); saved.tap()
        let race = app.staticTexts["Tokyo Marathon 2026"]
        XCTAssertTrue(race.waitForExistence(timeout: 10)); race.tap()
        let remove = app.buttons["route.find.remove_saved"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["route.find.save"].exists)
        remove.tap()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.bodies("DELETE /routes/race-courses/tokyo-marathon/bookmark").count == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 10), .completed)
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        XCTAssertTrue(fixture.bodies("PUT /routes/race-courses/tokyo-marathon/bookmark").isEmpty)
        XCTAssertFalse(app.buttons["route.find.save"].exists)
        let preview = app.navigationBars["Route preview"]
        if preview.exists { preview.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(app.navigationBars["Find"].waitForExistence(timeout: 5))
        XCTAssertTrue(race.waitForNonExistence(timeout: 5))
        capture(app, "Historical race removal has no Save replacement")
    }

    @MainActor func testSocialFindUseOpensNormalSetupWithoutSaving() throws {
        // The capability switch is off: presentation still shares Find/Create.
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: false, routeFindFixture: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "social-use-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric"] + dismissedTips)
        XCTAssertTrue(app.buttons["tab.social"].waitForExistence(timeout: 20))
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Routes"].waitForExistence(timeout: 5))
        app.buttons["Routes"].tap()
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Find"].exists)
        app.buttons["route.find.open"].tap()
        let search = app.textFields["route.find.query"]
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("Tokyo\n")
        XCTAssertTrue(app.staticTexts["Tokyo Marathon 2026"].waitForExistence(timeout: 10))
        app.staticTexts["Tokyo Marathon 2026"].tap()
        XCTAssertTrue(app.buttons["route.find.use"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["route.find.save"].exists)
        capture(app, "Social found race offers Use without Save in shared fallback layout")
        app.buttons["route.find.use"].tap()
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 10), "Use opens ordinary setup and leaves Start explicit")
        XCTAssertTrue(app.buttons["activity.launch.route"].exists)
        XCTAssertFalse(app.buttons["activity.finish"].exists, "Use does not begin recording")
        XCTAssertTrue(fixture.bodies("PUT /routes/race-courses/tokyo-marathon/bookmark").isEmpty)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        capture(app, "Social Use opens normal setup populated with its route")
    }

    @MainActor func testNearbyPreviewAndCreateWaypointDraftPreserveWorkout() throws {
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
        XCTAssertFalse(app.buttons["route.find.saved"].exists)
        XCTAssertFalse(app.buttons["route.find.races"].exists)
        XCTAssertFalse(app.textFields["loop.start"].exists)
        XCTAssertFalse(app.buttons["loop.options"].exists)
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Import"].isHittable)
        XCTAssertFalse(app.buttons["loop.generate"].exists)
        let card = app.scrollViews["loop.candidate.0"]
        let elevation = card.descendants(matching: .any)["route.elevation_profile"].firstMatch
        XCTAssertTrue(elevation.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(elevation.frame.height, 0)
        XCTAssertGreaterThanOrEqual(elevation.frame.minY, card.frame.minY - 1)
        XCTAssertLessThanOrEqual(elevation.frame.maxY, card.frame.maxY + 1, "The chart fits at the default text size")
        XCTAssertFalse(card.buttons["loop.details"].exists)
        XCTAssertTrue(app.buttons["loop.use_route"].isEnabled)
        capture(app, "Shared Nearby map with inline elevation and Use")
        chooseFinderMode("Create", in: app)
        let close = app.buttons["loop.close"]
        let modes = app.segmentedControls["loop.route_mode"]
        let options = app.buttons["loop.options"]
        assertCompactHeader(options, modes: modes, in: app)
        XCTAssertTrue(close.isHittable)
        XCTAssertEqual(close.frame.midY, modes.frame.midY, accuracy: 2)
        XCTAssertLessThanOrEqual(close.frame.maxX, modes.frame.minX)
        XCTAssertTrue(modes.buttons["Import"].isHittable)
        XCTAssertTrue(app.buttons["loop.distance"].isHittable)
        capture(app, "Standalone Create keeps Close, modes and Route options in one row")
        options.tap()
        let optionsEditor = app.navigationBars["Route options"]
        XCTAssertTrue(optionsEditor.waitForExistence(timeout: 5))
        capture(app, "Standalone Create opens Route options from one tap")
        optionsEditor.buttons["Cancel"].tap()
        let waypoints = app.buttons["loop.waypoints"]
        let addWaypoint = app.buttons["loop.add_waypoint"]
        XCTAssertTrue(waypoints.waitForExistence(timeout: 5))
        XCTAssertEqual(waypoints.value as? String ?? "", "")
        XCTAssertEqual(addWaypoint.label, "Add waypoint")
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        XCTAssertFalse(app.buttons["Try again"].exists, "An unsearched Create draft uses Generate, including its spoken label")
        XCTAssertFalse(app.scrollViews["loop.cards"].exists, "An empty private draft reserves no comparison panel")
        XCTAssertTrue(app.buttons["loop.generate"].isHittable)
        XCTAssertTrue(app.buttons["loop.generate"].isEnabled)
        let draftMap = app.descendants(matching: .any).matching(identifier: "loop.map").firstMatch
        XCTAssertGreaterThan(draftMap.frame.height, app.frame.height * 0.4)
        capture(app, "Private Create draft before generation")
        let waypointEditor = app.navigationBars["Waypoints"]
        let addFromList = app.buttons["loop.waypoints.add"]
        let emptyWaypoints = app.staticTexts["No waypoints yet."]
        waypoints.tap()
        XCTAssertTrue(waypointEditor.waitForExistence(timeout: 5))
        XCTAssertTrue(emptyWaypoints.exists)
        XCTAssertTrue(addFromList.isHittable)
        capture(app, "Empty Waypoints editor")
        waypointEditor.buttons["Cancel"].tap()

        addWaypoint.tap()
        XCTAssertTrue(app.buttons["loop.waypoint_map"].waitForExistence(timeout: 5))
        app.buttons["loop.waypoint_map"].tap()
        let map = app.descendants(matching: .any).matching(identifier: "loop.map").firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["loop.options"].exists)
        XCTAssertFalse(app.textFields["loop.start"].exists)
        XCTAssertFalse(addWaypoint.exists)
        XCTAssertFalse(waypoints.exists)
        XCTAssertTrue(app.buttons["loop.placement_cancel"].isHittable)
        capture(app, "Waypoint placement gives the map its controls space")
        app.buttons["loop.placement_cancel"].tap()
        XCTAssertTrue(waypointEditor.waitForExistence(timeout: 5))
        XCTAssertTrue(emptyWaypoints.exists, "Placement Cancel returns to the unedited Waypoints draft")
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        addFromList.tap()
        app.buttons["loop.waypoint_map"].tap()
        XCTAssertTrue(app.buttons["loop.placement_cancel"].waitForExistence(timeout: 5))
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.35)).tap()
        XCTAssertTrue(waypointEditor.waitForExistence(timeout: 5))
        let pendingWaypoint = app.staticTexts["1. Map location"]
        XCTAssertTrue(pendingWaypoint.exists)
        addFromList.tap()
        let waypointPicker = app.navigationBars["Waypoint"]
        XCTAssertTrue(waypointPicker.waitForExistence(timeout: 5))
        waypointPicker.buttons["Close"].tap()
        XCTAssertTrue(waypointEditor.waitForExistence(timeout: 5))
        XCTAssertTrue(pendingWaypoint.exists, "Picker Close retains the pending waypoint")

        addFromList.tap()
        app.buttons["loop.waypoint_map"].tap()
        XCTAssertTrue(app.buttons["loop.placement_cancel"].waitForExistence(timeout: 5))
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.35)).tap()
        XCTAssertTrue(waypointEditor.waitForExistence(timeout: 5))
        capture(app, "Ordered Waypoints draft chosen on map")
        waypointEditor.buttons["Done"].tap()
        XCTAssertEqual(waypoints.value as? String, "2")

        let firstMarker = app.buttons["Waypoint 1: Map location"]
        let secondMarker = app.buttons["Waypoint 2: Map location"]
        XCTAssertTrue(firstMarker.waitForExistence(timeout: 5))
        XCTAssertTrue(secondMarker.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(firstMarker.frame.midX, secondMarker.frame.midX)
        capture(app, "Compact Waypoints controls with two committed stops")

        let moveEarlier = app.buttons["Move waypoint 2, Map location, earlier"]
        let removeWaypoint = app.buttons.matching(identifier: "loop.included_place.remove").firstMatch
        waypoints.tap()
        tapStableElement(removeWaypoint, in: app)
        waypointEditor.buttons["Cancel"].tap()
        XCTAssertEqual(waypoints.value as? String, "2", "Cancel preserves the committed stops")

        waypoints.tap()
        tapStableElement(moveEarlier, in: app)
        waypointEditor.buttons["Done"].tap()
        XCTAssertEqual(waypoints.value as? String, "2")
        XCTAssertLessThan(firstMarker.frame.midX, secondMarker.frame.midX, "Done updates the numbered markers to the new order")

        waypoints.tap()
        tapStableElement(removeWaypoint, in: app)
        waypointEditor.buttons["Done"].tap()
        XCTAssertEqual(waypoints.value as? String, "1")
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        app.buttons["Search places"].tap()
        XCTAssertTrue(app.buttons["Choose on map"].waitForExistence(timeout: 5))
        app.buttons["Choose on map"].tap()
        XCTAssertTrue(app.buttons["loop.placement_cancel"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["loop.options"].exists)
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
        XCTAssertTrue(app.textFields["route.find.query"].exists)
        XCTAssertFalse(app.buttons["loop.library"].exists)
        XCTAssertTrue(app.buttons["route.import.empty_saved"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Generate"].exists, "Saved never exposes generation")
        XCTAssertFalse(app.buttons["Try again"].exists)
        capture(app, "Today Saved manages routes in Find")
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
        XCTAssertEqual(app.buttons["loop.use_route"].label, "Use")
        let createCard = app.scrollViews["loop.candidate.0"]
        let createElevation = app.descendants(matching: .any)["route.elevation_profile"].firstMatch
        XCTAssertTrue(createElevation.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(createElevation.frame.height, 0)
        XCTAssertLessThanOrEqual(createElevation.frame.maxY, createCard.frame.maxY + 1)
        let credit = app.descendants(matching: .any)["loop.map_attribution"].firstMatch
        XCTAssertTrue(credit.exists)
        XCTAssertTrue(credit.label.contains("Trail Router"))
        XCTAssertTrue(credit.label.contains("openrouteservice"), "Credit covers alternate polylines as well")
        XCTAssertFalse(createCard.staticTexts["Trail Router | © OpenStreetMap contributors"].exists)
        let save = app.buttons["loop.save_route"]
        XCTAssertTrue(save.isHittable)
        XCTAssertEqual(save.label, "Save route")
        XCTAssertGreaterThanOrEqual(save.frame.height, 44)
        capture(app, "Social Create with inline elevation, map credit, bookmark and Use")
        createCard.swipeLeft()
        assertSettledCard(in: app, position: "2 of 3", title: "Loop 2")
        XCTAssertFalse(createElevation.exists, "Total climbing without point altitudes cannot show a profile")
        app.scrollViews["loop.candidate.1"].swipeRight()
        assertSettledCard(in: app, position: "1 of 3", title: "Loop 1")
        XCTAssertTrue(createElevation.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.staticTexts["Route saved."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["loop.save_route"].exists, "A saved version cannot be saved twice")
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

    @MainActor func testFindMapChromePanAndExplicitCreatePreserveWorkout() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "compact-find-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric"] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let originalGoal = app.buttons["activity.goal.edit"].label
        let route = app.buttons["Route"]
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        XCTAssertEqual(app.buttons["route.find.open"].label, "Search routes or places")
        XCTAssertFalse(app.textFields["loop.start"].exists)
        XCTAssertFalse(app.buttons["loop.options"].exists)
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Import"].isHittable)
        XCTAssertFalse(app.buttons["loop.nearby"].exists)
        XCTAssertFalse(app.buttons["loop.generate"].exists)
        XCTAssertFalse(app.buttons["route.find.search_area"].exists, "Programmatic route fit is not a pan")
        let elevation = app.descendants(matching: .any)["route.elevation_profile"].firstMatch
        XCTAssertTrue(elevation.waitForExistence(timeout: 5))
        capture(app, "Compact Find map with inline elevation and primary Use")
        app.buttons["loop.nearby_marker.1"].tap()
        assertSettledCard(in: app, position: "2 of 10")
        XCTAssertFalse(elevation.exists, "A route without elevation cannot display the previous route's chart")
        capture(app, "Map marker selects the comparison card without elevation")
        app.scrollViews["loop.candidate.1"].swipeRight()
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        XCTAssertTrue(elevation.waitForExistence(timeout: 5))
        let recenterTitle = app.staticTexts["loop.card_title"]
        let recenterFrame = recenterTitle.frame
        fixture.delayPublicRoutes(3)
        app.buttons["loop.my_location"].tap()
        XCTAssertTrue(recenterTitle.exists)
        XCTAssertFalse(app.buttons["loop.use_route"].isEnabled)
        XCTAssertEqual(recenterTitle.frame.minY, recenterFrame.minY, accuracy: 2)
        capture(app, "Recenter retains read-only Nearby comparison while replacing")
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        XCTAssertEqual(recenterTitle.frame.minY, recenterFrame.minY, accuracy: 2)
        fixture.delayPublicRoutes(0)
        app.scrollViews["loop.candidate.0"].swipeLeft()
        assertSettledCard(in: app, position: "2 of 10")
        chooseFinderMode("Create", in: app)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        chooseFinderMode("Nearby", in: app)
        assertSettledCard(in: app, position: "2 of 10")
        capture(app, "Returning from ungenerated Create restores Nearby selection")
        let map = app.descendants(matching: .any)["loop.map"].firstMatch
        map.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.35)).press(forDuration: 0.1,
            thenDragTo: map.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.45)))
        XCTAssertTrue(app.buttons["route.find.search_area"].waitForExistence(timeout: 5))
        capture(app, "Search this area appears after deliberate map pan")
        app.buttons["route.find.search_area"].tap()
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        XCTAssertFalse(app.buttons["route.find.search_area"].exists)
        chooseFinderMode("Create", in: app)
        XCTAssertTrue(app.textFields["loop.start"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["loop.options"].exists)
        XCTAssertTrue(app.buttons["loop.add_waypoint"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "loop.generate").count, 1)
        XCTAssertEqual(app.buttons["loop.generate"].label, "Generate")
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        capture(app, "Create has Start options waypoint and one explicit Generate")
        app.buttons["loop.generate"].tap()
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 20))
        assertSettledCard(in: app, position: "1 of 3", title: "Loop 1")
        let generatedCard = app.scrollViews["loop.candidate.0"].frame
        fixture.delayGeneration(3)
        fixture.failGeneration()
        app.buttons["loop.generate"].tap()
        XCTAssertEqual(app.staticTexts["loop.card_title"].label, "Loop 1")
        XCTAssertFalse(app.buttons["loop.use_route"].isEnabled)
        XCTAssertEqual(app.scrollViews["loop.candidate.0"].frame.height, generatedCard.height, accuracy: 2)
        capture(app, "Generated preview retained read-only during failed refresh")
        assertSettledCard(in: app, position: "1 of 3", title: "Loop 1")
        app.buttons["loop.use_route"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
        XCTAssertEqual(fixture.bodies("POST /routes/generate").count, 2)
        capture(app, "Explicitly created route attaches with workout preserved")
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        XCTAssertTrue(app.staticTexts["Loop 1"].waitForExistence(timeout: 10))
        chooseFinderMode("Create", in: app)
        chooseFinderMode("Nearby", in: app)
        XCTAssertTrue(app.staticTexts["Synthetic riverside trail"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["loop.nearby_marker.1"].exists, "Reopening must discover whole Nearby routes rather than staying attachment-only")
        capture(app, "Reopened generated attachment returns to actual Nearby discovery")
        app.buttons["loop.close"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, originalGoal)
        XCTAssertEqual(route.value as? String, "Loop 1", "Find browsing and Close preserve the attachment")
    }

    @MainActor func testCreateKeyboardDraftAndFindCancelPreserveAttachment() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "create-keyboard-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric"] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let goal = app.buttons["activity.goal.edit"].label
        let route = app.buttons["Route"]
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        app.buttons["loop.use_route"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        let attachment = route.value as? String
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].waitForExistence(timeout: 10))
        chooseFinderMode("Create", in: app)
        let start = app.textFields["loop.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5)); start.tap(); start.typeText("Bellevue")
        let typedDraft = start.value as? String
        capture(app, "Create Start keeps native keyboard and draft")
        app.descendants(matching: .any)["loop.map"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25)).tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)], timeout: 5) == .completed)
        XCTAssertEqual(start.value as? String, typedDraft)
        chooseFinderMode("Nearby", in: app)
        assertSettledCard(in: app, position: "1 of 10", title: "Synthetic riverside trail")
        XCTAssertFalse(app.textFields["loop.start"].exists)
        chooseFinderMode("Create", in: app)
        XCTAssertEqual(start.value as? String, typedDraft)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        app.buttons["loop.close"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, goal)
        XCTAssertEqual(route.value as? String, attachment)
        capture(app, "Browse and Close preserve route attachment and workout goal")
    }

    @MainActor func testMapsLinkPasteShowsProviderSpecificTransitErrors() throws {
        let fixture = try LoopPlannerFixture(mapFirstEnabled: true, routeFindFixture: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundUITestPlannerCacheAccount", "google-import-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start()
        ] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        if !app.buttons["Route"].isHittable { app.buttons["today.overflow"].tap() }
        app.buttons["Route"].tap()
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].waitForExistence(timeout: 10))
        let modes = app.segmentedControls["loop.route_mode"]
        let entry = modes.buttons["Import"]
        let sheet = app.navigationBars["Import"]
        chooseFinderMode("Find", in: app)
        XCTAssertTrue(entry.isHittable)
        capture(app, "Find offers Import in the shared switch")
        entry.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(modes.buttons["Find"].isSelected)

        chooseFinderMode("Create", in: app)
        XCTAssertTrue(entry.isHittable)
        capture(app, "Create offers Import in the shared switch")
        entry.tap()
        let link = app.textFields["route.import.maps.link"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Copy a directions or place link from Google Maps or Apple Maps, then paste it here."].exists)
        XCTAssertTrue(app.buttons["route.import.file"].exists)
        XCTAssertTrue(app.buttons["route.import.ai_prompt"].exists)
        capture(app, "Consolidated import route sheet")
        link.tap()
        link.typeText("https://maps.google.com/?saddr=47.61,-122.20&daddr=47.62,-122.20&dirflg=r")
        app.navigationBars["Import"].buttons["Preview"].tap()

        let error = app.staticTexts["Public transit routes can’t be imported. Switch to walking or cycling in Google Maps."]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["route.import.save"].exists)
        capture(app, "Google Maps transit link error in the shared route preview")
        app.buttons["Edit link"].tap()
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        XCTAssertTrue((link.value as? String)?.contains("dirflg=r") == true)
        sheet.buttons["Cancel"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertTrue(modes.buttons["Create"].isSelected)

        entry.tap()
        let appleLink = app.textFields["route.import.maps.link"]
        XCTAssertTrue(appleLink.waitForExistence(timeout: 5))
        appleLink.tap()
        appleLink.typeText("https://maps.apple.com/directions?source=47.61,-122.20&destination=47.62,-122.20&mode=transit")
        app.navigationBars["Import"].buttons["Preview"].tap()
        let appleError = app.staticTexts["Public transit routes can’t be imported. Switch to walking or cycling in Apple Maps."]
        XCTAssertTrue(appleError.waitForExistence(timeout: 10))
        capture(app, "Apple Maps transit feedback")
        XCTAssertFalse(app.buttons["route.import.save"].exists)
        app.navigationBars["Route preview"].buttons["Cancel"].tap()
        XCTAssertTrue(modes.buttons["Create"].isSelected)
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
    }

    @MainActor func testTodayImportPreviewPreservesWorkoutAndAttachment() throws {
        let fixture = try LoopPlannerFixture(mapFirstEnabled: true, routeFindFixture: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundUITestPlannerCacheAccount", "today-import-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-OutboundUITestRouteImportFixture", UUID().uuidString
        ] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        selectLaunchMode("time", in: app)
        let goal = app.buttons["activity.goal.edit"].label
        let route = app.buttons["Route"]

        if !route.isHittable { app.buttons["today.overflow"].tap() }
        route.tap()
        let search = app.buttons["route.find.open"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        XCTAssertTrue(app.buttons["route.find.filter.all"].waitForExistence(timeout: 5))
        app.buttons["route.find.filter.races"].tap()
        let race = app.staticTexts["Tokyo Marathon 2026"]
        XCTAssertTrue(race.waitForExistence(timeout: 10))
        race.tap()
        let use = app.buttons["route.find.use"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        tapStableElement(use, in: app)
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, goal)
        XCTAssertTrue(app.buttons["tab.start"].exists, "Use leaves Start explicit")
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        XCTAssertEqual(route.value as? String, "Tokyo Marathon 2026")

        route.tap()
        assertImportCancelLeavesSavedEmpty(in: app, surface: "Today")
        app.buttons["loop.close"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, goal)
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        XCTAssertEqual(route.value as? String, "Tokyo Marathon 2026")

        route.tap()
        assertImportSaveShowsPrivateRoute(in: app, surface: "Today")
        let globalRequestCount = fixture.bodies("POST /routes/find").count
        app.buttons["route.find.filter.all"].tap()
        let loadedAll = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.bodies("POST /routes/find").dropFirst(globalRequestCount).contains {
                $0["q"] == nil && $0["near"] == nil && $0["savedOnly"] == nil && $0["raceOnly"] == nil
            }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [loadedAll], timeout: 10), .completed)
        XCTAssertTrue(race.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Synthetic Lakeside"].exists, "All retains private Saved routes alongside race courses")
        capture(app, "Today All includes the race catalog and private Saved routes")
        app.navigationBars["Find"].buttons["Close"].tap()
        app.buttons["loop.close"].tap()
        XCTAssertTrue(app.buttons["activity.goal.edit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, goal)
        XCTAssertTrue(app.buttons["tab.start"].exists, "Saving a file leaves Start explicit")
        XCTAssertFalse(app.buttons["activity.finish"].exists)
        if !route.isHittable { app.buttons["today.overflow"].tap() }
        XCTAssertEqual(route.value as? String, "Tokyo Marathon 2026", "Saving a file preserves the attached route")
    }

    @MainActor func testSocialImportPreviewRequiresSaveAndShowsRouteInSaved() throws {
        let fixture = try LoopPlannerFixture(mapFirstEnabled: true, routeFindFixture: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundUITestPlannerCacheAccount", "social-import-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-OutboundUITestRouteImportFixture", UUID().uuidString
        ] + dismissedTips)
        XCTAssertTrue(app.buttons["tab.social"].waitForExistence(timeout: 20))
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Routes"].waitForExistence(timeout: 5))
        app.buttons["Routes"].tap()
        assertImportCancelLeavesSavedEmpty(in: app, surface: "Social")
        assertImportSaveShowsPrivateRoute(in: app, surface: "Social")
        XCTAssertFalse(app.buttons["activity.finish"].exists)
        XCTAssertFalse(app.buttons["activity.launch.route"].exists, "Saving leaves Social open")
    }

    @MainActor private func assertImportCancelLeavesSavedEmpty(in app: XCUIApplication, surface: String) {
        let search = app.buttons["route.find.open"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Import"].isHittable)
        capture(app, "\(surface) Routes map with search and Import")

        search.tap()
        let saved = app.buttons["route.find.filter.saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        let importFromSaved = app.buttons["route.import.empty_saved"]
        XCTAssertTrue(importFromSaved.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["loop.library"].exists)
        capture(app, "\(surface) empty Saved in the shared Find list")
        importFromSaved.tap()
        app.buttons["route.import.file"].tap()

        let imported = app.staticTexts["Synthetic Lakeside"]
        let save = app.buttons["route.import.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(imported.exists)
        capture(app, "\(surface) GPX preview with explicit Save route")
        app.navigationBars["Route preview"].buttons["Cancel"].tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertTrue(importFromSaved.isHittable)
        XCTAssertFalse(imported.exists, "Cancel leaves the library empty")
        app.navigationBars["Find"].buttons["Close"].tap()
    }

    @MainActor private func assertImportSaveShowsPrivateRoute(in app: XCUIApplication, surface: String) {
        let importFromMap = app.segmentedControls["loop.route_mode"].buttons["Import"]
        XCTAssertTrue(importFromMap.waitForExistence(timeout: 10))
        importFromMap.tap()
        app.buttons["route.import.file"].tap()
        let save = app.buttons["route.import.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.tap()
        XCTAssertTrue(app.navigationBars["Find"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Synthetic Lakeside"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["On this device"].exists)
        capture(app, "\(surface) Saved immediately shows the private import")
    }

    @MainActor func testDarkSocialCompactHeaderFiltersAndCreateStartStayTappable() throws {
        let fixture = try LoopPlannerFixture(publicRoutesEnabled: true, mapFirstEnabled: true, routeFindFixture: true)
        defer { fixture.stop() }
        fixture.returnEmptyGeneration()
        let app = launchFixtureApp(extraArguments: ["-OutboundUITestPlannerCacheAccount", "social-header-" + UUID().uuidString,
            "-OutboundAPIBaseURL", try fixture.start(), "-measurement_unit_system_v1", "metric",
            "-appearance_mode_v1", "dark"] + dismissedTips)
        XCTAssertTrue(app.buttons["activity.launch.workouts"].waitForExistence(timeout: 20))
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Routes"].waitForExistence(timeout: 5)); app.buttons["Routes"].tap()
        let modes = app.segmentedControls["loop.route_mode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 20))
        let options = app.buttons["loop.options"]
        let distancePill = app.buttons["loop.distance"]
        XCTAssertFalse(options.exists)
        XCTAssertFalse(distancePill.exists)
        XCTAssertTrue(app.buttons["route.find.open"].isHittable)
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Import"].isHittable)
        capture(app, "Dark Social Routes map with search and Import")
        app.buttons["route.find.open"].tap()
        let saved = app.buttons["route.find.filter.saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5)); saved.tap()
        let requestedSaved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.bodies("POST /routes/find").contains { $0["savedOnly"] as? Bool == true }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [requestedSaved], timeout: 10), .completed)
        XCTAssertFalse(app.buttons["loop.library"].exists)
        XCTAssertTrue(app.buttons["route.import.empty_saved"].waitForExistence(timeout: 5))
        capture(app, "Empty Saved shows Import in the same searchable list")
        let races = app.buttons["route.find.filter.races"]
        XCTAssertTrue(races.isHittable); races.tap()
        let requestedRace = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.bodies("POST /routes/find").contains { $0["raceOnly"] as? Bool == true }
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [requestedRace], timeout: 10), .completed)
        app.navigationBars.buttons["Close"].tap()
        chooseFinderMode("Create", in: app)
        assertCompactHeader(options, modes: modes, in: app)
        XCTAssertEqual(options.label, "Route options")
        XCTAssertTrue(distancePill.isHittable)
        XCTAssertGreaterThanOrEqual(distancePill.frame.width, 44)
        XCTAssertGreaterThanOrEqual(distancePill.frame.height, 44)
        XCTAssertFalse(distancePill.frame.intersects(options.frame))
        XCTAssertFalse(distancePill.frame.intersects(modes.frame))
        let originalDistance = try XCTUnwrap(distancePill.value as? String)
        XCTAssertFalse(originalDistance.isEmpty)
        let start = app.textFields["loop.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        XCTAssertTrue(start.isHittable)
        XCTAssertGreaterThanOrEqual(start.frame.height, 44)
        XCTAssertGreaterThan(start.frame.width, 120)
        XCTAssertGreaterThanOrEqual(start.frame.minY, max(options.frame.maxY, distancePill.frame.maxY))
        XCTAssertLessThan(start.frame.maxY, app.frame.midY, "Start belongs under the compact header instead of behind the bottom card or dock")
        capture(app, "Dark Social Create Distance and Route options above Start")
        distancePill.tap()
        let distanceEditor = app.navigationBars["Distance"]
        XCTAssertTrue(distanceEditor.waitForExistence(timeout: 5))
        app.buttons["10 km"].tap()
        capture(app, "Distance pill opens the preset editor")
        distanceEditor.buttons["Cancel"].tap()
        XCTAssertEqual(distancePill.value as? String, originalDistance)
        options.tap()
        let optionsEditor = app.navigationBars["Route options"]
        XCTAssertTrue(optionsEditor.waitForExistence(timeout: 5))
        optionsEditor.buttons["Cancel"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5)); start.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        capture(app, "Create Start remains visible and tappable with native keyboard")
        submitStartSearch(in: app)
        XCTAssertTrue(app.buttons["Choose on map"].waitForExistence(timeout: 5))
        XCTAssertTrue(fixture.bodies("POST /routes/generate").isEmpty)
        capture(app, "Create Start search opens its existing place picker without generation")
        app.navigationBars.buttons["Close"].tap()

        tapStableElement(app.buttons["loop.generate"], in: app)
        let noLoops = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "No loops found from this start within ±10%.")).firstMatch
        XCTAssertTrue(noLoops.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Choose a start"].exists)
        XCTAssertTrue(start.isHittable)
        XCTAssertTrue(distancePill.isHittable)
        capture(app, "No loops with Start and distance available at the top")

        distancePill.tap()
        XCTAssertTrue(distanceEditor.waitForExistence(timeout: 5))
        app.buttons["10 km"].tap()
        distanceEditor.buttons["Done"].tap()
        XCTAssertEqual(distancePill.value as? String, "10.0 km")
        XCTAssertEqual(fixture.bodies("POST /routes/generate").count, 1, "Editing distance keeps Generate explicit")
    }

    @MainActor private func assertCompactHeader(_ options: XCUIElement, modes: XCUIElement, in app: XCUIApplication,
                                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(options.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(options.isHittable, file: file, line: line)
        XCTAssertEqual(options.frame.width, 44, accuracy: 1, file: file, line: line)
        XCTAssertEqual(options.frame.height, 44, accuracy: 1, file: file, line: line)
        XCTAssertLessThan(modes.frame.width, app.frame.width * 0.65, file: file, line: line)
        XCTAssertGreaterThan(modes.frame.width, 90, file: file, line: line)
        XCTAssertLessThanOrEqual(modes.frame.maxX, options.frame.minX, file: file, line: line)
        XCTAssertEqual(modes.frame.midY, options.frame.midY, accuracy: 2, file: file, line: line)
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
            app.buttons["route.find.open"].tap()
            app.buttons["route.find.filter.saved"].tap()
        } else { picker.buttons[title == "Nearby" ? "Find" : title].tap() }
    }

    @MainActor private func chooseRadius(_ radius: String, in app: XCUIApplication) {
        app.buttons["loop.options"].tap()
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
