//
//  OutboundUITests.swift
//  OutboundUITests
//
//  Created by Zhi Feng Xia on 4/26/26.
//

import XCTest

final class OutboundUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testLaunchSkipsLoginAndShowsPrimaryTabs() throws {
        let app = launchApp()

        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tab.social"].exists)
        XCTAssertTrue(app.buttons["tab.me"].exists)
        XCTAssertTrue(app.buttons["today.conditions"].exists)
        XCTAssertFalse(app.textFields["Phone number"].exists)
    }

    @MainActor
    func testPrimaryNavigationAndSettings() throws {
        let app = launchApp(extraArguments: ["-OutboundUITestPhotoEditing"])

        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Saturday waterfront 5K"].exists)
        XCTAssertTrue(app.staticTexts["Presidio Morning Run"].exists)

        app.buttons["tab.me"].tap()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        openAllActivityHistory(in: app)
        reveal(app.staticTexts["Golden Gate Easy Run"], in: app)
        let history = app.navigationBars["My Activities"]
        let back = history.buttons.matching(NSPredicate(format: "label != %@", "Select"))
        XCTAssertEqual(back.count, 1, "History has one native Back action")
        tapStableElement(back.element(boundBy: 0), in: app)
        let settingsButton = app.buttons["Settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        settingsButton.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        reveal(app.buttons["Sign out"], in: app)
    }

    @MainActor
    func testSeededSocialFeedRunAndComments() throws {
        let app = launchApp()

        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Saturday waterfront 5K"].exists)
        XCTAssertTrue(app.staticTexts["Presidio Morning Run"].exists)

        let cheerButton = app.buttons["Cheer"].firstMatch
        XCTAssertTrue(cheerButton.waitForExistence(timeout: 5))
        XCTAssertEqual(cheerButton.value as? String, "2")
        cheerButton.tap()
        let cheered = app.buttons["Remove cheer"].firstMatch
        XCTAssertTrue(cheered.waitForExistence(timeout: 5))
        XCTAssertEqual(cheered.value as? String, "3")

        app.buttons["Comments"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Comments (1)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["See you next time!"].exists)
        app.buttons["Close comments"].tap()

        app.staticTexts["Saturday waterfront 5K"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Saturday waterfront 5K"].waitForExistence(timeout: 5))
        let join = app.buttons["Join activity"]
        reveal(join, in: app)
        join.tap()
        app.buttons["Crissy Field"].tap()
        reveal(app.buttons["Leave run"], in: app, maxSwipes: 12)
    }

    @MainActor
    func testSeededSocialConnectionsGroupsAndNotifications() throws {
        let app = launchApp()

        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 5))

        app.buttons["People"].tap()
        XCTAssertTrue(app.staticTexts["Maya Chen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Maya Chen"].exists)
        XCTAssertTrue(app.staticTexts["Leo Martinez"].exists)
        XCTAssertTrue(app.staticTexts["Priya Shah"].exists)
        app.buttons["Accept connection request"].tap()
        XCTAssertTrue(app.buttons["Accept connection request"].waitForNonExistence(timeout: 5))

        app.staticTexts["Maya Chen"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5))
        let disconnect = app.buttons["Disconnect"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5))
        disconnect.tap()
        XCTAssertTrue(app.alerts["Remove connection?"].waitForExistence(timeout: 5))
        app.alerts["Remove connection?"].buttons["Cancel"].tap()
        XCTAssertTrue(disconnect.exists)
        disconnect.tap()
        app.alerts["Remove connection?"].buttons["Disconnect"].tap()
        XCTAssertTrue(app.buttons["People"].waitForExistence(timeout: 5))
        app.buttons["People"].tap()
        XCTAssertFalse(app.staticTexts["Maya Chen"].exists)
        reveal(app.buttons["Unblock Blocked Runner"], in: app)

        app.buttons["Groups"].tap()
        XCTAssertTrue(app.staticTexts["Bruce, Daniel, Rina's Group"].waitForExistence(timeout: 5))
        app.staticTexts["Bruce, Daniel, Rina's Group"].tap()
        XCTAssertTrue(app.staticTexts["Daniel Runner"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Notification Center"].tap()
        XCTAssertTrue(app.navigationBars["Notification Center"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Maya Chen cheered your activity."].exists)
        let invitation = app.buttons.containing(.staticText, identifier: "Maya Chen invited you to Saturday waterfront 5K.").firstMatch
        reveal(invitation, in: app)
        invitation.tap()
        XCTAssertTrue(app.navigationBars["Run invitation"].waitForExistence(timeout: 5))
        let accept = app.buttons["Meet in person"]
        XCTAssertTrue(accept.waitForExistence(timeout: 5))
        accept.tap()
        XCTAssertTrue(accept.waitForNonExistence(timeout: 5))

    }

    @MainActor
    func testPeopleSearchKeyboardDismissalPreservesDraftAndActions() throws {
        let app = launchApp(extraArguments: [
            "-OutboundScreenshotScreen", "social", "-OutboundPeopleShortListUITest",
            "-KeyboardDidShowGestureTutorial", "YES",
        ])
        XCTAssertTrue(app.buttons["People"].waitForExistence(timeout: 5))
        app.buttons["People"].tap()
        // Remove the first-run notification primer through its real permission
        // flow so this short-list fixture has room for a genuine blank-space drag.
        let enableNotifications = app.buttons["Turn on notifications"]
        if enableNotifications.waitForExistence(timeout: 3) {
            enableNotifications.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allowNotifications = springboard.alerts.buttons["Allow"]
            XCTAssertTrue(allowNotifications.waitForExistence(timeout: 5))
            allowNotifications.tap()
            XCTAssertTrue(enableNotifications.waitForNonExistence(timeout: 5))
        }
        let search = app.textFields["Search name or username"]
        let list = app.descendants(matching: .any)["social.people.connections"].firstMatch
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertTrue(list.waitForExistence(timeout: 5))

        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func blankListPoint(nearBottom: Bool = false) -> XCUICoordinate {
            // Target the center of actual blank space BELOW the sole row and
            // autocomplete panel, rather than a header or narrow List gutter.
            let lastRowBottom = app.staticTexts["Maya Chen"].firstMatch.frame.maxY
            let autocomplete = app.staticTexts["No people found"]
            let panelBottom = autocomplete.exists ? autocomplete.frame.maxY : lastRowBottom
            let top = max(lastRowBottom, panelBottom) + 40
            // Floating keyboard chrome extends above its accessibility frame.
            // Keep both gestures and taps clear of that visible glass region.
            let bottom = min(list.frame.maxY - 30, keyboard.frame.minY - 65)
            XCTAssertGreaterThan(bottom - top, 55, "Fixture must expose real blank space below its last row")
            return app.coordinate(withNormalizedOffset: .zero).withOffset(
                CGVector(dx: list.frame.midX, dy: nearBottom ? bottom : (top + bottom) / 2)
            )
        }
        func dismissTypingTutorialIfNeeded() {
            // Fresh simulators may present the system QuickPath introduction
            // over an otherwise accessible keyboard.
            let tutorial = app.staticTexts["Speed up your typing by sliding your finger across the letters to compose a word."]
            if tutorial.waitForExistence(timeout: 1) {
                app.buttons["Continue"].tap()
                XCTAssertTrue(tutorial.waitForNonExistence(timeout: 5))
            }
        }

        search.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        dismissTypingTutorialIfNeeded()
        capture("People empty search focused above connections list")
        blankListPoint().press(forDuration: 0.05, thenDragTo: blankListPoint(nearBottom: true))
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "Search name or username")
        capture("People native downward swipe dismissed keyboard")

        search.tap()
        search.typeText("zzzzzz")
        XCTAssertTrue(keyboard.exists, "Typing must retain focus")
        XCTAssertTrue(app.staticTexts["No people found"].waitForExistence(timeout: 5))
        capture("People no matching autocomplete with keyboard")
        blankListPoint().tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "zzzzzz")
        XCTAssertFalse(app.navigationBars["Search people"].exists, "Dismissal must not submit search")
        capture("People inactive space dismissed keyboard and preserved draft")

        app.buttons["Clear search"].tap()
        search.tap()
        search.typeText("maya")
        let seeAll = app.buttons["See all results"]
        XCTAssertTrue(seeAll.waitForExistence(timeout: 5))
        seeAll.tap()
        XCTAssertTrue(app.navigationBars["Search people"].waitForExistence(timeout: 5), "Overlapping autocomplete action must retain its tap")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        capture("People autocomplete See all results action remains usable")
        app.navigationBars["Search people"].buttons.firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))

        app.buttons["Clear search"].tap()
        search.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        app.staticTexts["Maya Chen"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Profile"].waitForExistence(timeout: 5), "List dismissal must preserve row navigation")
        let disconnect = app.buttons["Disconnect"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5))
        disconnect.tap()
        app.alerts["Remove connection?"].buttons["Disconnect"].tap()
        XCTAssertTrue(app.buttons["People"].waitForExistence(timeout: 5))
        app.buttons["People"].tap()
        let findPeople = app.buttons["Find people"]
        XCTAssertTrue(findPeople.waitForExistence(timeout: 5))
        findPeople.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "Inactive-space dismissal must preserve Find people focus")
        dismissTypingTutorialIfNeeded()
        capture("People empty connections Find people retains keyboard focus")
        // The empty-state card has a gutter independent of its Find people action.
        let emptyGutterY = min(list.frame.minY + 80, keyboard.frame.minY - 100)
        app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: list.frame.minX + 8, dy: emptyGutterY)
        ).tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        findPeople.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        search.typeText("maya")
        keyboard.buttons["Search"].tap()
        XCTAssertTrue(app.navigationBars["Search people"].waitForExistence(timeout: 5), "Keyboard Search must still submit")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        capture("People keyboard Search still opens submitted results")
    }

    @MainActor
    func testPeopleSearchFocusEndsWhenLeavingRetainedTab() throws {
        let app = launchApp(extraArguments: [
            "-OutboundScreenshotScreen", "social", "-OutboundPeopleShortListUITest",
            "-KeyboardDidShowGestureTutorial", "YES",
        ])
        XCTAssertTrue(app.buttons["People"].waitForExistence(timeout: 5))
        app.buttons["People"].tap()
        let search = app.textFields["Search name or username"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("zzzzzz")
        for destination in ["Groups", "Routes", "Feed"] {
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            app.buttons[destination].tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "Leaving People for \(destination) must end focus")
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "People focus ended on \(destination)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.buttons["People"].tap()
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            XCTAssertEqual(search.value as? String, "zzzzzz")
            XCTAssertFalse(keyboard.exists, "Returning must not restore stale search focus")
            search.tap()
        }
    }

    @MainActor
    func testSharedInputFocusEndsAcrossRetainedGroupsAndRoutes() throws {
        let app = launchApp(extraArguments: [
            "-OutboundScreenshotScreen", "social", "-KeyboardDidShowGestureTutorial", "YES",
        ])
        let keyboard = app.keyboards.firstMatch
        for (tab, prompt, draft) in [
            ("Groups", "Search Groups by name or city", "retained group query"),
            ("Routes", "Route or location", "retained route query"),
        ] {
            XCTAssertTrue(app.buttons[tab].waitForExistence(timeout: 5))
            app.buttons[tab].tap()
            let field = app.textFields[prompt]
            reveal(field, in: app)
            field.tap()
            field.typeText(draft)
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            app.buttons["People"].tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "Feature-tab departure ends editing")
            app.buttons[tab].tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            XCTAssertEqual(field.value as? String, draft)
            XCTAssertFalse(keyboard.exists, "Returning must not restore stale focus")
            let evidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            evidence.name = "Retained \(tab) query without stale keyboard"
            evidence.lifetime = .keepAlways
            add(evidence)
        }
    }

    @MainActor
    func testSharedInputBlockingSheetPreservesSourceDraftAndNewEditorAutofocus() throws {
        let app = launchApp(extraArguments: [
            "-OutboundScreenshotScreen", "social", "-OutboundPeopleShortListUITest",
            "-KeyboardDidShowGestureTutorial", "YES",
        ])
        app.buttons["People"].tap()
        let source = app.textFields["Search name or username"]
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        source.tap()
        source.typeText("maya")
        XCTAssertTrue(app.buttons["See all results"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.exists, "Inline autocomplete keeps editing active")
        app.buttons["Create or add"].tap()
        app.buttons["Add connection"].tap()
        let close = app.buttons["Close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "New editor retains intentional autofocus")
        let visibleEditors = app.textFields.matching(identifier: "Search name or username")
            .allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertEqual(visibleEditors.count, 1, "Only the blocking sheet editor should be interactive")
        let destination = try XCTUnwrap(visibleEditors.first)
        XCTAssertEqual(destination.value as? String, "Search name or username", "The new editor must not be the retained source draft")
        destination.typeText("new editor")
        XCTAssertTrue((destination.value as? String)?.contains("new editor") == true)
        let presentedEvidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        presentedEvidence.name = "Blocking sheet new editor intentionally focused"
        presentedEvidence.lifetime = .keepAlways
        add(presentedEvidence)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertEqual(source.value as? String, "maya")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "Source cannot regain focus after sheet dismissal")
        let returnedEvidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        returnedEvidence.name = "Source draft retained without stale keyboard after sheet"
        returnedEvidence.lifetime = .keepAlways
        add(returnedEvidence)
        source.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testSeededSocialDeclinesConnectionRequest() throws {
        let app = launchApp()

        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Feed"].waitForExistence(timeout: 5))
        app.buttons["People"].tap()
        XCTAssertTrue(app.staticTexts["Maya Chen"].waitForExistence(timeout: 5))

        let declineButton = app.buttons["Decline connection request"]
        XCTAssertTrue(declineButton.waitForExistence(timeout: 5))
        declineButton.tap()
        XCTAssertTrue(declineButton.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Leo Martinez"].exists)
    }

    @MainActor
    func testGroupInvitePickerShowsSelectionState() throws {
        let app = launchApp()

        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Groups"].waitForExistence(timeout: 5))
        app.buttons["Groups"].tap()
        let groupName = "Bruce, Daniel, Rina's Group"
        let groupRow = app.staticTexts[groupName]
        XCTAssertTrue(groupRow.waitForExistence(timeout: 5))
        groupRow.tap()
        XCTAssertTrue(app.navigationBars[groupName].waitForExistence(timeout: 5))
        app.buttons["group.invite.members"].tap()
        XCTAssertTrue(app.navigationBars["Invite connections"].waitForExistence(timeout: 5))

        let maya = app.buttons.matching(identifier: "group.invite.connection.ui-maya").matching(NSPredicate(format: "label == %@", "Maya Chen")).element(boundBy: 0)
        XCTAssertTrue(maya.waitForExistence(timeout: 5))
        XCTAssertEqual(maya.value as? String, "Not selected")
        maya.tap()
        XCTAssertEqual(maya.value as? String, "Selected")
        maya.tap()
        XCTAssertEqual(maya.value as? String, "Not selected")
    }

    @MainActor
    func testGroupMembersAndWeeklyThemePersistAfterReopening() throws {
        let app = launchApp()

        app.buttons["tab.social"].tap()
        XCTAssertTrue(app.buttons["Groups"].waitForExistence(timeout: 5))
        app.buttons["Groups"].tap()

        let groupName = "Bruce, Daniel, Rina's Group"
        let groupRow = app.staticTexts[groupName]
        XCTAssertTrue(groupRow.waitForExistence(timeout: 5))
        groupRow.tap()

        XCTAssertTrue(app.navigationBars[groupName].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["3 members"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Daniel Runner"].exists)
        XCTAssertTrue(app.staticTexts["Rina Runner"].exists)
        XCTAssertTrue(app.staticTexts["Build consistency"].exists)

        app.buttons["group.invite.members"].tap()
        XCTAssertTrue(app.navigationBars["Invite connections"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["group.invite.connection.ui-maya"].exists)
        app.buttons["Close"].tap()

        app.buttons["group.theme.edit"].tap()
        app.buttons["group.theme.option.one_small_step"].tap()
        app.buttons["group.focus.save"].tap()
        XCTAssertTrue(app.navigationBars["Weekly Theme"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["One small step"].waitForExistence(timeout: 5))

        app.navigationBars[groupName].buttons.firstMatch.tap()
        let groupsTab = app.buttons["Groups"]
        XCTAssertTrue(groupsTab.waitForExistence(timeout: 5))
        groupsTab.tap()
        app.staticTexts[groupName].tap()

        XCTAssertTrue(app.navigationBars[groupName].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["3 members"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Daniel Runner"].exists)
        XCTAssertTrue(app.staticTexts["Rina Runner"].exists)
        XCTAssertTrue(app.staticTexts["One small step"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testTodayFreestyleStartOpensRecordingFlowAndCanFinish() throws {
        let app = launchApp()
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["activity.launch.workouts"].label, "Run")
        openLaunchSettings(in: app)
        XCTAssertTrue(app.buttons["Outdoor"].waitForExistence(timeout: 5))
        app.buttons["Outdoor"].tap()
        XCTAssertTrue(app.buttons["Indoor"].waitForExistence(timeout: 5))
        app.buttons["Indoor"].tap()
        app.buttons["tab.start"].tap()
        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 12))
        app.activeRecordingControl("Pause activity").press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Finish activity"].waitForExistence(timeout: 5))
        app.activeRecordingControl("Finish activity").tap()
        XCTAssertTrue(app.buttons["PostRunSaveEligibilityExplanation"].waitForExistence(timeout: 5)
                      || app.staticTexts["Record at least 5 minutes or 500 meters to save this activity."].exists)
        discardReview(app)
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLiveWorkoutOptionsToggleAndCheerPicker() throws {
        let app = launchApp(extraArguments: ["-OutboundUITestLive10K", "-measurement_unit_system_v1", "metric"])
        XCTAssertTrue(app.buttons["Expand workout dashboard"].waitForExistence(timeout: 8), app.debugDescription)
        app.buttons["Expand workout dashboard"].tap()

        let voice = app.switches["LiveVoiceGuide"]
        XCTAssertFalse(app.switches["LiveAutoPause"].exists, "Motion auto-pause follows sport defaults without a live control")
        let goal = app.switches["LivePauseAtGoal"]
        revealInWorkoutPanel(voice, in: app)
        XCTAssertTrue(app.staticTexts["Workout options"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(voice.exists, app.debugDescription)
        // The seeded live 10K is an explicit distance goal, so every live option applies.
        revealInWorkoutPanel(goal, in: app)
        XCTAssertTrue(goal.exists, app.debugDescription)

        func toggle(_ control: XCUIElement, _ name: String) throws -> String {
            revealInWorkoutPanel(control, in: app)
            let before = control.value as? String ?? ""
            let candidates = nativeSwitches(for: control, in: app)
            XCTAssertEqual(candidates.count, 1, "The labelled row must own exactly one actionable native switch")
            let native = try XCTUnwrap(candidates.count == 1 ? candidates.first : nil)
            // SwiftUI's composite switch can report a false native hit-test result.
            // One enabled, owned switch inside the viewport plus the real value
            // mutation below proves this physical tap reaches the live control.
            native.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before), object: control)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed,
                           "\(name) kept the value \(before)")
            return control.value as? String ?? ""
        }
        let voiceValue = try toggle(voice, "Voice Guide")

        let goalValue = try toggle(goal, "Pause at goal")

        let cheer = app.buttons["LiveCheerMeOn"]
        revealInWorkoutPanel(cheer, in: app)
        let cheerBeforeCancel = cheer.label
        cheer.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Cheer me on"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["They’ll see your precise location, pace, distance, and heart rate for this activity, and can send short voice cheers in the app."].exists)
        app.navigationBars["Cheer me on"].buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Cheer me on"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(cheer.label, cheerBeforeCancel, "Cancel must preserve the existing sharing state")

        app.buttons["Collapse workout dashboard"].tap()
        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 5))
        app.buttons["Expand workout dashboard"].tap()
        revealInWorkoutPanel(voice, in: app)
        XCTAssertEqual(voice.value as? String, voiceValue)

        XCTAssertEqual(goal.value as? String, goalValue)
        // Leave no synthetic active-session journal for another UI scenario.
        app.buttons["Collapse workout dashboard"].tap()
        app.activeRecordingControl("Pause activity").press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Finish activity"].waitForExistence(timeout: 5))
        app.activeRecordingControl("Finish activity").tap()
        XCTAssertTrue(app.buttons["Save activity"].waitForExistence(timeout: 5))
        discardReview(app)
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSeededLive10KRunMetricsAndLifecycle() throws {
        let app = launchApp(extraArguments: [
            "-OutboundUITestLive10K",
            "-measurement_unit_system_v1",
            "metric",
        ])

        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["7.8/10km"].exists)
        app.buttons["Expand workout dashboard"].tap()
        XCTAssertTrue(app.staticTexts["61"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "152")).firstMatch.exists)
        app.buttons["Collapse workout dashboard"].tap()
        XCTAssertTrue(app.buttons["Show Camera"].exists)
        XCTAssertTrue(app.buttons["Recenter Map"].exists)

        app.activeRecordingControl("Pause activity").tap()
        XCTAssertTrue(app.buttons["Pause activity"].exists, "A brief touch must not pause the run")
        XCTAssertFalse(app.buttons["Resume activity"].exists)
        app.activeRecordingControl("Pause activity").press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Resume activity"].waitForExistence(timeout: 5))
        app.activeRecordingControl("Resume activity").tap()
        XCTAssertTrue(app.buttons["Pause activity"].waitForExistence(timeout: 5))
        app.activeRecordingControl("Pause activity").press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Finish activity"].waitForExistence(timeout: 5))
        app.activeRecordingControl("Finish activity").tap()

        XCTAssertTrue(app.buttons["Save activity"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["7.82"].exists)
        // The seeded recorder keeps ticking while real pause/resume controls run.
        let pace = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "5:5[2-9] /km")).firstMatch
        XCTAssertTrue(pace.exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["152"].exists, app.debugDescription)
        discardReview(app)
        XCTAssertTrue(app.buttons["tab.start"].waitForExistence(timeout: 5), app.debugDescription)
    }

    @MainActor
    func testPostRunSummaryCanManageCapturedPhotos() throws {
        let app = launchApp(extraArguments: [
            "-OutboundDebugPostRunSummary", "-measurement_unit_system_v1", "metric",
            "-tooltip.photo_management.dismissed.v1", "YES",
        ])
        let first = app.descendants(matching: .any)["FinishPhotoThumbnail-0"].firstMatch
        reveal(first, in: app)
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "FinishPhotoThumbnail-")).count, 3)
        first.tap()
        let closePreview = app.buttons["CloseFinishPhotoPreviewButton"]
        XCTAssertTrue(closePreview.waitForExistence(timeout: 5))
        closePreview.tap()
        first.press(forDuration: 0.6)
        let delete = app.buttons["Delete selected photos"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(first.isSelected)
        let secondCaption = app.descendants(matching: .any)["FinishPhotoThumbnail-1"].firstMatch.label
        let last = app.descendants(matching: .any)["FinishPhotoThumbnail-2"].firstMatch
        first.press(forDuration: 0.6, thenDragTo: last)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", secondCaption), object: first)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed)
        XCTAssertTrue(last.isSelected)
        delete.tap()
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "FinishPhotoThumbnail-")).count, 2)
        XCTAssertFalse(delete.exists)
        reveal(app.buttons["Save activity"], in: app)
        app.buttons["Save activity"].tap()
        XCTAssertTrue(app.staticTexts["Saved 2 · effort persisted true"].waitForExistence(timeout: 5), "Only the remaining photos must reach onSave")
    }

    @MainActor
    func testDemoCaptureHarvestHalfMarathon() throws {
        let fixture = try LoopPlannerFixture()
        defer { fixture.stop() }
        let app = launchDemoCaptureApp(baseURL: try fixture.start())

        let todayTab = app.buttons["tab.start"]
        XCTAssertTrue(todayTab.waitForExistence(timeout: 8))
        selectLaunchSport("run", in: app)
        selectLaunchMode("freestyle", in: app)
        XCTAssertTrue(app.staticTexts["Redmond Harvest Half Marathon"].waitForExistence(timeout: 8))
        pacedPause(6)

        todayTab.tap()

        let pauseButton = app.activeRecordingControl("Pause activity")
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["Run Simulation"].waitForExistence(timeout: 5))
        pacedPause(3)

        let advanceButton = app.buttons["+5m"]
        XCTAssertTrue(advanceButton.waitForExistence(timeout: 5))
        advanceButton.tap()
        pacedPause(2)
        advanceButton.tap()
        pacedPause(4)

        let firstPause = app.activeRecordingControl("Pause activity")
        firstPause.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.1)
        let resumeButton = app.activeRecordingControl("Resume activity")
        XCTAssertTrue(resumeButton.waitForExistence(timeout: 5))
        pacedPause(2)
        resumeButton.tap()
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 5))
        pacedPause(3)

        let secondPause = app.activeRecordingControl("Pause activity")
        secondPause.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.1)
        let finishButton = app.activeRecordingControl("Finish activity")
        XCTAssertTrue(finishButton.waitForExistence(timeout: 5))
        pacedPause(1)
        finishButton.tap()

        XCTAssertTrue(app.buttons["Save activity"].waitForExistence(timeout: 8))
        pacedPause(6)
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            _ = launchApp()
        }
    }

    /// The expanded live dashboard scrolls its own content; a plain app swipe can land on the map.
    @MainActor
    private func revealInWorkoutPanel(_ element: XCUIElement, in app: XCUIApplication, maxSwipes: Int = 8) {
        let panels = app.scrollViews.containing(element.elementType, identifier: element.identifier)
        XCTAssertEqual(panels.count, 1, "The expanded dashboard owns one scroll view containing this control")
        let panel = panels.element(boundBy: 0)
        func ready() -> Bool {
            guard element.exists else { return false }
            if element.elementType == .button {
                let frame = element.frame
                return element.isEnabled && !frame.isEmpty
                    && app.buttons.matching(identifier: element.identifier).count == 1
                    && panel.frame.contains(frame) && app.frame.contains(frame)
            }
            return element.isHittable || nativeSwitches(for: element, in: app).count == 1
        }
        for _ in 0..<maxSwipes {
            if ready() { return }
            if element.exists && element.frame.midY < panel.frame.minY {
                panel.swipeDown(velocity: .slow)
            } else {
                panel.swipeUp(velocity: .slow)
            }
        }
        XCTAssertTrue(ready(), app.debugDescription)
    }

    /// iOS versions expose the native switch as a child or peer of its labelled row.
    @MainActor
    private func nativeSwitches(for row: XCUIElement, in app: XCUIApplication) -> [XCUIElement] {
        guard row.exists, row.elementType == .switch else { return [] }
        let bounds = row.frame
        let panels = app.scrollViews.containing(.switch, identifier: row.identifier)
        guard panels.count == 1 else { return [] }
        let viewport = panels.element(boundBy: 0).frame
        return app.switches.allElementsBoundByIndex.filter { candidate in
            let frame = candidate.frame
            let center = CGPoint(x: frame.midX, y: frame.midY)
            return candidate.identifier != row.identifier && frame.width < bounds.width
                && abs(frame.midY - bounds.midY) < 1
                && bounds.contains(center) && viewport.contains(center) && app.frame.contains(center)
                && candidate.isEnabled
        }
    }

    @MainActor
    private func launchApp(extraArguments: [String] = []) -> XCUIApplication {
        launchFixtureApp(extraArguments: extraArguments)
    }

    @MainActor
    private func launchDemoCaptureApp(baseURL: String) -> XCUIApplication {
        launchFixtureApp(extraArguments: [
            "-OutboundDemoCapture", "-OutboundSimulatedHarvestRun",
            "-OutboundUITestPlannerCacheAccount", "demo-ui-" + UUID().uuidString,
            "-OutboundAPIBaseURL", baseURL,
            "-measurement_unit_system_v1", "metric", "-workout_reminders_enabled_v1", "NO",
        ])
    }

    private func pacedPause(_ seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }

}
