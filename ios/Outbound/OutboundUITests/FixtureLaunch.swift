import XCTest

extension XCTestCase {
    @MainActor
    func launchFixtureApp(extraArguments: [String] = [], resetRecording: Bool = true, overrideLaunchPreferences: Bool = true) -> XCUIApplication {
        addUIInterruptionMonitor(withDescription: "Fixture system permissions") { alert in
            for label in ["Allow While Using App", "Allow Once", "OK", "Allow"] {
                if alert.buttons[label].exists { alert.buttons[label].tap(); return true }
            }
            return false
        }
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
            "-OutboundUseMockMusic", "-OutboundDisableFirebase", "-OutboundSkipOnboarding",
            "-OutboundUITestSeedData", "-home_widget_onboarding_seen_v1", "YES",
            "-push_notification_permission_primer_seen_v1", "YES",
            "-new_user_onboarding_completed_v2.UI test session", "YES",
        ]
        if overrideLaunchPreferences {
            app.launchArguments += [
                "-voice_guide_enabled_v1", "NO", "-watch.startWatchApp", "NO",
                "-auto_pause_running_enabled_v1", "NO",
            ]
        }
        if resetRecording { app.launchArguments.append("-OutboundUITestResetRecording") }
        if !extraArguments.contains("-OutboundUITestResetCompanionPresence"),
           !extraArguments.contains("-OutboundCompanionDeliveryDelaySeconds") {
            // Unrelated scenarios must not tap a timed companion preview that
            // arrives over their setup controls. Presence tests own delivery.
            app.launchArguments += ["-OutboundCompanionDeliveryDelaySeconds", "600"]
        }
        app.launchArguments += extraArguments
        app.launch()
        dismissFixturePermissionAlerts(app)
        return app
    }

    @MainActor
    func dismissFixturePermissionAlerts(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.alerts.firstMatch.waitForExistence(timeout: 1) {
            for label in ["Allow While Using App", "Allow Once", "OK", "Allow"] {
                if springboard.alerts.buttons[label].exists { springboard.alerts.buttons[label].tap(); break }
            }
        }
        // The app's own prompt can appear and disappear on its own once the system
        // permission resolves, so dismissal is best effort: never assert on an
        // alert that is no longer on screen.
        let locationAlert = app.alerts["Enable location"]
        for _ in 0..<10 where locationAlert.exists {
            let close = locationAlert.buttons["Close"].firstMatch
            if close.exists && close.isHittable {
                close.tap()
                return
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
    }

    @MainActor
    func reveal(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8,
                file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<maxSwipes {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.exists && element.isHittable, "Cannot reach \(element)\n\(app.debugDescription)", file: file, line: line)
    }

    @MainActor
    func discardReview(_ app: XCUIApplication) {
        tapStableElement(app.buttons["ClosePostRunSummaryButton"], in: app)
        let alert = app.alerts["Discard unsaved activity?"]
        if alert.waitForExistence(timeout: 5) { alert.buttons["Discard activity"].tap() }
    }
}


extension XCTestCase {
    @MainActor
    func selectLaunchSport(_ sport: String, in app: XCUIApplication) {
        let selector = app.buttons["activity.launch.workouts"]
        XCTAssertTrue(selector.waitForExistence(timeout: 15), app.debugDescription)
        selector.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let titles = ["planned": "Planned", "run": "Run", "walk": "Walk", "hike": "Hike", "bike": "Bike"]
        let title = sport == "planned" && app.launchArguments.contains("(es)") ? "Planificado" : titles[sport]!
        // Native menu rows belong to a collection view; Today workout cards can share the sport label.
        let menuTitle = sport == "planned" && !app.collectionViews.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch.waitForExistence(timeout: 1) ? "Run" : title
        let choices = app.collectionViews.buttons.matching(NSPredicate(format: "label == %@", menuTitle))
        let choice = choices.element(boundBy: 0)
        XCTAssertTrue(choice.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(choices.count, 1, "The native menu must have one sport choice")
        tapStableElement(choice, in: app)
        let committed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            selector.label == title || (sport == "planned" && (selector.label == "Run" || app.navigationBars["Plan setup"].exists))
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [committed], timeout: 5), .completed, app.debugDescription)
        dismissFixturePermissionAlerts(app)
    }

    @MainActor
    func selectLaunchMode(_ mode: String, in app: XCUIApplication) {
        tapStableElement(app.buttons["activity.goal.edit"], in: app)
        let choice = app.buttons["activity.goal.mode.\(mode)"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5), app.debugDescription)
        tapStableElement(choice, in: app)
        XCTAssertTrue(choice.waitForNonExistence(timeout: 5), app.debugDescription)
        let units = ["distance": ["km", "mi"], "time": ["min"], "calories": ["kcal"]]
        let titles = ["distance": "Custom distance", "time": "Custom time", "calories": "Custom calories"]
        if let expectedUnits = units[mode] {
            let editorReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let field = app.textFields["activity.goal.custom"]
                return field.exists && field.label == titles[mode]
                    && expectedUnits.contains(where: { app.staticTexts[$0].exists })
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [editorReady], timeout: 8), .completed,
                           "The \(mode) editor must own the visible unit before editing: \(app.debugDescription)")
        }
    }

    @MainActor
    func openLaunchSettings(in app: XCUIApplication) {
        let settings = app.buttons["activity.launch.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), app.debugDescription)
        settings.tap()
    }

    @MainActor
    func openAllActivityHistory(in app: XCUIApplication) {
        let choices = app.buttons.matching(NSPredicate(format: "label == %@", "All"))
        let all = choices.element(boundBy: 0)
        reveal(all, in: app)
        XCTAssertEqual(choices.count, 1, "Me has one All activity-history action")
        tapStableElement(all, in: app)
        XCTAssertTrue(app.navigationBars["My Activities"].waitForExistence(timeout: 5), app.debugDescription)
    }
}


extension XCUIApplication {
    /// iOS 27 includes the opacity-hidden dashboard in XCUI snapshots. Resolve
    /// the live control by actionability and require one owner, never tree order.
    @MainActor
    func activeRecordingControl(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let query = buttons.matching(identifier: label)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            query.allElementsBoundByIndex.filter { $0.isHittable && self.frame.intersects($0.frame) }.count == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, debugDescription, file: file, line: line)
        let actionable = query.allElementsBoundByIndex.filter { $0.isHittable && frame.intersects($0.frame) }
        XCTAssertEqual(actionable.count, 1, "Exactly one actionable \(label) control must own the visible panel", file: file, line: line)
        return actionable.first ?? query.element(boundBy: 0)
    }
}


extension XCTestCase {
    @MainActor
    func commitLaunchGoal(in app: XCUIApplication) {
        tapStableElement(app.buttons["activity.goal.done"], in: app)
    }

    @MainActor
    func tapStableElement(_ element: XCUIElement, in app: XCUIApplication,
                          offset: CGVector = CGVector(dx: 0.5, dy: 0.5),
                          file: StaticString = #filePath, line: UInt = #line) {
        var previousFrame = CGRect.null
        var stableSamples = 0
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard element.exists, element.isHittable, element.isEnabled else { stableSamples = 0; return false }
            let frame = element.frame
            stableSamples = frame == previousFrame ? stableSamples + 1 : 0
            previousFrame = frame
            return stableSamples >= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed, app.debugDescription, file: file, line: line)
        element.coordinate(withNormalizedOffset: offset).tap()
    }
}
