package com.plainstride.outbound.feature.community

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.util.Log
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.planning.PlannerActivity
import com.plainstride.outbound.feature.community.planning.asPlannerCandidate
import java.util.UUID
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun RouteImportSheet(
    accountId: String,
    activity: PlannerActivity,
    units: MeasurementUnitSystem,
    entry: RouteFinderEntry,
    onClose: () -> Unit,
    onSaved: () -> Unit = {},
) {
    val viewModel: RouteImportViewModel = hiltViewModel(key = "route_import_${entry.name}")
    val id = rememberSaveable(accountId, activity, entry) { UUID.randomUUID().toString() }
    val observed by viewModel.state.collectAsStateWithLifecycle()
    val state = observed.takeIf { it.id == id } ?: RouteImportState()
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val currentLocation = stringResource(R.string.route_import_current_location)
    val fallbackName = stringResource(R.string.finder_imported_route)
    var text by rememberSaveable(id) { mutableStateOf("") }
    var pickerOpen by rememberSaveable(id) { mutableStateOf(false) }
    var copied by remember(id) { mutableStateOf(false) }
    var handledSave by rememberSaveable(id) { mutableStateOf(false) }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        pickerOpen = false
        viewModel.openFile(id, context.contentResolver, uri, fallbackName)
    }
    val close = {
        if (!state.saving) {
            viewModel.close(id)
            onClose()
        }
    }
    val back = { if (!viewModel.back(id)) close() }
    val preview = {
        focus.clearFocus()
        viewModel.openLink(id, text, currentLocation)
    }
    LaunchedEffect(viewModel, id) { viewModel.open(id, accountId, activity, entry) }
    LaunchedEffect(viewModel, id) {
        viewModel.feedback.collect { Toast.makeText(context, it, Toast.LENGTH_SHORT).show() }
    }
    LaunchedEffect(copied) {
        if (copied) { delay(2_000); copied = false }
    }
    LaunchedEffect(state.saved) {
        if (state.saved && !handledSave) {
            handledSave = true
            onSaved()
            Toast.makeText(context, R.string.finder_route_saved, Toast.LENGTH_SHORT).show()
            if (state.link == null) close()
        }
    }
    ModalBottomSheet(
        onDismissRequest = close,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        sheetGesturesEnabled = !state.saving,
        properties = ModalBottomSheetProperties(shouldDismissOnBackPress = false),
    ) {
        BackHandler(onBack = back)
        Column(
            Modifier.testTag("route.import.sheet").fillMaxWidth()
                .verticalScroll(key(state.inPreview) { rememberScrollState() })
                .padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    stringResource(if (state.inPreview) R.string.route_import_preview_title else R.string.finder_import),
                    Modifier.weight(1f).semantics { heading() },
                    style = MaterialTheme.typography.titleLarge,
                )
                TextButton(
                    onClick = back, enabled = !state.saving,
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
                ) {
                    Text(stringResource(
                        if (state.saved) R.string.routes_close
                        else if (state.maps != null || state.reading == RouteImportWork.LINK) R.string.route_import_edit_link
                        else if (state.inPreview) R.string.planner_back
                        else R.string.planner_cancel,
                    ))
                }
            }
            when {
                state.inPreview -> RouteImportPreview(state, units, viewModel, id)
                else -> {
                    val enabled = state.id == id && !pickerOpen
                    Text(stringResource(R.string.route_import_instructions), style = MaterialTheme.typography.bodyMedium)
                    OutlinedTextField(
                        value = text,
                        onValueChange = { text = it.take(32_768); viewModel.clearLinkError(id) },
                        modifier = Modifier.fillMaxWidth().testTag("route.import.link"),
                        enabled = enabled,
                        singleLine = true,
                        label = { Text(stringResource(R.string.route_import_maps_link)) },
                        isError = state.linkError != null,
                        supportingText = state.linkError?.let { problem ->
                            { Text(stringResource(problem.message()), Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
                        },
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
                        keyboardActions = KeyboardActions(onGo = { if (text.isNotBlank()) preview() }),
                    )
                    Button(onClick = preview, enabled = enabled && text.isNotBlank()) {
                        Text(stringResource(R.string.route_import_preview_action))
                    }
                    Spacer(Modifier.height(4.dp))
                    OutlinedButton(
                        onClick = {
                            focus.clearFocus()
                            viewModel.filePickerOpened(id)
                            pickerOpen = true
                            try {
                                filePicker.launch(routeDocumentTypes)
                            } catch (error: ActivityNotFoundException) {
                                Log.w("PlainstrideRoutes", "route_file_picker failed type=${error.javaClass.simpleName}")
                                pickerOpen = false
                                viewModel.filePickerFailed(id)
                            }
                        },
                        enabled = enabled,
                        modifier = Modifier.testTag("route.import.file"),
                    ) {
                        Icon(Icons.Outlined.FolderOpen, null)
                        Spacer(Modifier.width(8.dp))
                        Text(stringResource(R.string.route_import_choose_file))
                    }
                    val prompt = stringResource(R.string.route_import_ai_prompt)
                    val promptLabel = stringResource(R.string.route_import_copy_prompt)
                    OutlinedButton(
                        onClick = {
                            focus.clearFocus()
                            context.getSystemService(ClipboardManager::class.java)
                                .setPrimaryClip(ClipData.newPlainText(promptLabel, prompt))
                            copied = true
                            viewModel.promptCopied(id)
                        },
                        enabled = enabled,
                        modifier = Modifier.testTag("route.import.ai_prompt").semantics { liveRegion = LiveRegionMode.Polite },
                    ) {
                        Icon(Icons.Outlined.ContentCopy, null)
                        Spacer(Modifier.width(8.dp))
                        Text(if (copied) stringResource(R.string.route_import_prompt_copied) else promptLabel)
                    }
                    Text(
                        stringResource(R.string.route_import_ai_prompt_help),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun RouteImportPreview(
    state: RouteImportState,
    units: MeasurementUnitSystem,
    viewModel: RouteImportViewModel,
    id: String,
) {
    val context = LocalContext.current
    val route = state.route
    val maps = state.maps
    state.reading?.let {
        Text(
            stringResource(when (it) {
                RouteImportWork.FILE -> R.string.route_import_loading_file
                RouteImportWork.LINK -> R.string.route_import_loading_link
                RouteImportWork.DIRECTIONS -> R.string.route_import_rebuilding
            }),
            Modifier.semantics { liveRegion = LiveRegionMode.Polite },
        )
        LinearProgressIndicator(Modifier.fillMaxWidth())
    }
    if (route != null) {
        FindPreviewMap(route.asPlannerCandidate()?.points.orEmpty())
        if (maps == null) Text(route.name, style = MaterialTheme.typography.titleLarge)
        Text(findRouteMetadata(route.findSummary(), units))
        Text(stringResource(R.string.route_library_imported_device_private), style = MaterialTheme.typography.bodyMedium)
    }
    if (maps != null) {
        if (route != null) {
            Text(stringResource(R.string.route_import_rebuilt), style = MaterialTheme.typography.bodyMedium)
            route.owner.displayName.takeIf(String::isNotBlank)?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
            if (maps.mode == MapsTravelMode.DRIVING) Text(stringResource(R.string.route_import_driving))
            OutlinedTextField(
                maps.name,
                { viewModel.rename(id, it) },
                Modifier.fillMaxWidth(),
                enabled = !state.saving && !state.saved,
                label = { Text(stringResource(R.string.route_import_name)) },
                singleLine = true,
            )
        }
        state.linkError?.let { problem ->
            Text(
                stringResource(problem.message()),
                Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                color = MaterialTheme.colorScheme.error,
            )
            if (problem in setOf(MapsLinkProblem.NO_ROUTE, MapsLinkProblem.UNAVAILABLE, MapsLinkProblem.RATE_LIMITED)) {
                OutlinedButton(onClick = { viewModel.retry(id) }) { Text(stringResource(R.string.planner_retry)) }
            }
        }
    }
    if (route != null) {
        val named = state.routeForSave()
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (!state.saved) Button(onClick = { viewModel.save(id) }, enabled = named != null && !state.saving) {
                Text(stringResource(R.string.finder_save))
            }
            OutlinedButton(
                onClick = {
                    runCatching { shareRoute(context, named ?: route) }.onFailure { error ->
                        Log.w("PlainstrideRoutes", "route_import_export failed type=${error.javaClass.simpleName}")
                        Toast.makeText(context, R.string.route_action_failed, Toast.LENGTH_SHORT).show()
                    }
                },
                enabled = !state.saving,
            ) { Text(stringResource(R.string.routes_export)) }
        }
    }
    if (maps != null && !state.saved) {
        Text(stringResource(R.string.route_import_stops), Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium)
        maps.stops.forEachIndexed { index, stop ->
            MapsImportStopRow(
                index, stop, maps.stops.size, state.reading == null && !state.saving,
                onEdit = { viewModel.editStop(id, index, it) },
                onMove = { viewModel.moveStop(id, index, it) },
                onRemove = { viewModel.removeStop(id, index) },
            )
        }
    }
}

@Composable
private fun MapsImportStopRow(
    index: Int,
    stop: MapsImportStop,
    count: Int,
    enabled: Boolean,
    onEdit: (String) -> Unit,
    onMove: (Int) -> Unit,
    onRemove: () -> Unit,
) {
    var menu by remember { mutableStateOf(false) }
    var edit by remember(stop.input.name) { mutableStateOf<String?>(null) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.route_import_numbered_stop, index + 1), style = MaterialTheme.typography.labelMedium)
            Text(stop.input.name, style = MaterialTheme.typography.bodyMedium)
            stop.issue?.let { issue ->
                Text(stringResource(if (issue == MapsLinkProblem.START) R.string.route_import_start_missing else R.string.route_import_stop_missing),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
        }
        Box {
            IconButton(onClick = { menu = true }, enabled = enabled) {
                Icon(Icons.Outlined.MoreVert, stringResource(R.string.route_import_stop_options, index + 1))
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text(stringResource(R.string.route_import_edit_stop)) }, onClick = {
                    menu = false
                    edit = if (stop.currentLocation) "" else stop.input.name
                })
                if (index > 0) DropdownMenuItem(text = { Text(stringResource(R.string.route_import_move_up)) }, onClick = {
                    menu = false; onMove(-1)
                })
                if (index < count - 1) DropdownMenuItem(text = { Text(stringResource(R.string.route_import_move_down)) }, onClick = {
                    menu = false; onMove(1)
                })
                if (count > 2) DropdownMenuItem(text = { Text(stringResource(R.string.route_import_remove_stop)) }, onClick = {
                    menu = false; onRemove()
                })
            }
        }
    }
    edit?.let { value ->
        AlertDialog(
            onDismissRequest = { edit = null },
            title = { Text(stringResource(R.string.route_import_edit_stop)) },
            text = {
                OutlinedTextField(
                    value, { edit = it.take(280) }, Modifier.fillMaxWidth(),
                    label = { Text(stringResource(R.string.route_import_stop_input)) },
                    singleLine = true,
                )
            },
            confirmButton = {
                TextButton(onClick = { edit = null; onEdit(value) }, enabled = value.isNotBlank()) {
                    Text(stringResource(R.string.planner_done))
                }
            },
            dismissButton = { TextButton(onClick = { edit = null }) { Text(stringResource(R.string.planner_cancel)) } },
        )
    }
}

private fun MapsLinkProblem.message(): Int = when (this) {
    MapsLinkProblem.INVALID -> R.string.route_import_bad_link
    MapsLinkProblem.REDIRECT -> R.string.route_import_redirect_failed
    MapsLinkProblem.TRANSIT -> R.string.route_import_transit
    MapsLinkProblem.MODE -> R.string.route_import_unsupported_mode
    MapsLinkProblem.TOO_MANY_STOPS -> R.string.route_import_too_many_stops
    MapsLinkProblem.PLACE, MapsLinkProblem.START -> R.string.route_import_fix_stops
    MapsLinkProblem.NO_ROUTE -> R.string.route_import_no_route
    MapsLinkProblem.UNAVAILABLE -> R.string.route_import_unavailable
    MapsLinkProblem.RATE_LIMITED -> R.string.route_import_rate_limited
}
