package com.plainstride.outbound.feature.safety

import com.plainstride.outbound.core.designsystem.ConnectionsTopAppBar
import com.plainstride.outbound.core.designsystem.ConnectionsCenterAlignedTopAppBar

import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.plainstride.outbound.core.designsystem.MapCoordinate
import com.plainstride.outbound.core.designsystem.MapRouteMarker
import com.plainstride.outbound.core.designsystem.PlainstrideRouteMap
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.time.Instant

/** A full-screen destination or overlay. Does not own the recorder or location-sharing consent. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GroupCoachScreen(
    eventId: String,
    accountId: String?,
    onClose: () -> Unit,
    onBackToWorkout: (() -> Unit)? = null,
    entrySource: String = "event",
    model: GroupCoachViewModel = hiltViewModel(key = "groupCoach:$eventId"),
    voiceModel: LiveVoiceViewModel = hiltViewModel(key = "groupCoachVoice:$eventId"),
    manageVoiceLifecycle: Boolean = true,
    voiceEnabled: Boolean = true,
) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val context = LocalContext.current
    LaunchedEffect(eventId, accountId, lifecycle) {
        model.bind(eventId, accountId)
        model.track("group_coach_view", "opened", entrySource)
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (isActive) { model.refresh(); delay(5_000) }
        }
    }
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(eventId, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (isActive) { model.expire(); now = model.serverNow(); delay(1_000) }
        }
    }
    LaunchedEffect(model.feedback) {
        if (model.feedback) { Toast.makeText(context, R.string.coach_refresh_failed, Toast.LENGTH_SHORT).show(); model.feedback = false }
    }
    if (manageVoiceLifecycle) LiveVoiceAccess(
        if (model.terminal || accountId == null) emptyList() else listOf(VoiceContext("group", eventId)),
        accountId, voiceEnabled, voiceModel, renderContent = false, coachMode = true,
    )
    val snapshot = model.snapshotFor(eventId, accountId)
    GroupCoachContent(
        snapshot = snapshot, loading = model.loading, terminal = model.terminal, failed = model.failed,
        now = now, voiceBusy = voiceModel.busy, expandForVoice = voiceModel.busy || voiceModel.outgoing != null,
        onClose = onBackToWorkout ?: onClose, backToWorkout = onBackToWorkout != null,
        onRetry = { model.refresh(true) }, onPresentation = { model.track("group_coach_overview", it) },
        onChoose = { person ->
            voiceModel.closeParticipant()
            voiceModel.rooms["group"]?.participants?.firstOrNull { it.id == person.userId }?.let(voiceModel::selectParticipant)
        },
        voiceActions = { GroupVoiceActions(voiceModel, voiceEnabled, showRoster = false) },
        voiceContent = {
            if (voiceModel.rooms["group"] == null) Text(stringResource(if (voiceModel.groupWaitingForRunner) R.string.coach_voice_waiting else R.string.voice_unavailable), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            LiveVoiceControls(voiceModel, voiceEnabled, useParticipantCards = true, participantLocation = { person ->
                snapshot?.participants?.firstOrNull { it.userId == person.id }?.let { CoachParticipantDetails(it, now) }
            })
        },
    )
}

/** Pure renderer used by isolated, synthetic screenshot checks. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GroupCoachContent(
    snapshot: GroupCoachSnapshot?, loading: Boolean, terminal: Boolean, failed: Boolean, now: Instant,
    voiceBusy: Boolean = false, expandForVoice: Boolean = false, onClose: () -> Unit, backToWorkout: Boolean = false,
    onRetry: suspend () -> Unit = {}, onPresentation: (String) -> Unit = {},
    onChoose: (GroupCoachParticipant) -> Unit = {}, voiceActions: @Composable () -> Unit = {}, voiceContent: @Composable () -> Unit = {},
) {
    val scope = rememberCoroutineScope()
    val accessibilityText = LocalDensity.current.fontScale >= 1.5f
    val sheetState = rememberStandardBottomSheetState(
        initialValue = if (accessibilityText) SheetValue.Expanded else SheetValue.PartiallyExpanded,
        skipHiddenState = false,
    )
    val scaffoldState = rememberBottomSheetScaffoldState(sheetState)
    val minimized = sheetState.targetValue == SheetValue.Hidden
    LaunchedEffect(expandForVoice) { if (expandForVoice) sheetState.expand() }
    var selected by remember(snapshot?.activityEventId) { mutableStateOf<String?>(null) }
    var fitRequest by remember { mutableIntStateOf(0) }
    var didFit by remember(snapshot?.activityEventId) { mutableStateOf(false) }
    val people = snapshot?.participants.orEmpty()
    val points = people.mapNotNull { it.visibleLocation?.let { point -> MapCoordinate(point.latitude, point.longitude) } }
    LaunchedEffect(people.map { it.userId }) { if (people.none { it.userId == selected }) selected = null }
    LaunchedEffect(points.isNotEmpty()) { if (!didFit && points.isNotEmpty()) { didFit = true; fitRequest++ } }
    val fittedPoints = remember(fitRequest) { points }
    val expanded = sheetState.targetValue == SheetValue.Expanded
    val overviewScroll = rememberLazyListState()
    val participantScroll = rememberLazyListState()
    LaunchedEffect(expanded) { overviewScroll.scrollToItem(0) }
    val peek = if (accessibilityText) 236.dp else 184.dp
    val selectedPoint = people.firstOrNull { it.userId == selected }?.visibleLocation
    val select: (GroupCoachParticipant) -> Unit = { person ->
        if (!voiceBusy) { selected = person.userId; onChoose(person); scope.launch { sheetState.expand() } }
    }
    Scaffold(topBar = {
        ConnectionsTopAppBar(title = { Column { Text(stringResource(R.string.coach_title), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis); snapshot?.title?.let { Text(it, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) } } }, navigationIcon = {
            IconButton(onClose) { Icon(if (backToWorkout) Icons.AutoMirrored.Outlined.ArrowBack else Icons.Outlined.Close, stringResource(if (backToWorkout) R.string.coach_back_to_workout else R.string.coach_close)) }
        })
    }) { insets ->
        Box(Modifier.fillMaxSize().padding(insets)) {
            BottomSheetScaffold(
                scaffoldState = scaffoldState, modifier = Modifier.fillMaxSize(),
                sheetPeekHeight = peek, sheetDragHandle = null,
                sheetSwipeEnabled = !minimized && !voiceBusy,
                sheetContent = {
                    Column(Modifier.fillMaxWidth().fillMaxHeight(.84f)) {
                        Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(stringResource(R.string.coach_overview), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                            IconButton({ selected = null; fitRequest++ }, enabled = points.isNotEmpty() && !voiceBusy) {
                                Icon(Icons.Outlined.FitScreen, stringResource(R.string.coach_fit_group))
                            }
                            IconButton({ scope.launch { sheetState.hide(); onPresentation("minimized") } }, enabled = !voiceBusy) {
                                Icon(Icons.Outlined.Minimize, stringResource(R.string.coach_minimize))
                            }
                            IconButton({ scope.launch {
                                if (expanded) { sheetState.partialExpand(); onPresentation("collapsed") }
                                else { sheetState.expand(); onPresentation("expanded") }
                            } }, enabled = !voiceBusy) { Icon(if (expanded) Icons.Outlined.ExpandMore else Icons.Outlined.ExpandLess, stringResource(if (expanded) R.string.coach_collapse else R.string.coach_expand)) }
                        }
                        if (!terminal) Box(Modifier.padding(horizontal = 16.dp)) { voiceActions() }
                        LazyColumn(Modifier.weight(1f), state = overviewScroll, contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            if (!expanded && people.isNotEmpty()) item {
                                LazyRow(Modifier.testTag("coach.participants.collapsed"), state = participantScroll, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    items(people, key = { it.userId }) { person ->
                                        FilterChip(selected = selected == person.userId, onClick = { select(person) }, enabled = !voiceBusy,
                                            label = { Column(Modifier.padding(vertical = 4.dp)) {
                                                Text(person.displayName, style = MaterialTheme.typography.labelLarge)
                                                CoachParticipantLocationStatus(person, now)
                                            } })
                                    }
                                }
                            }
                            item {
                                if (loading && snapshot == null) LinearProgressIndicator(Modifier.fillMaxWidth())
                                if (terminal) Text(stringResource(R.string.coach_unavailable), style = MaterialTheme.typography.bodyMedium)
                                else if (snapshot == null && failed) TextButton({ scope.launch { onRetry() } }) { Text(stringResource(R.string.coach_retry)) }
                                else if (snapshot != null && points.isEmpty()) Text(stringResource(R.string.coach_waiting), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            if (!terminal) item { voiceContent() }
                            if (expanded) items(people, key = { it.userId }) { person ->
                                Surface(shape = MaterialTheme.shapes.medium, color = if (selected == person.userId) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surfaceContainer) {
                                    Column(Modifier.fillMaxWidth().clickable(enabled = !voiceBusy) { select(person) }.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Text(person.displayName, style = MaterialTheme.typography.titleSmall)
                                        CoachParticipantDetails(person, now)
                                    }
                                }
                            }
                        }
                    }
                },
            ) {
                PlainstrideRouteMap(
                    points = emptyList(), modifier = Modifier.fillMaxSize(), showEndpointMarkers = false,
                    markers = people.mapNotNull { person -> person.visibleLocation?.let { point ->
                        MapRouteMarker(person.userId, MapCoordinate(point.latitude, point.longitude), person.displayName,
                            selected = selected == person.userId, participantInitials = person.displayName.take(2),
                            alpha = if ((person.locationAge(now) ?: Long.MAX_VALUE) > 15) .55f else 1f)
                    } },
                    onMarkerClick = { id -> people.firstOrNull { it.userId == id }?.let(select) },
                    bottomContentPadding = if (minimized) 64.dp else peek, fitBoundsPoints = fittedPoints,
                    fitRouteOnChange = false, fitBoundsRequest = fitRequest,
                    followCoordinate = selectedPoint?.let { MapCoordinate(it.latitude, it.longitude) },
                    followZoom = 16f, followAnimationDurationMs = 500,
                )
            }
            // Keep the native sheet's collapsed anchor stable while the map stays mounted.
            if (minimized) Surface(
                modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
                color = MaterialTheme.colorScheme.surfaceContainerLow,
            ) {
                Row(Modifier.fillMaxWidth().heightIn(min = 64.dp).clickable {
                    scope.launch { sheetState.partialExpand(); onPresentation("collapsed") }
                }.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.coach_overview), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                    Icon(Icons.Outlined.ExpandLess, stringResource(R.string.coach_restore))
                }
            }
        }
    }
}

@Composable
private fun CoachParticipantLocationStatus(person: GroupCoachParticipant, now: Instant) {
    val age = person.locationAge(now)
    val time = age?.let { if (it >= 3600) "%d:%02d:%02d".format(it / 3600, it % 3600 / 60, it % 60) else "%d:%02d".format(it / 60, it % 60) }
    val status = when {
        person.locationState == "finished" -> stringResource(R.string.coach_finished)
        person.locationState != "sharing" -> stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_not_sharing)
        person.visibleLocation == null || time == null -> stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_waiting)
        age > 15 -> stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_stale, time)
        else -> stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_recent, time)
    }
    Text(status, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun CoachParticipantDetails(person: GroupCoachParticipant, now: Instant) {
    CoachParticipantLocationStatus(person, now)
    person.visibleLocation?.accuracyM?.takeIf { it.isFinite() && it >= 0 }?.let {
        Text(stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_accuracy, it.toInt()), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    if (person.locationState == "sharing") person.lastActivitySnapshot?.let {
        Text(stringResource(R.string.coach_progress, it.distanceM / 1000, it.elapsedSeconds / 60), style = MaterialTheme.typography.bodySmall)
    }
    Text(stringResource(if (person.voiceState == "available") R.string.coach_voice_available else R.string.voice_unavailable), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}
