package com.plainstride.outbound.feature.activity

import androidx.compose.foundation.layout.*
import androidx.compose.material3.Surface
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import com.plainstride.outbound.core.designsystem.PlainstrideTheme
import com.plainstride.outbound.core.model.activity.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class WearRecoveryReviewTest {
    @get:Rule val ui = createComposeRule()
    private val fixture = SavedActivity("synthetic-watch", "synthetic-account", type = ActivityType.running,
        title = "Synthetic Watch run", createdAt = "2026-12-11T12:00:00Z", startedAt = "2026-12-11T12:00:00Z",
        endedAt = "2026-12-11T12:10:00Z", durationSecs = 600, distanceM = 1_000.0, localUpdatedAt = "2026-12-11T12:10:00Z")
    @Test fun narrowReviewRequiresExplicitChoiceAndSupportsBothActions() {
        val actions = mutableListOf<Boolean>()
        ui.setContent { PlainstrideTheme(darkTheme = false) { Surface { Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) { Box(Modifier.width(320.dp).padding(8.dp)) {
            WatchRecoveryCard(fixture, MeasurementUnitSystem.metric, false) { actions.add(it) }
        } } } } }
        ui.onNodeWithText("Watch activity needs review").assertIsDisplayed()
        ui.runOnIdle { assertTrue(actions.isEmpty()) }
        capture("wear-review-narrow.png")
        ui.onNodeWithText("Skip").performClick()
        ui.onNodeWithText("Import Anyway").performClick()
        ui.runOnIdle { assertEquals(listOf(false, true), actions) }
    }
    @Test fun largeTextReviewKeepsBothActionsVisibleAndBusyDisablesThem() {
        ui.setContent { val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, 2f)) {
                PlainstrideTheme(darkTheme = false) { Surface { Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) { Box(Modifier.width(320.dp).padding(8.dp)) {
                    WatchRecoveryCard(fixture, MeasurementUnitSystem.metric, true) {}
                } } } }
            }
        }
        ui.onNodeWithText("Skip").assertIsDisplayed().assertIsNotEnabled()
        ui.onNodeWithText("Import Anyway").assertIsDisplayed().assertIsNotEnabled()
        capture("wear-review-large-text.png")
    }
    private fun capture(name: String) {
        ui.waitForIdle()
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val bitmap = instrumentation.uiAutomation.takeScreenshot()
        java.io.File(instrumentation.targetContext.getExternalFilesDir(null), name).outputStream().use {
            bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it)
        }
        bitmap.recycle()
    }
}
