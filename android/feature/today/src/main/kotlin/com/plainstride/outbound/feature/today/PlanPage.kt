package com.plainstride.outbound.feature.today

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.core.view.WindowCompat
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider

/** A navigation-sized plan surface with an independently scrolling body and reachable actions. */
@Composable
internal fun PlanPage(
    title: String,
    headerActions: @Composable () -> Unit = {},
    asDialog: Boolean = true,
    showsDismissButton: Boolean = true,
    doneLabel: String? = null,
    onDismiss: () -> Unit,
    onDone: () -> Unit = onDismiss,
    dismissEnabled: Boolean = true,
    contentSpacing: Dp = 20.dp,
    onBack: (() -> Unit)? = null,
    bottomActions: (@Composable () -> Unit)? = null,
    refreshingLabel: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val page: @Composable () -> Unit = {
        PlanPageContent(title, onDismiss, onDone, dismissEnabled, contentSpacing, onBack, bottomActions, showsDismissButton, doneLabel, refreshingLabel, headerActions, content)
    }
    if (!asDialog) { page(); return }
    Dialog(
        onDismissRequest = { if (dismissEnabled) (onBack ?: onDismiss).invoke() },
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        val view = LocalView.current
        val lightSurface = MaterialTheme.colorScheme.surfaceContainerLow.luminance() > 0.5f
        SideEffect {
            (view.parent as? DialogWindowProvider)?.window?.let { window ->
                WindowCompat.getInsetsController(window, view).apply {
                    isAppearanceLightStatusBars = lightSurface
                    isAppearanceLightNavigationBars = lightSurface
                }
            }
        }
        page()
    }
}

@Composable
private fun PlanPageContent(
    title: String, onDismiss: () -> Unit, onDone: () -> Unit, dismissEnabled: Boolean,
    contentSpacing: Dp, onBack: (() -> Unit)?, bottomActions: (@Composable () -> Unit)?,
    showsDismissButton: Boolean, doneLabel: String?, refreshingLabel: String?,
    headerActions: @Composable () -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
        val scrollState = rememberScrollState()
        val collapsedTitleThreshold = with(LocalDensity.current) { 72.dp.roundToPx() }
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surfaceContainerLow) {
            Column(Modifier.fillMaxSize().safeDrawingPadding()) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    onBack?.let { back ->
                        TextButton(onClick = back, modifier = Modifier.heightIn(min = 48.dp)) {
                            Text(stringResource(R.string.plan_workout_back))
                        }
                    }
                    if (scrollState.value > collapsedTitleThreshold) {
                        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    } else Spacer(Modifier.weight(1f))
                    headerActions()
                    if (showsDismissButton) TextButton(onClick = onDone, enabled = dismissEnabled, modifier = Modifier.heightIn(min = 48.dp)) {
                        Text(doneLabel ?: stringResource(R.string.today_done))
                    }
                }
                Box(Modifier.weight(1f).fillMaxWidth()) {
                    Column(
                        Modifier.fillMaxSize().verticalScroll(scrollState).padding(horizontal = 16.dp, vertical = 16.dp),
                        verticalArrangement = Arrangement.spacedBy(contentSpacing),
                    ) {
                        Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
                        content()
                    }
                    // Refresh feedback must not change the cached content's scroll geometry.
                    refreshingLabel?.let { label ->
                        LinearProgressIndicator(
                            Modifier.fillMaxWidth().align(Alignment.TopCenter)
                                .semantics { contentDescription = label },
                        )
                    }
                }
                bottomActions?.let { actions ->
                    Surface(color = MaterialTheme.colorScheme.surfaceContainer) { actions() }
                }
            }
        }
}
