import XCTest

final class HealthImportDuplicateUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testNarrowDuplicateReviewOverrideSkipAndReopen() throws {
        let app = launch(reset: true)
        let type = app.buttons["HealthImport-type-running"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()
        type.tap()
        XCTAssertTrue(app.buttons["Import 1"].exists)
        let row = app.descendants(matching: .any)["HealthImport-row-possible-duplicate"].firstMatch
        reveal(row, in: app)
        XCTAssertEqual(row.value as? String, "Not selected")
        XCTAssertTrue(app.buttons["Import 1"].exists)
        reveal(app.buttons["HealthImport-skip-possible-duplicate"], in: app)
        capture("narrow-default")
        // A normal summary tap must not opt a warning into the import batch.
        row.tap()
        XCTAssertEqual(row.value as? String, "Not selected")
        app.buttons["HealthImport-override-possible-duplicate"].tap()
        XCTAssertEqual(row.value as? String, "Selected")
        XCTAssertTrue(app.buttons["Import 2"].exists)
        capture("narrow-override")
        app.buttons["HealthImport-override-possible-duplicate"].tap()
        app.buttons["Not Now"].tap()
        app.buttons["Review synthetic imports"].tap()
        reveal(row, in: app)
        XCTAssertEqual(row.value as? String, "Not selected")
        app.buttons["HealthImport-skip-possible-duplicate"].tap()
        XCTAssertFalse(row.exists)
        capture("narrow-skipped")
        app.terminate()
        let reopened = launch(reset: false)
        XCTAssertTrue(reopened.buttons["Import 1"].waitForExistence(timeout: 10))
        XCTAssertFalse(reopened.descendants(matching: .any)["HealthImport-row-possible-duplicate"].firstMatch.exists)
    }

    @MainActor
    func testLargeTextImportOtherThenExplicitOverride() throws {
        let app = launch(reset: true, large: true)
        capture("large-types")
        let row = app.descendants(matching: .any)["HealthImport-row-possible-duplicate"].firstMatch
        reveal(row, in: app)
        XCTAssertEqual(row.value as? String, "Not selected")
        positionWarning(in: app)
        capture("large-default")
        app.buttons["Import 1"].tap()
        XCTAssertTrue(app.buttons["Review synthetic imports"].waitForExistence(timeout: 10))
        app.buttons["Review synthetic imports"].tap()
        reveal(row, in: app)
        XCTAssertEqual(row.value as? String, "Not selected")
        XCTAssertTrue(app.buttons["Import 0"].exists)
        let override = app.buttons["HealthImport-override-possible-duplicate"]
        reveal(override, in: app)
        override.tap()
        positionWarning(in: app)
        capture("large-override")
        XCTAssertEqual(row.value as? String, "Selected")
        app.buttons["Import 1"].tap()
        XCTAssertTrue(app.buttons["Review synthetic imports"].waitForExistence(timeout: 10))
        app.buttons["Review synthetic imports"].tap()
        XCTAssertTrue(app.buttons["Import 0"].waitForExistence(timeout: 5))
        XCTAssertFalse(row.exists)
    }

    @MainActor private func launch(reset: Bool, large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-OutboundDebugHealthImport", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if reset { app.launchArguments.append("-OutboundDebugHealthImportReset") }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        XCTAssertTrue(app.buttons["Import 1"].waitForExistence(timeout: 15))
        return app
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor private func positionWarning(in app: XCUIApplication) {
        let hint = app.staticTexts["Possible duplicate of Saturday Afternoon Run"]
        XCTAssertTrue(hint.exists)
        for _ in 0..<8 {
            let delta = 120 - hint.frame.minY
            if abs(delta) < 25 { break }
            let movement = max(-180, min(180, delta)) / app.frame.height
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 + movement)))
        }
    }

    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
