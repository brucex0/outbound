package com.plainstride.outbound.feature.community.planning

import android.Manifest
import android.content.pm.PackageManager
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.designsystem.*
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.R
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject

@HiltViewModel class RoutePlannerViewModel @Inject constructor(private val services: AndroidPlannerServices) : ViewModel() {
    private var session: RoutePlannerSession? = null
    private var owner: String? = null
    fun session(accountId: String, activity: PlannerActivity, distanceM: Double?, initialAccepted: AcceptedPlannerRoute?): RoutePlannerSession {
        if (owner != accountId || session?.current != true) {
            session?.close(); owner = accountId
            session = RoutePlannerSession(accountId, activity, distanceM, services, viewModelScope, initialAccepted)
        }
        return requireNotNull(session)
    }
    override fun onCleared() { session?.close() }
}

/** Map-first contextual planner. Draft sheets never mutate the launch goal or saved routes. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable fun RoutePlannerScreen(
    accountId: String, initialActivity: PlannerActivity, initialDistanceM: Double?, unitSystem: MeasurementUnitSystem,
    onAccepted: (AcceptedPlannerRoute) -> Unit, onCancel: () -> Unit, initialAccepted: AcceptedPlannerRoute? = null,
    onSavedSelection: ((com.plainstride.outbound.feature.community.CommunityRoute?, Boolean) -> Unit)? = null, viewModel: RoutePlannerViewModel = hiltViewModel(),
) {
    val metric = unitSystem == MeasurementUnitSystem.metric
    val divisor = if (metric) 1000.0 else 1609.344
    val session = remember(accountId, viewModel) { viewModel.session(accountId, initialActivity, initialDistanceM ?: if (metric) 5000.0 else 4828.032, initialAccepted) }
    val state by session.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    var distanceOriginalText by rememberSaveable { mutableStateOf("") }
    var distanceDraft by rememberSaveable { mutableStateOf("") }
    var distanceSheet by rememberSaveable { mutableStateOf(false) }
    var optionsSheet by rememberSaveable { mutableStateOf(false) }
    var climbingDraft by rememberSaveable { mutableStateOf(false) }
    var shapeDraft by rememberSaveable { mutableStateOf("loop") }
    var viaDraft by remember { mutableStateOf<PlannerPlace?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    var searchFocused by remember { mutableStateOf(false) }
    var searchingVia by remember { mutableStateOf<Boolean?>(null) }
    var pickingVia by rememberSaveable { mutableStateOf<Boolean?>(null) }
    var proposedVia by remember { mutableStateOf<PlannerPlace?>(null) }
    var showingTrails by rememberSaveable { mutableStateOf(false) }
    var showingSaved by rememberSaveable { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result ->
        if (result.values.any { it }) session.locate()
        else Toast.makeText(context, R.string.planner_location_unavailable, Toast.LENGTH_LONG).show()
    }
    fun myLocation() {
        query = ""; searchFocused = false; searchingVia = null; session.clearSearch()
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED) session.locate()
        else permission.launch(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION))
    }
    LaunchedEffect(session) { if (state.start == null) myLocation() }
    LaunchedEffect(state.start, state.targetDistanceM, state.via, state.lessClimbing, state.shape, state.capabilitiesReady) {
        if (state.start != null && state.targetDistanceM != null && state.capabilitiesReady && !state.explicitPreview && !state.locating) session.generate(reuseExisting = true)
    }
    LaunchedEffect(state.message) {
        state.message?.let { message ->
            Toast.makeText(context, when (message) {
                PlannerMessage.LOCATION_UNAVAILABLE -> R.string.planner_location_unavailable
                PlannerMessage.NO_PLACES -> R.string.planner_no_places
                PlannerMessage.INVALID_DISTANCE -> R.string.planner_distance_invalid
                PlannerMessage.SAVE_FAILED -> R.string.planner_save_failed
                PlannerMessage.CACHED_FALLBACK -> R.string.planner_cached_fallback
                else -> R.string.planner_failed
            }, Toast.LENGTH_LONG).show()
            session.consumeMessage()
        }
    }
    fun cancel() { if (!state.accepting) { session.cancel(); onCancel() } }
    BackHandler { if (pickingVia != null) { pickingVia = null; session.event("map_cancelled") } else cancel() }
    fun choose(place: PlannerPlace, via: Boolean) {
        if (via) proposedVia = place else { session.edit(start = place); query = ""; searchFocused = false; session.event("start_selected") }
        searchingVia = null; session.clearSearch()
    }
    val highlighted = state.selected?.takeIf { selected -> state.candidates.any { it.id == selected.id } } ?: state.candidates.firstOrNull()
    val index = state.candidates.indexOfFirst { it.id == highlighted?.id }.coerceAtLeast(0)
    val colors = plannerMapColors()
    val density = LocalDensity.current
    val lineWidth = with(density) { 2.dp.toPx() }
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = ::cancel, enabled = !state.accepting) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.planner_back)) }
                Text(stringResource(R.string.planner_title), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                TextButton(onClick = { session.event("saved_opened"); showingSaved = true }, enabled = !state.accepting) { Text(stringResource(R.string.planner_my_routes)) }
            }
            BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
                val startControl: @Composable (Modifier) -> Unit = { modifier ->
                    OutlinedTextField(query, { query = it; if (it.isBlank()) session.clearSearch() else session.search(it) },
                        modifier = modifier.onFocusChanged { searchFocused = it.isFocused }, singleLine = true,
                        placeholder = { Text(state.start?.name ?: stringResource(if (state.start == null) R.string.planner_choose_start else R.string.planner_map_point)) },
                        leadingIcon = { IconButton(onClick = { searchingVia = false; session.search(query) }) { Icon(Icons.Outlined.Search, stringResource(R.string.planner_search)) } },
                        trailingIcon = { IconButton(onClick = ::myLocation, enabled = !state.accepting) { Icon(Icons.Outlined.MyLocation, stringResource(R.string.planner_current)) } },
                        enabled = !state.accepting,
                    )
                }
                val controls: @Composable () -> Unit = {
                    OutlinedButton(onClick = { distanceDraft = state.targetDistanceM?.let { String.format(java.util.Locale.US, "%.1f", it / divisor) }.orEmpty(); distanceOriginalText = distanceDraft; distanceSheet = true }, enabled = !state.accepting) {
                        Text(state.targetDistanceM?.let { routeDistance(it, metric, 1) } ?: stringResource(R.string.planner_distance))
                    }
                    IconButton(onClick = { climbingDraft = state.lessClimbing; shapeDraft = state.shape; viaDraft = state.via; optionsSheet = true }, enabled = !state.accepting) { Icon(Icons.Outlined.Tune, stringResource(R.string.planner_options)) }
                }
                if (maxWidth < 380.dp || density.fontScale > 1.2f) Column { startControl(Modifier.fillMaxWidth()); Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) { controls() } }
                else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) { startControl(Modifier.weight(1f)); controls() }
            }
            if (searchFocused && query.isNotBlank() && searchingVia == null) Column(Modifier.fillMaxWidth().heightIn(max = 200.dp).verticalScroll(rememberScrollState()).padding(horizontal = 8.dp)) {
                if (state.searching) LinearProgressIndicator(Modifier.fillMaxWidth())
                state.searchResults.forEach { place -> TextButton(onClick = { choose(place, false) }) { Text(place.name ?: stringResource(R.string.planner_map_point)) } }
            }
            if (state.locating || state.busy || state.accepting) LinearProgressIndicator(Modifier.fillMaxWidth())
            val mapPoints = state.candidates.flatMap { it.points }.map { MapCoordinate(it.latitude, it.longitude) }
            PlainstrideRouteMap(
                points = mapPoints, modifier = Modifier.fillMaxWidth().weight(1f), showEndpointMarkers = false,
                routeSegments = state.candidates.map { candidate ->
                    val selected = candidate.id == highlighted?.id
                    MapRouteSegment(candidate.points.map { MapCoordinate(it.latitude, it.longitude) }, if (selected) colors.selected else colors.alternative,
                        candidate.id, width = if (selected) lineWidth * 1.5f else lineWidth,
                        casingColor = colors.casing, casingWidth = if (selected) lineWidth * 2.5f else lineWidth * 2, zIndex = if (selected) 4f else 2f)
                },
                markers = buildList {
                    state.start?.let { add(MapRouteMarker("start", MapCoordinate(it.coordinate.latitude, it.coordinate.longitude), context.getString(R.string.planner_start), draggable = !state.accepting)) }
                    state.via?.let { add(MapRouteMarker("via", MapCoordinate(it.coordinate.latitude, it.coordinate.longitude), it.name ?: context.getString(R.string.planner_via))) }
                },
                onMarkerClick = { id -> if (id == "via") { session.event("included_place_viewed"); state.via?.name?.let { Toast.makeText(context, it, Toast.LENGTH_SHORT).show() } } },
                onRouteClick = { id -> state.candidates.firstOrNull { it.id == id }?.let(session::select) },
                onMarkerDragStarted = { session.beginStartDrag() },
                onMarkerDragEnd = { id, point -> if (id == "start") { session.event("start_drag_completed"); session.edit(start = PlannerPlace(PlannerCoordinate(point.latitude, point.longitude))) } },
                followCoordinate = state.start?.coordinate?.takeIf { state.candidates.isEmpty() }?.let { MapCoordinate(it.latitude, it.longitude) },
                followAnimationDurationMs = 600, followZoom = 14f, resumeFollowAfterGesture = false,
                initialCameraCoordinate = state.start?.coordinate?.let { MapCoordinate(it.latitude, it.longitude) },
                onMapClick = { point -> pickingVia?.let { via -> choose(PlannerPlace(PlannerCoordinate(point.latitude, point.longitude)), via); pickingVia = null; if (via) optionsSheet = true } },
            )
            Column(Modifier.fillMaxWidth().heightIn(max = 240.dp).verticalScroll(rememberScrollState()).padding(horizontal = 12.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (pickingVia != null) Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(if (pickingVia == true) R.string.planner_pick_access else R.string.planner_pick_start), Modifier.weight(1f))
                    TextButton(onClick = { pickingVia = null }) { Text(stringResource(R.string.planner_cancel)) }
                } else {
                    state.via?.let { place -> Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.planner_included_place, place.name ?: stringResource(R.string.planner_map_point)), Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                        TextButton(onClick = { session.edit(via = null); session.event("included_place_removed") }, enabled = !state.accepting) { Text(stringResource(R.string.planner_remove_via)) }
                    } }
                    if (state.activity == PlannerActivity.CYCLING) Text(stringResource(R.string.planner_bike_unavailable))
                    else if (state.completed && highlighted == null) Text(stringResource(R.string.planner_no_routes), style = MaterialTheme.typography.bodySmall)
                    if (state.generationUnavailable) Text(stringResource(R.string.planner_generation_unavailable), style = MaterialTheme.typography.bodySmall)
                    if (state.hybridEnabled && state.continuationExhausted && state.completed) Text(stringResource(R.string.planner_no_more), style = MaterialTheme.typography.bodySmall)
                    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(0.dp)) {
                        OutlinedButton(onClick = { if (state.start == null) { searchingVia = false; query = "" } else session.generate() }, enabled = !state.busy && !state.locating && !state.accepting && state.activity != PlannerActivity.CYCLING && !(state.hybridEnabled && state.completed && state.continuationExhausted)) {
                            Text(stringResource(if (highlighted == null) R.string.planner_find else R.string.planner_more))
                        }
                        if (highlighted != null) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                IconButton(onClick = { session.select(state.candidates[(index - 1).coerceAtLeast(0)]) }, enabled = !state.accepting && index > 0) { Icon(Icons.Outlined.ChevronLeft, stringResource(R.string.planner_previous)) }
                                Text(stringResource(R.string.planner_position, index + 1, state.candidates.size), style = MaterialTheme.typography.labelLarge)
                                IconButton(onClick = { session.select(state.candidates[(index + 1).coerceAtMost(state.candidates.lastIndex)]) }, enabled = !state.accepting && index < state.candidates.lastIndex) { Icon(Icons.Outlined.ChevronRight, stringResource(R.string.planner_next)) }
                            }
                            Button(onClick = { session.accept(onAccepted, highlighted) }, enabled = !state.accepting) { Text(stringResource(R.string.planner_use)) }
                        }
                    }
                    highlighted?.let { CandidateSummary(it, metric, state.enrichmentEnabled) }
                }
            }
        }
    }
    if (distanceSheet) ModalBottomSheet(onDismissRequest = { distanceSheet = false }) {
        PlannerSheetBody {
            Text(stringResource(R.string.planner_distance), style = MaterialTheme.typography.titleLarge)
            OutlinedTextField(distanceDraft, { distanceDraft = it }, label = { Text(stringResource(if (metric) R.string.planner_distance_km else R.string.planner_distance_mi)) }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true, modifier = Modifier.fillMaxWidth())
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { (if (metric) listOf(3,5,8,10,15,20) else listOf(2,3,5,6,10,12)).forEach { distance ->
                FilterChip(selected = distanceDraft.toDoubleOrNull() == distance.toDouble(), onClick = { distanceDraft = distance.toString() }, label = { Text("$distance ${if (metric) "km" else "mi"}") })
            } }
            Text(stringResource(R.string.planner_tolerance), style = MaterialTheme.typography.bodySmall)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = { distanceSheet = false }) { Text(stringResource(R.string.planner_cancel)) }
                Button(onClick = {
                    val meters = if (distanceDraft == distanceOriginalText) state.targetDistanceM else distanceDraft.replace(',', '.').toDoubleOrNull()?.times(divisor)
                    if (meters != null && meters.isFinite() && meters in 1000.0..50000.0) { if (distanceDraft != distanceOriginalText) session.edit(distance = meters); distanceSheet = false; session.event("distance_applied") }
                    else Toast.makeText(context, R.string.planner_distance_invalid, Toast.LENGTH_LONG).show()
                }) { Text(stringResource(R.string.planner_done)) }
            }
        }
    }
    if (optionsSheet) ModalBottomSheet(onDismissRequest = { optionsSheet = false }) {
        PlannerSheetBody {
            Text(stringResource(R.string.planner_options), style = MaterialTheme.typography.titleLarge)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(selected = climbingDraft, onClick = { climbingDraft = !climbingDraft }, label = { Text(stringResource(R.string.planner_less_climbing)) })
                if (state.hybridEnabled) {
                    FilterChip(selected = shapeDraft == "loop", onClick = { shapeDraft = "loop" }, label = { Text(stringResource(R.string.planner_shape_loop)) })
                    FilterChip(selected = shapeDraft == "outback_allowed", onClick = { shapeDraft = "outback_allowed" }, label = { Text(stringResource(R.string.planner_shape_outback)) })
                }
            }
            viaDraft?.let { Text(stringResource(R.string.planner_included_place, it.name ?: stringResource(R.string.planner_map_point))) }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { query = ""; searchingVia = true; session.loadPlaces() }) { Text(stringResource(R.string.planner_via)) }
                if (viaDraft != null) OutlinedButton(onClick = { viaDraft = null }) { Text(stringResource(R.string.planner_remove_via)) }
                OutlinedButton(onClick = { optionsSheet = false; pickingVia = false; session.event("map_opened") }) { Text(stringResource(R.string.planner_map)) }
                if (state.enrichmentEnabled) OutlinedButton(onClick = { session.loadNearbyTrails(); showingTrails = true }) { Text(stringResource(R.string.planner_nearby_trails)) }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = { optionsSheet = false }) { Text(stringResource(R.string.planner_cancel)) }
                Button(onClick = { session.edit(via = viaDraft, lessClimbing = climbingDraft, shape = shapeDraft); session.event("options_applied"); optionsSheet = false }) { Text(stringResource(R.string.planner_done)) }
            }
        }
    }
    if (searchingVia != null) AlertDialog(onDismissRequest = { searchingVia = null; session.clearSearch() }, title = { Text(stringResource(if (searchingVia == true) R.string.planner_via else R.string.planner_start)) },
        text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(query, { query = it; if (it.isBlank()) session.clearSearch() else session.search(it) }, label = { Text(stringResource(R.string.planner_search)) }, singleLine = true)
            OutlinedButton(onClick = { pickingVia = searchingVia; searchingVia = null; optionsSheet = false; session.clearSearch() }) { Text(stringResource(R.string.planner_map)) }
            if (state.searching || state.loadingPlaces) LinearProgressIndicator(Modifier.fillMaxWidth())
            val places = if (query.isBlank() && searchingVia == true) state.nearbyPlaces else state.searchResults
            if (query.isBlank() && searchingVia == true) Text(stringResource(R.string.planner_recommended_places), style = MaterialTheme.typography.titleSmall)
            places.forEach { place -> TextButton(onClick = { choose(place, searchingVia == true) }) { Text(place.name ?: stringResource(R.string.planner_map_point)) } }
        } }, confirmButton = {}, dismissButton = { TextButton(onClick = { searchingVia = null; session.clearSearch() }) { Text(stringResource(R.string.planner_cancel)) } })
    proposedVia?.let { place -> AlertDialog(onDismissRequest = { proposedVia = null }, title = { Text(stringResource(R.string.planner_access_title)) }, text = { Text(stringResource(R.string.planner_access_confirm)) },
        confirmButton = { Button(onClick = { viaDraft = place; proposedVia = null; optionsSheet = true; session.event("included_place_selected") }) { Text(stringResource(R.string.planner_confirm)) } },
        dismissButton = { TextButton(onClick = { proposedVia = null; pickingVia = true; optionsSheet = false }) { Text(stringResource(R.string.planner_map)) } }) }
    if (showingTrails) ModalBottomSheet(onDismissRequest = { showingTrails = false }) {
        PlannerSheetBody {
            Text(stringResource(R.string.planner_nearby_trails), style = MaterialTheme.typography.titleLarge)
            Text(stringResource(R.string.planner_trails_help), style = MaterialTheme.typography.bodySmall)
            if (state.loadingTrails) LinearProgressIndicator(Modifier.fillMaxWidth())
            else if (state.nearbyTrails.isEmpty()) Text(stringResource(R.string.planner_no_trails))
            state.nearbyTrails.forEach { trail ->
                val name = if (trail.section) stringResource(R.string.planner_trail_section, trail.candidate.name.orEmpty()) else trail.candidate.name ?: stringResource(R.string.planner_generated)
                Card(Modifier.fillMaxWidth()) { Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(name, style = MaterialTheme.typography.titleMedium)
                    Text(routeDistance(trail.candidate.distanceM, metric))
                    Text(stringResource(R.string.planner_trail_access, routeDistance(trail.accessOffsetM, metric)), style = MaterialTheme.typography.bodySmall)
                    Button(onClick = { session.adopt(trail, name); showingTrails = false; optionsSheet = false }) { Text(stringResource(R.string.planner_adopt_trail)) }
                } }
            }
        }
    }
    if (showingSaved) PlannerSavedRoutes(accountId, unitSystem, state.accepting,
        initialSelection = initialAccepted?.candidate?.asCommunityRoute(), initialReverse = initialAccepted?.reverse == true,
        onUse = { route, reverse ->
            if (onSavedSelection != null) { session.event(if (route == null) "saved_removed" else "saved_selected"); session.close(); onSavedSelection(route, reverse) }
            else route?.asPlannerCandidate()?.let { candidate -> session.accept({ onAccepted(it.copy(reverse = reverse)) }, candidate) }
        },
        onClose = { showingSaved = false })

}

@Composable private fun PlannerSheetBody(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding().navigationBarsPadding().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
}
private fun routeDistance(meters: Double, metric: Boolean, decimals: Int = 2): String = String.format(java.util.Locale.getDefault(), "%.$decimals" + "f %s", meters / if (metric) 1000.0 else 1609.344, if (metric) "km" else "mi")
@Composable private fun CandidateSummary(candidate: PlannerCandidate, metric: Boolean, enriched: Boolean) {
    Text(candidate.name ?: stringResource(if (candidate.source == PlannerSource.COMMUNITY) R.string.planner_existing else R.string.planner_generated), style = MaterialTheme.typography.titleMedium)
    Text(routeDistance(candidate.distanceM, metric), style = MaterialTheme.typography.titleLarge)
    Text(candidate.elevationGainM?.let { stringResource(R.string.planner_elevation, if (metric) it else it * 3.28084, if (metric) "m" else "ft") } ?: stringResource(R.string.planner_elevation_unknown), style = MaterialTheme.typography.bodySmall)
    if (enriched) CrossingEvidence(candidate)
    candidate.provenance?.trailName?.takeIf { it != candidate.name }?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
    candidate.attribution?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
}
@Composable private fun CrossingEvidence(candidate: PlannerCandidate) {
    val quality = candidate.quality
    Text(when {
        quality?.coverage == "complete" && quality.mappedCrossings != null -> stringResource(R.string.planner_mapped_crossings, quality.mappedCrossings ?: 0)
        quality?.coverage == "partial" -> stringResource(R.string.planner_partial_crossings)
        else -> stringResource(R.string.planner_unknown_crossings)
    }, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}
