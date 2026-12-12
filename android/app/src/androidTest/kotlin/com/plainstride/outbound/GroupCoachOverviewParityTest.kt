package com.plainstride.outbound

import android.graphics.Bitmap
import com.plainstride.outbound.core.designsystem.PlainstrideTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.test.platform.app.InstrumentationRegistry
import com.plainstride.outbound.feature.safety.GroupCoachContent
import com.plainstride.outbound.feature.safety.GroupCoachParticipant
import com.plainstride.outbound.feature.safety.GroupCoachSnapshot
import com.plainstride.outbound.feature.safety.GroupRunPoint
import com.plainstride.outbound.feature.safety.GroupRunProgress
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.time.Instant

/** Local synthetic Coach renderer only: no sign-in, recording, map join, or production mutation. */
class GroupCoachOverviewParityTest {
    @get:Rule val ui = createComposeRule()
    private val now = Instant.parse("2026-12-11T12:00:00Z")
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext

    @Test fun collapsedChoicesExpandMinimizeRestoreAndKeepHostExit() {
        var closed = false
        show(onClose = { closed = true })
        ui.onNodeWithText("Voice to group").assertIsDisplayed()
        ui.onNodeWithText("Alice Runner").assertIsDisplayed()
        screenshot("01-collapsed-light")
        // The collapsed roster is horizontally scrollable beyond the first runners.
        ui.onNodeWithTag("coach.participants.collapsed").performScrollToNode(hasText("Runner 7"))
        ui.onNodeWithText("Runner 7").assertIsDisplayed()
        screenshot("02-collapsed-roster-scrolled")
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_expand)).performClick()
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_collapse)).assertIsDisplayed()
        screenshot("03-expanded-light")
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_minimize)).performClick()
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_restore)).assertIsDisplayed()
        screenshot("04-minimized-light")
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_restore)).performClick()
        ui.onNodeWithText("Voice to group").assertIsDisplayed()
        screenshot("05-restored-light")
        ui.onNodeWithTag("coach.participants.collapsed").assertIsDisplayed()
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_back_to_workout)).performClick()
        ui.runOnIdle { assertTrue(closed) }
    }

    @Test fun largeTextDarkExpandedRosterRetainsControlsAndLocationOffVoice() {
        show(dark = true, fontScale = 2f)
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_collapse)).assertIsDisplayed()
        ui.onNodeWithText("Voice to group").assertIsDisplayed()
        ui.onNodeWithText("Alice Runner").assertIsDisplayed()
        screenshot("06-expanded-dark-large-text")
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_minimize)).performClick()
        ui.onNodeWithContentDescription(context.getString(com.plainstride.outbound.feature.safety.R.string.coach_restore)).assertIsDisplayed()
        screenshot("07-minimized-dark-large-text")
    }

    private fun show(dark: Boolean = false, fontScale: Float = 1f, onClose: () -> Unit = {}) {
        val participants = (1..7).map { index ->
            GroupCoachParticipant("p$index", "runner$index", if (index == 1) "Alice Runner" else "Runner $index",
                locationState = if (index == 2) "off" else "sharing", voiceState = "available",
                lastLocationAt = now.minusSeconds(index * 4L).toString(),
                lastLocation = if (index == 2) null else GroupRunPoint(47.6 + index / 1000.0, -122.3, accuracyM = 8.0),
                lastActivitySnapshot = if (index == 2) null else GroupRunProgress(600, 1200.0))
        }
        val snapshot = GroupCoachSnapshot("fixture-event", "Saturday group run", status = "scheduled", serverTime = now.toString(), accessExpiresAt = now.plusSeconds(3600).toString(), participants = participants)
        ui.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale)) {
                PlainstrideTheme(darkTheme=dark) {
                    GroupCoachContent(snapshot, loading = false, terminal = false, failed = false, now = now,
                        onClose = onClose, backToWorkout = true,
                        voiceActions = { OutlinedButton({}) { Text("Voice to group") } })
                }
            }
        }
        ui.waitForIdle()
    }

    private fun screenshot(name: String) {
        ui.waitForIdle()
        instrumentation.uiAutomation.waitForIdle(500, 3000)
        val directory = File(context.getExternalFilesDir(null), "group-coach-parity").apply { mkdirs() }
        val bitmap = requireNotNull(instrumentation.uiAutomation.takeScreenshot())
        File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
        bitmap.recycle()
    }
}
