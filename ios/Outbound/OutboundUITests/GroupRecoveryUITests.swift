import XCTest

final class GroupRecoveryUITests: XCTestCase {
    private let routeDismissedTips = ["theme_discovery", "activity_overflow", "music_discovery", "cheer_me_on", "voice_guide", "shoes"]
        .flatMap { ["-tooltip.\($0).dismissed.v1", "YES"] }

    @MainActor
    func testColdOpenAdhocRoomRestoresTodayAndSetupWithoutMutations() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(adhocLobby: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(), "-OutboundOpenRoomRestoreUITest"
        ] + routeDismissedTips)
        for restart in 0...1 {
            if restart > 0 {
                app.terminate()
                app.launchArguments.removeAll { $0 == "-OutboundUITestResetRecording" || $0 == "-OutboundOpenRoomRestoreUITest" }
                app.launch()
                dismissFixturePermissionAlerts(app)
            }
            let card = app.buttons["today.group.card"]
            XCTAssertTrue(card.waitForExistence(timeout: 20), app.debugDescription)
            XCTAssertFalse(app.buttons["today.group.join"].exists)
            // Rendering the restored Today card after scene reentry must not
            // overflow Swift's generic metadata stack on a physical device.
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
            let todayScreenshot = XCTAttachment(screenshot: app.screenshot())
            todayScreenshot.name = "Cold open room Today \(restart)"
            todayScreenshot.lifetime = .keepAlways
            add(todayScreenshot)
            if restart == 0 {
                if !app.buttons["today.action_rail.group"].isHittable { app.buttons["today.overflow"].tap() }
                tapStableElement(app.buttons["today.action_rail.group"], in: app)
            } else { tapStableElement(card, in: app) }
            XCTAssertTrue(app.buttons["group.setup.share_map"].waitForExistence(timeout: 8), app.debugDescription)
            XCTAssertEqual(app.buttons["group.setup.share_map"].value as? String, "Off")
            XCTAssertFalse(app.buttons["group.setup.create"].exists)
            XCTAssertFalse(app.buttons["group.setup.plan_later"].exists)
            XCTAssertTrue(app.buttons["group.setup.prepare_invite"].exists)
            XCTAssertFalse(app.staticTexts["An invitation isn’t available for this live map."].exists)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Cold open room restored \(restart)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.buttons["group.setup.close"].tap()
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), 0)
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/ui-recovery-event/invitations"), 0)
            XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        }
        tapStableElement(app.buttons["today.group.card"], in: app)
        let invite = app.buttons["group.setup.prepare_invite"]
        XCTAssertTrue(invite.waitForExistence(timeout: 8))
        invite.tap()
        XCTAssertTrue(app.images["Run invitation QR code"].waitForExistence(timeout: 10))
        XCTAssertEqual(fixture.requestCount("POST /social/activity-events/ui-recovery-event/invitations"), 1)
        XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), 0)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        let inviteScreenshot = XCTAttachment(screenshot: app.screenshot())
        inviteScreenshot.name = "Restored room explicit Invite QR"
        inviteScreenshot.lifetime = .keepAlways
        add(inviteScreenshot)
        app.terminate()
        fixture.setRoomClosed(true)
        app.launch()
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 15))
        let read = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.requestCount("GET /social/activity-events/ui-recovery-event") >= 3
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [read], timeout: 10), .completed)
        XCTAssertFalse(app.buttons["today.group.card"].exists, "Closed room must not survive cached-ID restoration")
    }

    @MainActor
    func testOrganizerRestoresServerInvitationWithoutIssuingAnother() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(adhocLobby: true, existingInvitation: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start()
        ] + routeDismissedTips)
        for restart in 0...1 {
            if restart > 0 {
                app.terminate()
                app.launchArguments.removeAll { $0 == "-OutboundUITestResetRecording" || $0 == "-OutboundOpenRoomRestoreUITest" }
                app.launch()
                dismissFixturePermissionAlerts(app)
            }
            XCTAssertTrue(app.buttons["today.group.card"].waitForExistence(timeout: 20), app.debugDescription)
            tapStableElement(app.buttons["today.group.card"], in: app)
            XCTAssertTrue(app.images["Run invitation QR code"].waitForExistence(timeout: 12), app.debugDescription)
            XCTAssertFalse(app.buttons["group.setup.prepare_invite"].exists)
            XCTAssertEqual(app.buttons["group.setup.share_map"].value as? String, "Off")
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Server invitation restored without POST \(restart)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/ui-recovery-event/invitations"), 0)
            XCTAssertEqual(fixture.requestCount("POST /social/activity-events/adhoc"), 0)
            XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
            app.buttons["group.setup.close"].tap()
        }
    }

    @MainActor
    func testInvitationLookupFailureKeepsRoomAndOffersRetry() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(adhocLobby: true, existingInvitation: true)
        fixture.setInvitationLookupFailure(true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(), "-OutboundOpenRoomRestoreUITest"
        ] + routeDismissedTips)
        XCTAssertTrue(app.buttons["today.group.card"].waitForExistence(timeout: 20))
        tapStableElement(app.buttons["today.group.card"], in: app)
        let retry = app.buttons["group.setup.retry_invite"]
        XCTAssertTrue(retry.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.buttons["group.setup.prepare_invite"].exists)
        XCTAssertEqual(app.buttons["group.setup.share_map"].value as? String, "Off")
        captureGroupRoute(app, "Invitation lookup failed with room retained")
        fixture.setInvitationLookupFailure(false)
        retry.tap()
        XCTAssertTrue(app.images["Run invitation QR code"].waitForExistence(timeout: 12))
        XCTAssertFalse(retry.exists)
        XCTAssertEqual(fixture.requestCount("POST /social/activity-events/ui-recovery-event/invitations"), 0)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        captureGroupRoute(app, "Invitation lookup retry restores QR")
    }

    @MainActor
    func testColdRunInvitationPresentsConsentWithoutReviewPillAndDismissesOnce() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/activity/ui-review-token"
        ])
        let join = app.buttons["run.invitation.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["Review run invitation"].exists)
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-review-token/accept"), 0)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "run-invitation-review"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Not Now"].tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: join)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 10))
        XCTAssertFalse(join.exists)
        XCTAssertFalse(app.buttons["Review run invitation"].exists)
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-review-token/accept"), 0)
    }

    @MainActor
    func testContextualInvitationAcceptsWithoutLocationAndRoomRequiresOptIn() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(adhocLobby: true, startsAsInvitee: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/activity/ui-review-token"
        ] + routeDismissedTips)
        let join = app.buttons["run.invitation.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 20), app.debugDescription)
        let title = app.staticTexts["run.invitation.title"]
        let titleFrame = title.frame
        XCTAssertTrue(app.staticTexts["Maya Rivera"].exists)
        XCTAssertFalse(app.staticTexts["Waterfront park entrance"].exists)
        XCTAssertFalse(app.staticTexts["An easy conversational run along the water."].exists)
        XCTAssertTrue(app.staticTexts["run.invitation.participants"].label.contains("7 participants"))
        XCTAssertFalse(app.staticTexts["run.invitation.roster_preview"].exists)
        XCTAssertEqual(fixture.requestCount("GET /social/activity-events/ui-recovery-event"), 0)
        XCTAssertTrue(app.navigationBars["Run details"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.7) // Settle only the native toolbar animation before evidence.
        captureGroupRoute(app, "forwardable-count-only")
        join.tap()
        let share = app.switches["activity.event.share_location"]
        XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(share.value as? String, "0")
        XCTAssertTrue(app.navigationBars["Run details"].exists)
        XCTAssertEqual(title.frame.minY, titleFrame.minY, accuracy: 1)
        XCTAssertEqual(title.frame.minX, titleFrame.minX, accuracy: 1)
        XCTAssertFalse(join.exists)
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-review-token/accept"), 1)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        Thread.sleep(forTimeInterval: 0.7) // Evidence captures the completed toolbar transition.
        captureGroupRoute(app, "same-run-after-join-sharing-off")
        if !share.isHittable { app.collectionViews.firstMatch.swipeUp() }
        share.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        captureGroupRoute(app, "manual-location-opt-in-confirmation")
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        app.alerts.buttons["Cancel"].tap()
        XCTAssertEqual(share.value as? String, "0")
        let leave = app.buttons["Leave run"]
        for _ in 0..<8 where !leave.isHittable { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(leave.isHittable, app.debugDescription)
        leave.tap()
        XCTAssertTrue(app.navigationBars["Run details"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["today.group.card"].exists)
        let left = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.requestCount("DELETE /social/activity-events/ui-recovery-event/rsvp") == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [left], timeout: 5), .completed)
    }

    @MainActor
    func testInvitationStartReturnsToExistingActivityFlow() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(adhocLobby: true, startsAsInvitee: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/activity/ui-review-token"
        ] + routeDismissedTips)
        let join = app.buttons["run.invitation.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 20))
        join.tap()
        let start = app.buttons["Start activity"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        if app.alerts["Enable location"].waitForExistence(timeout: 1) {
            app.alerts["Enable location"].buttons["Enable location"].tap()
            dismissFixturePermissionAlerts(app)
        }
        XCTAssertTrue(app.navigationBars["Run details"].waitForNonExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["HoldToPause"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        captureGroupRoute(app, "invitation-start-existing-recording-flow")
    }

    @MainActor
    func testInvitationAuthorizedRosterPreviewIsLimitedToThreeNames() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(rosterPreview: ["Alice Chen", "Alice Lee", "Jordan Park", "Rina Test"])
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/activity/ui-planned-token"
        ] + routeDismissedTips)
        XCTAssertTrue(app.buttons["run.invitation.join"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(app.staticTexts["run.invitation.roster_preview"].label, "Alice Chen, Alice Lee, Jordan Park")
        XCTAssertFalse(app.staticTexts["Rina Test"].exists)
        XCTAssertEqual(fixture.requestCount("GET /social/activity-events/ui-recovery-event"), 0)
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-planned-token/accept"), 0)
        captureGroupRoute(app, "authorized-roster-three-names")
    }

    @MainActor
    func testInvitationRetryOpensAcceptedRunWithoutRepostingJoin() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(failsRoute: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/activity/ui-planned-token"
        ] + routeDismissedTips)
        let join = app.buttons["run.invitation.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 20))
        join.tap()
        XCTAssertTrue(app.staticTexts["You joined, but the run couldn’t be opened. Tap Retry to open it."].waitForExistence(timeout: 10))
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-planned-token/accept"), 1)
        captureGroupRoute(app, "accepted-detail-failure-retry")
        fixture.setRouteFailure(false)
        XCTAssertTrue(join.isEnabled)
        join.tap()
        XCTAssertTrue(app.switches["activity.event.share_location"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-planned-token/accept"), 1)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
    }

    @MainActor
    func testContextualInvitationAtLargestTextKeepsJoinReachableWithoutAccepting() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(adhocLobby: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/activity/ui-review-token"
        ] + routeDismissedTips)
        XCTAssertTrue(app.staticTexts["run.invitation.title"].waitForExistence(timeout: 20))
        captureGroupRoute(app, "invitation-largest-text-top")
        let join = app.buttons["run.invitation.join"]
        for _ in 0..<8 where !join.isHittable { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(join.isHittable, app.debugDescription)
        captureGroupRoute(app, "invitation-largest-text-join-reachable")
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-review-token/accept"), 0)
        app.buttons["Not Now"].tap()
        XCTAssertTrue(join.waitForNonExistence(timeout: 5))
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-review-token/accept"), 0)
    }

    @MainActor
    func testPlannedInvitationOpensExactDetailOutsideUpcomingWithoutLiveSharing() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/activity/ui-planned-token"
        ])
        XCTAssertTrue(app.buttons["run.invitation.join"].waitForExistence(timeout: 20))
        app.buttons["run.invitation.join"].tap()
        // This event is absent from the seeded Upcoming list. Its accepted ID
        // must resolve independently of the home feed and become the destination.
        XCTAssertTrue(app.staticTexts["Recovery group run"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-planned-token/accept"), 1)
        XCTAssertGreaterThanOrEqual(fixture.requestCount("GET /social/activity-events/ui-recovery-event"), 1)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Planned invitation exact detail"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Close"].firstMatch.tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 10))
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-planned-token/accept"), 1)
        // Deliver the same URL while running, exercising the real openURL path.
        app.open(URL(string: "https://plainstride.ai/invite/activity/ui-planned-token")!)
        XCTAssertTrue(app.buttons["run.invitation.join"].waitForExistence(timeout: 15))
        app.buttons["run.invitation.join"].tap()
        XCTAssertTrue(app.staticTexts["Recovery group run"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(fixture.requestCount("POST /social/invitations/token/ui-planned-token/accept"), 2)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        // A second target while detail remains open must replace keyed state.
        app.open(URL(string: "https://plainstride.ai/invite/activity/ui-second-token")!)
        XCTAssertTrue(app.buttons["run.invitation.join"].waitForExistence(timeout: 15))
        app.buttons["run.invitation.join"].tap()
        XCTAssertTrue(app.staticTexts["Second planned invitation"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Recovery group run"].exists)
        let second = XCTAttachment(screenshot: app.screenshot())
        second.name = "Warm second invitation replaces detail"
        second.lifetime = .keepAlways
        add(second)
    }

    @MainActor
    func testPlannedQRInvitationRequiresJoinBeforeRSVP() throws {
        let fixture = try GroupRecoveryFixture()
        defer { fixture.stop() }
        let url = "https://plainstride.ai/invite/activity/ui-planned-token/review"
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestInvitationURL", url
        ])
        let acceptance = "POST /social/invitations/token/ui-planned-token/accept"
        let review = app.navigationBars["Run details"]
        XCTAssertTrue(review.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(fixture.requestCount(acceptance), 0)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Planned QR invitation confirmation"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Not Now"].tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 5))
        XCTAssertEqual(fixture.requestCount(acceptance), 0)

        app.open(URL(string: url)!)
        XCTAssertTrue(review.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["run.invitation.join"].tap()
        XCTAssertTrue(app.staticTexts["Recovery group run"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(fixture.requestCount(acceptance), 1)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
    }

    @MainActor
    func testPlannedInvitationDetailFailureShowsTemporaryFeedback() throws {
        let fixture = try GroupRecoveryFixture()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/activity/ui-missing-token"
        ])
        XCTAssertTrue(app.buttons["run.invitation.join"].waitForExistence(timeout: 20))
        app.buttons["run.invitation.join"].tap()
        let feedback = app.staticTexts["You joined, but the run couldn’t be opened. Tap Retry to open it."]
        XCTAssertTrue(feedback.waitForExistence(timeout: 20), app.debugDescription)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Planned invitation failure toast"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(feedback.waitForNonExistence(timeout: 8))
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-missing-event"), 0)
    }

    @MainActor
    func testCountdownBackgroundAndInterruptedStartReturn() throws {
        try verifyCountdownInterruption(extraArguments: [])
    }

    @MainActor
    func testCountdownInterruptedStartLargeText() throws {
        try verifyCountdownInterruption(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"])
    }

    @MainActor
    private func verifyCountdownInterruption(extraArguments: [String]) throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestPlannerCacheAccount", "lock-safe-start-fixture"] + routeDismissedTips + extraArguments)
        // Settle first-install permission prompts before testing a committed start.
        app.terminate()
        app.launchArguments.append("-OutboundGroupRecoveryUITestSetup")
        app.launch()
        dismissFixturePermissionAlerts(app)
        let start = app.buttons["tab.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        tapStableElement(start, in: app)
        let cancel = app.buttons["Cancel activity start"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        cancel.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        tapStableElement(start, in: app)
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments.removeAll { $0 == "-OutboundUITestResetRecording" || $0 == "-OutboundGroupRecoveryUITestSetup" }
        app.launch()
        XCTAssertTrue(app.staticTexts["Recording didn’t start. Try again."].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Resume activity"].exists)
        XCTAssertFalse(app.buttons["Pause activity"].exists)
        captureGroupRoute(app, "Interrupted countdown returns to setup with toast")
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        tapStableElement(start, in: app)
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 5) // Keep the app backgrounded past the actual countdown.
        app.activate()
        XCTAssertTrue(app.activeRecordingControl("Pause activity").waitForExistence(timeout: 15))
        captureGroupRoute(app, "Countdown survives background return")
        app.terminate()
        app.launch()
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Recording didn’t start. Try again."].exists)
        captureGroupRoute(app, "Durable recording restores paused without start toast")
    }

    @MainActor
    func testSingleGroupRecordingSurvivesSceneReentryAndRestarts() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture()
        let baseURL = try fixture.start()
        defer { fixture.stop() }
        let baseArguments = [
            "-OutboundAPIBaseURL", baseURL, "-preferred_session_page_v1", "map"
        ]
        // Settle first-install system permissions before arming the recovery
        // fixture. This test owns recovery, not permission-prompt/start timing.
        let app = launchFixtureApp(extraArguments: baseArguments)
        app.terminate()
        app.launchArguments.append("-OutboundGroupRecoveryUITestSetup")
        app.launch()
        dismissFixturePermissionAlerts(app)
        let joined = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event") == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [joined], timeout: 10), .completed)
        let start = app.buttons["tab.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), app.debugDescription)
        // iOS 27 can report {-1, -1} for this custom dock's AX hit point.
        // Tap its visible bounds, then require the real recording controls.
        XCTAssertTrue(app.frame.contains(start.frame))
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let pause = app.activeRecordingControl("Pause activity")
        XCTAssertTrue(pause.waitForExistence(timeout: 20), app.debugDescription)
        pause.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 10))
        verifyGroupUI(in: app)

        // Repeated scene transitions must preserve the same paused recording.
        for entry in 1...3 {
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 10),
                          "Activation \(entry) must retain the paused recording: \(app.debugDescription)")
            XCTAssertFalse(app.buttons["Pause activity"].exists)
            _ = app.activeRecordingControl("Finish activity")
            verifyGroupUI(in: app)
        }

        for restart in 1...2 {
            app.terminate()
            // Deliberately omit setup: all event/session context must come from disk.
            app.launchArguments.removeAll { $0 == "-OutboundGroupRecoveryUITestSetup" || $0 == "-OutboundUITestResetRecording" }
            app.launch()
            dismissFixturePermissionAlerts(app)
            XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 20), "Restart \(restart): \(app.debugDescription)")
            verifyGroupUI(in: app)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Group recovery restart \(restart)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 1,
                       "Recovery must reuse the original live group session")
        XCTAssertGreaterThanOrEqual(fixture.requestCount("GET /live/group-runs/ui-recovery-live"), 2)
        app.activeRecordingControl("Finish activity").tap()
        XCTAssertTrue(app.buttons["ClosePostRunSummaryButton"].waitForExistence(timeout: 5))
        discardReview(app)
        // A second coordinator must not leave a recoverable copy after finishing.
        app.terminate()
        app.launch()
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["Resume activity"].exists)
        XCTAssertFalse(app.buttons["Finish activity"].exists)
    }

    @MainActor
    func testFinishedRecordingRestoresReviewAndAllowsStartAfterDiscard() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture()
        let baseURL = try fixture.start()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", baseURL,
            "-preferred_session_page_v1", "map"] + routeDismissedTips)
        app.terminate()
        app.launchArguments.append("-OutboundGroupRecoveryUITestSetup")
        app.launch()
        dismissFixturePermissionAlerts(app)
        let joined = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event") == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [joined], timeout: 10), .completed)
        let start = app.buttons["tab.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 20), app.debugDescription)
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let pause = app.activeRecordingControl("Pause activity")
        pause.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 10))
        app.activeRecordingControl("Finish activity").tap()
        XCTAssertTrue(app.buttons["ClosePostRunSummaryButton"].waitForExistence(timeout: 10))
        app.launchArguments.removeAll { $0 == "-OutboundGroupRecoveryUITestSetup" || $0 == "-OutboundUITestResetRecording" }
        // Awaiting-save recovery restores the issued workout snapshot, which
        // changes plannedIntent after review was entered. Its delayed onChange
        // must not turn the phase back into setup and hide this pending review.
        for restart in 1...2 {
            app.terminate()
            app.launch()
            dismissFixturePermissionAlerts(app)
            let closeReview = app.buttons["ClosePostRunSummaryButton"]
            XCTAssertTrue(closeReview.waitForExistence(timeout: 20), "Finished restart \(restart): \(app.debugDescription)")
            XCTAssertTrue(closeReview.isHittable)
            XCTAssertFalse(app.buttons["tab.start"].isHittable, "Pending review must own the visible surface")
            XCTAssertFalse(app.buttons["Resume activity"].exists)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Awaiting-save review restart \(restart)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        discardReview(app)
        app.terminate()
        // Reuse the explicit indoor setup for a new real recording, without
        // resetting the journal: discard must have resolved the pending review.
        app.launchArguments.append("-OutboundGroupRecoveryUITestSetup")
        app.launch()
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(start.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["ClosePostRunSummaryButton"].exists)
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let nextPause = app.activeRecordingControl("Pause activity")
        XCTAssertTrue(nextPause.waitForExistence(timeout: 20), app.debugDescription)
        nextPause.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 10))
        app.activeRecordingControl("Finish activity").tap()
        XCTAssertTrue(app.buttons["ClosePostRunSummaryButton"].waitForExistence(timeout: 10))
        discardReview(app)
    }

    @MainActor
    func testLiveLocationNoticeCancelAndConfirm() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestPlannerCacheAccount", "location-notice-\(UUID())"])
        app.terminate()
        app.launchArguments.append("-OutboundTodayGroupJoinUITest")
        app.launch()
        dismissFixturePermissionAlerts(app)
        let share = app.switches["today.group.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 15))
        waitForSharing(false, switch: share)
        let notice = app.staticTexts["Share live location?"]
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        let remember = app.buttons["liveLocationNotice.remember"]
        XCTAssertEqual(remember.value as? String, "Unchecked")
        remember.tap()
        XCTAssertEqual(remember.value as? String, "Checked")
        captureGroupRoute(app, "Today precise live location notice checked")
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        app.buttons["Cancel"].tap()
        waitForSharing(false, switch: share)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertEqual(remember.value as? String, "Unchecked", "Cancel must discard the draft preference")
        remember.tap()
        app.buttons["Share"].tap()
        waitForSharing(true, switch: share)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 1)
        captureGroupRoute(app, "Today sharing active after confirmation")
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        waitForSharing(false, switch: share)
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        waitForSharing(true, switch: share)
        XCTAssertFalse(notice.exists, "Remembered notice skips only a later explicit opt-in")
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 2)
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        waitForSharing(false, switch: share)
        fixture.setMissingLocationAuthorization(true)
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        XCTAssertTrue(app.staticTexts["Could not join the live map. Try again."].waitForExistence(timeout: 10))
        waitForSharing(false, switch: share)
        captureGroupRoute(app, "Missing authorization contract fails closed with toast")
        fixture.setMissingLocationAuthorization(false)
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        waitForSharing(true, switch: share)
        app.terminate()
    }

    @MainActor
    func testLiveLocationNoticeLargestTextKeepsActionsReachable() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundUITestPlannerCacheAccount", "large-location-notice-\(UUID())",
            "-OutboundTodayGroupJoinUITest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let share = app.switches["today.group.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 15))
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        XCTAssertTrue(app.staticTexts["Share live location?"].waitForExistence(timeout: 5))
        let confirm = app.buttons["Share"]
        for _ in 0..<5 where !confirm.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(confirm.isHittable)
        captureGroupRoute(app, "Largest text location notice actions")
        confirm.tap()
        waitForSharing(true, switch: share)
        app.terminate()
    }

    @MainActor
    func testTodayJoinAndIndependentLocationSharing() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture()
        let baseURL = try fixture.start()
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", baseURL,
            "-preferred_session_page_v1", "map"])
        app.terminate()
        app.launchArguments.append("-OutboundTodayGroupJoinUITest")
        app.launch()
        dismissFixturePermissionAlerts(app)

        let join = app.buttons["today.group.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 15), app.debugDescription)
        // RSVP selects the event, but never consents to location sharing.
        XCTAssertEqual(join.value as? String, "1")
        let share = app.switches["today.group.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertEqual(app.switches.matching(identifier: "today.group.shareLocation").count, 1)
        waitForSharing(false, switch: share)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)

        captureGroupRoute(app, "Today RSVP with sharing off")
        // Selection and relaunch must preserve the private default.
        XCTAssertEqual(join.value as? String, "1")
        join.tap()
        XCTAssertEqual(join.value as? String, "0")
        XCTAssertFalse(share.isEnabled)
        join.tap()
        XCTAssertEqual(join.value as? String, "1")
        waitForSharing(false, switch: share)
        app.terminate()
        // The initial fixture reset also clears saved Join/sharing choices.
        app.launchArguments.removeAll { $0 == "-OutboundUITestResetRecording" }
        app.launch()
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(join.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(join.value as? String, "1")
        waitForSharing(false, switch: share)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0,
                       "Reselecting or relaunching must not enable sharing")

        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        let notice = app.staticTexts["Share live location?"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        captureGroupRoute(app, "Today precise live location notice")
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        app.buttons["Cancel"].tap()
        waitForSharing(false, switch: share)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 0)
        tapStableElement(share, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        app.buttons["Share"].tap()
        waitForSharing(true, switch: share)
        XCTAssertEqual(fixture.requestCount("POST /live/group-runs/activity-events/ui-recovery-event"), 1)
        // This scenario verifies social sharing, independently of a blocked rest-day plan.
        selectLaunchSport("run", in: app)
        let start = app.buttons["tab.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let pause = app.activeRecordingControl("Pause activity")
        XCTAssertTrue(pause.waitForExistence(timeout: 20), app.debugDescription)
        pause.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 10))
        verifyGroupUI(in: app)

        let panel = app.buttons.matching(identifier: "live.group.activity").firstMatch
        panel.tap()
        let liveSwitch = app.switches["live.group.shareLocation"]
        XCTAssertTrue(liveSwitch.waitForExistence(timeout: 5))
        tapStableElement(liveSwitch, in: app, offset: CGVector(dx: 0.9, dy: 0.5))
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: liveSwitch)
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 5), .completed)
        XCTAssertEqual(app.buttons["live.group.participant.person-1"].value as? String, "Not sharing location")
        XCTAssertTrue(app.buttons["live.group.participant.person-2"].exists,
                      "Stopping sharing preserves the attendee roster")
        panel.tap()
        app.activeRecordingControl("Finish activity").tap()
        XCTAssertTrue(app.buttons["ClosePostRunSummaryButton"].waitForExistence(timeout: 10))
        discardReview(app)
        app.terminate()
        app.launchArguments.removeAll { $0 == "-OutboundUITestResetRecording" }
        app.launch()
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertFalse(app.buttons["today.group.join"].exists)
        XCTAssertFalse(app.switches["today.group.shareLocation"].exists)
    }

    @MainActor
    func testTodayGroupRouteAutoSelectAndUnjoinDuringFetch() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(includesRoute: true, routeDelay: 1.5)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(), "-OutboundTodayGroupJoinUITest", "-OutboundTodayGroupRouteUITest"] + routeDismissedTips)
        dismissFixturePermissionAlerts(app)
        let join = app.buttons["today.group.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 15), app.debugDescription)
        let summary = app.buttons["activity.route.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(summary.label.contains("Group route: Group fixture route"))
        XCTAssertFalse(app.buttons["today.group.route.use"].exists)
        captureGroupRoute(app, "Today automatically selected group route")
        tapStableElement(join, in: app)
        XCTAssertEqual(join.value as? String, "0", "The Join action must commit before asserting restoration")
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
        fixture.setRouteDelay(2)
        let previousReads = fixture.requestCount("GET /social/activity-events/ui-recovery-event")
        tapStableElement(join, in: app)
        XCTAssertEqual(join.value as? String, "1")
        let requested = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.requestCount("GET /social/activity-events/ui-recovery-event") > previousReads
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [requested], timeout: 5), .completed)
        tapStableElement(join, in: app)
        XCTAssertEqual(join.value as? String, "0")
        let lateRoute = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in summary.exists }, object: nil)
        lateRoute.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [lateRoute], timeout: 2.5), .completed)
        XCTAssertEqual(join.value as? String, "0")
        captureGroupRoute(app, "Unjoined restores route-free Today after delayed response")
    }

    @MainActor
    func testTodayUnlinkedActivityUsesAttachedRoute() throws {
        let fixture = try GroupRecoveryFixture(includesRoute: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: [
            "-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundTodayGroupJoinUITest", "-OutboundTodayGroupRouteUITest",
            "-OutboundTodayUnlinkedCardUITest",
        ] + routeDismissedTips)
        dismissFixturePermissionAlerts(app)
        let join = app.buttons["today.group.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 15), app.debugDescription)
        if join.value as? String == "0" {
            tapStableElement(join, in: app)
        }
        XCTAssertEqual(join.value as? String, "1")
        let summary = app.buttons["activity.route.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(summary.label.contains("Activity route: Group fixture route"))
        captureGroupRoute(app, "Today automatically selected unlinked activity route")
        tapStableElement(join, in: app)
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testTodayRouteWithoutGeometryOpensSelectorDirectly() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(includesRoute: false)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundTodayGroupJoinUITest", "-OutboundTodayGroupRouteUITest"] + routeDismissedTips)
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["today.group.join"].waitForExistence(timeout: 15))
        let route = app.buttons["activity.launch.route"]
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.requestCount("GET /social/activity-events/ui-recovery-event") > 0
                && route.value as? String != "Loading group route" && app.buttons["tab.start"].isEnabled
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed)
        XCTAssertFalse(app.buttons["today.event.route.retry"].exists, "A successful detail without geometry is not a failed read")
        XCTAssertTrue(app.buttons["tab.start"].isEnabled)
        tapStableElement(route, in: app)
        XCTAssertTrue(app.navigationBars["Route"].buttons["Back"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Choose route"].exists, "Without a usable alternative, the dock bypasses its popover")
        captureGroupRoute(app, "Route-less event opens the route selector directly")
    }

    @MainActor
    func testTodayPendingAndFailedRouteOpenSelectorWithRetryOnEventCard() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(includesRoute: true, routeDelay: 8)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(),
            "-OutboundTodayGroupJoinUITest", "-OutboundTodayGroupRouteUITest"] + routeDismissedTips)
        dismissFixturePermissionAlerts(app)
        let route = app.buttons["activity.launch.route"]
        XCTAssertTrue(route.waitForExistence(timeout: 15))
        let retry = app.buttons["today.event.route.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        retry.tap()
        let pending = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Loading group route"), object: route)
        XCTAssertEqual(XCTWaiter.wait(for: [pending], timeout: 3), .completed)
        tapStableElement(route, in: app)
        let back = app.navigationBars["Route"].buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10), "An optional pending read must not intercept Route")
        captureGroupRoute(app, "Pending event route opens the selector directly")
        back.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 8), "The matching event card retains route recovery")
        XCTAssertTrue(app.buttons["tab.start"].isEnabled, "The existing three-second bound still releases Start")
        captureGroupRoute(app, "Route retry belongs to its scheduled event card")
        tapStableElement(route, in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 10), "A failed optional read must not add a dock popover")
        XCTAssertFalse(app.buttons["Choose route"].exists)
        captureGroupRoute(app, "Failed event route still opens the selector directly")
    }

    @MainActor
    func testTodayGroupRouteExplicitChoiceRestoreAndRetry() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(includesRoute: true)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(), "-OutboundTodayGroupJoinUITest", "-OutboundTodayGroupRouteUITest", "-OutboundTodayGroupRouteOwnRoute"] + routeDismissedTips)
        dismissFixturePermissionAlerts(app)
        let join = app.buttons["today.group.join"]
        XCTAssertTrue(join.waitForExistence(timeout: 15))
        let use = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Use group route")).firstMatch
        openGroupRouteMenu(app)
        XCTAssertTrue(use.waitForExistence(timeout: 15), app.debugDescription)
        let summary = app.buttons["activity.route.summary"]
        XCTAssertTrue(summary.label.contains("My fixture route"))
        captureGroupRoute(app, "Today keeps own route and offers group route")
        use.tap()
        XCTAssertTrue(summary.label.contains("Group route: Group fixture route"))
        XCTAssertFalse(use.exists)
        captureGroupRoute(app, "Selected group route label on Today")
        tapStableElement(summary, in: app)
        let remove = app.buttons["Remove route"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription)
        remove.tap()
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
        openGroupRouteMenu(app)
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        captureGroupRoute(app, "Empty route slot offers group route restore in Route menu")
        use.tap()
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertTrue(summary.label.contains("Group route: Group fixture route"))
        join.tap()
        let restored = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "My fixture route"), object: summary)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 5), .completed)
        fixture.setRouteFailure(true)
        join.tap()
        let retry = app.buttons["today.event.route.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(summary.label.contains("My fixture route"))
        captureGroupRoute(app, "Route fetch failure keeps own selection and offers retry")
        fixture.setRouteFailure(false)
        retry.tap()
        openGroupRouteMenu(app)
        XCTAssertTrue(use.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.label.contains("My fixture route"))
        use.tap()
        XCTAssertTrue(summary.label.contains("Group route: Group fixture route"))
        join.tap()
        let restoredAfterRetry = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "My fixture route"), object: summary)
        XCTAssertEqual(XCTWaiter.wait(for: [restoredAfterRetry], timeout: 5), .completed)
    }

    @MainActor
    func testTodayGroupRouteCountdownCancelRetainsRetry() throws {
        continueAfterFailure = false
        let fixture = try GroupRecoveryFixture(includesRoute: true, routeDelay: 8)
        defer { fixture.stop() }
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(), "-OutboundTodayGroupJoinUITest", "-OutboundTodayGroupRouteUITest", "-OutboundTodayGroupRouteOwnRoute"] + routeDismissedTips)
        dismissFixturePermissionAlerts(app)
        XCTAssertTrue(app.buttons["today.group.join"].waitForExistence(timeout: 15))
        selectLaunchMode("freestyle", in: app)
        let retry = app.buttons["today.event.route.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8), "A bounded timeout must preserve a visible retry")
        let previousReads = fixture.requestCount("GET /social/activity-events/ui-recovery-event")
        retry.tap()
        let requested = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            fixture.requestCount("GET /social/activity-events/ui-recovery-event") > previousReads
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [requested], timeout: 5), .completed)
        let start = app.buttons["tab.start"]
        XCTAssertTrue(start.isEnabled, "An existing route never waits for the optional group alternative")
        start.tap()
        let cancel = app.buttons["Cancel activity start"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        cancel.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 8), "Countdown cancellation must retain retry after the pending read times out")
        XCTAssertTrue(app.buttons["activity.route.summary"].label.contains("My fixture route"))
        captureGroupRoute(app, "Cancelled countdown retains own route and retry")
        fixture.setRouteDelay(0)
        retry.tap()
        openGroupRouteMenu(app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Use group route")).firstMatch.waitForExistence(timeout: 8))
    }

    @MainActor
    private func openGroupRouteMenu(_ app: XCUIApplication) {
        let route = app.buttons["activity.launch.route"]
        XCTAssertTrue(route.waitForExistence(timeout: 10), app.debugDescription)
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", "Loading group route"), object: route)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed)
        tapStableElement(route, in: app)
    }

    @MainActor
    private func captureGroupRoute(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor
    private func waitForSharing(_ enabled: Bool, switch control: XCUIElement,
                                file: StaticString = #filePath, line: UInt = #line) {
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND enabled == true AND value == %@", enabled ? "1" : "0"),
            object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed, file: file, line: line)
    }

    @MainActor
    private func verifyGroupUI(in app: XCUIApplication) {
        let panel = app.buttons.matching(identifier: "live.group.activity")
            .matching(NSPredicate(format: "label CONTAINS %@", "Recovery group run")).firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(panel.label.contains("Recovery group run"), panel.label)
        XCTAssertTrue(panel.isHittable)
        let firstPill = app.buttons["live.group.participant.person-1"]
        XCTAssertTrue(firstPill.waitForExistence(timeout: 15), app.debugDescription)
        let pills = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.group.participant."))
        XCTAssertEqual(pills.count, 5)
        XCTAssertEqual(app.buttons.matching(identifier: "assistant.launcher").count, 1)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Open assistant")).count, 1)
        XCTAssertTrue((firstPill.value as? String)?.hasPrefix("Sharing location") == true, firstPill.value as? String ?? "")
        XCTAssertTrue(app.buttons["live.group.participant.person-2"].label.contains("Alice"))
        panel.tap()
        let locationSwitch = app.switches["live.group.shareLocation"]
        XCTAssertTrue(locationSwitch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(locationSwitch.value as? String, "1")
        panel.tap()
    }
}
