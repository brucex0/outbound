import XCTest

/// Explicit targeted editor verification using only the in-memory DEBUG fixture.
final class IndoorTotalsEditorUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor
    private func launch(_ scenario: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-OutboundDebugIndoorTotals", "-OutboundDisableFirebase", "-OutboundDisableAuthentication",
            "-OutboundIndoorTotalsScenario", scenario, "-measurement_unit_system_v1", "metric"]
        app.launch()
        return app
    }

    @MainActor
    func testUntouchedTotalsAndDisplayUnitKeepCanonicalDraft() {
        let app = launch("manual")
        let use = app.buttons["indoorTotalsDone"]
        XCTAssertTrue(use.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "30:00")
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "km")).firstMatch.tap()
        app.buttons["mi"].firstMatch.tap()
        XCTAssertEqual(app.textFields["Distance"].value as? String, "3.11")
        XCTAssertTrue(use.isEnabled)
        use.tap()
        XCTAssertTrue(app.buttons["Open totals"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Applied fields: "].exists, app.debugDescription)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Calories:")).firstMatch.exists)
        capture("manual-unit-only-keeps-canonical-values")
    }

    @MainActor
    func testUnknownDistanceUnitRequiresConfirmation() {
        let app = launch("unknown")
        let confirm = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Confirm unit")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.textFields["Distance"].value as? String, "6.25")
        XCTAssertFalse(app.buttons["indoorTotalsDone"].isEnabled)
        capture("unknown-unit-blocks-confirmation")
        confirm.tap()
        app.buttons["km"].firstMatch.tap()
        XCTAssertTrue(app.buttons["indoorTotalsDone"].isEnabled)
        app.buttons["indoorTotalsDone"].tap()
        assertCorrection("Distance:", value: 6250, source: "onDeviceScan", in: app)
        assertCorrection("Time:", value: 1930, source: "onDeviceScan", in: app)
        capture("confirmed-unit-applies-scan-provenance")
    }

    @MainActor
    func testManualTypingSurvivesDelayedExtraction() {
        let app = launch("reading")
        let distance = app.textFields["Distance"]
        XCTAssertTrue(distance.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Reading on this iPhone…"].exists)
        distance.tap()
        distance.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "7")
        capture("keyboard-during-reading")
        app.scrollViews.firstMatch.swipeUp()
        let populated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.textFields["Calories (kcal)"].value as? String == "321"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [populated], timeout: 20), .completed, app.debugDescription)
        XCTAssertEqual(distance.value as? String, "7")
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "32:10")
        capture("typing-preserved-after-extraction")
        app.buttons["indoorTotalsDone"].tap()
        assertCorrection("Distance:", value: 7000, source: "manual", in: app)
        assertCorrection("Calories:", value: 321, source: "onDeviceScan", in: app)
    }

    @MainActor
    func testFailureKeepsFieldsAndRetryStartsAnotherRead() {
        let app = launch("failure")
        let retry = app.buttons["Retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.textFields["Distance"].exists)
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "30:00")
        capture("failure-keeps-one-editable-surface")
        retry.tap()
        XCTAssertTrue(app.staticTexts["Reading on this iPhone…"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(retry.waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Applied fields: "].waitForExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testInitialCameraCancelReturnsWithoutAnEmptyScanPage() {
        let app = launch("camera")
        XCTAssertTrue(app.navigationBars["Take photo"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["indoorTotalsDone"].exists)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Open totals"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.navigationBars["Workout totals"].exists)
        XCTAssertTrue(app.staticTexts["Applied fields: "].exists)
    }

    @MainActor
    func testLibraryImportAutomaticallyReadsWithoutAnotherAction() {
        let app = launch("camera")
        let library = app.buttons["Choose photo"]
        XCTAssertTrue(library.waitForExistence(timeout: 15), app.debugDescription)
        library.tap()
        let pickerCancel = app.buttons.matching(identifier: "Cancel").allElementsBoundByIndex.last(where: { $0.isHittable })
        XCTAssertNotNil(pickerCancel, app.debugDescription)
        pickerCancel?.tap()
        XCTAssertTrue(app.navigationBars["Take photo"].exists)
        XCTAssertTrue(library.isHittable)
        capture("library-cancel-resumes-camera")
        library.tap()
        let image = app.images.matching(NSPredicate(format: "label BEGINSWITH %@", "Photo,")).firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 20), app.debugDescription)
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let done = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Done", "indoorTotalsDone")).firstMatch
        if done.waitForExistence(timeout: 2), done.isHittable { done.tap() }
        let populated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let time = app.textFields["Workout time"]
            let calories = app.textFields["Calories (kcal)"]
            return time.exists && calories.exists && time.value as? String == "32:10"
                && calories.value as? String == "321"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [populated], timeout: 15), .completed, app.debugDescription)
        XCTAssertFalse(app.buttons["Read totals"].exists)
        XCTAssertTrue(app.buttons["indoorTotalsDone"].isEnabled)
        capture("actual-library-import-automatically-populates-totals")
        app.buttons["Photo options"].tap()
        app.buttons["Choose photo"].firstMatch.tap()
        XCTAssertTrue(image.waitForExistence(timeout: 10), app.debugDescription)
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Cancel reading"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Cancel reading"].waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "32:10")
        XCTAssertEqual(app.textFields["Calories (kcal)"].value as? String, "321")
        capture("same-library-photo-can-be-read-again")
    }

    @MainActor
    private func assertCorrection(_ prefix: String, value: Double, source: String, in app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let label = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5), app.debugDescription, file: file, line: line)
        let parts = label.label.dropFirst(prefix.count).components(separatedBy: "·")
        XCTAssertEqual(parts.count, 2, label.label, file: file, line: line)
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "en_US"); formatter.numberStyle = .decimal
        XCTAssertEqual(formatter.number(from: parts[0].trimmingCharacters(in: .whitespaces))?.doubleValue,
                       value, file: file, line: line)
        XCTAssertEqual(parts.last?.trimmingCharacters(in: .whitespaces), source, file: file, line: line)
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
}
