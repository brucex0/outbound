import XCTest

final class ConnectionsToolbarUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor private func launch(_ count: Int, largeText: Bool = false, watchState: String = "ready", healthState: String = "reviewed", garminArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-OutboundDebugConnections", "-OutboundDebugConnectionsCount", String(count),
            "-OutboundDisableFirebase", "-OutboundDisableAuthentication", "-OutboundDebugWatchState", watchState, "-OutboundDebugHealthState", healthState]
            + garminArguments
        if !garminArguments.contains("-OutboundAPIBaseURL") {
            app.launchArguments += ["-OutboundAPIBaseURL", "http://127.0.0.1:9"]
        }
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        XCTAssertTrue(app.buttons["connections.toolbar"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor func testEmptyAndSingleConnectionEntry() {
        for count in [0, 1] {
            let app = launch(count)
            app.buttons["connections.toolbar"].tap()
            XCTAssertTrue(app.navigationBars["Devices & Accounts"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["connections.garmin"].exists)
            XCTAssertFalse(app.staticTexts["connections.garmin_runs"].exists)
            XCTAssertFalse(app.buttons["Send to Garmin"].exists)
            XCTAssertTrue(app.buttons["connections.activity_files"].exists)
            XCTAssertFalse(app.switches["connections.watch.use_for_workouts"].exists)
            capture("connections-root-\(count)")
            app.terminate()
        }
    }

    @MainActor func testPairedWatchAppMissingAndFileNavigation() {
        let app = launch(1, watchState: "appUnavailable")
        app.buttons["connections.toolbar"].tap()
        XCTAssertTrue(app.navigationBars["Devices & Accounts"].waitForExistence(timeout: 5))
        app.buttons["connections.watch.disclosure"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Available Apps")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Available Apps")).firstMatch.label.contains("If it’s missing"))
        XCTAssertFalse(app.switches["connections.watch.use_for_workouts"].exists)
        capture("connections-watch-install")
        app.buttons["connections.watch.disclosure"].tap()
        app.buttons["Activities · Strava ZIP, GPX or TCX"].tap()
        XCTAssertTrue(app.navigationBars["Import from Strava"].waitForExistence(timeout: 5))
        capture("connections-activity-file-import")
        app.navigationBars["Import from Strava"].buttons["BackButton"].tap()
        XCTAssertTrue(app.buttons["connections.activity_files"].waitForExistence(timeout: 5))
        app.buttons["connections.route_files"].tap()
        XCTAssertTrue(app.navigationBars["My Routes"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Import GPX or GeoJSON"].exists)
    }

    @MainActor func testMultipleSelectionPersistsFocusAndPushedHeaderActions() {
        let app = launch(2)
        let anchor = app.buttons["connections.toolbar"]
        anchor.tap()
        XCTAssertTrue(app.navigationBars["Devices & Accounts"].waitForExistence(timeout: 5))
        capture("connections-multiple-root")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Garmin Connect")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Garmin Connect"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(anchor.waitForExistence(timeout: 5))
        XCTAssertEqual(anchor.value as? String, "Garmin Connect")
        app.buttons["Open pushed page"].tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["connections.toolbar"].exists)
        capture("connections-pushed-save-back")
        app.navigationBars["Details"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(anchor.waitForExistence(timeout: 5))
        XCTAssertEqual(anchor.value as? String, "Garmin Connect")
    }

    @MainActor func testLinkedGarminSyncStatusAndRouteExportConsent() throws {
        let fixture = try LoopPlannerFixture(mapFirstEnabled: false, garminExportFixture: true)
        defer { fixture.stop() }
        let app = launch(2, garminArguments: ["-OutboundAPIBaseURL", try fixture.start(), "-OutboundDebugGarminLocalRoute"])
        app.buttons["connections.toolbar"].tap()
        let connections = app.navigationBars["Devices & Accounts"]
        XCTAssertTrue(connections.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["connections.garmin_runs"].label, "Runs from Garmin sync automatically.")
        XCTAssertFalse(app.buttons["connections.garmin_runs"].exists)
        XCTAssertTrue(app.staticTexts["connections.garmin_last_synced"].label.hasPrefix("Last synced:"))
        capture("connections-linked-sync-status")

        app.buttons["Send to Garmin"].tap()
        XCTAssertTrue(app.buttons["Planned workouts"].exists)
        let routes = app.buttons["connections.garmin.routes"]
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        XCTAssertEqual(routes.label, "Routes")
        capture("connections-export-destinations")
        routes.tap()

        let back = app.navigationBars["Route"].buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Generate"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Nearby"].exists)
        XCTAssertTrue(app.buttons["Saved"].exists)
        capture("connections-unified-route-finder")
        back.tap()
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)

        @MainActor func openSavedRoute(named name: String) {
            routes.tap()
            let saved = app.buttons["Saved"]
            XCTAssertTrue(saved.waitForExistence(timeout: 5))
            saved.tap()
            XCTAssertFalse(app.buttons["Import GPX or GeoJSON"].exists)
            let route = app.staticTexts[name].firstMatch
            XCTAssertTrue(route.waitForExistence(timeout: 5), app.debugDescription)
            route.tap()
        }

        openSavedRoute(named: "Synthetic private route")
        app.buttons["Export unavailable"].tap()
        let unavailable = app.alerts["Export unavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 5))
        XCTAssertTrue(unavailable.staticTexts["Choose a community route or one saved to your account to send it to Garmin."].exists)
        XCTAssertTrue(fixture.bodies("POST /integrations/garmin/export").isEmpty)
        capture("connections-private-route-not-exportable")
        unavailable.buttons["OK"].tap()
        let preview = app.navigationBars["Preview Route"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.buttons["BackButton"].tap()
        back.tap()
        XCTAssertTrue(routes.waitForExistence(timeout: 5))

        @MainActor func chooseReverseCourse() {
            openSavedRoute(named: "Synthetic riverside course")
            let reverse = app.switches["Follow in reverse"]
            XCTAssertTrue(reverse.waitForExistence(timeout: 5))
            reverse.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
            XCTAssertEqual(reverse.value as? String, "1")
            XCTAssertFalse(app.buttons["garmin.export.send"].exists)
            app.buttons["Send to Garmin…"].tap()
            XCTAssertTrue(app.alerts["Send Synthetic riverside course to Garmin Connect?"].waitForExistence(timeout: 5))
        }

        chooseReverseCourse()
        let consent = app.alerts["Send Synthetic riverside course to Garmin Connect?"]
        XCTAssertTrue(consent.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "name and coordinates")).firstMatch.exists)
        XCTAssertTrue(fixture.bodies("POST /integrations/garmin/export").isEmpty)
        capture("connections-course-consent")
        consent.buttons["Cancel"].tap()
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        XCTAssertFalse(consent.exists)
        XCTAssertTrue(fixture.bodies("POST /integrations/garmin/export").isEmpty)

        chooseReverseCourse()
        consent.buttons["Send to Garmin"].tap()
        let progress = app.descendants(matching: .any)["connections.garmin.route_sending"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 3))
        capture("connections-sending")
        let feedback = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Sent to Garmin Connect.")).firstMatch
        XCTAssertTrue(feedback.waitForExistence(timeout: 8))
        XCTAssertTrue(feedback.label.contains("Sync your compatible device"))
        XCTAssertEqual(fixture.bodies("POST /integrations/garmin/export").count, 1)
        let payload = try XCTUnwrap(fixture.bodies("POST /integrations/garmin/export").first)
        XCTAssertEqual(payload["kind"] as? String, "course")
        XCTAssertEqual(payload["sourceId"] as? String, "synthetic-garmin-course")
        XCTAssertEqual(payload["reverse"] as? Bool, true)
        capture("connections-synthetic-export-feedback")
    }

    @MainActor func testGarminMapFirstSavedShowsNamedConsent() throws {
        let fixture = try LoopPlannerFixture(mapFirstEnabled: true, garminExportFixture: true)
        defer { fixture.stop() }
        let app = launch(2, garminArguments: ["-OutboundAPIBaseURL", try fixture.start(), "-OutboundDebugGarminLocalRoute"])
        app.buttons["connections.toolbar"].tap()
        app.buttons["Send to Garmin"].tap()
        let routes = app.buttons["connections.garmin.routes"]
        routes.tap()
        let close = app.buttons["loop.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.textFields["loop.start"].exists)
        XCTAssertTrue(app.buttons["loop.generate"].exists)
        XCTAssertTrue(app.buttons["loop.distance"].exists)
        XCTAssertTrue(app.buttons["loop.options"].exists)
        XCTAssertTrue(app.staticTexts["Nearby routes"].exists)
        XCTAssertTrue(app.buttons["loop.saved_routes"].exists)
        let chooseStart = app.buttons["Choose a start"]
        if chooseStart.waitForExistence(timeout: 3) {
            let messages = app.staticTexts.matching(identifier: "Choose a start on the map or enable location access in Settings.")
                .allElementsBoundByIndex
            let inlineMessage = try XCTUnwrap(messages.max(by: { $0.frame.minY < $1.frame.minY }))
            XCTAssertLessThanOrEqual(inlineMessage.frame.maxY, chooseStart.frame.minY)
        }
        capture("connections-map-first-route-finder")
        close.tap()
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)

        routes.tap()
        let saved = app.buttons["loop.saved_routes"]
        XCTAssertTrue(saved.waitForExistence(timeout: 8))
        saved.tap()
        let privateRoute = app.staticTexts["Synthetic private route"].firstMatch
        XCTAssertTrue(privateRoute.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Import GPX or GeoJSON"].exists)
        privateRoute.tap()
        app.buttons["Export unavailable"].tap()
        let unavailable = app.alerts["Export unavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 5))
        capture("connections-map-first-private-route")
        unavailable.buttons["OK"].tap()
        let preview = app.navigationBars["Preview Route"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.buttons["BackButton"].tap()

        let course = app.staticTexts["Synthetic riverside course"].firstMatch
        XCTAssertTrue(course.waitForExistence(timeout: 5), app.debugDescription)
        course.tap()
        app.buttons["Send to Garmin…"].tap()
        let consent = app.alerts["Send Synthetic riverside course to Garmin Connect?"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5), app.debugDescription)
        capture("connections-map-first-course-consent")
        consent.buttons["Cancel"].tap()
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        XCTAssertTrue(fixture.bodies("POST /integrations/garmin/export").isEmpty)
    }

    @MainActor func testGarminPausedSyncRetainsLastSuccessfulSync() {
        let app = launch(2, garminArguments: ["-OutboundDebugGarminImportPaused"])
        app.buttons["connections.toolbar"].tap()
        let status = app.staticTexts["connections.garmin_runs"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.label, "Garmin run sync is paused.")
        XCTAssertTrue(app.staticTexts["connections.garmin_last_synced"].exists)
        capture("connections-sync-paused")
    }

    @MainActor func testGarminPendingDisconnectSuppressesSyncAndSend() {
        let app = launch(2, garminArguments: ["-OutboundDebugGarminDisconnectPending"])
        app.buttons["connections.toolbar"].tap()
        XCTAssertTrue(app.staticTexts["Imports stopped · disconnect pending"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["connections.garmin_runs"].exists)
        XCTAssertFalse(app.buttons["Send to Garmin"].exists)
        capture("connections-disconnect-pending")
    }

    @MainActor func testGarminFirstSyncAtLargeText() {
        let app = launch(2, largeText: true, garminArguments: ["-OutboundDebugGarminImportWaiting"])
        app.buttons["connections.toolbar"].tap()
        let status = app.staticTexts["connections.garmin_runs"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.label, "Runs from Garmin sync automatically.")
        XCTAssertTrue(app.staticTexts["Waiting for your first Garmin run."].exists)
        XCTAssertFalse(app.staticTexts["connections.garmin_last_synced"].exists)
        let scrollStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.83))
        let scrollEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.46))
        scrollStart.press(forDuration: 0.1, thenDragTo: scrollEnd)
        capture("connections-first-sync-large-text")
    }

    @MainActor func testLargeTextAddAndKeyboardHeader() {
        let app = launch(0, largeText: true)
        app.textFields["Example input"].tap()
        XCTAssertTrue(app.buttons["connections.toolbar"].isHittable)
        capture("connections-keyboard-header-large-text")
        app.buttons["connections.toolbar"].tap()
        XCTAssertTrue(app.navigationBars["Devices & Accounts"].waitForExistence(timeout: 5))
        capture("connections-add-large-text")
        let scrollStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        let scrollEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38))
        scrollStart.press(forDuration: 0.1, thenDragTo: scrollEnd)
        XCTAssertTrue(app.buttons["connections.garmin"].isHittable)
        capture("connections-garmin-large-text")
    }

    @MainActor func testHealthReviewedAndUnknownShowActionableSteps() {
        for state in ["reviewed", "unknown", "notRequested"] {
            let app = launch(0, healthState: state)
            app.buttons["connections.toolbar"].tap()
            app.buttons["connections.health"].tap()
            XCTAssertTrue(app.navigationBars["Apple Health"].waitForExistence(timeout: 5))
            if state == "notRequested" {
                XCTAssertTrue(app.buttons["health.connect"].exists)
            } else {
                XCTAssertTrue(app.staticTexts["Change access in Health"].exists)
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Apps under Privacy")).firstMatch.exists)
                XCTAssertFalse(app.buttons["Review Access"].exists)
                XCTAssertFalse(app.buttons["health.connect"].exists)
            }
            if state == "unknown" {
                app.buttons["Check access again"].tap()
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Access couldn’t be checked")).firstMatch.waitForExistence(timeout: 5))
            }
            capture("health-settings-\(state)")
            app.terminate()
        }
    }

    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIApplication().screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
