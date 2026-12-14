import XCTest

final class ConnectionsToolbarUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor private func launch(_ count: Int, largeText: Bool = false, watchState: String = "ready", healthState: String = "reviewed") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-OutboundDebugConnections", "-OutboundDebugConnectionsCount", String(count),
            "-OutboundDisableFirebase", "-OutboundDisableAuthentication", "-OutboundDebugWatchState", watchState, "-OutboundDebugHealthState", healthState]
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
            XCTAssertFalse(app.buttons["connections.history"].exists)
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

    @MainActor func testLinkedGarminHistoryAndExportDestinations() {
        let app = launch(2)
        app.buttons["connections.toolbar"].tap()
        XCTAssertTrue(app.navigationBars["Devices & Accounts"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Linked"].exists)
        capture("connections-linked-root")
        app.buttons["connections.history"].tap()
        XCTAssertTrue(app.navigationBars["My Activities"].waitForExistence(timeout: 5))
        capture("connections-activity-history")
        app.navigationBars["My Activities"].buttons["BackButton"].tap()
        app.buttons["Send to Garmin"].tap()
        XCTAssertTrue(app.buttons["Planned workouts"].exists)
        XCTAssertTrue(app.buttons["Saved routes"].exists)
        capture("connections-export-destinations")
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
