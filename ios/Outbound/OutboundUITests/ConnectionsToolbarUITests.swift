import XCTest

final class ConnectionsToolbarUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor private func launch(_ count: Int, largeText: Bool = false, watchState: String = "ready") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-OutboundDebugConnections", "-OutboundDebugConnectionsCount", String(count),
            "-OutboundDisableFirebase", "-OutboundDisableAuthentication", "-OutboundDebugWatchState", watchState]
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        XCTAssertTrue(app.buttons["connections.toolbar"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor func testEmptyAndSingleConnectionEntry() {
        for count in [0, 1] {
            let app = launch(count)
            app.buttons["connections.toolbar"].tap()
            XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["connections.garmin"].exists)
            XCTAssertTrue(app.buttons["connections.history"].exists)
            XCTAssertTrue(app.buttons["connections.files"].exists)
            XCTAssertFalse(app.switches["connections.watch.use_for_workouts"].exists)
            capture("connections-root-\(count)")
            app.terminate()
        }
    }

    @MainActor func testPairedWatchAppMissingAndFileNavigation() {
        let app = launch(1, watchState: "appUnavailable")
        app.buttons["connections.toolbar"].tap()
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
        app.buttons["connections.watch.disclosure"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Available Apps")).firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Available Apps")).firstMatch.label.contains("Install next to Plainstride"))
        XCTAssertFalse(app.switches["connections.watch.use_for_workouts"].exists)
        capture("connections-watch-install")
        app.buttons["connections.watch.disclosure"].tap()
        app.buttons["connections.files"].tap()
        app.buttons["Activities · Strava ZIP, GPX or TCX"].tap()
        XCTAssertTrue(app.navigationBars["Import from Strava"].waitForExistence(timeout: 5))
        capture("connections-activity-file-import")
        app.navigationBars["Import from Strava"].buttons["BackButton"].tap()
        XCTAssertTrue(app.buttons["Import a file"].waitForExistence(timeout: 5))
    }

    @MainActor func testMultipleSelectionPersistsFocusAndPushedHeaderActions() {
        let app = launch(2)
        let anchor = app.buttons["connections.toolbar"]
        anchor.tap()
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.navigationBars["Connections"].waitForExistence(timeout: 5))
        capture("connections-add-large-text")
    }

    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIApplication().screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
