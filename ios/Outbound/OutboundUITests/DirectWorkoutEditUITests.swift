import XCTest

/// Explicitly selected, isolated local-API UI verification. Never calls production.
final class DirectWorkoutEditUITests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }
    private let base: String = {
        let value = ProcessInfo.processInfo.environment["OUTBOUND_DIRECT_EDIT_BASE_URL"] ?? "http://127.0.0.1:28481"
        precondition(["http://127.0.0.1:28480", "http://127.0.0.1:28481"].contains(value), "Workout UI fixtures must stay on their isolated loopback ports")
        return value
    }()
    private let fixtureAccount = "workout-ui-" + UUID().uuidString

    /// Exercises the real Plan → Workout → native Complete menu, including the
    /// network failure that previously placed feedback over the action itself.
    @MainActor
    func testWorkoutCompletionLookupFailureToastAndRetry() async throws {
        try await control("reset")
        let app = launchDirectEditApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1"])
        let planTab = app.buttons["tab.plan"]
        XCTAssertTrue(planTab.waitForExistence(timeout: 10), app.debugDescription)
        tapStableElement(planTab, in: app)
        XCTAssertTrue(app.staticTexts["Your schedule"].waitForExistence(timeout: 20), app.debugDescription)
        let workoutRows = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "Easy", "run"))
        let visibleRow = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            workoutRows.allElementsBoundByIndex.filter { $0.isHittable }.count == 1
        }, object: nil)
        await fulfillment(of: [visibleRow], timeout: 10)
        let workout = try XCTUnwrap(workoutRows.allElementsBoundByIndex.first { $0.isHittable })
        tapStableElement(workout, in: app)
        let complete = app.buttons["Complete"].firstMatch
        let food = app.buttons["Food & fueling"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(food.exists, app.debugDescription)
        let baseline = [complete.frame, food.frame]
        capture("completion-01-before-lookup")

        try await control("candidates-fail-next")
        tapStableElement(complete, in: app)
        let link = app.buttons["Link activity"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5), app.debugDescription)
        link.tap()
        let pending = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Loading activities"), object: complete)
        await fulfillment(of: [pending], timeout: 8)
        XCTAssertFalse(complete.isEnabled)
        XCTAssertEqual(complete.frame, baseline[0], "Pending lookup must not move its trigger")
        XCTAssertEqual(food.frame, baseline[1], "Pending lookup must not move nearby content")
        capture("completion-02-pending-lookup")
        try await control("release-candidates")

        let message = "Could not update. Connect and try again."
        let feedback = app.staticTexts[message]
        XCTAssertTrue(feedback.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(feedback.label, message)
        XCTAssertTrue(complete.isEnabled, "Temporary failure must permit retry")
        XCTAssertEqual(complete.frame, baseline[0], "Feedback must not move its trigger")
        XCTAssertEqual(food.frame, baseline[1], "Feedback must not move nearby content")
        let frame = feedback.frame
        XCTAssertTrue(app.frame.contains(frame), "Feedback must fit in the screen: \(frame)")
        XCTAssertGreaterThan(frame.width, complete.frame.width, "Full failure copy must not inherit button width")
        XCTAssertGreaterThan(frame.height, 0)
        XCTAssertGreaterThan(frame.minY, max(complete.frame.maxY, food.frame.maxY) + 12, "Feedback must clear the action and neighboring Food control")
        XCTAssertFalse(frame.intersects(complete.frame))
        XCTAssertFalse(frame.intersects(food.frame))
        XCTAssertLessThan(frame.maxY, planTab.frame.minY, "Feedback must sit fully above the dock")
        capture("completion-03-readable-failure-toast")

        // Avoid a stability wait here: retry deliberately occurs during the
        // four-second toast lifetime, proving feedback cannot consume the tap.
        XCTAssertTrue(feedback.exists)
        complete.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(link.waitForExistence(timeout: 3), app.debugDescription)
        link.tap()
        XCTAssertTrue(app.navigationBars["Link recorded activity"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "No unlinked activities")).firstMatch.exists)
        let evidence = try await fixtureJSON("/__fixture/candidate-evidence")
        let requests = try XCTUnwrap(evidence["requests"] as? [[String: Any]])
        XCTAssertEqual(requests.compactMap { $0["status"] as? Int }, [503, 200], "Exactly one temporary failure followed by one real retry lookup")
        capture("completion-04-retry-picker")
    }

    @MainActor
    func testWorkoutCompletionOpensCachedActivityBeforeRefreshFinishes() async throws {
        try await control("reset")
        try await control("seed-linkable-activity")
        let app = launchDirectEditApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1"])
        let me = app.buttons["tab.me"]
        XCTAssertTrue(me.waitForExistence(timeout: 10), app.debugDescription)
        let settings = app.buttons["Settings"]
        for _ in 0..<3 {
            tapStableElement(me, in: app)
            if settings.waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(settings.exists, app.debugDescription)
        openAllActivityHistory(in: app)
        let title = "Saved morning run"
        let savedActivity = app.staticTexts[title].firstMatch
        XCTAssertTrue(savedActivity.waitForExistence(timeout: 15), "The recording must already be visible in Activity History")

        let planTab = app.buttons["tab.plan"]
        tapStableElement(planTab, in: app)
        XCTAssertTrue(app.staticTexts["Your schedule"].waitForExistence(timeout: 20), app.debugDescription)
        let workout = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "Easy", "run"))
        let scheduledRow = workout.allElementsBoundByIndex.first { $0.isHittable }
        tapStableElement(try XCTUnwrap(scheduledRow), in: app)
        let complete = app.buttons["Complete"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)

        try await control("candidates-fail-next")
        tapStableElement(complete, in: app)
        let link = app.buttons["Link activity"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5), app.debugDescription)
        link.tap()
        let picker = app.navigationBars["Link recorded activity"]
        XCTAssertTrue(picker.waitForExistence(timeout: 8), "Cached lookup must open while the server request is held")
        let cached = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(cached.exists, app.debugDescription)
        capture("completion-05-cached-picker-before-refresh")

        let deadline = ContinuousClock.now + .seconds(5)
        var requests = [[String: Any]]()
        repeat {
            let evidence = try await fixtureJSON("/__fixture/candidate-evidence")
            requests = try XCTUnwrap(evidence["requests"] as? [[String: Any]])
            if !requests.isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < deadline
        XCTAssertEqual(requests.count, 1, "Picker should refresh incomplete history after opening")
        XCTAssertTrue(requests.first?["status"] is NSNull, "Cache was visible before the refresh completed")
        try await control("release-candidates")
        let failureDeadline = ContinuousClock.now + .seconds(5)
        repeat {
            let evidence = try await fixtureJSON("/__fixture/candidate-evidence")
            requests = try XCTUnwrap(evidence["requests"] as? [[String: Any]])
            if requests.first?["status"] as? Int == 503 { break }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < failureDeadline
        XCTAssertEqual(requests.compactMap { $0["status"] as? Int }, [503])
        XCTAssertTrue(cached.exists, "A failed background refresh must preserve the cached recording")
        XCTAssertTrue(picker.exists, app.debugDescription)
        capture("completion-06-cached-picker-after-refresh-failure")
        picker.buttons["Cancel"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 8), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Could not update. Connect and try again."].exists)
    }

    @MainActor
    func testTodayRunUsesPlanAndManualGoalKeepsScheduledCard() async throws {
        try await control("reset")
        let tips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1", "-measurement_unit_system_v1", "metric",
            "-OutboundUITestDirectWorkoutAccount", fixtureAccount, "-today_planned_workout_card_minimized_v1", "NO"]
            + tips.flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] })
        // Fixture authentication can leave its keyboard mounted on first boot.
        app.terminate(); app.launch(); dismissFixturePermissionAlerts(app)
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(app.buttons["activity.launch.workouts"].label, "Run")
        tapStableElement(app.buttons["activity.goal.edit"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.mode.planned"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["activity.goal.mode.planned"].isSelected)
        XCTAssertFalse(app.buttons["activity.goal.mode.race"].exists)
        XCTAssertFalse(app.buttons["activity.goal.mode.curated"].exists)
        tapStableElement(app.buttons["activity.goal.mode.time"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.cancel"].waitForExistence(timeout: 5))
        tapStableElement(app.buttons["activity.goal.cancel"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.cancel"].waitForNonExistence(timeout: 5))
        tapStableElement(app.buttons["activity.goal.edit"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.mode.planned"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["activity.goal.mode.planned"].isSelected, "Cancel must preserve the planned launch")
        tapStableElement(app.buttons["activity.goal.mode.time"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.done"].waitForExistence(timeout: 5))
        commitLaunchGoal(in: app)
        XCTAssertTrue(app.buttons["activity.goal.done"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(change.exists && change.isHittable, "Manual goal must preserve the scheduled workout controls")
        capture("today-run-manual-goal-and-schedule")
        selectLaunchMode("freestyle", in: app)
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, "Set goal")
        XCTAssertTrue(change.exists)
        capture("today-run-free-and-schedule")
        selectLaunchMode("planned", in: app)
        tapStableElement(app.buttons["activity.goal.edit"], in: app)
        XCTAssertTrue(app.buttons["activity.goal.mode.planned"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["activity.goal.mode.planned"].isSelected)
        tapStableElement(app.buttons["activity.goal.mode.planned"], in: app)
        capture("today-run-planned-goal-and-schedule")
    }

    @MainActor
    func testTodayWeeklyStreakDismissalKeepsPlannedControlsAtStandardAndLargeText() async throws {
        try await control("reset")
        try await control("seed-linkable-activity")
        try await control("seed-group-event")

        for (size, account) in [("standard", fixtureAccount), ("accessibility-medium", fixtureAccount + "-large")] {
            let tips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
            var arguments = ["-OutboundAPIBaseURL", base + "/v1", "-OutboundUITestDirectWorkoutAccount", account,
                "-OutboundTodayGroupJoinUITest", "-today_planned_workout_card_minimized_v1", "NO",
                "-tooltip.today_sport_selector.presentations.v3", "3"]
                + tips.flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }
            if size == "accessibility-medium" {
                arguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
            }

            let app = launchFixtureApp(extraArguments: arguments)
            let planned = app.buttons["todayPlannedWorkoutDetails"]
            let change = app.buttons["todayDirectEdit"]
            let group = app.buttons["today.group.restore"]
            let start = app.buttons["tab.start"]
            let goal = app.buttons["activity.goal.edit"]
            let route = app.buttons["activity.launch.route"]
            XCTAssertTrue(planned.waitForExistence(timeout: 25), app.debugDescription)
            XCTAssertTrue(group.waitForExistence(timeout: 8), app.debugDescription)

            let row = app.buttons["today.weekly_streak"]
            let close = app.buttons["today.weekly_streak.dismiss"]
            if !row.waitForExistence(timeout: 4) {
                // The streak may yield to the expanded map tools on a short
                // screen. Collapse them through the normal Today affordance.
                let rail = app.buttons["today.overflow"]
                XCTAssertTrue(rail.isHittable)
                if rail.value as? String == "Expanded" { tapStableElement(rail, in: app) }
            }
            XCTAssertTrue(row.waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertTrue(row.isHittable && close.isHittable, app.debugDescription)
            XCTAssertEqual(app.buttons.matching(identifier: "today.weekly_streak").count, 1)
            let frameTolerance: CGFloat = 0.000_001
            XCTAssertGreaterThanOrEqual(min(close.frame.width, close.frame.height), 44 - frameTolerance)
            XCTAssertGreaterThanOrEqual(min(row.frame.width - close.frame.width, row.frame.height), 44 - frameTolerance)
            XCTAssertEqual(close.frame.minY, row.frame.minY, accuracy: 1)
            XCTAssertEqual(close.frame.maxX, row.frame.maxX, accuracy: 1)
            let chevronPoint = CGPoint(x: close.frame.midX, y: row.frame.maxY - 12)
            XCTAssertTrue(row.frame.contains(chevronPoint))
            XCTAssertGreaterThan(chevronPoint.y, close.frame.maxY)

            for identifier in ["today.overflow", "today.conditions", "today.inbox", "today.stretch",
                               "today.action_rail.photo", "today.action_rail.group"] {
                let control = app.buttons[identifier]
                if control.exists && control.isHittable {
                    XCTAssertLessThanOrEqual(control.frame.maxY, row.frame.minY + frameTolerance,
                                             "\(control) overlaps or follows the streak at \(size)")
                }
            }
            for control in [planned, change, group, start, goal, route] {
                XCTAssertTrue(control.exists && control.isHittable, "\(control) is unavailable at \(size)")
                XCTAssertLessThanOrEqual(row.frame.maxY, control.frame.minY + frameTolerance,
                                         "Streak overlaps or follows \(control) at \(size)")
            }
            let plannedBottom = planned.frame.maxY
            capture("streak-trailing-01-\(size)-above-planned")

            let progress = app.navigationBars["Progress"]
            tapStableElement(row, in: app)
            XCTAssertTrue(progress.waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertTrue(app.staticTexts["Weekly streak"].exists)
            progress.buttons["Back"].tap()
            XCTAssertTrue(close.waitForExistence(timeout: 8))

            // The chevron shares the Progress button, underneath the close square.
            let chevron = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: close.frame.midX - app.frame.minX, dy: row.frame.maxY - 12 - app.frame.minY
            ))
            chevron.tap()
            XCTAssertTrue(progress.waitForExistence(timeout: 8), app.debugDescription)
            progress.buttons["Back"].tap()
            XCTAssertTrue(close.waitForExistence(timeout: 8))

            let goalLabel = goal.label
            let routeValue = route.value as? String
            tapStableElement(close, in: app)
            XCTAssertTrue(row.waitForNonExistence(timeout: 8), app.debugDescription)
            XCTAssertFalse(close.exists)
            XCTAssertFalse(progress.exists)
            XCTAssertTrue(planned.exists && change.isHittable && group.isHittable && start.isHittable)
            XCTAssertEqual(goal.label, goalLabel)
            XCTAssertEqual(route.value as? String, routeValue)
            XCTAssertEqual(planned.frame.maxY, plannedBottom, accuracy: 1)
            capture("streak-trailing-02-\(size)-planned-after-close")

            app.terminate()
            app.launch()
            dismissFixturePermissionAlerts(app)
            XCTAssertTrue(planned.waitForExistence(timeout: 20), app.debugDescription)
            XCTAssertTrue(change.isHittable && start.isHittable)
            XCTAssertFalse(row.exists || close.exists, "Today dismissal must persist after relaunch")
            let me = app.buttons["tab.me"]
            tapStableElement(me, in: app)
            let progressEntry = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "View insights")).firstMatch
            XCTAssertTrue(progressEntry.waitForExistence(timeout: 8), app.debugDescription)
            tapStableElement(progressEntry, in: app)
            XCTAssertTrue(app.navigationBars["Progress"].waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertTrue(app.staticTexts["Weekly streak"].exists, "Progress should still show the streak after hiding it on Today")
            app.terminate()
        }
    }

    @MainActor
    func testDirectEditActualTodayFlow() async throws {
        try await control("reset")
        let app = launchDirectEditApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1", "-measurement_unit_system_v1", "metric", "-outbound_theme_v1", "victoryGold", "-appearance_mode_v1", "light"])
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30), app.debugDescription)
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let target = app.textFields["todayEditTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(target.value as? String, "28:30")
        XCTAssertTrue(app.staticTexts["todayEditGoal"].exists, "A protected multiphase goal remains static")
        XCTAssertFalse(app.buttons["todayEditGoal"].exists, "Goal conversion must preserve the workout phases")
        capture("01-real-today-initial")
        target.tap()
        target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "25:30")
        capture("02-keyboard-edit")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["todayEditReason"].tap()
        app.buttons["Low energy"].tap()
        XCTAssertEqual(target.value as? String, "25:30", "Reason must preserve draft")
        app.buttons["todayEditChooseWorkout"].tap()
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 8))
        app.buttons["Close"].tap()
        XCTAssertEqual(target.value as? String, "25:30", "Picker cancel must preserve draft")
        app.buttons["todayEditEffort"].tap()
        app.buttons.matching(identifier: "Very easy").allElementsBoundByIndex.last!.tap()
        capture("03-reason-effort-draft")
        try await control("fail-next")
        app.buttons["todayChangeApply"].tap()
        XCTAssertTrue(app.staticTexts["todayEditFailure"].waitForExistence(timeout: 8), app.debugDescription)
        capture("04-failure-retains-draft")
        XCTAssertEqual(target.value as? String, "25:30")
        try await control("delay-next")
        app.buttons["todayChangeApply"].tap()
        capture("05-loading")
        XCTAssertTrue(target.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["todayDirectEdit"].exists)
        capture("06-applied-today")
        app.terminate()
        app.launch()
        selectLaunchSport("planned", in: app)
        XCTAssertTrue(change.waitForExistence(timeout: 30))
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.value as? String, "25:30", "Canonical reload must keep the saved target")
        app.buttons["todayEditChooseWorkout"].tap()
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 8))
        let workout = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Easy 30")).firstMatch
        reveal(workout, in: app)
        workout.tap()
        let use = app.buttons["todayEditUseWorkout"]
        reveal(use, in: app)
        capture("07-catalog-details-use")
        try await control("fail-next")
        use.tap()
        XCTAssertTrue(app.staticTexts["todayEditUseFailure"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(use.exists && use.isEnabled)
        capture("07b-use-failure-retains-selection")
        try await control("delay-next")
        use.tap()
        if use.exists {
            XCTAssertFalse(use.isEnabled)
            if app.buttons["Close"].exists { XCTAssertFalse(app.buttons["Close"].isEnabled) }
            XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
            capture("07c-use-loading-dismissal-blocked")
        }
        XCTAssertTrue(use.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(target.waitForNonExistence(timeout: 5))
        XCTAssertTrue(change.exists)
        XCTAssertFalse(app.buttons["Pause"].exists, "Use must not start recording")
        capture("08-use-closes-entire-flow")
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let targetBeforeCancel = target.value as? String
        let evidenceBeforeCancel = try await fixtureJSON("/__fixture/evidence")
        let editsBeforeCancel = try XCTUnwrap(evidenceBeforeCancel["edits"] as? [[String: Any]])
        let requestsBeforeCancel = try XCTUnwrap(evidenceBeforeCancel["trace"] as? [[String: Any]])
        let skipCountBefore = editsBeforeCancel.filter { $0["operation"] as? String == "skip" }.count
        let skipRequestsBefore = requestsBeforeCancel.filter { $0["operation"] as? String == "skip" }.count
        let editorSkip = app.buttons["todayEditSkip"]
        let skipDialog = app.sheets["Skip today’s workout?"]
        let skipActions = skipDialog.buttons.matching(identifier: "Skip today")
        XCTContext.runActivity(named: "Cancel skip in the owned native confirmation") { _ in
            tapStableElement(editorSkip, in: app)
            XCTAssertTrue(skipDialog.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertEqual(skipActions.count, 1, skipDialog.debugDescription)
            capture("08b-owned-skip-confirmation")
            let cancels = skipDialog.buttons.matching(identifier: "Cancel")
            XCTAssertLessThanOrEqual(cancels.count, 1)
            if cancels.count == 1 {
                cancels.element(boundBy: 0).tap()
            } else {
                // Native popovers omit the cancel-role action; tapping outside
                // is their cancellation interaction. Never tap the editor's Cancel.
                XCTAssertEqual(skipDialog.buttons.count, 1, skipDialog.debugDescription)
                let point = CGPoint(x: editorSkip.frame.midX, y: editorSkip.frame.midY)
                XCTAssertTrue(app.frame.contains(point))
                XCTAssertFalse(skipDialog.frame.contains(point))
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
            }
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (!skipDialog.exists || !skipActions.element(boundBy: 0).isHittable) && editorSkip.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed, app.debugDescription)
            XCTAssertTrue(target.exists)
            XCTAssertEqual(target.value as? String, targetBeforeCancel)
        }
        let evidenceAfterCancel = try await fixtureJSON("/__fixture/evidence")
        let editsAfterCancel = try XCTUnwrap(evidenceAfterCancel["edits"] as? [[String: Any]])
        let requestsAfterCancel = try XCTUnwrap(evidenceAfterCancel["trace"] as? [[String: Any]])
        XCTAssertEqual(editsAfterCancel.filter { $0["operation"] as? String == "skip" }.count, skipCountBefore)
        XCTAssertEqual(requestsAfterCancel.filter { $0["operation"] as? String == "skip" }.count, skipRequestsBefore)
        XCTContext.runActivity(named: "Confirm skip once in the owned native confirmation") { _ in
            tapStableElement(editorSkip, in: app)
            XCTAssertTrue(skipDialog.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertEqual(skipActions.count, 1, skipDialog.debugDescription)
            skipActions.element(boundBy: 0).tap()
        }
        XCTAssertTrue(change.waitForNonExistence(timeout: 15))
        let confirmedEvidence = try await fixtureJSON("/__fixture/evidence")
        let confirmedEdits = try XCTUnwrap(confirmedEvidence["edits"] as? [[String: Any]])
        XCTAssertEqual(confirmedEdits.filter { $0["operation"] as? String == "skip" }.count, skipCountBefore + 1)
        capture("09-skip-confirmed")
    }

    @MainActor
    func testMissingCapabilitiesKeepLocalDraftEditable() async throws {
        let proofURL = URL(fileURLWithPath: "/tmp/outbound-direct-edit-ui/missing-capabilities-proof.json")
        if FileManager.default.fileExists(atPath: proofURL.path) { try FileManager.default.removeItem(at: proofURL) }
        _ = try await fixtureJSON("/__fixture/reset", body: ["continuous": true])
        let app = launchDirectEditApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1", "-OutboundWorkoutEditMissingContextUITest", "-measurement_unit_system_v1", "metric"])
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30))
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let target = app.textFields["todayEditTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let proof = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: proofURL)) as? [String: Any])
        XCTAssertEqual(proof["fixtureAccount"] as? String, fixtureAccount)
        for key in ["originalContextPresent", "presentedContextMissing", "frozenPayloadPreserved"] {
            XCTAssertEqual(proof[key] as? Bool, true, key)
        }
        XCTAssertTrue(target.isEnabled)
        XCTAssertTrue(app.buttons["todayEditGoal"].isEnabled)
        XCTAssertTrue(app.buttons["todayEditEffort"].isEnabled)
        XCTAssertTrue(app.buttons["todayEditChooseWorkout"].isEnabled)
        XCTAssertTrue(app.buttons["todayEditSkip"].isEnabled)
        app.buttons["todayEditGoal"].tap(); app.buttons["Distance"].tap()
        target.tap(); target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "4")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["todayEditEffort"].tap(); app.buttons.matching(identifier: "Steady").allElementsBoundByIndex.last!.tap()
        app.buttons["todayEditReason"].tap(); app.buttons["Other"].tap()
        XCTAssertEqual(target.value as? String, "4")
        capture("25-local-draft-without-capabilities")
        // Keep the original time goal for the following ambiguous-save retry exercise.
        app.buttons["todayEditGoal"].tap(); app.buttons["Time"].tap()
        target.tap(); target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "25:30")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["todayEditChooseWorkout"].tap()
        let workout = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Easy 30")).firstMatch
        reveal(workout, in: app); workout.tap()
        let use = app.buttons["todayEditUseWorkout"]
        reveal(use, in: app)
        try await control("fail-next")
        use.tap()
        XCTAssertTrue(app.staticTexts["todayEditUseFailure"].waitForExistence(timeout: 10))
        XCTAssertTrue(use.isEnabled)
        capture("26-local-picker-selection-retained-after-failure")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Close"].tap()
        XCTAssertEqual(target.value as? String, "25:30")
        XCTAssertTrue(app.buttons["todayEditEffort"].label.contains("Steady"))
        try await control("drop-response-next")
        app.buttons["todayChangeApply"].tap()
        XCTAssertTrue(app.staticTexts["todayEditFailure"].waitForExistence(timeout: 10))
        XCTAssertEqual(target.value as? String, "25:30")
        XCTAssertTrue(target.isEnabled)
        capture("27-local-draft-retained-after-apply-failure")
        app.buttons["todayChangeApply"].tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 15))
        capture("28-local-draft-retry-saved")
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap(); target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "5")
        app.buttons["Done"].firstMatch.tap()
        _ = try await fixtureJSON("/__fixture/reset", body: ["duration": 1800])
        app.buttons["todayChangeApply"].tap()
        XCTAssertTrue(app.staticTexts["todayEditFailure"].waitForExistence(timeout: 10))
        XCTAssertEqual(target.value as? String, "5", "Changed canonical slot must not retarget this draft")
        capture("29-changed-baseline-retains-local-draft")
        app.buttons["Cancel"].tap()
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.value as? String, "30", "Next opening uses the refreshed canonical workout")
    }

    @MainActor
    func testNarrowLargestSpanishDark() async throws {
        try XCTSkipIf(true, "Spanish validation is paused until Bruce explicitly re-enables it")
        try await control("reset")
        let app = launchDirectEditApp(extraArguments: [
            "-OutboundAPIBaseURL", base + "/v1", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "-outbound_theme_v1", "neonPulse", "-appearance_mode_v1", "dark",
        ])
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30), app.debugDescription)
        reveal(change, in: app); change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let target = app.textFields["todayEditTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        capture("10-narrow-largest-spanish-dark-top")
        let reason = app.buttons["todayEditReason"]
        reveal(reason, in: app); reason.tap()
        let other = app.buttons["todayEditReasonOption-other"]
        reveal(other, in: app)
        other.tap()
        let apply = app.buttons["todayChangeApply"]
        XCTAssertTrue(apply.exists && apply.isHittable)
        capture("11-narrow-largest-reason-actions")
        for _ in 0..<8 where !target.isHittable { app.swipeDown() }
        XCTAssertTrue(target.isHittable, app.debugDescription)
        target.tap()
        try Data("focused".utf8).write(to: URL(fileURLWithPath: "/tmp/outbound-narrow-keyboard-focus-ready"))
        try await Task.sleep(for: .seconds(20))
        capture("12-narrow-largest-keyboard")
        let keyboard = app.keyboards.firstMatch
        let done = app.buttons["Listo"].firstMatch.exists ? app.buttons["Listo"].firstMatch : app.buttons["Done"].firstMatch
        XCTAssertTrue(keyboard.exists, "Narrow verification requires the real software keyboard")
        XCTAssertTrue(done.isHittable)
        XCTAssertLessThanOrEqual(done.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertLessThanOrEqual(apply.frame.maxY, keyboard.frame.minY + 1)
        let proof: [String: Any] = ["softwareKeyboardPresent": keyboard.exists,
            "keyboardTop": keyboard.frame.minY, "doneBottom": done.frame.maxY,
            "applyBottom": apply.frame.maxY, "doneHittable": done.isHittable,
            "applyHittable": apply.isHittable]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: "/tmp/outbound-direct-edit-ui/12-narrow-keyboard-viewport.json"))
        done.tap()
        XCTAssertTrue(apply.isHittable)
    }

    @MainActor
    func testNarrowLargestCatalogDetailsUse() async throws {
        try XCTSkipIf(true, "Spanish validation is paused until Bruce explicitly re-enables it")
        try await control("reset")
        let app = launchDirectEditApp(extraArguments: [
            "-OutboundAPIBaseURL", base + "/v1", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "-outbound_theme_v1", "neonPulse", "-appearance_mode_v1", "dark",
        ])
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30))
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let choose = app.buttons["todayEditChooseWorkout"]
        reveal(choose, in: app); choose.tap()
        let workout = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Easy 30")).firstMatch
        reveal(workout, in: app, maxSwipes: 15); workout.tap()
        let use = app.buttons["todayEditUseWorkout"]
        reveal(use, in: app, maxSwipes: 20)
        XCTAssertTrue(use.isHittable && use.isEnabled)
        capture("17-narrow-largest-details-use")
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 20))
        XCTAssertFalse(app.textFields["todayEditTarget"].exists)
    }

    @MainActor
    func testStaleEditorKeepsOriginalDraft() async throws {
        try await control("reset")
        let app = launchDirectEditApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1"])
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30))
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let target = app.textFields["todayEditTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "24")
        app.buttons["Done"].firstMatch.tap()
        // Replacing the canonical slot while its editor remains open must reject, never retarget.
        try await control("reset")
        app.buttons["todayChangeApply"].tap()
        XCTAssertTrue(app.staticTexts["todayEditFailure"].waitForExistence(timeout: 8))
        XCTAssertEqual(target.value as? String, "24")
        capture("13-stale-source-preserves-draft")
    }

    @MainActor
    func testExtremeInputAndReactiveThemes() async throws {
        try await control("reset")
        let app = launchDirectEditApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1"], overrideLaunchPreferences: false)
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30))
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let target = app.textFields["todayEditTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + String(Int.max))
        XCTAssertFalse(app.buttons["todayChangeApply"].isEnabled)
        capture("14-input-overflow-rejected")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Cancel"].firstMatch.tap()

        func selectTheme(_ name: String, mode: String) {
            app.buttons["tab.me"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let settings = app.buttons["Settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 5)); settings.tap()
            let theme = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Theme")).firstMatch
            reveal(theme, in: app); theme.tap()
            let choice = app.buttons[name]
            reveal(choice, in: app); choice.tap()
            XCTAssertEqual(choice.value as? String, "Selected")
            let modeButton = app.buttons[mode]
            for _ in 0..<8 where !modeButton.isHittable { app.swipeDown() }
            XCTAssertTrue(modeButton.isHittable); modeButton.tap()
            app.buttons["Done"].tap()
            app.navigationBars["Settings"].buttons.firstMatch.tap()
            let todayTab = app.buttons["tab.today"].exists ? app.buttons["tab.today"] : app.buttons["tab.start"]
            todayTab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(change.waitForExistence(timeout: 5))
            change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(target.waitForExistence(timeout: 5))
        }
        selectTheme("Neon Pulse", mode: "Dark")
        capture("15-dark-theme-reactive-editor")
        app.buttons["Cancel"].firstMatch.tap()
        selectTheme("Victory Gold", mode: "Light")
        capture("16-light-gold-reactive-editor")
    }

    @MainActor
    func testTodayJoinedGroupSaveCompletesPlannedWorkout() async throws {
        try await verifyTodayJoinedGroupSave(recoverBeforeSave: false)
    }

    @MainActor
    func testTodayJoinedGroupRecoverySaveCompletesPlannedWorkout() async throws {
        try await verifyTodayJoinedGroupSave(recoverBeforeSave: true)
    }

    @MainActor
    private func verifyTodayJoinedGroupSave(recoverBeforeSave: Bool) async throws {
        try await control("reset")
        try await control("seed-group-event")
        let original = try await fixtureJSON("/v1/planning/activity-suggestion")
        let primary = try XCTUnwrap(original["primary"] as? [String: Any])
        let context = try XCTUnwrap(original["editContext"] as? [String: Any])
        let plannedID = try XCTUnwrap(primary["plannedWorkoutId"] as? String)
        _ = try await fixtureJSON("/v1/planning/workout-edits/apply", body: [
            "plannedWorkoutId": plannedID, "suggestionId": primary["id"]!, "validForDate": original["validForDate"]!,
            "baseRevision": context["baseRevision"]!, "idempotencyKey": UUID().uuidString,
            "change": ["operation": "edit", "edits": ["target": ["kind": "time", "seconds": 1530]]]])
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1",
            "-OutboundUITestDirectWorkoutAccount", fixtureAccount, "-OutboundTodayGroupJoinUITest",
            "-OutboundWorkoutEditRecoveryUITest", "-measurement_unit_system_v1", "metric",
            "-tooltip.today_sport_selector.presentations.v3", "3"]
            + ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"].flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] })
        let chip = app.buttons["today.group.restore"]
        XCTAssertTrue(chip.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(chip.label.contains("Recovery group run"))
        XCTAssertTrue(app.buttons["todayPlannedWorkoutDetails"].exists, app.debugDescription)
        capture("group-plan-00-planned-with-joined-chip")
        chip.tap()
        let joined = app.buttons["today.group.join"]
        XCTAssertTrue(joined.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(joined.value as? String, "1")
        capture("group-plan-00-group-controls")
        app.buttons["today.group.minimize"].tap()
        XCTAssertEqual(app.buttons["tab.start"].label, "Start with Recovery group run")
        let goal = app.buttons["activity.goal.edit"]
        XCTAssertTrue(goal.waitForExistence(timeout: 20))
        XCTAssertTrue(goal.label.contains("Easy run"), goal.label)
        XCTAssertFalse(goal.label.contains("Recovery group run"))
        capture("group-plan-01-joined-with-planned-goal")
        tapStableElement(app.buttons["tab.start"], in: app)
        let pause = app.activeRecordingControl("Pause activity")
        XCTAssertTrue(pause.waitForExistence(timeout: 25), app.debugDescription)
        pause.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 8))
        capture("group-plan-02-recording")
        app.activeRecordingControl("Finish activity").tap()
        if recoverBeforeSave {
            app.terminate()
            app.launchArguments.removeAll { $0 == "-OutboundUITestResetRecording" }
            app.launch()
            dismissFixturePermissionAlerts(app)
        }
        let save = app.buttons["SavePostRunSummaryButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 15))
        XCTAssertTrue(save.isEnabled, "Synthetic canonical start supplies six minutes")
        if recoverBeforeSave {
            capture("group-plan-recovered-review")
            // Exercise padded ink-free space inside the complete Save control.
            save.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.85)).tap()
        } else { save.tap() }
        XCTAssertTrue(app.staticTexts["You made time for this today."].waitForExistence(timeout: 20), app.debugDescription)
        capture("group-plan-03-saved")
        var evidence = try await fixtureJSON("/__fixture/evidence")
        for _ in 0..<30 where (evidence["completions"] as? [[String: Any]])?.isEmpty != false {
            try await Task.sleep(for: .milliseconds(500))
            evidence = try await fixtureJSON("/__fixture/evidence")
        }
        let completions = try XCTUnwrap(evidence["completions"] as? [[String: Any]])
        XCTAssertEqual(completions.count, 1)
        let completion = try XCTUnwrap(completions.first)
        XCTAssertEqual(completion["plannedWorkoutId"] as? String, plannedID)
        let activities = try XCTUnwrap(evidence["activities"] as? [[String: Any]])
        let activity = try XCTUnwrap(activities.first { $0["id"] as? String == completion["activityId"] as? String })
        let clientData = try XCTUnwrap(activity["clientData"] as? [String: Any])
        XCTAssertEqual(clientData["activityEventID"] as? String, "ui-recovery-event")
        let reference = try XCTUnwrap(clientData["performedWorkoutReference"] as? [String: Any])
        XCTAssertEqual(reference["plannedWorkoutId"] as? String, plannedID)
        let workout = try XCTUnwrap((evidence["workouts"] as? [[String: Any]])?.first { $0["id"] as? String == plannedID })
        XCTAssertEqual(workout["status"] as? String, "completed")
        let participant = try XCTUnwrap((evidence["participants"] as? [[String: Any]])?.first { $0["activityEventId"] as? String == "ui-recovery-event" })
        XCTAssertEqual(participant["outcome"] as? String, "completed")
        XCTAssertEqual(participant["recordedActivityId"] as? String, activity["id"] as? String)
        try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: "/tmp/outbound-direct-edit-ui/group-plan-completion-proof.json"))
    }

    @MainActor
    func testTodayPlannedGroupControlsKeepGoalAndOpenDetailsAtLargeText() async throws {
        try await control("reset")
        try await control("seed-group-event")
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1",
            "-OutboundUITestDirectWorkoutAccount", fixtureAccount, "-today_planned_workout_card_minimized_v1", "NO",
            "-OutboundTodayGroupJoinUITest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "-tooltip.today_sport_selector.presentations.v3", "3"]
            + ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"].flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] })
        let chip = app.buttons["today.group.restore"]
        XCTAssertTrue(chip.waitForExistence(timeout: 30), app.debugDescription)
        let goal = app.buttons["activity.goal.edit"].label
        let route = app.buttons["activity.launch.route"].value as? String
        let rail = app.buttons["today.overflow"]
        if rail.value as? String == "Expanded" { rail.tap() }
        // Inspect steady layout after the isolated failed-sharing toast clears.
        try await Task.sleep(for: .seconds(5))
        capture("group-plan-large-01-planned-with-chip")
        chip.tap()
        let join = app.buttons["today.group.join"]
        reveal(join, in: app)
        XCTAssertEqual(join.value as? String, "1")
        capture("group-plan-large-02-controls")
        join.tap()
        XCTAssertEqual(join.value as? String, "0")
        XCTAssertFalse(app.switches["today.group.shareLocation"].isEnabled)
        join.tap()
        XCTAssertEqual(join.value as? String, "1")
        let details = app.buttons["today.group.card"]
        for _ in 0..<5 where !details.isHittable { app.scrollViews.firstMatch.swipeDown() }
        XCTAssertTrue(details.isHittable, app.debugDescription)
        details.tap()
        let back = app.buttons["Back"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.navigationBars["Recovery group run"].exists, app.debugDescription)
        capture("group-plan-large-03-details")
        back.tap()
        XCTAssertTrue(chip.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(chip.label.contains("Joined"))
        XCTAssertEqual(app.buttons["activity.goal.edit"].label, goal)
        XCTAssertEqual(app.buttons["activity.launch.route"].value as? String, route)
        capture("group-plan-large-04-restored-today")
    }

    @MainActor
    func testEditedWorkoutRecoveryKeepsPerformedRevision() async throws {
        try await control("reset")
        let app = launchDirectEditApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1", "-OutboundWorkoutEditRecoveryUITest"])
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30))
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let target = app.textFields["todayEditTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.value as? String, "28:30")
        target.tap(); target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "25:30")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["todayChangeApply"].tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 10))
        let before = try await fixtureJSON("/v1/planning/activity-suggestion")
        let primary = try XCTUnwrap(before["primary"] as? [String: Any])
        let performedID = try XCTUnwrap(primary["workoutEditId"] as? String)
        let performedRevision = try XCTUnwrap(primary["workoutRevision"] as? String)
        let plannedID = try XCTUnwrap(primary["plannedWorkoutId"] as? String)
        openLaunchSettings(in: app)
        XCTAssertTrue(app.buttons["Outdoor"].waitForExistence(timeout: 5))
        app.buttons["Outdoor"].tap()
        XCTAssertTrue(app.buttons["Indoor"].waitForExistence(timeout: 5))
        app.buttons["Indoor"].tap()
        let start = app.buttons["tab.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let pause = app.activeRecordingControl("Pause activity")
        XCTAssertTrue(pause.waitForExistence(timeout: 25), app.debugDescription)
        pause.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 8))
        capture("18-edited-recording-before-restart")
        let latest = try await fixtureJSON("/v1/planning/activity-suggestion")
        let source = try XCTUnwrap(latest["primary"] as? [String: Any])
        let context = try XCTUnwrap(latest["editContext"] as? [String: Any])
        _ = try await fixtureJSON("/v1/planning/workout-edits/apply", body: [
            "plannedWorkoutId": plannedID, "suggestionId": source["id"]!, "validForDate": latest["validForDate"]!,
            "baseRevision": context["baseRevision"]!, "idempotencyKey": UUID().uuidString, "reason": NSNull(),
            "change": ["operation": "edit", "edits": ["target": ["kind": "time", "seconds": 1200], "effortPreset": "steady"]],
        ])
        app.terminate()
        app.launchArguments.removeAll { $0 == "-OutboundUITestResetRecording" || $0 == "-OutboundWorkoutEditRecoveryUITest" }
        app.launch(); dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 20), app.debugDescription)
        capture("19-edited-recording-recovered")
        app.activeRecordingControl("Finish activity").tap()
        let save = app.buttons["Save activity"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(save.isEnabled, "Synthetic canonical start supplies six minutes; production thresholds remain active")
        save.tap()
        XCTAssertTrue(app.staticTexts["You made time for this today."].waitForExistence(timeout: 20), app.debugDescription)
        capture("20-recovered-workout-saved")
        var evidence = try await fixtureJSON("/__fixture/evidence")
        for _ in 0..<12 where (evidence["completions"] as? [[String: Any]])?.isEmpty != false {
            try await Task.sleep(for: .milliseconds(500))
            evidence = try await fixtureJSON("/__fixture/evidence")
        }
        let completions = try XCTUnwrap(evidence["completions"] as? [[String: Any]])
        XCTAssertEqual(completions.count, 1)
        let completion = try XCTUnwrap(completions.first)
        XCTAssertEqual(completion["plannedWorkoutId"] as? String, plannedID)
        XCTAssertEqual(completion["workoutEditId"] as? String, performedID)
        XCTAssertEqual(completion["workoutRevision"] as? String, performedRevision)
        let proof: [String: Any] = ["performed": primary, "completion": completion, "edits": evidence["edits"] ?? []]
        let data = try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: "/tmp/outbound-direct-edit-ui/21-recovery-completion-linkage.json"))
    }

    private func fixtureJSON(_ path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: base + path)!)
        if let body {
            request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @MainActor
    func testCanonicalWorkoutReminderResolution() async throws {
        try await control("reset")
        let original = try await fixtureJSON("/v1/planning/activity-suggestion")
        let source = try XCTUnwrap(original["primary"] as? [String: Any])
        let context = try XCTUnwrap(original["editContext"] as? [String: Any])
        let plannedID = try XCTUnwrap(source["plannedWorkoutId"] as? String)
        let applied = try await fixtureJSON("/v1/planning/workout-edits/apply", body: [
            "plannedWorkoutId": plannedID, "suggestionId": source["id"]!, "validForDate": original["validForDate"]!,
            "baseRevision": context["baseRevision"]!, "idempotencyKey": UUID().uuidString,
            "change": ["operation": "edit", "edits": ["target": ["kind": "time", "seconds": 1530]]],
        ])
        let receipt = try XCTUnwrap(applied["receipt"] as? [String: Any])
        let path = "/tmp/outbound-direct-edit-ui/23-reminder-resolution.json"
        try? FileManager.default.removeItem(atPath: path)
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1", "-OutboundWorkoutReminderUITest", plannedID, "-OutboundUITestDirectWorkoutAccount", fixtureAccount])
        for _ in 0..<60 where !FileManager.default.fileExists(atPath: path) { try await Task.sleep(for: .milliseconds(500)) }
        let proof = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        let reference = try XCTUnwrap(proof["workoutReference"] as? [String: Any])
        XCTAssertEqual(reference["id"] as? String, plannedID)
        XCTAssertEqual(reference["workoutEditId"] as? String, receipt["workoutEditId"] as? String)
        XCTAssertEqual(reference["workoutRevision"] as? String, receipt["revision"] as? String)
        XCTAssertEqual(proof["targetDurationSeconds"] as? Int, 1530)
        XCTAssertEqual(proof["startedFromWorkoutReminder"] as? Bool, true)
        XCTAssertEqual((proof["workoutSteps"] as? [[String: Any]])?.count, 3)
        XCTAssertNotEqual(proof["title"] as? String, "Stale cached title")
        capture("23-canonical-reminder-launch")
        app.terminate()
        try? FileManager.default.removeItem(atPath: "/tmp/outbound-direct-edit-ui/23-canonical-reminder-proof.json")
        try FileManager.default.copyItem(atPath: path, toPath: "/tmp/outbound-direct-edit-ui/23-canonical-reminder-proof.json")
        try FileManager.default.removeItem(atPath: path)
        app.launchArguments += ["-OutboundWorkoutReminderStaleUITest"]
        app.launch()
        for _ in 0..<60 where !FileManager.default.fileExists(atPath: path) { try await Task.sleep(for: .milliseconds(500)) }
        let stale = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any])
        XCTAssertEqual(stale["unavailable"] as? Bool, true)
        selectLaunchSport("planned", in: app)
        XCTAssertTrue(app.buttons["todayDirectEdit"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Pause activity"].exists)
        capture("24-stale-reminder-returns-today")
    }

    @MainActor
    func testFocusedKeyboardViewport() async throws {
        try await control("reset")
        let app = launchDirectEditApp(extraArguments: ["-OutboundAPIBaseURL", base + "/v1", "-outbound_theme_v1", "victoryGold", "-appearance_mode_v1", "light"])
        let change = app.buttons["todayDirectEdit"]
        XCTAssertTrue(change.waitForExistence(timeout: 30))
        change.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let target = app.textFields["todayEditTarget"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(target.value as? String, "28:30")
        target.tap(); target.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "25:30")
        try Data("focused".utf8).write(to: URL(fileURLWithPath: "/tmp/outbound-keyboard-focus-ready"))
        // A host-side, task-device-only keyboard toggle may run in this diagnostic window.
        try await Task.sleep(for: .seconds(20))
        let keyboard = app.keyboards.firstMatch
        let done = app.buttons["Done"].firstMatch
        let apply = app.buttons["todayChangeApply"]
        capture("22-stable-focused-keyboard-viewport")
        let limit = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
        let proof: [String: Any] = ["softwareKeyboardPresent": keyboard.exists,
            "viewportBottom": limit, "doneBottom": done.frame.maxY, "applyBottom": apply.frame.maxY,
            "doneHittable": done.isHittable, "applyHittable": apply.isHittable]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: "/tmp/outbound-direct-edit-ui/22-keyboard-viewport.json"))
        XCTAssertTrue(done.exists && done.isHittable)
        XCTAssertLessThanOrEqual(done.frame.maxY, limit + 1)
        XCTAssertLessThanOrEqual(apply.frame.maxY, limit + 1)
        done.tap()
        XCTAssertEqual(target.value as? String, "25:30")
    }

    @MainActor
    private func launchDirectEditApp(extraArguments: [String], overrideLaunchPreferences: Bool = true) -> XCUIApplication {
        let tips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        let app = launchFixtureApp(extraArguments: extraArguments
            + ["-OutboundUITestDirectWorkoutAccount", fixtureAccount, "-today_planned_workout_card_minimized_v1", "NO"]
            + tips.flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }, overrideLaunchPreferences: overrideLaunchPreferences)
        selectLaunchSport("planned", in: app)
        return app
    }

    private func control(_ action: String) async throws {
        var request = URLRequest(url: URL(string: base + "/__fixture/" + action)!)
        request.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }
    @MainActor private func capture(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot); attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
        let directory = ProcessInfo.processInfo.environment["DIRECT_EDIT_SCREENSHOTS"] ?? "/tmp/outbound-direct-edit-ui"
        do {
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
    }
}
