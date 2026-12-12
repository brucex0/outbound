package com.plainstride.outbound.feature.today

import android.content.Context
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import com.plainstride.outbound.core.designsystem.LocalPlainstrideThemeColors
import kotlinx.coroutines.delay
import java.util.UUID

/** Only an actually mounted instruction spends one of the first three process launches. */
internal class TodaySportTipBudget(
    private val count: () -> Int,
    private val lastSession: () -> String?,
    private val save: (Int, String) -> Unit,
    private val session: String = processSession,
) {
    fun eligible() = count() < 3 && lastSession() != session
    fun recordDisplayed(): Boolean {
        if (!eligible()) return false
        save(count() + 1, session)
        return true
    }
    companion object { private val processSession = UUID.randomUUID().toString() }
}

internal class TodaySportTipState(
    private val budget: TodaySportTipBudget,
    private val exposure: () -> Unit,
    private val dismissal: (String) -> Unit,
) {
    var visible by mutableStateOf(false)
        private set
    private var openedThisVisit = false
    fun show() { if (!openedThisVisit && budget.eligible()) visible = true }
    fun withdraw() { visible = false }
    fun displayed() { if (visible && budget.recordDisplayed()) exposure() }
    fun dismiss(outcome: String = "dismissed") {
        if (visible) { visible = false; dismissal(outcome) }
    }
    fun openSelector() { openedThisVisit = true; dismiss("opened") }
}

@Composable
internal fun rememberTodaySportTipState(
    eligible: Boolean,
    onFeatureExposed: (String) -> Unit,
    onConfigurationChanged: (String, String) -> Unit,
): TodaySportTipState {
    val context = LocalContext.current
    val exposure by rememberUpdatedState(onFeatureExposed)
    val configuration by rememberUpdatedState(onConfigurationChanged)
    val state = remember(context) {
        val storage = context.getSharedPreferences("today_sport_selector_tip_v1", Context.MODE_PRIVATE)
        TodaySportTipState(TodaySportTipBudget(
            count = { storage.getInt("presentations", 0) },
            lastSession = { storage.getString("last_session", null) },
            save = { count, session -> storage.edit().putInt("presentations", count).putString("last_session", session).apply() },
        ), { exposure("today_sport_selector_tip") }, { configuration("today_sport_selector_tip", it) })
    }
    LaunchedEffect(eligible) {
        if (eligible) { delay(650); state.show() } else state.withdraw()
    }
    return state
}

/** Observe without consuming the gesture that activates another Today control. */
internal fun Modifier.observeSportTipTaps(state: TodaySportTipState) = pointerInput(state) {
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        if (waitForUpOrCancellation(pass = PointerEventPass.Final) != null) state.dismiss()
    }
}

@Composable
internal fun TodaySportSelectorTip(state: TodaySportTipState) {
    if (!state.visible) return
    val density = LocalDensity.current
    val windowWidth = LocalConfiguration.current.screenWidthDp.dp
    val width = minOf(if (density.fontScale > 1f) 320.dp else 248.dp, (windowWidth - 32.dp).coerceAtLeast(0.dp))
    val gap = with(density) { 8.dp.roundToPx() }
    val position = remember(gap) { object : PopupPositionProvider {
        override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize) =
            IntOffset(anchorBounds.center.x - popupContentSize.width / 2, anchorBounds.top - gap - popupContentSize.height)
    } }
    val colors = LocalPlainstrideThemeColors.current
    // A nonfocusable window leaves the native selector, map and all other Today actions available.
    Popup(popupPositionProvider = position, onDismissRequest = { state.dismiss() },
        properties = PopupProperties(focusable = false, dismissOnClickOutside = true, clippingEnabled = false)) {
        Column(Modifier.width(width).testTag("activity.sport.tip"), horizontalAlignment = Alignment.CenterHorizontally) {
            Surface(color = colors.action, contentColor = colors.actionForeground, shape = RoundedCornerShape(12.dp),
                modifier = Modifier.clickable(
                    onClickLabel = stringResource(R.string.today_sport_selector_tip_dismiss),
                    onClick = { state.dismiss() },
                )) {
                Text(stringResource(R.string.today_sport_selector_tip),
                    Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                    style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            }
            Canvas(Modifier.size(14.dp, 8.dp)) {
                drawPath(Path().apply { moveTo(0f, 0f); lineTo(size.width, 0f); lineTo(size.width / 2, size.height); close() }, colors.action)
            }
        }
        LaunchedEffect(Unit) { state.displayed() }
    }
}
