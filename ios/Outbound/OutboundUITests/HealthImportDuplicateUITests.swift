import XCTest

final class HealthImportDuplicateUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testNarrowDuplicateReviewOverrideSkipAndReopen() throws {
        let app = launch(reset: true)
        app.buttons["HealthImport-filter"].tap()
        capture("narrow-type-chooser")
        let type = app.buttons["HealthImport-type-running"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        XCTAssertEqual(type.value as? String, "Selected")
        let refresh = app.staticTexts["healthImportParentRefresh"]
        let initialRefresh = refresh.label
        let parentRefreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            refresh.label != initialRefresh && type.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [parentRefreshed], timeout: 5), .completed)
        for _ in 0..<3 {
            type.tap()
            XCTAssertTrue(type.waitForExistence(timeout: 2), "Type menu must remain open after a selection")
            XCTAssertEqual(type.value as? String, "Not selected")
            type.tap()
            XCTAssertTrue(type.waitForExistence(timeout: 2), "Type menu must remain open for repeated selections")
            XCTAssertEqual(type.value as? String, "Selected")
        }
        let walk = app.buttons["HealthImport-type-walking"]
        walk.tap()
        XCTAssertTrue(type.exists, "Another sport must be selectable in the same popup")
        XCTAssertEqual(walk.value as? String, "Not selected")
        capture("narrow-type-chooser-updated")
        dismissFilter(in: app)
        app.buttons["HealthImport-filter"].tap()
        XCTAssertEqual(walk.value as? String, "Not selected", "Reopening retains type selections")
        walk.tap()
        XCTAssertTrue(walk.exists)
        XCTAssertEqual(walk.value as? String, "Selected")
        dismissFilter(in: app)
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
        app.buttons["HealthImport-filter"].tap()
        let lastType = app.buttons["HealthImport-type-mobility"]
        for _ in 0..<8 where !lastType.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(lastType.isHittable, app.debugDescription)
        lastType.tap()
        XCTAssertEqual(lastType.value as? String, "Not selected")
        capture("large-types-last-choice")
        lastType.tap()
        XCTAssertEqual(lastType.value as? String, "Selected")
        dismissFilter(in: app)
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

    @MainActor
    func testTypeDefaultsPersistWhileIndividualSelectionStaysIndependent() throws {
        let app = launch(reset: true)
        let filter = app.buttons["HealthImport-filter"]
        XCTAssertEqual(filter.value as? String, "All types")
        capture("workouts-first")
        filter.tap()
        app.buttons["HealthImport-type-running"].tap()
        dismissFilter(in: app)
        XCTAssertEqual(filter.value as? String, "Filter active")
        XCTAssertFalse(app.buttons["Import 0"].isEnabled)
        let ordinary = app.buttons["HealthImport-row-distinct-run"]
        ordinary.tap()
        XCTAssertTrue(app.buttons["Import 1"].isEnabled)
        let duplicate = app.descendants(matching: .any)["HealthImport-row-possible-duplicate"].firstMatch
        XCTAssertEqual(duplicate.value as? String, "Not selected")
        app.buttons["Not Now"].tap()
        app.buttons["Review synthetic imports"].tap()
        XCTAssertTrue(app.buttons["Import 0"].waitForExistence(timeout: 5))
        XCTAssertEqual(ordinary.value as? String, "Not selected")
        capture("persisted-type-default")
        app.terminate()
        let reopened = launch(reset: false, expectedCount: 0)
        XCTAssertEqual(reopened.buttons["HealthImport-filter"].value as? String, "Filter active")
        XCTAssertEqual(reopened.buttons["HealthImport-row-distinct-run"].value as? String, "Not selected")
        reopened.buttons["HealthImport-filter"].tap()
        reopened.buttons["HealthImport-type-running"].tap()
        dismissFilter(in: reopened)
        XCTAssertTrue(reopened.buttons["Import 1"].isEnabled)
        XCTAssertEqual(reopened.descendants(matching: .any)["HealthImport-row-possible-duplicate"].firstMatch.value as? String, "Not selected")
    }

    @MainActor private func dismissFilter(in app: XCUIApplication) {
        // Ordinary placement overlaps the navigation bar. Accessibility uses a
        // wider below-anchor popup, leaving the upper-left area uncovered.
        let large = app.launchArguments.contains("UICTContentSizeCategoryAccessibilityXXXL")
        let outside = large ? CGVector(dx: 0.03, dy: 0.15) : CGVector(dx: 0.95, dy: 0.60)
        app.coordinate(withNormalizedOffset: outside).tap()
        XCTAssertTrue(app.buttons["HealthImport-type-running"].waitForNonExistence(timeout: 5),
                      "Outside tap must dismiss the type popup before continuing")
    }

    @MainActor private func launch(reset: Bool, large: Bool = false, expectedCount: Int = 1) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-OutboundDebugHealthImport", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if reset { app.launchArguments.append("-OutboundDebugHealthImportReset") }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        XCTAssertTrue(app.buttons["Import \(expectedCount)"].waitForExistence(timeout: 15))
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
