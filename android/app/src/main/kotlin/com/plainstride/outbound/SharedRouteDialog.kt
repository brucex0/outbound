package com.plainstride.outbound

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.LayoutBoundsHolder
import androidx.compose.ui.layout.layoutBounds
import androidx.compose.ui.layout.onVisibilityChanged
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.R as RouteR
import com.plainstride.outbound.feature.community.RouteFilePreview
import com.plainstride.outbound.feature.community.MapsLinkProblem

@Composable
internal fun SharedRouteDialog(
    preview: SharedRoutePreview,
    openingWorkout: Boolean,
    units: MeasurementUnitSystem,
    onShown: () -> Unit,
    onClose: () -> Unit,
    onSave: () -> Unit,
    onUse: () -> Unit,
    onStartChanged: (String) -> Unit,
    onChooseStart: () -> Unit,
    onRetry: () -> Unit,
    onPinTipShown: () -> Unit,
    onDismissPinTip: () -> Unit,
) {
    val busy = preview.saving || openingWorkout
    Dialog(onDismissRequest = { if (!busy) onClose() }, properties = DialogProperties(
        usePlatformDefaultWidth = false,
        decorFitsSystemWindows = false,
        dismissOnClickOutside = false,
    )) {
        val windowFocused = LocalWindowInfo.current.isWindowFocused
        LaunchedEffect(windowFocused) { if (windowFocused) onShown() }
        val viewport = remember { LayoutBoundsHolder() }
        var pinTipVisible by remember { mutableStateOf(false) }
        LaunchedEffect(windowFocused, pinTipVisible, preview.showPinTip) {
            if (windowFocused && pinTipVisible && preview.showPinTip) onPinTipShown()
        }
        Surface(Modifier.fillMaxSize().testTag("shared.route.preview")) {
            Column(Modifier.windowInsetsPadding(WindowInsets.safeDrawing).imePadding()) {
                Row(
                    Modifier.fillMaxWidth().padding(start = 8.dp, end = 16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    TextButton(
                        onClick = onClose,
                        enabled = !busy,
                        colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
                    ) {
                        Text(stringResource(RouteR.string.routes_close))
                    }
                    Text(stringResource(RouteR.string.finder_route_preview), style = MaterialTheme.typography.titleLarge)
                }
                Column(
                    Modifier.fillMaxWidth().layoutBounds(viewport).verticalScroll(rememberScrollState()).padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    when (val content = preview.content) {
                        SharedRouteContent.Loading -> LinearProgressIndicator(Modifier.fillMaxWidth())
                        is SharedRouteContent.Start -> {
                            val focus = LocalFocusManager.current
                            val submit = {
                                if (content.input.isNotBlank()) {
                                    focus.clearFocus()
                                    onChooseStart()
                                }
                            }
                            Text(content.destination, style = MaterialTheme.typography.titleLarge)
                            OutlinedTextField(
                                value = content.input,
                                onValueChange = onStartChanged,
                                modifier = Modifier.fillMaxWidth().testTag("shared.route.start"),
                                label = { Text(stringResource(RouteR.string.planner_start_point)) },
                                supportingText = {
                                    val help = when (content.issue) {
                                        MapsLinkProblem.START -> R.string.shared_route_start_unavailable
                                        MapsLinkProblem.INVALID, MapsLinkProblem.NO_ROUTE -> R.string.shared_route_start_unroutable
                                        else -> R.string.shared_route_start_hint
                                    }
                                    Text(stringResource(help))
                                },
                                singleLine = true,
                                isError = content.issue != null,
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go),
                                keyboardActions = KeyboardActions(onGo = { submit() }),
                            )
                            Button(onClick = submit, enabled = content.input.isNotBlank()) {
                                Text(stringResource(R.string.shared_route_preview_action))
                            }
                        }
                        is SharedRouteContent.Ready -> {
                            RouteFilePreview(content.route, units)
                            if (content.driving) {
                                Text(stringResource(R.string.shared_route_walking_notice), style = MaterialTheme.typography.bodyMedium)
                            }
                            if (preview.source.isMaps) {
                                Text(stringResource(RouteR.string.route_import_rebuilt), style = MaterialTheme.typography.bodyMedium)
                                content.route.plannerSnapshot?.attribution?.let {
                                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                            if (preview.saved && preview.source.isMaps) Text(stringResource(RouteR.string.finder_route_saved))
                            Button(onClick = if (preview.saved) onUse else onSave, enabled = !busy) {
                                Text(stringResource(if (preview.saved) RouteR.string.finder_use else RouteR.string.finder_save))
                            }
                            if (preview.showPinTip) {
                                Text(stringResource(R.string.shared_route_pin_title), style = MaterialTheme.typography.titleMedium)
                                Text(
                                    stringResource(R.string.shared_route_pin_message),
                                    modifier = Modifier.onVisibilityChanged(
                                        minDurationMs = 350,
                                        minFractionVisible = 1f,
                                        viewportBounds = viewport,
                                    ) { pinTipVisible = it },
                                    style = MaterialTheme.typography.bodyMedium,
                                )
                                TextButton(
                                    onClick = onDismissPinTip,
                                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
                                ) {
                                    Text(stringResource(R.string.shared_route_pin_dismiss))
                                }
                            }
                        }
                        is SharedRouteContent.Failed -> {
                            Text(stringResource(content.problem.messageResource()))
                            if (content.problem.retryable) {
                                OutlinedButton(
                                    onClick = onRetry,
                                    colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
                                ) { Text(stringResource(RouteR.string.planner_retry)) }
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun MapsLinkProblem.messageResource(): Int = when (this) {
    MapsLinkProblem.INVALID -> R.string.shared_route_invalid_link
    MapsLinkProblem.REDIRECT -> R.string.shared_route_redirect_failed
    MapsLinkProblem.TRANSIT -> R.string.shared_route_transit_unsupported
    MapsLinkProblem.MODE -> R.string.shared_route_mode_unsupported
    MapsLinkProblem.TOO_MANY_STOPS -> R.string.shared_route_too_many_stops
    MapsLinkProblem.PLACE -> R.string.shared_route_place_unresolved
    MapsLinkProblem.START -> R.string.shared_route_start_unavailable
    MapsLinkProblem.NO_ROUTE -> R.string.shared_route_no_route
    MapsLinkProblem.UNAVAILABLE -> R.string.shared_route_unavailable
    MapsLinkProblem.RATE_LIMITED -> RouteR.string.route_import_rate_limited
}
