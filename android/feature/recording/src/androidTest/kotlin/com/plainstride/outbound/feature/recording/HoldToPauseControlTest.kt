package com.plainstride.outbound.feature.recording

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class HoldToPauseControlTest {
    @get:Rule val ui=createComposeRule()

    @Test fun tapDoesNotPauseHoldDoesAndAccessibilityRemainsDirect() {
        var pauses=0
        ui.setContent { MaterialTheme { HoldToPauseControl({pauses++},compact=true) } }
        val control=ui.onNodeWithContentDescription("Hold to pause")
        control.performTouchInput { click() }
        ui.runOnIdle { assertEquals(0,pauses) }
        control.performTouchInput { longClick(durationMillis=1100) }
        ui.runOnIdle { assertEquals(1,pauses) }
        control.performSemanticsAction(SemanticsActions.OnClick) { it() }
        ui.runOnIdle { assertEquals(2,pauses) }
    }

    @Test fun movingOutsideHoldToleranceCancelsPause() {
        var pauses=0
        ui.setContent { MaterialTheme { HoldToPauseControl({pauses++},compact=false) } }
        ui.onNodeWithContentDescription("Hold to pause").performTouchInput {
            down(center)
            moveTo(center+Offset(100f,0f),delayMillis=100)
            advanceEventTime(1100)
            up()
        }
        ui.runOnIdle { assertEquals(0,pauses) }
    }
}
