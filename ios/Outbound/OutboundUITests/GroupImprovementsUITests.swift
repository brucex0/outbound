import XCTest

final class GroupImprovementsUITests: XCTestCase {
    @MainActor
    private func launch(_ fixture: GroupImprovementsFixture, extraArguments: [String] = [], selectGroups: Bool = true) throws -> XCUIApplication {
        continueAfterFailure = false
        let app = launchFixtureApp(extraArguments: ["-OutboundAPIBaseURL", try fixture.start(), "-OutboundGroupNetworkUITest"] + extraArguments)
        XCTAssertTrue(app.buttons["tab.social"].waitForExistence(timeout: 20), app.debugDescription)
        // A first-install permission interruption can consume the first tap.
        // Require the actual Social controls before advancing the scenario.
        for _ in 0..<3 {
            app.buttons["tab.social"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if app.buttons["Groups"].waitForExistence(timeout: 3) { break }
            dismissFixturePermissionAlerts(app)
        }
        XCTAssertTrue(app.buttons["Groups"].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons[selectGroups ? "Groups" : "Feed"].tap()
        return app
    }

    @MainActor
    func testRecurringGroupShowsNextAndBrowsableExactFutureDates() throws {
        let fixture = try GroupImprovementsFixture(recurringDates: true)
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)
        let next = app.descendants(matching: .any)["group.upcoming.fixture-date-next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["group.upcoming.fixture-date-oneoff"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["group.upcoming.fixture-date-later"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["group.upcoming.fixture-date-last"].firstMatch.exists)
        attach(app, name: "Group Up Next one recurring card and separate one-off")
        app.buttons["group.future_dates.fixture-date-next"].tap()
        let later = app.descendants(matching: .any)["group.future_date.fixture-date-later"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["group.future_date.fixture-date-last"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["group.future_date.fixture-date-oneoff"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["group.future_date.fixture-date-next"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "You’re going")).firstMatch.exists)
        attach(app, name: "Future dates with occurrence-specific RSVP and counts")
        later.tap()
        waitFor { !fixture.bodies("GET /social/activity-events/fixture-date-later").isEmpty }
        XCTAssertTrue(app.staticTexts["Weekly fixture run"].firstMatch.waitForExistence(timeout: 5))
        attach(app, name: "Exact selected future occurrence details")
        XCTAssertTrue(fixture.bodies("GET /social/activity-events/fixture-date-last").isEmpty)
    }

    @MainActor
    func testGroupCalendarShowsAllDatesAndOpensTheSelectedOccurrence() throws {
        let fixture = try GroupImprovementsFixture(recurringDates: true)
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)
        XCTAssertTrue(app.descendants(matching: .any)["group.upcoming.fixture-date-next"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["group.upcoming.fixture-date-later"].firstMatch.exists)
        attach(app, name: "Calendar entry alongside compact Up Next")

        app.buttons["group.calendar.open"].tap()
        let rows = ["next", "oneoff", "later", "last"].map {
            app.buttons["group.calendar.occurrence.fixture-date-\($0)"].firstMatch
        }
        XCTAssertTrue(rows[0].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts.matching(identifier: "group.calendar.day").count > 1)
        for index in 1..<rows.count {
            XCTAssertTrue(rows[index].exists)
            XCTAssertGreaterThan(rows[index].frame.minY, rows[index - 1].frame.minY)
        }
        XCTAssertTrue(rows[2].label.contains("You’re going"))
        attach(app, name: "Chronological Group Calendar with occurrence RSVP")

        rows[2].tap()
        waitFor { !fixture.bodies("GET /social/activity-events/fixture-date-later").isEmpty }
        XCTAssertTrue(app.staticTexts["Weekly fixture run"].firstMatch.waitForExistence(timeout: 5))
        attach(app, name: "Calendar selected occurrence detail")
        XCTAssertTrue(fixture.bodies("GET /social/activity-events/fixture-date-next").isEmpty)
        XCTAssertTrue(fixture.bodies("GET /social/activity-events/fixture-date-last").isEmpty)
    }

    @MainActor
    func testGroupCalendarCanOpenWithNoActivities() throws {
        let fixture = try GroupImprovementsFixture()
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)

        let calendar = app.buttons["group.calendar.open"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 5), app.debugDescription)
        calendar.tap()
        XCTAssertTrue(app.staticTexts["No upcoming activities"].waitForExistence(timeout: 5))
        attach(app, name: "Empty Group Calendar")
        app.buttons["Done"].tap()
        XCTAssertTrue(calendar.waitForExistence(timeout: 5))
    }

    @MainActor
    func testPostMapVisibilityCancelsRetriesAndUpdates() throws {
        let fixture = try GroupImprovementsFixture(hasEditablePost: true)
        defer { fixture.stop() }
        let app = try launch(fixture, selectGroups: false)
        let path = "PATCH /social/posts/fixture-privacy-post/map-visibility"
        XCTAssertTrue(app.staticTexts["Fixture privacy run"].waitForExistence(timeout: 10))

        func openVisibility() -> XCUIElement {
            tapStableElement(app.buttons["Post actions"], in: app)
            XCTAssertTrue(app.buttons["Map visibility"].waitForExistence(timeout: 5))
            app.buttons["Map visibility"].tap()
            let alert = app.alerts["Map visibility"]
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            return alert
        }

        let hidden = openVisibility()
        XCTAssertTrue(hidden.buttons["Show full route"].exists)
        attach(app, name: "Map visibility initially hides route endpoints")
        hidden.buttons["Cancel"].tap()
        XCTAssertTrue(fixture.bodies(path).isEmpty)

        openVisibility().buttons["Show full route"].tap()
        XCTAssertTrue(app.staticTexts["Couldn’t update map visibility. Try again."].waitForExistence(timeout: 5))
        XCTAssertEqual(fixture.bodies(path).last?["hideRouteEndpoints"] as? Bool, false)

        openVisibility().buttons["Show full route"].tap()
        XCTAssertTrue(app.staticTexts["Map visibility updated."].waitForExistence(timeout: 5))
        let visible = openVisibility()
        XCTAssertTrue(visible.buttons["Hide start and end"].exists)
        attach(app, name: "Map visibility after explicit full route choice")
        visible.buttons["Hide start and end"].tap()
        waitFor { fixture.bodies(path).count == 3 }
        XCTAssertEqual(fixture.bodies(path).last?["hideRouteEndpoints"] as? Bool, true)
    }

    @MainActor
    private func openGroup(_ app: XCUIApplication) {
        let group = app.staticTexts["Golden Gate Community"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10), app.debugDescription)
        group.tap()
        XCTAssertTrue(app.buttons["Group settings"].waitForExistence(timeout: 10) || app.buttons["group.invite.members"].waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor
    func testRunClubSetupKeepsAccessChoicesAfterFailureAndSharesPreview() throws {
        let fixture = try GroupImprovementsFixture()
        defer { fixture.stop() }
        let app = try launch(fixture, extraArguments: ["-OutboundUITestInvitationURL", ""], selectGroups: false)
        app.buttons["Create or add"].tap()
        app.buttons["Create Group"].tap()
        let running = app.buttons["group.setup.interest.running"]
        XCTAssertTrue(running.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["tab.social"].isHittable, "Dedicated setup hides the dock")
        XCTAssertFalse(app.buttons["Create or add"].isHittable)
        XCTAssertEqual(app.staticTexts["group.setup.progress"].label, "1 of 3")
        running.tap()
        app.buttons["group.setup.continue"].tap()
        app.buttons["group.setup.close"].tap()
        XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Feed"].isSelected, "Clean close retains Feed instead of switching to Groups")
        app.buttons["Create or add"].tap()
        app.buttons["Create Group"].tap()
        XCTAssertTrue(running.waitForExistence(timeout: 5))
        running.tap()
        attach(app, name: "Full-screen Group Activity with Running selected")
        app.buttons["group.setup.continue"].tap()
        XCTAssertEqual(app.staticTexts["group.setup.progress"].label, "2 of 3")
        app.buttons["group.setup.continue"].tap()
        XCTAssertTrue(app.staticTexts["group.setup.validation"].exists)
        let approval = app.buttons["group.setup.request"]
        approval.tap()
        let visibility = app.buttons["group.setup.unlisted"]
        reveal(visibility, in: app)
        visibility.tap()
        app.buttons["group.setup.continue"].tap()
        let create = app.buttons["group.setup.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Missing name focuses its field")
        let name = app.textFields["group.setup.name"]
        name.typeText("Fixture Run Club")
        app.staticTexts["Name your community"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(fixture.bodies("POST /social/groups/setup").isEmpty)
        XCTAssertTrue(fixture.bodies("POST /social/groups").isEmpty)
        app.buttons["group.setup.back"].tap()
        XCTAssertTrue(approval.isSelected)
        XCTAssertTrue(visibility.isSelected)
        app.buttons["group.setup.back"].tap()
        XCTAssertTrue(running.isSelected)
        app.buttons["group.setup.continue"].tap()
        app.buttons["group.setup.continue"].tap()
        XCTAssertEqual(name.value as? String, "Fixture Run Club")
        attach(app, name: "Full-screen Group details before submission")
        create.tap()
        let path = "POST /social/groups/setup"
        waitFor { fixture.bodies(path).count == 1 && create.isEnabled }
        XCTAssertFalse(app.buttons["group.setup.plan_first"].exists)
        XCTAssertEqual(name.value as? String, "Fixture Run Club")
        create.tap()

        let plan = app.descendants(matching: .any)["group.setup.plan_first"].firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 10), app.debugDescription)
        let submissions = fixture.bodies(path)
        XCTAssertEqual(submissions.count, 2)
        XCTAssertEqual(submissions[1]["name"] as? String, "Fixture Run Club")
        XCTAssertEqual(submissions[1]["visibility"] as? String, "unlisted")
        XCTAssertEqual(submissions[1]["joinPolicy"] as? String, "request")
        XCTAssertTrue((submissions[1]["activityInterests"] as? [String])?.contains("running") == true)
        let firstKey = try XCTUnwrap(submissions[0]["idempotencyKey"] as? String)
        XCTAssertEqual(submissions[1]["idempotencyKey"] as? String, firstKey)
        XCTAssertTrue(fixture.bodies("POST /social/groups").isEmpty, "Setup must not fall back to public/open creation")

        plan.tap()
        let repeats = app.switches["group.activity.repeat"]
        reveal(repeats, in: app)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let share = app.buttons["Share Group"]
        reveal(share, in: app)
        share.tap()
        XCTAssertTrue(app.staticTexts["Approval required"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(fixture.bodies("POST /social/groups/ui-test-group/share-links").count, 1)
        XCTAssertTrue(fixture.bodies("POST /social/groups/ui-test-group/invite-links").isEmpty)
    }

    @MainActor
    func testGuidedGroupAllowsEmptyActivitiesAndPreservesPrivateDraft() throws {
        let fixture = try GroupImprovementsFixture(emptyGroups: true)
        defer { fixture.stop() }
        let app = try launch(fixture)
        let firstGroup = app.buttons["group.create.first"]
        XCTAssertTrue(firstGroup.waitForExistence(timeout: 10))
        firstGroup.tap()
        let next = app.buttons["group.setup.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap() // Optional Activity remains empty.
        app.buttons["group.setup.private"].tap()
        app.buttons["group.setup.close"].tap()
        XCTAssertTrue(app.buttons["Create or add"].waitForExistence(timeout: 5), "Selection-only drafts close immediately even midstep")
        XCTAssertFalse(app.buttons["Discard draft"].exists)
        app.buttons["Create or add"].tap()
        app.buttons["Create Group"].tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        app.buttons["group.setup.interest.walking"].tap()
        next.tap()
        app.buttons["group.setup.private"].tap()
        next.tap()
        XCTAssertEqual(app.staticTexts["group.setup.progress"].label, "3 of 3")
        let create = app.buttons["group.setup.create"]
        create.tap()
        XCTAssertTrue(app.staticTexts["group.setup.validation"].exists, "Incomplete Create gives actionable feedback")
        let name = app.textFields["group.setup.name"]
        name.tap()
        name.typeText("Family movers")
        app.staticTexts["Group details"].tap()
        let connection = app.buttons["group.create.connection.fixture-target"]
        reveal(connection, in: app)
        connection.tap()
        XCTAssertTrue(app.staticTexts["group.setup.validation"].waitForNonExistence(timeout: 3))
        app.buttons["group.setup.close"].tap()
        let discardAlert = app.alerts["Discard this draft?"]
        XCTAssertTrue(discardAlert.waitForExistence(timeout: 5))
        XCTAssertTrue(discardAlert.buttons["Discard draft"].isHittable)
        XCTAssertTrue(discardAlert.buttons["Keep editing"].isHittable)
        attach(app, name: "Close offers both Keep editing and Discard draft")
        discardAlert.buttons["Keep editing"].tap()
        XCTAssertEqual(name.value as? String, "Family movers")
        app.buttons["group.setup.back"].tap()
        app.buttons["group.setup.open"].tap()
        let listed = app.buttons["group.setup.public"]
        reveal(listed, in: app)
        listed.tap()
        next.tap()
        XCTAssertEqual(connection.value as? String, "Not selected", "Branch invitations stay separate")
        app.buttons["group.setup.back"].tap()
        app.buttons["group.setup.private"].tap()
        next.tap()
        XCTAssertEqual(connection.value as? String, "Selected")
        XCTAssertEqual(name.value as? String, "Family movers")
        XCTAssertTrue(fixture.bodies("POST /social/groups/setup").isEmpty)
        XCTAssertTrue(fixture.bodies("POST /social/groups").isEmpty)
        attach(app, name: "Private Group draft retained across Back and Keep editing")
        app.buttons["group.setup.close"].tap()
        discardAlert.buttons["Discard draft"].tap()
        XCTAssertTrue(app.buttons["Create or add"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Groups"].isSelected, "Close preserves the original Social subtab")
        XCTAssertTrue(firstGroup.waitForExistence(timeout: 5))
        firstGroup.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        app.buttons["group.setup.interest.walking"].tap()
        next.tap()
        app.buttons["group.setup.private"].tap()
        next.tap()
        XCTAssertNotEqual(name.value as? String, "Family movers", "Discard removes the draft")
        XCTAssertEqual(connection.value as? String, "Not selected")
        connection.tap()
        create.tap() // Private name remains optional.
        waitFor { fixture.bodies("POST /social/groups").count == 1 }
        let submission = try XCTUnwrap(fixture.bodies("POST /social/groups").first)
        XCTAssertEqual(submission["activityInterests"] as? [String], ["walking"])
        XCTAssertEqual(submission["memberUserIds"] as? [String], ["fixture-target"])
        XCTAssertTrue(fixture.bodies("POST /social/groups/setup").isEmpty)
        XCTAssertTrue(app.buttons["Choose a weekly theme"].waitForExistence(timeout: 10), "Private creation keeps its existing completion")
        XCTAssertFalse(app.buttons["group.setup.plan_first"].exists)
    }

    @MainActor
    func testCommunityShareRequiresExplicitRequestAfterPreview() throws {
        continueAfterFailure = false
        let fixture = try GroupImprovementsFixture(viewer: "invitee")
        defer { fixture.stop() }
        let launchArguments = [
            "-OutboundAPIBaseURL", try fixture.start(), "-OutboundGroupNetworkUITest",
            "-OutboundUITestInvitationURL", "https://plainstride.ai/invite/community/fixture-community-share",
        ]
        let app = launchFixtureApp(extraArguments: launchArguments)

        let request = app.buttons["group.share.join"]
        XCTAssertTrue(request.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertEqual(request.label, "Request to join")
        XCTAssertTrue(app.staticTexts["Saturday Long Run"].exists)
        let path = "POST /invite/community/fixture-community-share/join"
        XCTAssertTrue(fixture.bodies(path).isEmpty)
        attach(app, name: "Community share recipient preview before request")

        request.tap()
        let confirmation = app.staticTexts["group.share.result"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(confirmation.label.contains("Waiting for membership approval"))
        XCTAssertEqual(fixture.bodies(path).count, 1)
        XCTAssertFalse(request.exists)
        XCTAssertTrue(fixture.bodies("POST /invite/group/fixture-community-share/consume").isEmpty)
        attach(app, name: "Community share recipient awaiting approval")

        app.terminate()
        let reopened = launchFixtureApp(extraArguments: launchArguments)
        XCTAssertTrue(reopened.staticTexts["group.share.result"].waitForExistence(timeout: 15), reopened.debugDescription)
        XCTAssertFalse(reopened.buttons["group.share.join"].exists)
        XCTAssertEqual(fixture.bodies(path).count, 1)
    }

    /// The response is released only after the menu opens. A newly rendered
    /// activity proves the real store refresh applied while its native rows stay.
    @MainActor
    func testSocialCreateMenuRemainsOpenDuringRefresh() throws {
        let fixture = try GroupImprovementsFixture()
        defer { fixture.stop() }
        let app = try launch(fixture)
        fixture.holdHomeRefreshWithUpcomingActivity()
        app.buttons["Feed"].tap()
        waitFor { fixture.heldHomeResponseCount > 0 }
        app.buttons["Create or add"].tap()
        let actions = ["Plan an activity", "Add connection", "Create Group", "Import a route"]
        for action in actions {
            XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5), app.debugDescription)
        }
        attach(app, name: "Social Create menu before refresh")
        fixture.releaseHomeResponses()
        XCTAssertTrue(app.staticTexts["Weekly fixture activity"].firstMatch.waitForExistence(timeout: 10),
                      "The refreshed upcoming activity must render behind the open menu")
        for action in actions {
            XCTAssertTrue(app.buttons[action].exists, "Create menu must remain open after refresh: \(action)")
        }
        attach(app, name: "Social Create menu retained after refresh")
        app.buttons["Plan an activity"].tap()
        XCTAssertTrue(app.navigationBars["Plan an activity"].waitForExistence(timeout: 10), app.debugDescription)
        attach(app, name: "Social plan destination after retained menu")
    }

    @MainActor
    func testOwnerSavesPoliciesAndReviewsAcceptedMemberInvitations() throws {
        let fixture = try GroupImprovementsFixture()
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)
        app.buttons["Group settings"].tap()
        let settings = app.buttons["group.membership.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5), app.debugDescription)
        settings.tap()
        let approval = app.switches["group.membership.approval_required"]
        XCTAssertTrue(approval.waitForExistence(timeout: 5), app.debugDescription)
        // Community approval follows joinPolicy (open), even when the fixture's
        // older member-invitation flag is true. Verify both policy transitions.
        XCTAssertEqual(approval.value as? String, "0")
        let save = app.buttons["group.membership.save"]
        for (index, required) in [true, false].enumerated() {
            approval.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
            XCTAssertEqual(approval.value as? String, required ? "1" : "0")
            XCTAssertTrue(save.isEnabled)
            save.tap()
            waitFor { fixture.bodies("PATCH /social/groups/ui-test-group").count == index + 1 }
            let body = fixture.bodies("PATCH /social/groups/ui-test-group").last
            XCTAssertEqual(body?["memberInviteApprovalRequired"] as? Bool, required)
            XCTAssertEqual(body?["joinPolicy"] as? String, required ? "request" : "open")
            XCTAssertEqual(body?["memberInvitesAllowed"] as? Bool, true)
            waitFor { approval.isEnabled }
        }
        let approve = app.buttons["group.request.approve.approve-request"]
        reveal(approve, in: app)
        approve.tap()
        let deny = app.buttons["group.request.deny.deny-request"]
        reveal(deny, in: app)
        deny.tap()
        XCTAssertTrue(app.staticTexts["No membership requests to review"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(fixture.bodies("POST /social/groups/ui-test-group/join-requests/approve-request/approve").count, 1)
        XCTAssertEqual(fixture.bodies("POST /social/groups/ui-test-group/join-requests/deny-request/deny").count, 1)
        attach(app, name: "Owner membership review")
    }

    @MainActor
    func testGroupOwnerCanShowInvitationQRCode() throws {
        let fixture = try GroupImprovementsFixture()
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)
        app.buttons["group.invite.members"].firstMatch.tap()

        let qr = app.buttons["group.invite.qr"]
        XCTAssertTrue(qr.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(fixture.bodies("POST /social/groups/ui-test-group/invite-links").isEmpty)
        qr.tap()
        XCTAssertTrue(app.images["social.invite.qr.image"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Golden Gate Community"].exists)
        XCTAssertTrue(app.buttons["Share invite link"].exists)
        XCTAssertEqual(fixture.bodies("POST /social/groups/ui-test-group/invite-links").count, 1)
        attach(app, name: "Group invitation QR")
        app.buttons["Copy invite link"].tap()
        XCTAssertTrue(app.staticTexts["social.invite.qr.copied"].waitForExistence(timeout: 2))
    }

    @MainActor
    func testOrdinaryMemberCanInviteConnection() throws {
        let fixture = try GroupImprovementsFixture(viewer: "member")
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)
        XCTAssertFalse(app.buttons["Group settings"].exists)
        app.buttons["group.invite.members"].firstMatch.tap()
        XCTAssertFalse(app.buttons["group.invite.qr"].exists)
        let connection = app.buttons.matching(identifier: "group.invite.connection.fixture-target").matching(NSPredicate(format: "label == %@", "Fixture Connection")).element(boundBy: 0)
        XCTAssertTrue(connection.waitForExistence(timeout: 10), app.debugDescription)
        connection.tap()
        app.buttons["group.invite.send"].tap()
        waitFor { fixture.bodies("POST /social/groups/ui-test-group/invitations").count == 1 }
        XCTAssertEqual(fixture.bodies("POST /social/groups/ui-test-group/invitations").first?["recipientUserIds"] as? [String], ["fixture-target"])
    }

    @MainActor
    func testAcceptanceWaitsForApprovalAndCanBeWithdrawn() throws {
        let fixture = try GroupImprovementsFixture(viewer: "invitee")
        defer { fixture.stop() }
        let app = try launch(fixture)
        let invitation = app.buttons["group.invitation.open.fixture-invitation"]
        XCTAssertTrue(invitation.waitForExistence(timeout: 10), app.debugDescription)
        invitation.tap()
        let accept = app.buttons["group.invitation.preview.accept"]
        XCTAssertTrue(accept.waitForExistence(timeout: 10), app.debugDescription)
        accept.tap()
        XCTAssertTrue(app.staticTexts["group.membership.pending"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["group.invitation.preview.accept"].exists)
        XCTAssertFalse(app.buttons["Group settings"].exists)
        XCTAssertFalse(app.buttons["group.plan.activity"].exists)
        attach(app, name: "Accepted invitation pending approval")
        app.buttons["group.invitation.preview.decline"].tap()
        XCTAssertTrue(invitation.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(fixture.bodies("POST /social/groups/invitations/fixture-invitation/accept").count, 1)
        XCTAssertEqual(fixture.bodies("POST /social/groups/invitations/fixture-invitation/decline").count, 1)
    }

    @MainActor
    func testWeeklyActivityRetainsDraftAndIdempotencyKeyAfterFailure() throws {
        let fixture = try GroupImprovementsFixture()
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)
        let plan = app.buttons["group.plan.activity"]
        reveal(plan, in: app)
        plan.tap()
        let title = app.textFields.firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
        title.tap()
        title.typeText("Weekly fixture activity\n")
        let done = app.keyboards.buttons["Done"]
        if done.exists { done.tap() }
        let repeats = app.switches["group.activity.repeat"]
        reveal(repeats, in: app)
        repeats.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let monday = app.switches["group.activity.weekday.1"]
        reveal(monday, in: app)
        if monday.value as? String != "1" { monday.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap() }
        let save = app.buttons["group.activity.save"]
        reveal(save, in: app, maxSwipes: 14)
        save.tap()
        XCTAssertTrue(app.staticTexts["Activity could not be saved. Try again."].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(save.exists, "A failed save must keep the composer open")
        save.tap()
        waitFor { fixture.bodies("POST /social/activity-events").count == 2 }
        let bodies = fixture.bodies("POST /social/activity-events")
        XCTAssertEqual(bodies[0]["idempotencyKey"] as? String, bodies[1]["idempotencyKey"] as? String)
        XCTAssertEqual(bodies[1]["title"] as? String, "Weekly fixture activity")
        XCTAssertEqual(bodies[1]["groupId"] as? String, "ui-test-group")
        let rule = try XCTUnwrap(bodies[1]["recurrence"] as? [String: Any])
        XCTAssertEqual(rule["intervalWeeks"] as? Int, 1)
        XCTAssertTrue((rule["weekdays"] as? [Int])?.contains(1) == true)
        XCTAssertNotNil(rule["timeZone"] as? String)
        XCTAssertNil(rule["untilDate"])
        XCTAssertTrue(app.buttons["group.plan.activity"].waitForExistence(timeout: 10), app.debugDescription)
        attach(app, name: "Created weekly Group activity")
    }

    @MainActor
    func testPlanActivityAddRouteImportsAndAttachesOnlyOnUse() throws {
        let fixture = try GroupImprovementsFixture(standaloneActivity: true)
        defer { fixture.stop() }
        let app = try launch(fixture, extraArguments: ["-OutboundUITestRouteImportFixture"], selectGroups: false)
        app.buttons["Create or add"].tap()
        app.buttons["Plan an activity"].tap()
        let choose = app.buttons["group.activity.route.choose"]
        reveal(choose, in: app, maxSwipes: 12)
        XCTAssertTrue(choose.isHittable)
        choose.tap()

        let search = app.buttons["route.find.open"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Import"].isHittable)
        attach(app, name: "Plan Activity Add route uses the shared map")
        search.tap()
        let saved = app.buttons["route.find.filter.saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["route.find.filter.all"].exists)
        XCTAssertTrue(app.buttons["route.find.filter.races"].exists)
        saved.tap()
        let importFile = app.buttons["route.import.empty_saved"]
        XCTAssertTrue(importFile.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["loop.library"].exists)
        importFile.tap()
        app.buttons["route.import.file"].tap()
        let save = app.buttons["route.import.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        attach(app, name: "Plan Activity route import requires explicit Save")
        save.tap()

        let route = app.staticTexts["Synthetic Lakeside"]
        XCTAssertTrue(route.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["On this device"].exists)
        app.navigationBars["Find"].buttons["Close"].tap()
        app.buttons["loop.close"].tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        XCTAssertFalse(route.exists, "Saving a file leaves the activity draft without a route")

        reveal(choose, in: app, maxSwipes: 12)
        choose.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(route.waitForExistence(timeout: 10), "The private import survives closing the picker")
        route.tap()
        let use = app.buttons["route.find.use"]
        XCTAssertTrue(use.waitForExistence(timeout: 5))
        tapStableElement(use, in: app)
        XCTAssertTrue(app.buttons["group.activity.route.remove"].waitForExistence(timeout: 10))
        reveal(route, in: app, maxSwipes: 5)
        XCTAssertTrue(route.isHittable, "The activity draft shows the selected route below its preview map")
        XCTAssertTrue(fixture.bodies("POST /social/activity-events").isEmpty, "Use updates the composer draft")
        attach(app, name: "Use attaches the saved route to the activity draft")
    }

    @MainActor
    func testScheduledGroupRouteDraftCancelDirectionAndRemoval() throws {
        try verifyScheduledRouteDraft(standalone: false)
    }

    @MainActor
    func testStandalonePlannedRouteDraftCancelDirectionAndRemoval() throws {
        try verifyScheduledRouteDraft(standalone: true)
    }

    @MainActor
    private func verifyScheduledRouteDraft(standalone: Bool) throws {
        let fixture = try GroupImprovementsFixture(attachedRoute: true, standaloneActivity: standalone)
        defer { fixture.stop() }
        let app = try launch(fixture)
        if standalone {
            app.buttons["Feed"].tap()
            app.buttons["Create or add"].tap()
            app.buttons["Plan an activity"].tap()
            let choose = app.buttons["group.activity.route.choose"]
            reveal(choose, in: app, maxSwipes: 12)
            XCTAssertTrue(choose.exists, "Standalone planning reuses the route-enabled form")
            attach(app, name: "Standalone Plan activity route controls")
            app.buttons["Close"].tap()
            XCTAssertTrue(fixture.bodies("POST /social/activity-events").isEmpty, "Cancel must not persist the draft")
        } else {
            openGroup(app)
        }
        let event = app.staticTexts["Fixture routed run"].firstMatch
        reveal(event, in: app)
        event.tap()
        let edit = app.buttons["Edit activity"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10), app.debugDescription)
        edit.tap()
        let reverse = app.switches["group.activity.route.reverse"]
        revealRouteFormControl(reverse, in: app)
        XCTAssertEqual(reverse.value as? String, "1", "Existing attachment retains its direction")
        attach(app, name: "Event route draft with reverse direction")
        let choose = app.buttons["group.activity.route.choose"]
        revealRouteFormControl(choose, in: app)
        choose.tap()
        let closePicker = app.buttons["loop.close"]
        XCTAssertTrue(closePicker.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.segmentedControls["loop.route_mode"].buttons["Find"].exists)
        app.buttons["route.find.open"].tap()
        XCTAssertTrue(app.textFields["route.find.query"].waitForExistence(timeout: 5))
        waitFor { !fixture.bodies("POST /routes/find").isEmpty }
        let search = try XCTUnwrap(fixture.bodies("POST /routes/find").last)
        XCTAssertNil(search["near"], "All lists routes across locations even when the map starts at the meetup")
        XCTAssertNil(search["targetDistanceM"], "Find never applies the workout generation target")
        attach(app, name: "Shared event Find opens the global route list")
        let findNavigation = app.navigationBars["Find"]
        findNavigation.buttons["Close"].tap()
        waitFor { !findNavigation.exists }
        XCTAssertTrue(closePicker.waitForExistence(timeout: 5))
        closePicker.tap()
        XCTAssertTrue(reverse.waitForExistence(timeout: 10))
        XCTAssertEqual(reverse.value as? String, "1")
        XCTAssertTrue(fixture.bodies("PATCH /social/activity-events/fixture-event").isEmpty)
        reverse.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        let save = app.buttons["group.activity.save"]
        revealRouteFormControl(save, in: app)
        save.tap()
        waitFor { fixture.bodies("PATCH /social/activity-events/fixture-event").count == 1 }
        let route = try XCTUnwrap(fixture.bodies("PATCH /social/activity-events/fixture-event").last?["route"] as? [String: Any])
        XCTAssertEqual(route["direction"] as? String, "forward")
        XCTAssertEqual((route["points"] as? [[String: Any]])?.first?["latitude"] as? Double, 47.6)
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        let remove = app.buttons["group.activity.route.remove"]
        revealRouteFormControl(remove, in: app)
        remove.tap()
        XCTAssertFalse(app.switches["group.activity.route.reverse"].exists)
        attach(app, name: "Removed route remains draft until save")
        revealRouteFormControl(save, in: app)
        save.tap()
        waitFor { fixture.bodies("PATCH /social/activity-events/fixture-event").count == 2 }
        XCTAssertTrue(fixture.bodies("PATCH /social/activity-events/fixture-event").last?["route"] is NSNull)
    }

    @MainActor
    private func revealRouteFormControl(
        _ control: XCUIElement, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let navigationBar = app.navigationBars["Edit activity"]
        let upperEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.35))
        let lowerEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.75))
        for _ in 0..<8 {
            if control.exists && control.isHittable { return }
            // Drag the form margin so MapKit cannot pan the preview instead.
            if control.exists && control.frame.midY < navigationBar.frame.maxY {
                upperEdge.press(forDuration: 0.08, thenDragTo: lowerEdge)
            } else {
                lowerEdge.press(forDuration: 0.08, thenDragTo: upperEdge)
            }
        }
        XCTAssertTrue(control.exists && control.isHittable, "Cannot reach \(control)", file: file, line: line)
    }

    @MainActor
    func testScheduledActivityCreateAndEditKeyboardDismissal() throws {
        let fixture = try GroupImprovementsFixture(attachedRoute: true)
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)
        let plan = app.buttons["group.plan.activity"]
        reveal(plan, in: app)
        plan.tap()
        verifyComposerKeyboard(app, title: "Draft planned activity")
        let choose = app.buttons["group.activity.route.choose"]
        reveal(choose, in: app, maxSwipes: 12)
        XCTAssertEqual(choose.label, "Choose route")
        XCTAssertGreaterThanOrEqual(choose.frame.height, 44)
        XCTAssertFalse(app.buttons["group.activity.route.remove"].exists)
        attach(app, name: "Plan activity compact empty route")
        app.buttons["Close"].tap()
        let event = app.staticTexts["Fixture routed run"].firstMatch
        reveal(event, in: app)
        event.tap()
        let edit = app.buttons["Edit activity"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        verifyComposerKeyboard(app, title: "Draft edited activity")
        // Route picker/draft/save interactions are covered by the separate
        // scheduled-route regression; this case owns input dismissal only.
        XCTAssertTrue(fixture.bodies("PATCH /social/activity-events/fixture-event").isEmpty)
    }

    @MainActor
    func testProfileDraftSurvivesQRCodePushAndReturnWithoutRestoringFocus() throws {
        let fixture = try GroupImprovementsFixture()
        defer { fixture.stop() }
        let app = try launch(fixture)
        app.buttons["tab.me"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let openProfile = app.buttons["Open profile"].firstMatch
        XCTAssertTrue(openProfile.waitForExistence(timeout: 10), app.debugDescription)
        openProfile.tap()
        let name = app.textFields["Display name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), app.debugDescription)
        waitFor { (name.value as? String) == "Fixture Athlete" }
        name.tap()
        name.typeText(" draft")
        let expectedDraft = name.value as? String
        XCTAssertTrue(expectedDraft?.contains("draft") == true)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        // This visible push target keeps the keyboard active until navigation;
        // swiping toward a distant Form row would first dismiss the keyboard.
        let showQRCode = app.buttons["Show my QR code"]
        XCTAssertTrue(showQRCode.isHittable, app.debugDescription)
        attach(app, name: "Profile draft and focused keyboard before QR push")
        showQRCode.tap()
        let qrNavigation = app.navigationBars["My invite"]
        XCTAssertTrue(qrNavigation.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        attach(app, name: "QR destination without source keyboard")
        qrNavigation.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        for _ in 0..<12 {
            if name.isHittable { break }
            app.swipeDown()
        }
        XCTAssertEqual(name.value as? String, expectedDraft, "Returning cannot reload saved identity over an unsaved draft")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        attach(app, name: "Profile draft retained after QR push and return")
        name.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(fixture.bodies("PATCH /auth/me").isEmpty, "Navigation must not save the draft")
    }

    @MainActor
    func testProfileInitialRefreshPreservesAlreadyTypedIdentityDraft() throws {
        let fixture = try GroupImprovementsFixture()
        defer { fixture.stop() }
        fixture.holdIdentityResponses()
        let app = try launch(fixture)
        app.buttons["tab.me"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let openProfile = app.buttons["Open profile"].firstMatch
        XCTAssertTrue(openProfile.waitForExistence(timeout: 10), app.debugDescription)
        openProfile.tap()
        let name = app.textFields["Display name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), app.debugDescription)
        name.tap()
        name.typeText("Early draft")
        let expectedDraft = name.value as? String
        XCTAssertTrue(expectedDraft?.contains("Early draft") == true)
        let username = app.textFields["Username"]
        XCTAssertTrue(username.exists, app.debugDescription)
        XCTAssertNotEqual(username.value as? String, "fixture-athlete")
        fixture.releaseIdentityResponses()
        // An untouched visible identity field proves the held server response
        // was applied without scrolling away from the actively edited name.
        waitFor { (username.value as? String) == "fixture-athlete" }
        XCTAssertEqual(name.value as? String, expectedDraft)
        XCTAssertTrue(fixture.bodies("PATCH /auth/me").isEmpty)
        attach(app, name: "Typed identity draft survived initial profile response")
    }

    @MainActor
    private func verifyComposerKeyboard(_ app: XCUIApplication, title draft: String) {
        let title = app.textFields["group.activity.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
        title.tap()
        title.typeText(draft)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        // Tapping inside an active input must keep its keyboard and draft.
        title.tap()
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        let nameHeader = app.staticTexts["Activity name"].exists
            ? app.staticTexts["Activity name"].firstMatch : app.staticTexts["Run name"].firstMatch
        nameHeader.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "Outside header tap dismisses input")
        XCTAssertTrue((title.value as? String)?.contains(draft) == true)
        let location = app.textFields["group.activity.location"]
        reveal(location, in: app, maxSwipes: 8)
        location.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        // Begin above the keyboard, dragging the form downward so UIKit's
        // interactive dismissal follows the finger instead of swiping keys.
        let form = app.collectionViews.firstMatch
        form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).press(
            forDuration: 0.1,
            thenDragTo: form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        )
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "Interactive scroll dismisses keyboard")
        let note = app.descendants(matching: .any)["group.activity.note"].firstMatch
        reveal(note, in: app, maxSwipes: 12)
        note.tap()
        note.typeText("Retained note")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        let noteHeader = app.staticTexts["Plan / note"].exists
            ? app.staticTexts["Plan / note"].firstMatch : app.staticTexts["Pace / note"].firstMatch
        noteHeader.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertEqual(note.value as? String, "Retained note")
        attach(app, name: "Composer note retained after outside tap")
        for _ in 0..<10 {
            if title.exists && title.isHittable { break }
            app.swipeDown()
        }
    }

    @MainActor
    func testScheduledActivityStartsWhilePersonalPlanIsPaused() throws {
        let fixture = try GroupImprovementsFixture(attachedRoute: true, startsToday: true)
        defer { fixture.stop() }
        let app = try launch(fixture, extraArguments: ["-OutboundUITestPausedPlan",
            "-OutboundUITestPlannerCacheAccount", "paused-event-" + UUID().uuidString,
            "-tooltip.today_sport_selector.presentations.v3", "3"])
        XCTAssertEqual(app.buttons["tab.plan"].label, "Plan, paused")
        openGroup(app)
        let event = app.staticTexts["Fixture routed run"].firstMatch
        reveal(event, in: app)
        event.tap()
        let start = app.buttons["Start activity"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), app.debugDescription)
        attach(app, name: "Scheduled activity ready while personal plan is paused")
        start.tap()
        XCTAssertTrue(app.buttons["HoldToPause"].waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Your plan is paused. Open Adjust plan in Plan Details when you’re ready to return. Missed workouts won’t be caught up."].exists)
        attach(app, name: "Independent scheduled activity recording despite paused personal plan")
    }

    @MainActor
    func testEditedEventUsesCanonicalScheduleImmediatelyAfterSave() throws {
        // The server returns a rescheduled event while the navigation summary
        // remains tomorrow, reproducing an edit on an already-open detail page.
        let fixture = try GroupImprovementsFixture(attachedRoute: true, rescheduleOnUpdate: true)
        defer { fixture.stop() }
        let app = try launch(fixture)
        openGroup(app)
        let event = app.staticTexts["Fixture routed run"].firstMatch
        reveal(event, in: app)
        event.tap()
        let edit = app.buttons["Edit activity"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        let title = app.textFields["group.activity.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(" updated")
        let nameHeader = app.staticTexts["Activity name"].exists
            ? app.staticTexts["Activity name"].firstMatch : app.staticTexts["Run name"].firstMatch
        nameHeader.tap()
        let save = app.buttons["group.activity.save"]
        reveal(save, in: app, maxSwipes: 14)
        save.tap()
        // Moving the activity into today can remove the future-only Edit action.
        // Wait for the authoritative title and composer dismissal instead.
        XCTAssertTrue(app.navigationBars["Fixture routed run updated"].waitForExistence(timeout: 10))
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        attach(app, name: "Edited event canonical schedule after save")
        XCTAssertTrue(app.buttons["Start activity"].exists)
        let when = app.descendants(matching: .any)["activity.event.when"].firstMatch
        reveal(when, in: app, maxSwipes: 1)
        let expected = fixture.rescheduledStart.formatted(date: .abbreviated, time: .shortened)
        XCTAssertTrue(when.staticTexts[expected].exists || when.label.contains(expected), app.debugDescription)
        let duration = app.descendants(matching: .any)["activity.event.duration"].firstMatch
        XCTAssertTrue(duration.staticTexts["1 hr"].exists || duration.label.contains("1 hr"), app.debugDescription)
        XCTAssertTrue(app.navigationBars["Fixture routed run updated"].exists)
        XCTAssertFalse(app.staticTexts["Fixture meetup"].exists, "Cleared canonical location must not fall back to old summary")
        attach(app, name: "Edited event canonical today schedule and duration")
    }

    @MainActor
    private func waitFor(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed, file: file, line: line)
    }

    @MainActor
    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
