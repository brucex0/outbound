package com.plainstride.outbound.feature.today

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.espresso.Espresso.pressBack
import com.plainstride.outbound.feature.progress.AddShoeSheet
import com.plainstride.outbound.feature.progress.ProgressUnitSystem
import com.plainstride.outbound.feature.progress.R as ProgressR
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File

class TodayActivityOptionsSheetTest {
    @get:Rule val ui = createComposeRule()
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private fun text(id: Int) = context.getString(id)
    private val indoor = mutableStateOf(false)
    private val pause = mutableStateOf(false)
    private val coach = mutableStateOf(false)
    private val dog = mutableStateOf(false)
    private val open = mutableStateOf(true)
    private val selectedShoe = mutableStateOf("a")
    private val shoes = mutableStateOf(listOf(TodayShoeOption("a", "Daily trainers"), TodayShoeOption("b", "Trail shoes")))
    private val sport = mutableStateOf(TodayActivityChoice.RUN)
    private var environmentChanges = 0
    private var addRequests = 0
    private val showAddShoe = mutableStateOf(false)
    private var groupRequests = 0

    private fun mount() {
        ui.setContent {
            MaterialTheme {
                if (open.value) TodayActivityOptionsSheet(
                    indoor.value, { indoor.value = it; environmentChanges++ },
                    true, pause.value, { pause.value = it },
                    sport.value == TodayActivityChoice.RUN || sport.value == TodayActivityChoice.PLANNED,
                    coach.value, { coach.value = it },
                    true, dog.value, { dog.value = it },
                    shoes.value, selectedShoe.value, { selectedShoe.value = it.id },
                    { addRequests++; showAddShoe.value = true }, { groupRequests++ }, { open.value = false },
                )
                // Matches PlainstrideApp's external Add Shoe presenter ordering.
                if (showAddShoe.value) AddShoeSheet(
                    ProgressUnitSystem.METRIC,
                    { showAddShoe.value = false },
                    { shoes.value = shoes.value + TodayShoeOption("c", "New trainers"); selectedShoe.value = "c"; showAddShoe.value = false },
                )
            }
        }
    }

    @Test fun everySportAppliesEnvironmentImmediatelyAndDoneRetainsSettings() {
        mount()
        TodayActivityChoice.entries.forEach { choice ->
            ui.runOnIdle { sport.value = choice; indoor.value = false }
            ui.onNodeWithText(text(R.string.today_outdoor)).assertIsSelected()
            ui.onNodeWithText(text(R.string.today_indoor)).performClick().assertIsSelected()
            val prior = environmentChanges
            ui.onNodeWithText(text(R.string.today_indoor)).performClick()
            ui.runOnIdle { assertTrue(indoor.value); assertEquals(prior, environmentChanges) }
            ui.onNodeWithText(text(R.string.today_outdoor)).performClick().assertIsSelected()
        }
        ui.runOnIdle { sport.value = TodayActivityChoice.RUN }
        ui.onNodeWithText(text(R.string.today_stop_at_goal)).performClick().assertIsOn()
        ui.onNodeWithText(text(R.string.today_ai_coach)).performClick().assertIsOn()
        ui.onNodeWithText(text(R.string.today_companion_dog_title)).performClick().assertIsOn()
        screenshot("normal-root")
        ui.onNodeWithText(text(R.string.today_done)).performClick()
        ui.onNodeWithText(text(R.string.today_activity_options)).assertDoesNotExist()
        ui.runOnIdle { assertTrue(pause.value && coach.value && dog.value); open.value = true }
        ui.onNodeWithText(text(R.string.today_stop_at_goal)).assertIsOn()
        ui.onNodeWithText(text(R.string.today_ai_coach)).assertIsOn()
    }

    @Test fun shoesUseLiveSelectionAndBackReturnsBeforeGroupDestinationClosesSheet() {
        mount()
        ui.onNodeWithText(context.getString(R.string.today_shoes_selected, "Daily trainers")).performClick()
        ui.onNodeWithText("Trail shoes").performClick().assertIsSelected()
        screenshot("shoes-selected")
        ui.onNodeWithText(text(R.string.today_shoes_new)).performClick()
        ui.onNodeWithText(context.getString(ProgressR.string.progress_add_gear)).assertIsDisplayed()
        screenshot("add-shoe-host")
        ui.onNodeWithText(context.getString(ProgressR.string.progress_cancel)).performClick()
        ui.runOnIdle { assertEquals(1, addRequests); shoes.value = shoes.value + TodayShoeOption("c", "New trainers"); selectedShoe.value = "c" }
        ui.onNodeWithText("New trainers").assertIsSelected()
        pressBack()
        ui.waitUntil(5_000) { ui.onNodeWithText(context.getString(R.string.today_shoes_selected, "New trainers")).isDisplayed() }
        screenshot("shoes-returned-root")
        ui.onNodeWithText(text(R.string.today_join_group_run)).performClick()
        ui.runOnIdle { assertEquals(1, groupRequests); assertFalse(open.value); open.value = true }
        ui.waitUntil(5_000) { ui.onNodeWithText(text(R.string.today_done)).isDisplayed() }
        pressBack()
        ui.waitUntil(5_000) { !open.value }
    }

    @Test fun emptyShoesCanOpenAndCancelTheExistingAddShoeSheet() {
        shoes.value = emptyList()
        mount()
        ui.onNodeWithText(text(R.string.today_shoes)).performClick()
        ui.onNodeWithText(text(R.string.today_shoes_new)).performClick()
        ui.onNodeWithText(context.getString(ProgressR.string.progress_add_gear)).assertIsDisplayed()
        ui.onNodeWithText(context.getString(ProgressR.string.progress_cancel)).performClick()
        ui.onNodeWithText(text(R.string.today_shoes_new)).assertIsDisplayed().performClick()
        ui.onNodeWithText(context.getString(ProgressR.string.progress_gear_search)).performTextInput("New trainers")
        ui.onNodeWithText(context.getString(ProgressR.string.progress_add)).performClick()
        ui.onNodeWithText("New trainers").assertIsSelected()
        ui.onNodeWithText(text(R.string.today_done)).assertIsDisplayed().performClick()
    }

    @Test fun constrainedLayoutKeepsDoneVisibleWhileBodyScrolls() {
        mount()
        ui.onNodeWithText(text(R.string.today_done)).assertIsDisplayed()
        screenshot("constrained-root")
        ui.onNodeWithText(text(R.string.today_join_group_run)).performScrollTo().assertIsDisplayed()
        ui.onNodeWithText(text(R.string.today_done)).assertIsDisplayed()
        screenshot("constrained-scrolled")
        ui.onNodeWithText(text(R.string.today_done)).assertIsDisplayed().performClick()
        ui.runOnIdle { assertFalse(open.value) }
    }

    @Test fun outsideTapAndNativeSwipeCloseEntireSheetFromRootAndShoes() {
        mount()
        ui.onNodeWithText(text(R.string.today_indoor)).performClick()
        for (fromShoes in listOf(false, true)) {
            for (swipe in listOf(false, true)) {
                if (fromShoes) ui.onNodeWithText(context.getString(R.string.today_shoes_selected, "Daily trainers")).performClick()
                val title = if (fromShoes) R.string.today_shoes else R.string.today_activity_options
                ui.onNodeWithText(text(title)).assertIsDisplayed()
                screenshot("dismiss-${if (fromShoes) "shoes" else "root"}-${if (swipe) "swipe" else "outside"}")
                val bounds = ui.onNodeWithText(text(title)).fetchSemanticsNode().boundsInWindow
                val command = if (swipe) {
                    "input swipe ${bounds.center.x.toInt()} ${bounds.center.y.toInt()} ${bounds.center.x.toInt()} ${context.resources.displayMetrics.heightPixels - 50} 400"
                } else "input tap 20 200"
                InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command).use { android.os.ParcelFileDescriptor.AutoCloseInputStream(it).readBytes() }
                ui.waitUntil(5_000) { !open.value }
                ui.onNodeWithText(text(R.string.today_done)).assertDoesNotExist()
                ui.runOnIdle { assertTrue(indoor.value); open.value = true }
                ui.waitUntil(5_000) { ui.onNodeWithText(text(R.string.today_done)).isDisplayed() }
                ui.onNodeWithText(text(R.string.today_indoor)).assertIsSelected()
            }
        }
    }

    private fun screenshot(name: String) {
        ui.waitForIdle()
        ui.mainClock.advanceTimeBy(1_000)
        ui.waitForIdle()
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
        InstrumentationRegistry.getInstrumentation().uiAutomation.waitForIdle(200, 2_000)
        val bitmap = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot()
        File(context.getExternalFilesDir(null), "$name.png").outputStream().use { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
        bitmap.recycle()
        val source = File(context.getExternalFilesDir(null), "$name.png").absolutePath
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("mkdir -p /sdcard/Download/ActivityOptionsQA").use { android.os.ParcelFileDescriptor.AutoCloseInputStream(it).readBytes() }
        InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("cp $source /sdcard/Download/ActivityOptionsQA/$name.png").use { android.os.ParcelFileDescriptor.AutoCloseInputStream(it).readBytes() }
    }
}
