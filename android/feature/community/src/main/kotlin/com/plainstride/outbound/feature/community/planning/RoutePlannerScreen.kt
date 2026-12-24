package com.plainstride.outbound.feature.community.planning

import android.Manifest
import android.content.pm.PackageManager
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CornerSize
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.Saver
import com.plainstride.outbound.core.network.PlainstrideJson
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.decodeFromString
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.designsystem.*
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.FindRoutesContent
import com.plainstride.outbound.feature.community.FindRoutesSheet
import com.plainstride.outbound.feature.community.RouteFinderEntry
import com.plainstride.outbound.feature.community.RouteElevationChart
import com.plainstride.outbound.feature.community.RouteMapCredit
import com.plainstride.outbound.feature.community.formatRouteElevation
import com.plainstride.outbound.feature.community.routeElevation
import com.plainstride.outbound.feature.community.RouteImportSheet
import com.plainstride.outbound.feature.community.R
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject

@HiltViewModel class RoutePlannerViewModel @Inject constructor(private val services: PlannerServices) : ViewModel() {
    private var session: RoutePlannerSession? = null
    private var owner: String? = null
    suspend fun mapFirstEnabled(accountId: String) = services.mapFirstEnabled(accountId)
    fun session(accountId: String, activity: PlannerActivity, distanceM: Double?, initialAccepted: AcceptedPlannerRoute?, mapFirst: Boolean = false, initialStart: PlannerPlace? = null): RoutePlannerSession {
        if (owner != accountId || session?.current != true || session?.state?.value?.mapFirst != mapFirst) {
            session?.close(); owner = accountId
            session = RoutePlannerSession(accountId, activity, distanceM, services, viewModelScope, initialAccepted, mapFirst, initialStart)
        }
        return requireNotNull(session)
    }
    fun clearSession() {
        session?.close()
        session = null
    }
    override fun onCleared() { clearSession() }
}

// Saved drafts survive configuration recreation, but cannot revive a previous process’s start/search intent.
private val routePlannerProcess = java.util.UUID.randomUUID().toString()

/** Keep the shared list usable while the authenticated map rollout is unresolved or unavailable. */
@Composable
fun RouteFinderHost(
    accountId: String,
    activity: PlannerActivity,
    distanceM: Double?,
    units: MeasurementUnitSystem,
    entry: RouteFinderEntry,
    onAccepted: (AcceptedPlannerRoute) -> Boolean,
    onCancel: () -> Unit,
    initialAccepted: AcceptedPlannerRoute? = null,
    initialStart: PlannerPlace? = null,
    embedded: Boolean = false,
    importRequest: Int = 0,
    bottomContentPadding: androidx.compose.ui.unit.Dp = 0.dp,
    viewModel: RoutePlannerViewModel = hiltViewModel(),
) {
    key(routePlannerProcess, accountId, entry, activity) {
        var mapFirstEnabled by rememberSaveable { mutableStateOf<Boolean?>(null) }
        var legacyCreate by rememberSaveable { mutableStateOf(false) }
        var retainFinder by rememberSaveable { mutableStateOf(false) }
        var legacyImportBaseline by rememberSaveable { mutableIntStateOf(0) }
        val finderStateHolder = androidx.compose.runtime.saveable.rememberSaveableStateHolder()
        LaunchedEffect(accountId, viewModel) {
            if (mapFirstEnabled == null) {
                mapFirstEnabled = activity != PlannerActivity.CYCLING && try {
                    viewModel.mapFirstEnabled(accountId)
                } catch (error: kotlinx.coroutines.CancellationException) {
                    throw error
                } catch (error: Exception) {
                    android.util.Log.w("PlainstridePlanner", "map_first_gate failed type=${error.javaClass.simpleName}")
                    false
                }
            }
        }
        LaunchedEffect(importRequest, legacyCreate) {
            if (legacyCreate && importRequest > legacyImportBaseline) {
                viewModel.clearSession()
                legacyCreate = false
            }
        }
        val showMap = mapFirstEnabled == true && !retainFinder
        if (showMap || legacyCreate) {
            RoutePlannerScreen(
                accountId, activity, distanceM, units, onAccepted,
                onCancel = { if (legacyCreate) legacyCreate = false else onCancel() },
                initialAccepted = initialAccepted, embedded = embedded && !legacyCreate, mapFirst = showMap,
                viewModel = viewModel, initialStart = initialStart, entry = entry, importRequest = if (showMap) importRequest else 0,
                bottomContentPadding = bottomContentPadding,
            )
        } else {
            finderStateHolder.SaveableStateProvider("fallback") {
                Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).padding(bottom = bottomContentPadding)) {
                    FindRoutesContent(
                        accountId, activity.takeUnless { entry == RouteFinderEntry.SOCIAL || entry == RouteFinderEntry.SAVED_LIBRARY },
                        units, entry, onClose = onCancel,
                        onUse = { onAccepted(it.copy(plannerTargetDistanceM = initialAccepted?.plannerTargetDistanceM ?: distanceM)) },
                        initialSelection = initialAccepted, importRequest = importRequest, showClose = !embedded,
                        onCreate = if (activity != PlannerActivity.CYCLING) ({
                            retainFinder = true
                            legacyImportBaseline = importRequest
                            legacyCreate = true
                        }) else null,
                        onInteraction = { retainFinder = true },
                    )
                }
            }
        }
    }
}

/** Map-first contextual planner. Draft sheets never mutate the launch goal or saved routes. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable fun RoutePlannerScreen(
    accountId: String, initialActivity: PlannerActivity, initialDistanceM: Double?, unitSystem: MeasurementUnitSystem,
    onAccepted: (AcceptedPlannerRoute) -> Boolean, onCancel: () -> Unit, initialAccepted: AcceptedPlannerRoute? = null,
    embedded: Boolean = false, mapFirst: Boolean = false, viewModel: RoutePlannerViewModel = hiltViewModel(), initialStart: PlannerPlace? = null,
    entry: RouteFinderEntry = RouteFinderEntry.TODAY, importRequest: Int = 0,
    bottomContentPadding: androidx.compose.ui.unit.Dp = 0.dp,
) {
    androidx.compose.runtime.key(routePlannerProcess, accountId) {
    val metric = unitSystem == MeasurementUnitSystem.metric
    val divisor = if (metric) 1000.0 else 1609.344
    val session = remember(accountId, viewModel) { viewModel.session(accountId, initialActivity, initialDistanceM ?: if (metric) 5000.0 else 4828.032, initialAccepted, mapFirst, initialStart) }
    val state by session.state.collectAsStateWithLifecycle()
    val placeResults by session.placeSearch.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    var distanceOriginalText by rememberSaveable { mutableStateOf("") }
    var distanceDraft by rememberSaveable { mutableStateOf("") }
    var distanceSheet by rememberSaveable { mutableStateOf(false) }
    var optionsSheet by rememberSaveable { mutableStateOf(false) }
    var radiusDraft by rememberSaveable { mutableStateOf(10000.0) }
    var climbingDraft by rememberSaveable { mutableStateOf(false) }
    var waypointDraft by rememberSaveable(accountId, stateSaver = Saver<List<PlannerPlace>, String>(
        save = { PlainstrideJson.encodeToString(it) },
        restore = { PlainstrideJson.decodeFromString<List<PlannerPlace>>(it) },
    )) { mutableStateOf(emptyList()) }
    var shapeDraft by rememberSaveable { mutableStateOf("loop") }
    var query by rememberSaveable { mutableStateOf("") }
    var searchFocused by remember { mutableStateOf(false) }
    var searchingVia by remember { mutableStateOf<Boolean?>(null) }
    var pickingVia by rememberSaveable { mutableStateOf<Boolean?>(null) }
    var waypointNameVisible by remember { mutableStateOf<Int?>(null) }
    var findSheet by rememberSaveable { mutableStateOf(false) }
    var importSheet by rememberSaveable { mutableStateOf(false) }
    var handledImport by rememberSaveable { mutableIntStateOf(0) }
    var savedCandidates by rememberSaveable { mutableStateOf(arrayListOf<String>()) }
    fun openImport() {
        focusManager.clearFocus()
        importSheet = true
    }
    LaunchedEffect(importRequest) {
        if (importRequest > handledImport) {
            handledImport = importRequest
            openImport()
        }
    }
    var showingTrails by rememberSaveable { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { result ->
        if (result.values.any { it }) { if (session.state.value.finderMode != FinderMode.SAVED) session.locate() }
        else session.locationDenied()
    }
    fun myLocation() {
        focusManager.clearFocus(); query = ""; searchFocused = false; searchingVia = null; session.clearSearch()
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED) session.locate()
        else permission.launch(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION))
    }
    DisposableEffect(session) { onDispose { session.suspendRequests() } }
    LaunchedEffect(session) { if (session.resumeRequests()) myLocation() }
    LaunchedEffect(state.start, state.targetDistanceM, state.waypoints, state.lessClimbing, state.shape, state.nearbyRadiusM, state.capabilitiesReady, state.locating) {
        if (state.start != null && state.targetDistanceM != null && state.capabilitiesReady) session.generateAutomatically()
    }
    LaunchedEffect(state.message) {
        state.message?.let { message ->
            Toast.makeText(context, when (message) {
                PlannerMessage.LOCATION_UNAVAILABLE -> R.string.planner_location_unavailable
                PlannerMessage.NO_PLACES -> R.string.planner_no_places
                PlannerMessage.INVALID_DISTANCE -> R.string.planner_distance_invalid
                PlannerMessage.SAVE_FAILED -> R.string.planner_save_failed
                PlannerMessage.CACHED_FALLBACK -> R.string.planner_cached_fallback
                PlannerMessage.RATE_LIMITED -> R.string.planner_rate_limited
                else -> R.string.planner_failed
            }, Toast.LENGTH_LONG).show()
            session.consumeMessage()
        }
    }
    fun closePlacePicker() {
        val returnToOptions = searchingVia == true
        query = ""
        searchingVia = null
        session.clearSearch()
        if (returnToOptions) optionsSheet = true
    }
    fun removeDraftWaypoint(index:Int) {
        waypointDraft=waypointDraft.filterIndexed { i,_ -> i!=index }
        session.event("included_place_removed");session.event("waypoint_count_${waypointDraft.size}")
    }
    fun moveDraftWaypoint(index:Int,offset:Int) {
        val points=waypointDraft.toMutableList()
        if(index !in points.indices || index+offset !in points.indices)return
        val point=points.removeAt(index);points.add(index+offset,point);waypointDraft=points
        session.event(if(offset<0)"waypoint_moved_up" else "waypoint_moved_down")
    }
    val acceptRoute by rememberUpdatedState(onAccepted)
    fun acceptCandidate(candidate: PlannerCandidate) {
        session.accept({ route ->
            if (acceptRoute(route)) session.event("accepted", route.candidate.source)
        }, candidate)
    }
    fun saveGenerated(candidate: PlannerCandidate) {
        session.accept({
            savedCandidates = ArrayList(savedCandidates + candidate.id)
            session.event("saved_private")
            Toast.makeText(context, R.string.finder_route_saved, Toast.LENGTH_SHORT).show()
        }, candidate, saveOnly = true)
    }
    fun beginWaypointDraft() {
        radiusDraft = state.nearbyRadiusM; climbingDraft = state.lessClimbing; shapeDraft = state.shape
        waypointDraft = state.waypoints; query = ""; searchingVia = true
        session.clearSearch(); session.loadPlaces(); session.event("waypoint_editor_opened")
    }
    val placingOnMap = pickingVia != null
    fun cancelMapPlacement() { pickingVia = null; session.cancelChoosingStart(); session.event("map_cancelled") }
    fun cancel() { if (!state.accepting) { session.cancel(); onCancel() } }
    BackHandler(enabled = !embedded || entry != RouteFinderEntry.SOCIAL || state.finderMode != FinderMode.NEARBY || placingOnMap) { if (placingOnMap) cancelMapPlacement() else if (state.mapFirst && state.finderMode != FinderMode.NEARBY && pickingVia == null) session.showNearby() else cancel() }
    fun choose(place: PlannerPlace, via: Boolean) {
        if (via) {
            session.cancelChoosingStart()
            if(waypointDraft.size>=5)return
            waypointDraft=waypointDraft+place;optionsSheet=true
            session.event("included_place_selected");session.event("waypoint_count_${waypointDraft.size}")
        }
        else { session.edit(start = place); session.event("start_selected") }
        focusManager.clearFocus(); query = ""; searchFocused = false
        searchingVia = null; session.clearSearch()
    }
    fun chooseSearchResult(place: PlannerPlace, via: Boolean) {
        if (session.placeSearch.isSelectable(place)) choose(place, via)
    }
    fun editPlaceQuery(value: String) {
        query = value.take(200)
        session.search(query)
    }
    var cameraReader by remember { mutableStateOf<MapCameraSnapshotReader?>(null) }
    var nearbyCamera by remember { mutableStateOf<MapCameraSnapshot?>(null) }
    var restoreNearbyCamera by remember { mutableStateOf<MapCameraSnapshot?>(null) }
    val modeCameras = remember { mutableMapOf<FinderMode, MapCameraSnapshot>() }
    fun rememberCamera() { cameraReader?.invoke()?.let { modeCameras[state.finderMode] = it }; if (state.finderMode == FinderMode.NEARBY) nearbyCamera = cameraReader?.invoke() }
    LaunchedEffect(state.nearbyMode) { if (state.mapFirst && state.nearbyMode) restoreNearbyCamera = nearbyCamera }
    fun generateExplicitly() {
        if (state.mapFirst && state.nearbyMode) nearbyCamera = cameraReader?.invoke()
        restoreNearbyCamera = null
        session.generate()
    }
    val highlighted = state.selected?.takeIf { selected -> state.candidates.any { it.id == selected.id } } ?: state.candidates.firstOrNull()
    val index = state.candidates.indexOfFirst { it.id == highlighted?.id }.coerceAtLeast(0)
    fun selectOffset(offset: Int) {
        restoreNearbyCamera = null
        state.candidates.getOrNull((index + offset).coerceIn(0, maxOf(0, state.candidates.lastIndex)))?.let(session::select)
    }
    val cardDeck = state.candidates
    val pagerState = if (state.mapFirst) key(cardDeck) { rememberPagerState(initialPage = index) { cardDeck.size } } else rememberPagerState { state.candidates.size }
    val pagingScope = rememberCoroutineScope()
    fun requestCandidate(candidate: PlannerCandidate) {
        if (!state.mapFirst) { restoreNearbyCamera = null; session.select(candidate); return }
        if (state.busy || state.locating || state.accepting) return
        val page = cardDeck.indexOfFirst { it.id == candidate.id }
        if (page >= 0) pagingScope.launch { pagerState.animateScrollToPage(page) }
    }
    if (state.mapFirst) {
        LaunchedEffect(index, pagerState) { if (cardDeck.isNotEmpty() && !pagerState.isScrollInProgress && pagerState.currentPage != index) pagerState.animateScrollToPage(index) }
        LaunchedEffect(pagerState, cardDeck) {
            snapshotFlow { pagerState.isScrollInProgress to pagerState.settledPage }.collect { (scrolling, page) ->
                val current = session.state.value
                if (!scrolling && current.candidates == cardDeck) cardDeck.getOrNull(page)?.let {
                    if (it.id != current.selected?.id) { restoreNearbyCamera = null; session.select(it) }
                }
            }
        }
    } else {
        LaunchedEffect(index, state.candidates.map { it.id }) { if (state.candidates.isNotEmpty() && pagerState.currentPage != index) pagerState.animateScrollToPage(index) }
        LaunchedEffect(pagerState) { snapshotFlow { pagerState.settledPage }.collect { page -> session.state.value.candidates.getOrNull(page)?.let { if (it.id != session.state.value.selected?.id) { restoreNearbyCamera = null; session.select(it) } } } }
    }
    LaunchedEffect(state.waypoints) { waypointNameVisible = null }
    val colors = plannerMapColors()
    val density = LocalDensity.current
    val lineWidth = with(density) { 2.dp.toPx() }
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        var viewportBounds by remember { mutableStateOf(Rect.Zero) }
        BoxWithConstraints(Modifier.fillMaxSize().onGloballyPositioned { viewportBounds = it.boundsInRoot() }) {
        val useModeMenu = density.fontScale > 1.3f || maxWidth < (if (embedded) 340.dp else 400.dp)
        val summaryMaxHeight = if (state.mapFirst) {
            val minimum = if (state.finderMode == FinderMode.SAVED) 160.dp else 208.dp
            maxOf(minimum, maxHeight * if (density.fontScale > 1.3f) .43f else .31f)
        } else maxOf(80.dp, maxHeight * .28f)
        var toolbarBounds by remember { mutableStateOf(Rect.Zero) }
        var panelBounds by remember { mutableStateOf(Rect.Zero) }
        var overlayBounds by remember { mutableStateOf(Rect.Zero) }
        val overlayInsets = WindowInsets.safeDrawing.union(WindowInsets.ime)
        // Positions share the viewport's coordinate space, so parent-consumed Scaffold
        // insets are excluded and embedded dock clearance remains part of the panel.
        val topOverlayPadding = with(density) {
            ((if (placingOnMap) overlayBounds.top else toolbarBounds.bottom) - viewportBounds.top).coerceAtLeast(0f).toDp()
        }
        val bottomOverlayPadding = with(density) { (viewportBounds.bottom - panelBounds.top).coerceAtLeast(0f).toDp() }
        val overlaysMeasured = panelBounds.height > 0 && (placingOnMap || toolbarBounds.height > 0)
        val showingProgress = !state.choosingStart && pickingVia == null && (state.locating || state.busy || state.accepting)
        val visibleMapHeight = maxHeight - topOverlayPadding - bottomOverlayPadding
        val progressInPanel = state.mapFirst && (!overlaysMeasured || WindowInsets.isImeVisible || visibleMapHeight < 96.dp * density.fontScale)
        val progressContent: @Composable (Modifier) -> Unit = { modifier ->
            Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CircularProgressIndicator(Modifier.size(24.dp))
                Text(stringResource(if (state.locating) R.string.planner_locating else R.string.planner_searching), style = MaterialTheme.typography.bodyMedium)
            }
        }
        val displayedRoutes = if (state.mapFirst) listOfNotNull(highlighted) else state.candidates
        val mapPoints = displayedRoutes.flatMap { it.points }.map { MapCoordinate(it.latitude, it.longitude) }
        val displayedStart = if (state.mapFirst && state.finderMode == FinderMode.SAVED) highlighted?.points?.firstOrNull()?.let { PlannerPlace(it) } else state.start
        val inputBounds = (listOfNotNull(state.start?.coordinate) + state.waypoints.map { it.coordinate }).map { MapCoordinate(it.latitude, it.longitude) }
        val cameraBounds = if (state.mapFirst && highlighted != null) mapPoints else mapPoints + inputBounds
        // A one-point LatLngBounds fits at street-detail zoom and races the start's
        // neighborhood follow camera when Create has no route geometry.
        val canFitCameraBounds = !state.mapFirst || cameraBounds.distinct().size > 1
        val finderToolbar: @Composable () -> Unit = {
            if (state.mapFirst && !placingOnMap) Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (!embedded) PlannerIconButton(filled = true, onClick = { if (state.finderMode != FinderMode.NEARBY) session.showNearby() else cancel() }, enabled = !state.accepting) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.planner_back)) }
                val modes = listOf(FinderMode.NEARBY to R.string.finder_find, FinderMode.CREATE to R.string.finder_create)
                fun switchMode(mode: FinderMode) {
                    rememberCamera(); session.cancelChoosingStart(); focusManager.clearFocus()
                    when (mode) {
                        FinderMode.NEARBY -> { if (state.finderMode != mode) session.event("mode_nearby"); session.showNearby() }
                        FinderMode.SAVED -> session.showSaved()
                        FinderMode.CREATE -> session.showCreate()
                    }
                    restoreNearbyCamera = modeCameras[mode]
                }
                if (useModeMenu) {
                    var modeMenu by remember { mutableStateOf(false) }
                    Box(Modifier.weight(1f)) {
                        FilledTonalButton(onClick = { modeMenu = true }, enabled = !state.accepting, modifier = PlainstrideButtonDefaults.CompactModifier, contentPadding = PlainstrideButtonDefaults.CompactContentPadding) {
                            Text(stringResource(if (importSheet) R.string.finder_import else modes.first { it.first == if (state.finderMode == FinderMode.SAVED) FinderMode.NEARBY else state.finderMode }.second)); Icon(Icons.Outlined.ArrowDropDown, null)
                        }
                        DropdownMenu(expanded = modeMenu, onDismissRequest = { modeMenu = false }) {
                            modes.forEach { (mode, title) -> DropdownMenuItem(text = { Text(stringResource(title)) }, enabled = mode != FinderMode.CREATE || state.activity != PlannerActivity.CYCLING, onClick = { modeMenu = false; switchMode(mode) }, trailingIcon = { if (state.finderMode == mode) Icon(Icons.Outlined.Check, null) }) }
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.finder_import)) },
                                onClick = { modeMenu = false; openImport() },
                            )
                        }
                    }
                } else {
                    SingleChoiceSegmentedButtonRow(Modifier.weight(1f)) {
                        modes.forEachIndexed { index, (mode, title) ->
                            SegmentedButton(
                                selected = !importSheet && state.finderMode == mode,
                                onClick = { if (!state.accepting) switchMode(mode) },
                                enabled = !state.accepting && (mode != FinderMode.CREATE || state.activity != PlannerActivity.CYCLING),
                                shape = SegmentedButtonDefaults.itemShape(index, modes.size + 1),
                            ) { Text(stringResource(title), maxLines = 1, overflow = TextOverflow.Ellipsis) }
                        }
                        SegmentedButton(
                            selected = importSheet,
                            onClick = ::openImport,
                            enabled = !state.accepting,
                            shape = SegmentedButtonDefaults.itemShape(modes.size, modes.size + 1),
                        ) { Text(stringResource(R.string.finder_import), maxLines = 1, overflow = TextOverflow.Ellipsis) }
                    }
                }
                if (state.finderMode == FinderMode.NEARBY) {
                    PlannerIconButton(filled = true, onClick = {
                        query = ""
                        searchingVia = false
                        session.clearSearch()
                    }, enabled = !state.accepting) {
                        Icon(Icons.Outlined.Place, stringResource(R.string.planner_choose_start))
                    }
                    PlannerIconButton(filled = true, onClick = {
                        radiusDraft = state.nearbyRadiusM; climbingDraft = state.lessClimbing
                        shapeDraft = state.shape; waypointDraft = state.waypoints; optionsSheet = true
                    }, enabled = !state.accepting) {
                        Icon(Icons.Outlined.Tune, stringResource(R.string.planner_options))
                    }
                }
                if (state.finderMode == FinderMode.CREATE) Box {
                    var settingsMenu by remember { mutableStateOf(false) }
                    OutlinedButton(
                        onClick = { settingsMenu = true }, enabled = !state.accepting,
                        colors = ButtonDefaults.outlinedButtonColors(containerColor = MaterialTheme.colorScheme.surfaceContainerHigh),
                        modifier = PlainstrideButtonDefaults.CompactModifier.semantics { contentDescription = context.getString(R.string.planner_options) }, contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
                    ) {
                        Text(state.targetDistanceM?.let { routeDistance(it, metric, 1) } ?: stringResource(R.string.planner_distance))
                        Spacer(Modifier.width(4.dp)); Icon(Icons.Outlined.Tune, null, Modifier.size(18.dp))
                    }
                    DropdownMenu(expanded = settingsMenu, onDismissRequest = { settingsMenu = false }) {
                        DropdownMenuItem(text = { Text(stringResource(R.string.planner_distance)) }, onClick = {
                            settingsMenu = false
                            distanceDraft = state.targetDistanceM?.let { String.format(java.util.Locale.US, "%.1f", it / divisor) }.orEmpty()
                            distanceOriginalText = distanceDraft; distanceSheet = true
                        })
                        DropdownMenuItem(text = { Text(stringResource(R.string.planner_options)) }, onClick = {
                            settingsMenu = false; radiusDraft = state.nearbyRadiusM; climbingDraft = state.lessClimbing
                            shapeDraft = state.shape; waypointDraft = state.waypoints; optionsSheet = true
                        })
                    }
                }
            }
        }
        val startControls: @Composable () -> Unit = {
            if (state.mapFirst && state.finderMode != FinderMode.CREATE && !placingOnMap) FlowRow(Modifier.fillMaxWidth().padding(horizontal=8.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { findSheet = true }, enabled = !state.accepting) {
                    Icon(Icons.Outlined.Search, null)
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(R.string.finder_search_routes))
                }
            }
            if (!(state.mapFirst && placingOnMap) && (!state.mapFirst || state.finderMode == FinderMode.CREATE)) Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp).then(if (state.mapFirst) Modifier.padding(bottom = 8.dp) else Modifier), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) {
            if (state.mapFirst) {
                // Compact only the visible fill; native field/text and icon targets keep their size.
                Box(Modifier.matchParentSize().padding(vertical = 4.dp)
                    .background(MaterialTheme.colorScheme.surfaceContainerHigh, SearchBarDefaults.inputFieldShape))
            }
            SearchBarDefaults.InputField(
                query = query,
                onQueryChange = ::editPlaceQuery,
                onSearch = { keyboard?.hide(); session.search(it) },
                // The compact map-first fill is drawn behind the native field without constraining text.
                colors = SearchBarDefaults.inputFieldColors(
                    focusedContainerColor = if (state.mapFirst) Color.Transparent else MaterialTheme.colorScheme.surfaceContainerHigh,
                    unfocusedContainerColor = if (state.mapFirst) Color.Transparent else MaterialTheme.colorScheme.surfaceContainerHigh,
                    disabledContainerColor = if (state.mapFirst) Color.Transparent else MaterialTheme.colorScheme.surfaceContainerHigh,
                ),
                // Expansion is represented by the existing inline suggestions, never a map overlay.
                expanded = searchFocused,
                onExpandedChange = {},
                modifier = Modifier.fillMaxWidth().onFocusChanged {
                    searchFocused = it.isFocused
                    if (it.isFocused && query.isNotBlank() && placeResults == RoutePlaceSearchState.Idle) session.search(query)
                    else if (!it.isFocused && searchingVia == null) session.clearSearch()
                }.testTag("route.planner.start.search"),
                placeholder = { Text(state.start?.name ?: stringResource(if (state.start == null) R.string.planner_choose_start else R.string.planner_start_point)) },
                leadingIcon = { IconButton(onClick = { searchingVia = false; session.search(query) }, enabled = !state.accepting) { Icon(Icons.Outlined.Search, stringResource(R.string.planner_search)) } },
                trailingIcon = { IconButton(onClick = ::myLocation, enabled = !state.accepting) { Icon(Icons.Outlined.MyLocation, stringResource(R.string.planner_current)) } },
                enabled = !state.accepting,
            )
            }
            }
            if (!(state.mapFirst && placingOnMap) && (!state.mapFirst || state.finderMode == FinderMode.CREATE) &&
                searchFocused && query.isNotBlank() && searchingVia == null
            ) {
                val maxResultsHeight = if (state.mapFirst && WindowInsets.isImeVisible && overlayBounds.height > 0f) {
                    (with(density) { overlayBounds.height.toDp() } * .35f).coerceIn(72.dp, 160.dp)
                } else 200.dp
                Column(Modifier.fillMaxWidth().heightIn(max = maxResultsHeight)
                    .verticalScroll(rememberScrollState()).padding(horizontal = 8.dp)) {
                    RoutePlaceSearchResults(placeResults, onRetry = { session.search(query) }) { chooseSearchResult(it, false) }
                }
            }
        }
        val plannerMap: @Composable (Modifier) -> Unit = { mapModifier ->
            Box(mapModifier.testTag("route.planner.map")) {
            PlainstrideRouteMap(
                points = mapPoints, modifier = Modifier.fillMaxSize(), fitBoundsPoints = cameraBounds,
                topContentPadding = if (state.mapFirst) topOverlayPadding else 0.dp,
                bottomContentPadding = if (state.mapFirst) bottomOverlayPadding else 0.dp,
                fitRouteOnChange = canFitCameraBounds && (!state.mapFirst || overlaysMeasured && !searchFocused && !WindowInsets.isImeVisible) && !state.choosingStart && !state.busy && !state.locating && restoreNearbyCamera == null, restoreCameraSnapshot = restoreNearbyCamera,
                onCameraSnapshotReader = { cameraReader = it }, showEndpointMarkers = false,
                routeSegments = displayedRoutes.map { candidate ->
                    val selected = candidate.id == highlighted?.id
                    MapRouteSegment(candidate.points.map { MapCoordinate(it.latitude, it.longitude) }, if (selected) colors.selected else colors.alternative,
                        candidate.id, width = if (selected) lineWidth * 3.5f else lineWidth,
                        casingColor = colors.casing, casingWidth = if (selected) lineWidth * 5f else lineWidth * 2.5f, zIndex = if (selected) 4f else 2f)
                },
                markers = buildList {
                    (if (state.mapFirst) (listOfNotNull(highlighted) + state.candidates.filter { it.id != highlighted?.id }.take(8)) else state.candidates).forEachIndexed { number, candidate -> candidate.points.getOrNull(candidate.points.size / 2)?.let { point ->
                        add(MapRouteMarker("candidate:${candidate.id}", MapCoordinate(point.latitude, point.longitude), session.candidateTitle(candidate, number + 1, context), number = number + 1, pinColor = (if (candidate.id == highlighted?.id) colors.selected else colors.alternative).copy(alpha = 1f), anchor = Offset(.5f, .5f)))
                    } }
                    displayedStart?.let { add(MapRouteMarker("start", MapCoordinate(it.coordinate.latitude, it.coordinate.longitude), context.getString(R.string.planner_start), draggable = !state.accepting && (!state.mapFirst || state.finderMode != FinderMode.SAVED), directDrag = true, dragHint = context.getString(R.string.planner_start_drag_hint))) }
                    if (!state.choosingStart) state.waypoints.forEachIndexed { index, place -> add(MapRouteMarker("via:$index", MapCoordinate(place.coordinate.latitude, place.coordinate.longitude), "${index+1}. ${place.name ?: context.getString(R.string.planner_via)}", number=index+1, showInfoWindow = waypointNameVisible==index)) }
                },
                onMarkerClick = { id -> if (id == "start" && (!state.mapFirst || state.finderMode != FinderMode.SAVED)) { session.cancelChoosingStart(); pickingVia = null; searchingVia = false }
                    else if (id.startsWith("via:")) { session.event("included_place_viewed"); val index=id.substringAfter(":").toIntOrNull(); waypointNameVisible=if(waypointNameVisible==index)null else index }
                    else if (id.startsWith("candidate:") && state.resultsCurrent) { state.candidates.firstOrNull { "candidate:${it.id}" == id }?.let(::requestCandidate) } },
                onRouteClick = { id -> state.candidates.firstOrNull { it.id == id }?.let(::requestCandidate) },
                onMarkerDragStarted = { id -> if (id == "start") { focusManager.clearFocus(); searchFocused = false; waypointNameVisible = null; session.beginStartDrag() } },
                onMarkerDragEnd = { id, point -> if (id == "start") { pickingVia = null; session.finishStartDrag(PlannerCoordinate(point.latitude, point.longitude)) } },
                onMarkerDragCancelled = { id -> if (id == "start") { pickingVia = null; session.cancelChoosingStart() } },
                followCoordinate = state.start?.coordinate?.takeIf { state.candidates.isEmpty() && state.waypoints.isEmpty() }?.let { MapCoordinate(it.latitude, it.longitude) },
                followAnimationDurationMs = 600, followZoom = 14f, resumeFollowAfterGesture = false,
                initialCameraCoordinate = state.start?.coordinate?.let { MapCoordinate(it.latitude, it.longitude) },
                onMapClick = { point -> focusManager.clearFocus(); searchFocused = false; pickingVia?.let { via -> choose(PlannerPlace(PlannerCoordinate(point.latitude, point.longitude)), via); pickingVia = null } },
            )
            if (state.mapFirst && state.finderMode != FinderMode.SAVED && !placingOnMap &&
                !WindowInsets.isImeVisible && overlaysMeasured
            ) {
                displayedRoutes.singleOrNull()?.let { displayed ->
                    RouteMapCredit(displayed, Modifier.align(Alignment.BottomStart)
                        .padding(start = 12.dp, end = 12.dp, bottom = bottomOverlayPadding + 24.dp)) {
                        session.event("map_attribution_opened")
                    }
                }
            }
            if (showingProgress && !progressInPanel) {
                Box(Modifier.fillMaxSize().then(
                    if (state.mapFirst) Modifier.padding(top = topOverlayPadding, bottom = bottomOverlayPadding) else Modifier
                ), contentAlignment = Alignment.Center) {
                    Surface(Modifier.padding(20.dp), shape = MaterialTheme.shapes.medium, tonalElevation = 6.dp) {
                        progressContent(Modifier.padding(16.dp))
                    }
                }
            }
            }
        }
        val plannerBottomContent: @Composable () -> Unit = {
            Column(Modifier.fillMaxWidth().padding(bottom = bottomContentPadding).padding(horizontal = 12.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (placingOnMap) Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(if (pickingVia == true) R.string.planner_pick_access else R.string.planner_pick_start), Modifier.weight(1f))
                    TextButton(onClick = ::cancelMapPlacement) { Text(stringResource(R.string.planner_cancel)) }
                } else {
                    if (state.mapFirst && state.finderMode == FinderMode.CREATE) FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = ::beginWaypointDraft, enabled = !state.accepting && state.waypoints.size < 5, modifier = PlainstrideButtonDefaults.CompactModifier, contentPadding = PlainstrideButtonDefaults.CompactContentPadding) { Text(stringResource(R.string.planner_add_waypoint)) }
                        Button(onClick = ::generateExplicitly, enabled = !state.busy && !state.accepting && !state.locating && !state.choosingStart && state.capabilitiesReady && state.start != null, modifier = PlainstrideButtonDefaults.CompactModifier, contentPadding = PlainstrideButtonDefaults.CompactContentPadding) { Text(stringResource(R.string.route_mode_generate)) }
                    }
                    if (state.mapFirst && state.finderMode == FinderMode.SAVED && highlighted == null && !state.busy) {
                        Text(stringResource(if (state.savedFailed) R.string.finder_saved_failed else R.string.finder_saved_empty))
                        if (state.savedFailed) OutlinedButton(onClick = { session.showSaved() }) { Text(stringResource(R.string.planner_retry)) }
                    }
                    if (state.mapFirst && state.nearbyMode && highlighted == null && !state.busy && state.nearbyLoaded) Text(stringResource(if (state.nearbyFailed) R.string.finder_nearby_failed else R.string.finder_nearby_empty), style = MaterialTheme.typography.bodyMedium)
                    if (state.activity == PlannerActivity.CYCLING) Text(stringResource(R.string.planner_bike_unavailable))
                    else if ((!state.mapFirst || state.finderMode != FinderMode.SAVED && !state.nearbyMode) && state.completed && highlighted == null) Text(stringResource(R.string.planner_no_routes), style = MaterialTheme.typography.bodySmall)
                    if ((!state.mapFirst || state.finderMode != FinderMode.SAVED) && (state.locationUnavailable || (state.completed && highlighted == null))) OutlinedButton(onClick = { searchingVia = false; query = ""; session.loadPlaces() }) { Text(stringResource(R.string.planner_choose_start)) }
                    if (state.locationUnavailable && (!state.mapFirst || state.finderMode != FinderMode.SAVED)) Text(stringResource(R.string.planner_location_unavailable), style = MaterialTheme.typography.bodySmall)
                    if (state.generationUnavailable && highlighted == null && (!state.mapFirst || state.finderMode != FinderMode.SAVED)) Text(stringResource(if (state.rateLimited) R.string.planner_rate_limited else R.string.planner_generation_unavailable), style = MaterialTheme.typography.bodySmall)
                    val useAction: @Composable () -> Unit = {
                        if (highlighted != null) Button(modifier = PlainstrideButtonDefaults.CompactModifier.semantics { contentDescription = context.getString(R.string.finder_use) }, onClick = { acceptCandidate(highlighted.copy(name = session.candidateTitle(highlighted, index + 1, context))) }, enabled = session.canUse(highlighted) && pickingVia == null, contentPadding = PlainstrideButtonDefaults.CompactContentPadding) { Text(stringResource(if (state.mapFirst) R.string.finder_use else R.string.planner_use)) }
                    }
                    val moreAction: @Composable () -> Unit = {
                        val hidden = state.mapFirst && state.nearbyMode && !state.nearbyFailed
                        OutlinedButton(modifier = PlainstrideButtonDefaults.CompactModifier.then(if (hidden) Modifier.alpha(0f).clearAndSetSemantics {} else Modifier), onClick = { if (state.mapFirst && state.nearbyMode) session.loadNearby() else if (state.start == null) { searchingVia = false; query = "" } else session.generate() }, enabled = !hidden && !state.busy && !state.locating && !state.accepting && !state.choosingStart && state.activity != PlannerActivity.CYCLING && !(state.hybridEnabled && state.completed && state.continuationExhausted), contentPadding = PlainstrideButtonDefaults.CompactContentPadding) {
                            Text(stringResource(if (highlighted == null || state.nearbyFailed) R.string.planner_retry else R.string.planner_more))
                        }
                    }
                    if (highlighted == null && (!state.mapFirst || state.finderMode != FinderMode.SAVED && (state.finderMode != FinderMode.CREATE || state.completed) && (!state.nearbyMode || state.nearbyFailed))) moreAction()
                    else if (highlighted != null && !state.mapFirst) PlannerComparisonActions(
                        more = moreAction,
                        pager = { constrained ->
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                                IconButton(onClick = { selectOffset(-1) }, enabled = !state.busy && !state.locating && !state.accepting && index > 0) { Icon(Icons.Outlined.ChevronLeft, stringResource(R.string.planner_previous)) }
                                Text(stringResource(R.string.planner_position, index + 1, state.candidates.size), if (constrained) Modifier.weight(1f, fill = false) else Modifier, style = MaterialTheme.typography.labelLarge)
                                IconButton(onClick = { selectOffset(1) }, enabled = !state.busy && !state.locating && !state.accepting && index < state.candidates.lastIndex) { Icon(Icons.Outlined.ChevronRight, stringResource(R.string.planner_next)) }
                            }
                        },
                        use = {
                            useAction()
                        },
                    )
                    if (!state.mapFirst && highlighted != null && highlighted.source == PlannerSource.GENERATED &&
                        !highlighted.isSaved && !state.explicitPreview && highlighted.id !in savedCandidates
                    ) OutlinedButton(
                        onClick = { saveGenerated(highlighted.copy(name = session.candidateTitle(highlighted, index + 1, context))) },
                        enabled = session.canUse(highlighted), modifier = PlainstrideButtonDefaults.CompactModifier,
                        contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
                    ) { Text(stringResource(R.string.finder_save)) }
                    if (highlighted != null) HorizontalPager(pagerState, verticalAlignment = if (state.mapFirst) Alignment.Top else Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().then(if (state.mapFirst) Modifier.height(summaryMaxHeight - 16.dp).testTag("route.planner.candidates") else Modifier.heightIn(max = summaryMaxHeight)), userScrollEnabled = !state.accepting && !state.busy && !state.locating) { page ->
                        cardDeck.getOrNull(page)?.let { candidate ->
                            if (state.mapFirst) {
                                val settled = settledPlannerCard(page, pagerState.settledPage, pagerState.isScrollInProgress, candidate, cardDeck, state.candidates, state.selected?.id)
                                Column(Modifier.fillMaxSize().testTag("route.planner.card.$page").then(if (settled) Modifier else Modifier.clearAndSetSemantics {}), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        Text(session.candidateTitle(candidate, page + 1, context), Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                        Text(stringResource(R.string.planner_position_compact, page + 1, cardDeck.size), Modifier.clearAndSetSemantics { contentDescription = context.getString(R.string.planner_position, page + 1, cardDeck.size) }, style = MaterialTheme.typography.labelLarge)
                                        Button(modifier = PlainstrideButtonDefaults.CompactModifier.semantics { contentDescription = context.getString(R.string.finder_use) }, onClick = {
                                            val current = session.state.value
                                            if (settledPlannerCard(page, pagerState.settledPage, pagerState.isScrollInProgress, candidate, cardDeck, current.candidates, current.selected?.id) && session.canUse(candidate) && pickingVia == null) {
                                                acceptCandidate(candidate.copy(name = session.candidateTitle(candidate, page + 1, context)))
                                            }
                                        }, enabled = settled && session.canUse(candidate) && pickingVia == null, contentPadding = PlainstrideButtonDefaults.CompactContentPadding) { Text(stringResource(if (state.mapFirst) R.string.finder_use else R.string.planner_use)) }
                                    }
                                    if (state.nearbyMode && state.nearbyFailed) moreAction()
                                    Column(
                                        Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()),
                                        verticalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        val inlineProfile = state.finderMode != FinderMode.SAVED
                                        val profileActive = inlineProfile && settled && !findSheet
                                        val elevation by routeElevation(candidate.points, active = profileActive)
                                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                            FlowRow(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(12.dp),
                                                verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                                CandidateMetrics(candidate, unitSystem, elevation?.gainM)
                                            }
                                            if (state.finderMode == FinderMode.CREATE && candidate.source == PlannerSource.GENERATED &&
                                                !candidate.isSaved && !state.explicitPreview && candidate.id !in savedCandidates
                                            ) {
                                                PlannerIconButton(
                                                    filled = true,
                                                    onClick = {
                                                        val current = session.state.value
                                                        if (settledPlannerCard(page, pagerState.settledPage, pagerState.isScrollInProgress,
                                                                candidate, cardDeck, current.candidates, current.selected?.id)) {
                                                            saveGenerated(candidate.copy(name = session.candidateTitle(candidate, page + 1, context)))
                                                        }
                                                    },
                                                    enabled = settled && session.canUse(candidate),
                                                ) { Icon(Icons.Outlined.Bookmark, stringResource(R.string.finder_save)) }
                                            }
                                        }
                                        if (inlineProfile) elevation?.let {
                                            key(candidate.id, state.finderMode) {
                                                RouteElevationChart(it, unitSystem, compact = true, active = profileActive) {
                                                    if (session.current) session.event(
                                                        if (state.nearbyMode) "planner_card_elevation" else "create_card_elevation",
                                                    )
                                                }
                                            }
                                        }
                                        CandidateContext(candidate, metric, state.enrichmentEnabled)
                                        // A community candidate's attribution is its author, not a map data credit.
                                        if (candidate.source == PlannerSource.COMMUNITY || !inlineProfile) {
                                            candidate.attribution?.takeIf(String::isNotBlank)?.let {
                                                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                            }
                                        }
                                    }
                                }
                            } else Column(Modifier.fillMaxWidth().heightIn(max = summaryMaxHeight).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                CandidateSummary(candidate, session.candidateTitle(candidate, page + 1, context), unitSystem, state.enrichmentEnabled)
                            }
                        }
                    }
                }
            }
        }
        if (state.mapFirst) {
            // The map owns the entire viewport; only interactive overlays consume insets.
            plannerMap(Modifier.fillMaxSize())
            val bottomInsets = overlayInsets.only(WindowInsetsSides.Bottom)
            val frameInsets = overlayInsets.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)
                .union(WindowInsets.ime.only(WindowInsetsSides.Bottom))
            Box(Modifier.fillMaxSize().windowInsetsPadding(frameInsets)) {
                Box(Modifier.fillMaxSize().windowInsetsPadding(bottomInsets)
                    .onGloballyPositioned { overlayBounds = it.boundsInRoot() }) {
                    if (!placingOnMap) Box(Modifier.align(Alignment.TopCenter).onGloballyPositioned { toolbarBounds = it.boundsInRoot() }.testTag("route.planner.toolbar")) {
                        finderToolbar()
                    }
                }
                Surface(
                    modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                        .onGloballyPositioned { panelBounds = it.boundsInRoot() }
                        .testTag("route.planner.bottom_panel"),
                    color = MaterialTheme.colorScheme.surface,
                    shape = MaterialTheme.shapes.large.copy(bottomStart = CornerSize(0.dp), bottomEnd = CornerSize(0.dp)),
                    tonalElevation = 3.dp,
                ) {
                    // Keep the controls and height limit inside the safe area while the surface fills the inset.
                    BoxWithConstraints(Modifier.windowInsetsPadding(bottomInsets), propagateMinConstraints = true) {
                        Column(Modifier.heightIn(max = maxHeight * if (WindowInsets.isImeVisible) .85f else .65f)) {
                            startControls()
                            if (showingProgress && progressInPanel) progressContent(Modifier.padding(horizontal = 12.dp, vertical = 8.dp))
                            Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                                plannerBottomContent()
                            }
                        }
                    }
                }
            }
        } else {
            Column(Modifier.fillMaxSize().then(if (embedded) Modifier else Modifier.windowInsetsPadding(WindowInsets.safeDrawing))) {
                Row(Modifier.fillMaxWidth().padding(end = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.Top) {
                    if (!embedded) PlannerIconButton(filled = false, onClick = { cancel() }, enabled = !state.accepting) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.planner_back)) }
                    FlowRow(
                        Modifier.weight(1f),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        if (!embedded) Text(
                            stringResource(R.string.planner_header_title),
                            Modifier.heightIn(min = 48.dp).wrapContentHeight(Alignment.CenterVertically),
                            style = MaterialTheme.typography.titleLarge,
                        )
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            OutlinedButton(
                                onClick = { distanceDraft = state.targetDistanceM?.let { String.format(java.util.Locale.US, "%.1f", it / divisor) }.orEmpty(); distanceOriginalText = distanceDraft; distanceSheet = true },
                                enabled = !state.accepting,
                                modifier = Modifier.weight(1f, fill = false).then(PlainstrideButtonDefaults.CompactModifier),
                                contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
                            ) {
                                Text(state.targetDistanceM?.let { routeDistance(it, metric, 1) } ?: stringResource(R.string.planner_distance))
                            }
                            PlannerIconButton(filled = false, onClick = { radiusDraft = state.nearbyRadiusM; climbingDraft = state.lessClimbing; shapeDraft = state.shape; waypointDraft = state.waypoints; optionsSheet = true }, enabled = !state.accepting) { Icon(Icons.Outlined.Tune, stringResource(R.string.planner_options)) }
                        }
                    }
                }
                startControls()
                plannerMap(Modifier.fillMaxWidth().weight(1f))
                plannerBottomContent()
            }

        }
        }
    }
    if (findSheet) FindRoutesSheet(
        accountId, state.activity.takeUnless { entry == RouteFinderEntry.SOCIAL }, unitSystem, entry,
        onClose = { findSheet = false },
        onUse = { accepted ->
            acceptRoute(accepted.copy(plannerTargetDistanceM = state.targetDistanceM)).also { didAccept ->
                if (didAccept) findSheet = false
            }
        },
        initialSelection = initialAccepted,
        nearRadiusKm = state.nearbyRadiusM / 1000.0,
    )
    if (importSheet) RouteImportSheet(
        accountId, state.activity, unitSystem, entry, onClose = { importSheet = false },
    )
    if (distanceSheet) ModalBottomSheet(onDismissRequest = { distanceSheet = false }) {
        val meters = if (distanceDraft == distanceOriginalText) state.targetDistanceM else distanceDraft.replace(',', '.').toDoubleOrNull()?.times(divisor)
        PlannerDraftEditor(stringResource(R.string.planner_distance), onCancel = { distanceSheet = false }, doneEnabled = meters != null && meters.isFinite() && meters in 1000.0..50000.0, onDone = {
            if (meters != null) { if (distanceDraft != distanceOriginalText) session.edit(distance = meters); distanceSheet = false; session.event("distance_applied") }
        }) {
            OutlinedTextField(distanceDraft, { distanceDraft = it }, label = { Text(stringResource(if (metric) R.string.planner_distance_km else R.string.planner_distance_mi)) }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true, modifier = Modifier.fillMaxWidth())
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(3,5,10).forEach { distance ->
                FilterChip(selected = distanceDraft.toDoubleOrNull() == distance.toDouble(), onClick = { distanceDraft = distance.toString() }, label = { Text("$distance ${if (metric) "km" else "mi"}") })
            } }

        }
    }
    if (optionsSheet) ModalBottomSheet(onDismissRequest = { optionsSheet = false }) {
        PlannerDraftEditor(stringResource(R.string.planner_options), onCancel = { optionsSheet = false }, onDone = {
            session.applyOptions(waypointDraft,climbingDraft,shapeDraft,radiusDraft); optionsSheet = false
        }) {
            if (state.mapFirst && state.finderMode == FinderMode.NEARBY) {
                Text(stringResource(R.string.finder_radius), style = MaterialTheme.typography.titleSmall)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(5000.0,10000.0,15000.0,25000.0).forEach { radius ->
                    FilterChip(selected = radiusDraft == radius, onClick = { radiusDraft = radius }, label = { Text(routeDistance(radius, metric, if (metric) 0 else 1)) })
                } }
            } else {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected = climbingDraft, onClick = { climbingDraft = !climbingDraft }, label = { Text(stringResource(R.string.planner_less_climbing)) })
                    if (state.hybridEnabled) {
                        FilterChip(selected = shapeDraft == "loop", onClick = { shapeDraft = "loop" }, label = { Text(stringResource(R.string.planner_shape_loop)) })
                        FilterChip(selected = shapeDraft == "outback_allowed", onClick = { shapeDraft = "outback_allowed" }, label = { Text(stringResource(R.string.planner_shape_outback)) })
                    }
                }
                IncludedPlaces(waypointDraft, ::removeDraftWaypoint, ::moveDraftWaypoint)
                if(waypointDraft.size>=5) Text(stringResource(R.string.planner_waypoint_limit),style=MaterialTheme.typography.bodyMedium)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(enabled=waypointDraft.size<5, onClick = { query = ""; optionsSheet = false; searchingVia = true; session.clearSearch(); session.loadPlaces() }) { Text(stringResource(R.string.planner_add_waypoint)) }
                    if (state.enrichmentEnabled) OutlinedButton(onClick = { optionsSheet = false; session.loadNearbyTrails(); showingTrails = true }) { Text(stringResource(R.string.planner_nearby_trails)) }
                }
            }
        }
    }
    if (searchingVia != null) ModalBottomSheet(onDismissRequest = ::closePlacePicker) {
        PlannerInputHeader(stringResource(if (searchingVia == true) R.string.planner_via else R.string.planner_start)) { closePlacePicker() }
        PlannerSheetBody {
            RoutePlaceSearchField(query, ::editPlaceQuery, { session.search(query) }, stringResource(R.string.planner_search),
                Modifier.testTag("route.planner.place.search"))
            if (searchingVia == true) {
                Text(stringResource(R.string.planner_waypoint_help), style = MaterialTheme.typography.bodyMedium)
                IncludedPlaces(waypointDraft, ::removeDraftWaypoint, ::moveDraftWaypoint)
            }
            if (searchingVia == false) OutlinedButton(onClick = ::myLocation) { Text(stringResource(R.string.planner_current)) }
            OutlinedButton(onClick = { session.beginChoosingStart(); session.event("map_opened"); pickingVia = searchingVia; searchingVia = null; optionsSheet = false; session.clearSearch() }) { Text(stringResource(R.string.planner_map)) }
            if (query.isNotBlank()) {
                val via = searchingVia == true
                RoutePlaceSearchResults(placeResults, onRetry = { session.search(query) }) { chooseSearchResult(it, via) }
            } else if (searchingVia == true) {
                if (state.loadingPlaces) LinearProgressIndicator(Modifier.fillMaxWidth())
                Text(stringResource(R.string.planner_recommended_places), style = MaterialTheme.typography.titleSmall)
                state.nearbyPlaces.forEach { place ->
                    TextButton(onClick = { choose(place, true) }) { Text(place.name ?: stringResource(R.string.planner_map_point)) }
                }
            }
        }
    }

    if (showingTrails) ModalBottomSheet(onDismissRequest = { showingTrails = false }) {
        PlannerInputHeader(stringResource(R.string.planner_nearby_trails)) { showingTrails = false }
        PlannerSheetBody {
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

    }
}

@Composable private fun PlannerSheetBody(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding().navigationBarsPadding().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
}
private fun routeDistance(meters: Double, metric: Boolean, decimals: Int = 2): String = String.format(java.util.Locale.getDefault(), "%.$decimals" + "f %s", meters / if (metric) 1000.0 else 1609.344, if (metric) "km" else "mi")
@Composable
private fun CandidateSummary(candidate: PlannerCandidate, title: String, units: MeasurementUnitSystem, enriched: Boolean) {
    Text(title, style = MaterialTheme.typography.titleMedium)
    Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        CandidateMetrics(candidate, units, distanceModifier = Modifier.weight(1f), climbModifier = Modifier.weight(1f))
    }
    CandidateContext(candidate, units == MeasurementUnitSystem.metric, enriched)
}

@Composable
private fun CandidateMetrics(
    candidate: PlannerCandidate,
    units: MeasurementUnitSystem,
    fallbackClimb: Double? = null,
    distanceModifier: Modifier = Modifier,
    climbModifier: Modifier = Modifier,
) {
    Row(distanceModifier, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(Icons.Outlined.Straighten, stringResource(R.string.planner_distance))
        Text(routeDistance(candidate.distanceM, units == MeasurementUnitSystem.metric), style = MaterialTheme.typography.titleMedium)
    }
    Row(climbModifier, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(Icons.Outlined.Terrain, stringResource(R.string.planner_climbing))
        val climb = candidate.elevationGainM?.takeIf(Double::isFinite) ?: fallbackClimb
        Text(climb?.let { formatRouteElevation(it, units) } ?: stringResource(R.string.planner_elevation_unknown),
            style = MaterialTheme.typography.titleMedium)
    }
}

@Composable
private fun CandidateContext(candidate: PlannerCandidate, metric: Boolean, enriched: Boolean) {
    if (candidate.startDisplacementM >= 50) Text(stringResource(R.string.planner_start_displacement, routeDistance(candidate.startDisplacementM, metric)), style = MaterialTheme.typography.bodySmall)
    if (enriched) CrossingEvidence(candidate)
    if (candidate.isSaved) Text(stringResource(R.string.route_discovery_saved), style = MaterialTheme.typography.labelMedium)
    candidate.race?.let { race ->
        Text("${race.year} · ${race.city}", style = MaterialTheme.typography.bodyMedium)
        Text(stringResource(R.string.finder_public_access), style = MaterialTheme.typography.bodySmall)
    }
    candidate.provenance?.trailName?.takeIf { it != candidate.name }?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
}

@Composable private fun CrossingEvidence(candidate: PlannerCandidate) {
    val quality = candidate.quality
    Text(when {
        quality?.coverage == "complete" && quality.mappedCrossings != null -> stringResource(R.string.planner_mapped_crossings, quality.mappedCrossings ?: 0)
        quality?.coverage == "partial" -> stringResource(R.string.planner_partial_crossings)
        else -> stringResource(R.string.planner_unknown_crossings)
    }, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable private fun IncludedPlaces(places:List<PlannerPlace>,onRemove:(Int)->Unit,onMove:(Int,Int)->Unit) {
    places.forEachIndexed { index,place ->
        Column {
            Text("${index+1}. ${place.name ?: stringResource(R.string.planner_map_point)}", style=MaterialTheme.typography.bodyMedium)
            Row(verticalAlignment=Alignment.CenterVertically) {
                IconButton(enabled=index>0,onClick={onMove(index,-1)}) { Icon(Icons.Outlined.ArrowUpward,stringResource(R.string.planner_move_waypoint_up,index+1,place.name ?: stringResource(R.string.planner_map_point))) }
                IconButton(enabled=index<places.lastIndex,onClick={onMove(index,1)}) { Icon(Icons.Outlined.ArrowDownward,stringResource(R.string.planner_move_waypoint_down,index+1,place.name ?: stringResource(R.string.planner_map_point))) }
                IconButton(onClick={onRemove(index)}) { Icon(Icons.Outlined.Close,stringResource(R.string.planner_remove_waypoint,index+1,place.name ?: stringResource(R.string.planner_map_point)),tint=MaterialTheme.colorScheme.error) }
            }
        }
    }
}
@Composable private fun PlannerDraftEditor(title: String, onCancel: () -> Unit, doneEnabled: Boolean = true, onDone: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().imePadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = onCancel) { Text(stringResource(R.string.planner_cancel)) }
            Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            TextButton(onClick = onDone, enabled = doneEnabled) { Text(stringResource(R.string.planner_done)) }
        }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
    }
}

@Composable private fun PlannerInputHeader(title: String, onClose: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        TextButton(onClick = onClose) { Text(stringResource(R.string.planner_close)) }
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
    }
}

/** Match iOS: one action row when it fits; otherwise keep More and Use together below the pager. */
@Composable private fun PlannerComparisonActions(
    more: @Composable () -> Unit, pager: @Composable (Boolean) -> Unit, use: @Composable () -> Unit,
) {
    SubcomposeLayout(Modifier.fillMaxWidth()) { constraints ->
        val gap = 8.dp.roundToPx()
        val contents = listOf<@Composable () -> Unit>(more, { pager(false) }, use)
        val probes = contents.mapIndexed { index, content ->
            subcompose("probe:$index") { Box(Modifier.clearAndSetSemantics {}) { content() } }.single().measure(Constraints())
        }
        if (probes.sumOf { it.width } + gap * 2 <= constraints.maxWidth) {
            val visible = contents.mapIndexed { index, content ->
                subcompose("row:$index") { Box { content() } }.single().measure(Constraints())
            }
            val height = visible.maxOf { it.height }
            layout(constraints.maxWidth, height) {
                visible[0].placeRelative(0, (height-visible[0].height)/2)
                val middle = probes[0].width + gap + (constraints.maxWidth-probes.sumOf { it.width }-gap*2)/2
                visible[1].placeRelative(middle, (height-visible[1].height)/2)
                visible[2].placeRelative(constraints.maxWidth-visible[2].width, (height-visible[2].height)/2)
            }
        } else {
            val navigation = subcompose("stacked:pager") { Box { pager(true) } }.single().measure(Constraints(maxWidth = constraints.maxWidth))
            val buttonWidth = ((constraints.maxWidth-gap)/2).coerceAtLeast(0)
            val moreButton = subcompose("stacked:more") { Box { more() } }.single().measure(Constraints(maxWidth = buttonWidth))
            val useButton = subcompose("stacked:use") { Box { use() } }.single().measure(Constraints(maxWidth = buttonWidth))
            val actionHeight = maxOf(moreButton.height, useButton.height)
            layout(constraints.maxWidth, navigation.height + actionHeight) {
                navigation.placeRelative((constraints.maxWidth-navigation.width)/2, 0)
                moreButton.placeRelative(0, navigation.height+(actionHeight-moreButton.height)/2)
                useButton.placeRelative(constraints.maxWidth-useButton.width, navigation.height+(actionHeight-useButton.height)/2)
            }
        }
    }
}

/** Filled map-first controls share a 40 dp circle and Material's minimum 48 dp target. */
@Composable private fun PlannerIconButton(
    filled: Boolean,
    onClick: () -> Unit,
    enabled: Boolean,
    primary: Boolean = false,
    content: @Composable () -> Unit,
) {
    if (filled) {
        val theme = LocalPlainstrideThemeColors.current
        FilledIconButton(
            onClick = onClick,
            enabled = enabled,
            colors = IconButtonDefaults.filledIconButtonColors(
                containerColor = if (primary) theme.action else MaterialTheme.colorScheme.surfaceContainerHigh,
                contentColor = if (primary) theme.actionForeground else MaterialTheme.colorScheme.onSurface,
            ),
            content = content,
        )
    } else {
        IconButton(onClick = onClick, enabled = enabled, content = content)
    }
}
