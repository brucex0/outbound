package com.plainstride.outbound

import android.graphics.Bitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.plainstride.outbound.core.designsystem.PlainstrideTheme
import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.feature.social.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.time.Instant

@RunWith(AndroidJUnit4::class)
class GroupEventRouteComposerTest {
    @get:Rule val compose = createComposeRule()

    @Test fun pickerCancelPreservesRouteAndSaveDistinguishesUnchangedReverseAndRemoval() {
        val canonical = listOf(EventRoutePoint(47.6, -122.3), EventRoutePoint(47.61, -122.31))
        val route = ActivityEventRoute("fixture-route", "Fixture loop", canonical, "imported", "reverse")
        val event = SocialEvent(id = "fixture-event", name = "Sunday run", startsAt = Instant.now().plusSeconds(86400).toString(),
            activityType = "running", group = SocialGroup("fixture-group", "Fixture Group"), route = route)
        val submissions = mutableListOf<CreateEventBody>()
        var opened: GroupEventRoutePickerRequest? = null
        compose.setContent {
            PlainstrideTheme {
                GroupActivityComposer(close = {}, locationSelected = {}, mapOpened = {}, editingEvent = event,
                    routePicker = { request, _, cancel -> androidx.compose.runtime.SideEffect { opened = request; cancel() } }) { body, complete ->
                    submissions.add(body); complete(false)
                }
            }
        }
        compose.onNodeWithTag("group.activity.route.choose").performScrollTo()
        compose.waitForIdle()
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val bitmap = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
        File(instrumentation.targetContext.getExternalFilesDir(null), "group-event-route-composer.png").outputStream().use {
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        bitmap.recycle()
        compose.onNodeWithTag("group.activity.route.choose").performClick()
        // Cancellation deliberately does not complete the picker callback.
        compose.runOnIdle { assertEquals(route, opened?.selectedRoute) }
        compose.onNodeWithTag("group.activity.save").performScrollTo().performClick()
        compose.runOnIdle { assertNull(submissions.last().route) }
        compose.onNodeWithTag("group.activity.route.reverse").performScrollTo().assertIsOn().performClick()
        compose.onNodeWithTag("group.activity.save").performScrollTo().performClick()
        compose.runOnIdle {
            val saved = PlainstrideJson.decodeFromJsonElement<ActivityEventRoute>(submissions.last().route!!)
            assertEquals("forward", saved.direction)
            assertEquals(canonical, saved.points)
        }
        compose.onNodeWithTag("group.activity.route.remove").performScrollTo().performClick()
        compose.onNodeWithTag("group.activity.save").performScrollTo().performClick()
        compose.runOnIdle { assertEquals(JsonNull, submissions.last().route) }
    }
}
