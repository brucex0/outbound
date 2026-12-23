import XCTest

/// Explicit targeted editor verification using only the in-memory DEBUG fixture.
final class IndoorTotalsEditorUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }

    @MainActor
    private func launch(_ scenario: String, manualWorkout: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-OutboundDebugIndoorTotals", "-OutboundDisableFirebase", "-OutboundDisableAuthentication",
            "-OutboundIndoorTotalsScenario", scenario, "-measurement_unit_system_v1", "metric"]
        if manualWorkout { app.launchArguments.append("-OutboundDebugManualWorkoutScan") }
        app.launch()
        return app
    }

    @MainActor
    func testActionMenuFreezesSnapshotAndRejectsStaleActions() {
        for staleTitle in ["Removed action", "Disabled action"] {
            let app = launch("menu-snapshot")
            let anchor = app.buttons["actionMenuSnapshotAnchor"]
            XCTAssertTrue(anchor.waitForExistence(timeout: 15))
            anchor.tap()
            let stale = app.buttons[staleTitle]
            XCTAssertTrue(stale.waitForExistence(timeout: 5))
            let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                app.staticTexts["actionMenuSnapshot"].label == "Snapshot updated"
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [refreshed], timeout: 5), .completed)
            XCTAssertTrue(app.buttons["Original action"].exists, "Visible rows must retain their installed snapshot")
            XCTAssertFalse(app.buttons["Updated action"].exists)
            stale.tap()
            XCTAssertTrue(stale.waitForNonExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["actionMenuResult"].label, "none", "Stale actions cannot dispatch")
            anchor.tap()
            XCTAssertTrue(app.buttons["Updated action"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Removed action"].exists)
            XCTAssertFalse(app.buttons["Disabled action"].isEnabled)
            app.buttons["Updated action"].tap()
            XCTAssertTrue(app.staticTexts["current-latest"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    @MainActor
    func testEditMenuSurvivesRefreshAndDispatchesEachDestination() {
        let app = launch("menu")
        let edit = app.buttons["Edit workout details"]
        XCTAssertTrue(edit.waitForExistence(timeout: 15), app.debugDescription)
        edit.tap()
        let manual = app.buttons["Edit manually"]
        XCTAssertTrue(manual.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Take photo"].exists)
        XCTAssertTrue(app.buttons["Choose photo"].exists)
        let refresh = app.staticTexts["indoorMenuRefresh"]
        let initialRefresh = refresh.label
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            refresh.label != initialRefresh && manual.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [refreshed], timeout: 5), .completed, app.debugDescription)
        // Allow several additional invalidations, retaining the native popup.
        let laterRefresh = refresh.label
        let refreshedAgain = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            refresh.label != laterRefresh && manual.isHittable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [refreshedAgain], timeout: 5), .completed, app.debugDescription)
        capture("workout-edit-menu-stays-open-across-parent-refresh")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.1)).tap()
        XCTAssertTrue(manual.waitForNonExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        manual.tap()
        XCTAssertTrue(app.textFields["Workout time"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "30:00")
        app.buttons["Cancel workout detail edits"].tap()
        edit.tap()
        app.buttons["Take photo"].tap()
        XCTAssertTrue(app.navigationBars["Take photo"].waitForExistence(timeout: 5), app.debugDescription)
        capture("workout-edit-menu-camera-destination")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Cancel workout detail edits"].waitForExistence(timeout: 5))
        app.buttons["Cancel workout detail edits"].tap()
        edit.tap()
        app.buttons["Choose photo"].tap()
        let pickerCancel = app.buttons.matching(identifier: "Cancel").firstMatch
        XCTAssertTrue(pickerCancel.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.navigationBars["Scan equipment screen"].exists)
        capture("workout-edit-menu-library-destination")
        pickerCancel.tap()
        XCTAssertTrue(app.textFields["Workout time"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.navigationBars["Scan equipment screen"].exists)
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "30:00")
    }

    @MainActor
    func testUntouchedTotalsAndDisplayUnitKeepCanonicalDraft() {
        let app = launch("manual")
        let use = app.buttons["indoorTotalsDone"]
        XCTAssertTrue(use.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "30:00")
        app.buttons["indoorDistanceUnit"].tap()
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
    func testUnknownDistanceUnitUsesARealUnitAndRequiresDone() throws {
        let app = launch("unknown")
        let menu = app.buttons["indoorDistanceUnit"]
        let review = app.staticTexts["Check the distance unit before applying."]
        XCTAssertTrue(review.waitForExistence(timeout: 15), app.debugDescription)
        let initialUnit = try XCTUnwrap(menu.value as? String)
        XCTAssertTrue(["km", "mi", "m"].contains(initialUnit))
        XCTAssertEqual(app.textFields["Distance"].value as? String, "6.25")
        XCTAssertTrue(app.buttons["indoorTotalsDone"].isEnabled)
        capture("unknown-unit-shows-real-choice-and-review-cue")
        let newUnit = initialUnit == "m" ? "km" : "m"
        menu.tap()
        app.buttons[newUnit].firstMatch.tap()
        XCTAssertEqual(menu.value as? String, newUnit)
        XCTAssertEqual(app.textFields["Distance"].value as? String, "6.25")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Distance:")).firstMatch.exists)
        app.buttons["indoorTotalsDone"].tap()
        assertCorrection("Distance:", value: newUnit == "m" ? 6.25 : 6250, source: "onDeviceScan", in: app)
        assertCorrection("Time:", value: 1930, source: "onDeviceScan", in: app)
        capture("confirmed-unit-applies-scan-provenance")
    }

    @MainActor
    func testScanDoesNotOverwriteTheRememberedUnitAcrossLaunches() {
        let app = launch("manual")
        let menu = app.buttons["indoorDistanceUnit"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15), app.debugDescription)
        menu.tap()
        app.buttons["mi"].firstMatch.tap()
        XCTAssertEqual(menu.value as? String, "mi")
        app.buttons["Cancel workout detail edits"].tap()
        app.terminate()

        let scanApp = launch("success")
        let scanUnit = scanApp.buttons["indoorDistanceUnit"]
        let recognized = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            scanUnit.exists && scanUnit.value as? String == "km"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [recognized], timeout: 15), .completed, scanApp.debugDescription)
        scanApp.buttons["indoorTotalsDone"].tap()
        assertCorrection("Distance:", value: 6250, source: "onDeviceScan", in: scanApp)
        scanApp.terminate()

        let reopenedApp = launch("manual")
        let reopenedUnit = reopenedApp.buttons["indoorDistanceUnit"]
        XCTAssertTrue(reopenedUnit.waitForExistence(timeout: 15), reopenedApp.debugDescription)
        XCTAssertEqual(reopenedUnit.value as? String, "mi")
        XCTAssertEqual(reopenedApp.textFields["Distance"].value as? String, "3.11")
    }

    @MainActor
    func testReadingStaysPresentedUntilSuccessfulRead() {
        let app = launch("reading")
        XCTAssertTrue(app.staticTexts["Reading on this iPhone…"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["Close"].isHittable)
        XCTAssertFalse(app.textFields["Distance"].isHittable)
        capture("photo-screen-remains-during-reading")
        let populated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.textFields["Calories (kcal)"].isHittable
                && app.textFields["Calories (kcal)"].value as? String == "321"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [populated], timeout: 20), .completed, app.debugDescription)
        XCTAssertFalse(app.navigationBars["Scan equipment screen"].exists)
        XCTAssertEqual(app.textFields["Distance"].value as? String, "6.25")
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "32:10")
        app.buttons["indoorTotalsDone"].tap()
        assertCorrection("Distance:", value: 6250, source: "onDeviceScan", in: app)
        assertCorrection("Calories:", value: 321, source: "onDeviceScan", in: app)
        capture("successful-read-returns-unsaved-manual-editor")
    }

    @MainActor
    func testFailureKeepsPreviewAndCloseReturnsManualEditor() {
        let app = launch("failure")
        let fallback = app.staticTexts["Couldn’t read equipment totals. Enter them manually to continue."]
        XCTAssertTrue(fallback.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.navigationBars["Scan equipment screen"].exists)
        XCTAssertFalse(app.textFields["Distance"].isHittable)
        XCTAssertTrue(fallback.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.images["Equipment screen preview"].exists)
        XCTAssertFalse(app.buttons["Retake photo"].exists)
        XCTAssertFalse(app.buttons["Choose photo"].exists)
        capture("failure-retains-preview-and-close")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["indoorTotalsDone"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "30:00")
        XCTAssertFalse(app.buttons["Photo options"].exists)
        XCTAssertFalse(app.buttons["Retry"].exists)
        app.buttons["Cancel workout detail edits"].tap()
        XCTAssertTrue(app.staticTexts["Applied fields: "].waitForExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testInitialCameraCloseReturnsToManualEditor() {
        let app = launch("camera")
        XCTAssertTrue(app.navigationBars["Take photo"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["indoorTotalsDone"].isHittable)
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["indoorTotalsDone"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.textFields["Distance"].isHittable)
        XCTAssertEqual(app.textFields["Workout time"].value as? String, "30:00")
        app.buttons["Cancel workout detail edits"].tap()
        XCTAssertTrue(app.staticTexts["Applied fields: "].waitForExistence(timeout: 5), app.debugDescription)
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
        XCTAssertFalse(app.buttons["Photo options"].exists)
        XCTAssertFalse(app.images["Equipment screen preview"].exists)
        XCTAssertFalse(app.buttons["Cancel reading"].exists)
        app.buttons["indoorTotalsDone"].tap()
        assertCorrection("Time:", value: 1930, source: "onDeviceScan", in: app)
        assertCorrection("Calories:", value: 321, source: "onDeviceScan", in: app)
        capture("library-totals-confirmed-without-saving-activity")
    }

    @MainActor
    func testManualWorkoutReadingUsesSharedPreviewAndClosePreservesDraft() {
        let app = launch("reading", manualWorkout: true)
        let scan = app.buttons["Scan equipment screen"]
        XCTAssertTrue(scan.waitForExistence(timeout: 15), app.debugDescription)
        let duration = app.textFields["Duration"]
        let originalDuration = duration.value as? String
        scan.tap()
        app.buttons["Take photo"].tap()

        XCTAssertTrue(app.staticTexts["Reading on this iPhone…"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.images["Equipment screen preview"].exists)
        XCTAssertFalse(app.buttons["Take photo"].exists)
        XCTAssertFalse(app.buttons["Choose photo"].exists)
        capture("manual-workout-shared-equipment-reader")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.navigationBars["Add Workout"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(duration.value as? String, originalDuration)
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
