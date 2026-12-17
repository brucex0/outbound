package com.plainstride.outbound.feature.social

import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.plainstride.outbound.core.designsystem.PlainstrideTheme
import dagger.hilt.android.testing.HiltAndroidRule
import dagger.hilt.android.testing.HiltAndroidTest
import dagger.hilt.android.testing.UninstallModules
import com.plainstride.outbound.feature.activity.ActivityViewModel_HiltModules
import org.junit.Before
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.time.ZonedDateTime

@UninstallModules(SocialViewModel_HiltModules.BindsModule::class, ActivityViewModel_HiltModules.BindsModule::class)
@HiltAndroidTest
@RunWith(AndroidJUnit4::class)
class GroupImprovementsScreenTest {
    @get:Rule(order = 0) val hilt = HiltAndroidRule(this)
    @get:Rule(order = 1) val compose = createComposeRule()
    @Before fun inject() = hilt.inject()
    private fun label(id: Int) = InstrumentationRegistry.getInstrumentation().targetContext.getString(id)
    private fun capture(name: String) {
        val file = java.io.File(InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null), "$name.png")
        file.outputStream().use { compose.onNodeWithTag("group.setup.root").captureToImage().asAndroidBitmap().compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
    }
    private val inviter = SocialPerson("fixture-inviter", "Fixture Inviter")
    private val applicant = SocialPerson("fixture-applicant", "Fixture Applicant")
    private val request = GroupJoinRequest("fixture-request", applicant, inviter, "2026-11-06T12:00:00Z")

    @Test fun communitySetupRequiresExplicitAccessAndKeepsRunningPreset() {
        val submissions = mutableListOf<Pair<SetupGroupBody, Boolean>>()
        val analytics = mutableListOf<String>()
        compose.setContent { PlainstrideTheme {
            GroupCreateScreen(emptyList(), {}, { analytics += it }, { body, runClub, _, completed ->
                submissions += body to runClub; completed(null)
            }) { _, _, _, _, _, _, _ -> fail("Unexpected private save") }
        } }
        compose.onNodeWithText(label(R.string.group_plan_running)).performClick()
        capture("group-setup-activities")
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.next").assertIsEnabled().performClick()
        compose.onNodeWithTag("group.setup.validation").assertTextEquals(label(R.string.group_setup_choose_access))
        compose.onNodeWithText(label(R.string.community_approval)).performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.validation").assertTextEquals(label(R.string.group_setup_choose_visibility))
        compose.onNodeWithText(label(R.string.community_unlisted)).performScrollTo().performClick()
        capture("community-setup")
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.validation").assertTextEquals(label(R.string.group_setup_enter_name))
        compose.onNodeWithText(label(R.string.group_setup_required_name)).performTextInput("Fixture Run Club")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        androidx.test.espresso.Espresso.pressBack()
        compose.onNodeWithText(label(R.string.community_approval)).assertIsSelected()
        compose.onNodeWithText(label(R.string.community_unlisted)).assertIsSelected()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithText("Fixture Run Club").assertIsDisplayed()
        capture("group-setup-details")
        compose.runOnIdle { assertTrue(submissions.isEmpty()); assertEquals(listOf("run_club", "run_club"), analytics) }
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.runOnIdle {
            assertEquals(2, submissions.size); assertEquals(submissions.first(), submissions.last())
            val (draft, runClub) = submissions.last()
            assertEquals("Fixture Run Club", draft.name); assertEquals("unlisted", draft.visibility)
            assertEquals("request", draft.joinPolicy); assertEquals(listOf("running"), draft.activityInterests)
            assertNotNull(draft.idempotencyKey); assertTrue(runClub)
        }
    }

    @Test fun mixedInterestsUseGenericActivityContextAndPreserveDraftAcrossPurpose() {
        var result: Pair<SetupGroupBody, Boolean>? = null
        compose.setContent { PlainstrideTheme {
            GuidedGroupCreation(emptyList(), {}, {}, { body, runClub, _, completed -> result = body to runClub; completed(null) }) { _, _, _, _, _ -> fail("Unexpected private save") }
        } }
        compose.onNodeWithText(label(R.string.group_plan_running)).performClick()
        compose.onNodeWithText(label(R.string.community_mixed)).performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithText(label(R.string.group_setup_private)).performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithText(label(R.string.group_setup_optional_name)).performTextInput("Fixture Mixed Group")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        compose.onNodeWithTag("group.setup.back").performClick()
        compose.onNodeWithText(label(R.string.group_setup_open)).performClick()
        compose.onNodeWithText(label(R.string.community_listed)).performScrollTo().performClick()
        compose.onNodeWithTag("group.setup.back").performClick()
        compose.onNodeWithText(label(R.string.group_plan_running)).assertIsSelected()
        compose.onNodeWithText(label(R.string.community_mixed)).assertIsSelected()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithText("Fixture Mixed Group").assertIsDisplayed()
        compose.runOnIdle { assertNull(result) }
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.runOnIdle { assertFalse(result!!.second); assertEquals(listOf("running", "mixed"), result!!.first.activityInterests) }
    }

    @Test fun privateSetupRequiresConnectionAndRetainsOptionalNameAndCreationKey() {
        val submissions = mutableListOf<Triple<String?, List<SocialPerson>, String>>()
        val interests = mutableListOf<List<String>>()
        var organizerKey: String? = null
        compose.setContent { PlainstrideTheme {
            GuidedGroupCreation(listOf(inviter), {}, {}, { body, _, _, complete -> organizerKey = body.idempotencyKey; complete(null) }) { name, members, activityInterests, key, completed ->
                submissions += Triple(name, members, key); interests += activityInterests; completed(false)
            }
        } }
        compose.onNodeWithText(label(R.string.group_plan_running)).performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithText(label(R.string.group_setup_private)).performClick()
        capture("group-setup-private-access")
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.next").assertIsEnabled().performClick()
        compose.onNodeWithTag("group.setup.validation").assertTextEquals(label(R.string.group_setup_choose_invitee))
        compose.onNodeWithText(inviter.displayName).performClick()
        compose.onNodeWithText(label(R.string.group_setup_optional_name)).performTextInput("Fixture Friends")
        androidx.test.espresso.Espresso.closeSoftKeyboard()
        capture("group-setup-private-details")
        compose.runOnIdle { assertTrue(submissions.isEmpty()) }
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.runOnIdle {
            assertEquals(2, submissions.size); assertEquals(submissions.first(), submissions.last())
            assertEquals("Fixture Friends", submissions.last().first); assertEquals(listOf(inviter), submissions.last().second)
            assertEquals(listOf("running"), interests.last())
        }
        compose.onNodeWithTag("group.setup.back").performClick()
        compose.onNodeWithText(label(R.string.group_setup_open)).performClick()
        compose.onNodeWithText(label(R.string.community_listed)).performScrollTo().performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.runOnIdle { assertNotNull(organizerKey); assertNotEquals(submissions.last().third, organizerKey) }
        compose.onNodeWithTag("group.setup.back").performClick()
        compose.onNodeWithText(label(R.string.group_setup_private)).performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.runOnIdle { assertEquals(3, submissions.size); assertEquals(submissions.first(), submissions.last()) }
    }

    @Test fun closeWithoutMeaningfulEditsReturnsImmediately() {
        var closed = false
        compose.setContent { PlainstrideTheme {
            GroupCreateScreen(emptyList(), { closed = true }, {}, { _, _, _, _ -> fail("Early save") }) { _, _, _, _, _, _, _ -> fail("Early save") }
        } }
        compose.onNodeWithText(label(R.string.group_plan_running)).performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithTag("group.setup.close").performClick()
        compose.runOnIdle { assertTrue(closed) }
    }

    @Test fun closeWithDraftOffersKeepEditingAndDiscardWithoutSaving() {
        var closed = false
        compose.setContent { PlainstrideTheme {
            GroupCreateScreen(listOf(inviter), { closed = true }, {}, { _, _, _, _ -> fail("Early save") }) { _, _, _, _, _, _, _ -> fail("Early save") }
        } }
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithText(label(R.string.group_setup_private)).performClick()
        compose.onNodeWithTag("group.setup.next").performClick()
        compose.onNodeWithText(inviter.displayName).performClick()
        compose.onNodeWithTag("group.setup.close").performClick()
        compose.onNodeWithText(label(R.string.group_setup_keep_editing)).performClick()
        compose.runOnIdle { assertFalse(closed) }
        compose.onNodeWithText(inviter.displayName).assertIsDisplayed()
        compose.onNodeWithTag("group.setup.close").performClick()
        compose.onNodeWithText(label(R.string.group_setup_discard)).performClick()
        compose.runOnIdle { assertTrue(closed) }
    }

    @Test fun ownerChangesInvitationApprovalAndApprovesRequest() {
        val group = mutableStateOf(GroupSummary("fixture-group", "Fixture Group", "active", role = "owner", trustPolicy = "community", joinPolicy = "request", joinRequests = listOf(request), pendingRequestCount = 1))
        var saved: Pair<String, Boolean>? = null
        var approved = false
        compose.setContent {
            PlainstrideTheme {
                GroupMembershipDialog(group.value, {}, { policy, required, _, complete -> saved = policy to required; complete(true) }, { _, decision, complete ->
                    approved = decision
                    group.value = group.value.copy(joinRequests = emptyList(), pendingRequestCount = 0)
                    complete(true)
                })
            }
        }
        compose.onNodeWithTag("group.membership.approval_required").performScrollTo().performClick()
        compose.onNodeWithTag("group.membership.save").performClick()
        compose.onNodeWithTag("group.membership.list").performScrollToNode(hasTestTag("group.request.approve.fixture-request"))
        compose.onNodeWithTag("group.request.approve.fixture-request").performClick()
        compose.onNodeWithText(label(R.string.group_membership_empty)).assertIsDisplayed()
        compose.runOnIdle { assertEquals("request" to false, saved); assertTrue(approved) }
    }

    @Test fun adminCanDeclineRequestWithoutChangingOwnerPolicy() {
        var declined = false
        val group = GroupSummary("fixture-group", "Fixture Group", "active", role = "admin", joinRequests = listOf(request), pendingRequestCount = 1)
        compose.setContent {
            PlainstrideTheme { GroupMembershipDialog(group, {}, { _, _, _, _ -> fail("Admin cannot save owner policies") }, { _, approve, complete -> declined = !approve; complete(true) }) }
        }
        compose.onNodeWithTag("group.membership.approval_required").assertDoesNotExist()
        compose.onNodeWithTag("group.membership.save").assertDoesNotExist()
        compose.onNodeWithTag("group.request.deny.fixture-request").performClick()
        compose.runOnIdle { assertTrue(declined) }
    }

    @Test fun acceptedInvitationShowsPendingMembershipAndWithdrawal() {
        var accepted = false
        var withdrew = false
        val invitation = GroupInvitationDto("fixture-invite", inviter, GroupInvitationGroup("fixture-group", "Fixture Group"), status = "awaiting_approval", approvalRequired = true)
        val group = GroupSummary("fixture-group", "Fixture Group", "active", invitationPreview = true, pendingInvitation = invitation)
        compose.setContent {
            PlainstrideTheme { GroupInvitationPreviewScreen(group, false, {}) { decision -> accepted = decision; withdrew = !decision } }
        }
        compose.onNodeWithText(label(R.string.group_membership_pending)).assertIsDisplayed()
        compose.onNodeWithText(label(R.string.social_accept)).assertDoesNotExist()
        compose.onNodeWithText(label(R.string.group_membership_withdraw)).performClick()
        compose.runOnIdle { assertTrue(withdrew); assertFalse(accepted) }
    }

    private val editableSeriesStart: String = java.time.Instant.now()
        .plus(java.time.Duration.ofDays(10))
        .truncatedTo(java.time.temporal.ChronoUnit.SECONDS)
        .toString()

    private fun editableSeriesEvent() = SocialEvent(
        id = "fixture-series-event",
        seriesId = "fixture-series",
        recurrence = EventRecurrence("Europe/Madrid", 1, listOf(3), null),
        name = "Existing recurring long run",
        startsAt = editableSeriesStart,
        activityType = "cycling",
        group = SocialGroup("fixture-group", "Fixture Group"),
    )

    @Test fun editingFollowingScopeTurnsOffRepetitionForRemainingSeries() {
        val submissions = mutableListOf<CreateEventBody>()
        compose.setContent {
            PlainstrideTheme {
                GroupActivityComposer({}, {}, {}, editableSeriesEvent()) { body, complete ->
                    submissions.add(body)
                    complete(true)
                }
            }
        }
        compose.onNodeWithTag("group.activity.title").performTextReplacement("Edited recurring long run")
        compose.onNodeWithText(label(R.string.group_plan_cycling)).performScrollTo().performClick()
        compose.onNodeWithText(label(R.string.group_plan_hiking)).performClick()
        compose.onNodeWithText(label(R.string.group_repeat_scope)).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText(label(R.string.group_repeat_this)).performClick()
        compose.onNodeWithText(label(R.string.group_repeat_following)).performClick()
        compose.onNodeWithTag("group.activity.repeat").performScrollTo().assertIsOn().performClick()
        compose.onNodeWithTag("group.activity.repeat").assertIsOff()
        compose.onNodeWithTag("group.activity.save").performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(1, submissions.size)
            val body = submissions.single()
            assertEquals("Edited recurring long run", body.title)
            assertEquals(editableSeriesStart, body.startsAt)
            assertEquals("hiking", body.activityType)
            assertEquals("following", body.scope)
            assertTrue(body.stopRepeating)
            assertNull(body.recurrence)
        }
    }

    @Test fun failedSaveRetainsFollowingScopeAndStoppedRepeatForRetry() {
        val submissions = mutableListOf<CreateEventBody>()
        compose.setContent {
            PlainstrideTheme {
                GroupActivityComposer({}, {}, {}, editableSeriesEvent()) { body, complete ->
                    submissions.add(body)
                    complete(submissions.size > 1)
                }
            }
        }
        compose.onNodeWithText(label(R.string.group_repeat_this)).performScrollTo().performClick()
        compose.onNodeWithText(label(R.string.group_repeat_following)).performClick()
        compose.onNodeWithTag("group.activity.repeat").performScrollTo().assertIsOn().performClick()
        compose.onNodeWithTag("group.activity.save").performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNodeWithText(label(R.string.group_repeat_following)).assertIsDisplayed()
        compose.onNodeWithTag("group.activity.repeat").performScrollTo().assertIsOff()
        compose.onNodeWithTag("group.activity.save").performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(2, submissions.size)
            assertEquals(submissions[0].idempotencyKey, submissions[1].idempotencyKey)
            submissions.forEach { body ->
                assertEquals("following", body.scope)
                assertTrue(body.stopRepeating)
                assertNull(body.recurrence)
            }
            assertEquals("Existing recurring long run", submissions[1].title)
            assertEquals(editableSeriesStart, submissions[1].startsAt)
            assertEquals("cycling", submissions[1].activityType)
        }
    }

    @Test fun weeklyComposerRetainsDraftAndCreationKeyAfterFailure() {
        val submissions = mutableListOf<CreateEventBody>()
        val firstWeekday = ZonedDateTime.now().plusDays(1).dayOfWeek.value
        val additionalDay = if (firstWeekday == 1) 2 else 1
        compose.setContent {
            PlainstrideTheme {
                GroupActivityComposer({}, {}, {}) { body, complete -> submissions.add(body); complete(false) }
            }
        }
        compose.onNodeWithTag("group.activity.title").performTextInput("Weekly fixture activity")
        compose.onNodeWithTag("group.activity.repeat").performScrollTo().performClick()
        compose.onNodeWithTag("group.activity.weekday.$additionalDay").performScrollTo().performClick()
        compose.onNodeWithTag("group.activity.save").performScrollTo().performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("group.activity.save").assertIsEnabled().performClick()
        compose.runOnIdle {
            assertEquals(2, submissions.size)
            assertEquals(submissions[0].idempotencyKey, submissions[1].idempotencyKey)
            assertEquals("Weekly fixture activity", submissions[1].title)
            assertEquals(listOf(firstWeekday, additionalDay).sorted(), submissions[1].recurrence?.weekdays)
            assertEquals(1, submissions[1].recurrence?.intervalWeeks)
        }
    }
}
