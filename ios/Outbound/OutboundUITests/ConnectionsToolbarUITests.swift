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
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", largeText ? "UICTContentSizeCategoryAccessibilityXXXL" : "UICTContentSizeCategoryL"]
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
        let availableApps = NSPredicate(format: "label CONTAINS %@", "Available Apps")
        let setup = app.staticTexts.matching(availableApps).firstMatch
        XCTAssertTrue(setup.waitForExistence(timeout: 3))
        XCTAssertTrue(setup.label.contains("If Plainstride is missing"))
        XCTAssertTrue(setup.label.contains("tap Install next to Plainstride"))
        XCTAssertFalse(app.switches["connections.watch.use_for_workouts"].exists)
        let installHelp = setup.label
        capture("connections-watch-install")
        app.buttons["connections.watch.disclosure"].tap()
        app.buttons["Activities · Strava ZIP, GPX or TCX"].tap()
        XCTAssertTrue(app.navigationBars["Import from Strava"].waitForExistence(timeout: 5))
        capture("connections-activity-file-import")
        app.navigationBars["Import from Strava"].buttons["BackButton"].tap()
        XCTAssertTrue(app.buttons["connections.activity_files"].waitForExistence(timeout: 5))
        app.buttons["connections.route_files"].tap()
        XCTAssertTrue(app.navigationBars["My Routes"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["route.import.open"].exists)

        app.terminate()
        let unpaired = launch(1, largeText: true, watchState: "notPaired")
        unpaired.buttons["connections.toolbar"].tap()
        unpaired.buttons["connections.watch.disclosure"].tap()
        let pairingSetup = unpaired.staticTexts.matching(availableApps).firstMatch
        XCTAssertTrue(pairingSetup.waitForExistence(timeout: 3))
        XCTAssertTrue(pairingSetup.label.hasPrefix("Open the Watch app"))
        XCTAssertTrue(pairingSetup.label.hasSuffix(installHelp))
        capture("connections-watch-pair-and-install-large-text")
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

        XCTAssertTrue(app.buttons["Send to Garmin"].waitForExistence(timeout: 5))
        app.buttons["Send to Garmin"].tap()
        XCTAssertTrue(app.buttons["Planned workouts"].exists)
        let routes = app.buttons["connections.garmin.routes"]
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        XCTAssertEqual(routes.label, "Routes")
        capture("connections-export-destinations")
        routes.tap()

        let close = app.buttons["loop.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 8), app.debugDescription)
        capture("connections-unified-route-finder")
        close.tap()
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)

        @MainActor func chooseReverseCourse() {
            routes.tap()
            XCTAssertTrue(app.segmentedControls["loop.route_mode"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.segmentedControls["loop.route_mode"].buttons["Import"].exists)
            app.buttons["route.find.open"].tap()
            let saved = app.buttons["route.find.filter.saved"]
            XCTAssertTrue(saved.waitForExistence(timeout: 5))
            saved.tap()
            let course = app.staticTexts["Synthetic riverside course"].firstMatch
            XCTAssertTrue(course.waitForExistence(timeout: 8), app.debugDescription)
            course.tap()
            let reverse = app.switches["route.find.reverse"]
            XCTAssertTrue(reverse.waitForExistence(timeout: 5), app.debugDescription)
            reverse.tap()
            XCTAssertFalse(app.buttons["route.find.save"].exists)
            XCTAssertFalse(app.buttons["route.find.manage_saved"].exists)
            app.buttons["route.find.use"].tap()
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

    @MainActor func testGarminInlineSavedWorksWithoutLocationOrCapabilityAndCancelsSafely() throws {
        try verifyInlineSavedExport(largeText: false, failing: false)
    }

    @MainActor func testGarminInlineSavedFailureAtLargeText() throws {
        try verifyInlineSavedExport(largeText: true, failing: true)
    }

    @MainActor private func verifyInlineSavedExport(largeText: Bool, failing: Bool) throws {
        let fixture = try LoopPlannerFixture(mapFirstEnabled: false, garminExportFixture: true)
        if failing { fixture.failGarminExport() }
        defer { fixture.stop() }
        let app = launch(2, largeText: largeText, garminArguments: ["-OutboundAPIBaseURL", try fixture.start(), "-OutboundDebugGarminLocalRoute"])
        app.buttons["connections.toolbar"].tap()
        let sendDisclosure = app.buttons["Send to Garmin"]
        for _ in 0..<3 where !sendDisclosure.exists { app.swipeUp() }
        XCTAssertTrue(sendDisclosure.waitForExistence(timeout: 5), app.debugDescription)
        sendDisclosure.tap()
        let routes = app.buttons["connections.garmin.routes"]
        for _ in 0..<3 where !routes.exists { app.swipeUp() }
        func openSaved() {
            routes.tap()
            XCTAssertTrue(app.segmentedControls["loop.route_mode"].waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertFalse(app.buttons["loop.generate"].exists)
            XCTAssertFalse(app.segmentedControls["loop.route_mode"].buttons["Import"].exists)
            app.buttons["route.find.open"].tap()
            let saved = app.buttons["route.find.filter.saved"]
            XCTAssertTrue(saved.waitForExistence(timeout: 5))
            saved.tap()
            let privateRoute = app.staticTexts["Synthetic private route"].firstMatch
            XCTAssertTrue(privateRoute.waitForExistence(timeout: 8), app.debugDescription)
            privateRoute.tap()
            let reverse = app.switches["route.find.reverse"]
            XCTAssertTrue(reverse.waitForExistence(timeout: 5), app.debugDescription)
            capture(largeText ? "shared-saved-large-text" : "shared-saved-far-cycling-no-gps")
            if !reverse.isHittable { app.swipeUp() }
            reverse.tap()
            XCTAssertEqual(reverse.value as? String, "1", app.debugDescription)
            let send = app.buttons["route.find.use"]
            for _ in 0..<3 where !send.isHittable { app.swipeUp() }
            XCTAssertTrue(send.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertFalse(app.buttons["route.find.save"].exists)
            XCTAssertFalse(app.buttons["route.find.manage_saved"].exists)
            send.tap()
        }
        openSaved()
        var consent = app.alerts["Send Synthetic private route to Garmin Connect?"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5), app.debugDescription)
        capture("inline-private-coordinate-consent")
        consent.buttons["Cancel"].tap()
        XCTAssertTrue(routes.waitForExistence(timeout: 5))
        XCTAssertTrue(fixture.bodies("POST /integrations/garmin/export").isEmpty)
        openSaved()
        consent = app.alerts["Send Synthetic private route to Garmin Connect?"]
        XCTAssertTrue(consent.waitForExistence(timeout: 5))
        consent.buttons["Send to Garmin"].tap()
        let feedback = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", failing ? "Send unconfirmed." : "Sent to Garmin Connect.")).firstMatch
        XCTAssertTrue(feedback.waitForExistence(timeout: 10), app.debugDescription)
        capture(failing ? "inline-export-failure-large-text" : "inline-export-success")
        let payload = try XCTUnwrap(fixture.bodies("POST /integrations/garmin/export").first)
        XCTAssertEqual(payload["reverse"] as? Bool, true)
        XCTAssertNil(payload["sourceId"])
        let course = try XCTUnwrap(payload["course"] as? [String: Any])
        XCTAssertEqual(course["activityType"] as? String, "cycling")
        XCTAssertNil(course["attribution"])
        let coordinates = try XCTUnwrap(course["coordinates"] as? [[Double]])
        XCTAssertEqual(coordinates.first, [-123.12, 49.28])
        XCTAssertEqual(fixture.bodies("POST /integrations/garmin/export").count, 1)
        XCTAssertTrue(fixture.bodies("POST /routes").isEmpty)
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
