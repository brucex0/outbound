package com.plainstride.outbound.feature.community

import android.util.Log
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Place
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.designsystem.*
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.planning.*
import kotlinx.coroutines.flow.collect

@Composable internal fun findRouteMetadata(route: FindRouteSummary, units: MeasurementUnitSystem): String = listOfNotNull(
    route.distanceM?.let { String.format(java.util.Locale.getDefault(),"%.2f %s",it/if(units==MeasurementUnitSystem.metric)1000.0 else 1609.344,if(units==MeasurementUnitSystem.metric)"km" else "mi") }, route.race?.city,
    route.race?.year?.toString(), route.race?.let{stringResource(if(it.distanceCategory=="marathon")R.string.finder_marathon else R.string.finder_half_marathon)},
).joinToString(" · ")

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FindRoutesSheet(
    accountId: String,
    activity: PlannerActivity?,
    units: MeasurementUnitSystem,
    entry: RouteFinderEntry,
    onClose: () -> Unit,
    onUse: (AcceptedPlannerRoute) -> Boolean,
    initialSelection: AcceptedPlannerRoute? = null,
    initialFilter: RouteFindFilter = RouteFindFilter.ALL,
    nearRadiusKm: Double = 10.0,
) {
    val viewModel: FindRoutesViewModel = hiltViewModel(key = "unified_find_sheet_${entry.name}")
    val presentationId = rememberSaveable(accountId, activity, entry) { java.util.UUID.randomUUID().toString() }
    val dismiss = { viewModel.dismiss(presentationId); onClose() }
    ModalBottomSheet(
        onDismissRequest = dismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        properties = ModalBottomSheetProperties(shouldDismissOnBackPress = false),
    ) {
        FindRoutesContent(
            accountId, activity, units, entry, dismiss, { route ->
                onUse(route).also { accepted -> if (accepted) viewModel.dismiss(presentationId) }
            },
            initialSelection, initialFilter, viewModel = viewModel, presentationId = presentationId,
            heightFraction = .93f, allowImport = false, nearRadiusKm = nearRadiusKm,
        )
    }
}

/** Shared search, route detail and Saved management. */
@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3Api::class)
@Composable
fun FindRoutesContent(
    accountId: String,
    activity: PlannerActivity?,
    units: MeasurementUnitSystem,
    entry: RouteFinderEntry,
    onClose: () -> Unit,
    onUse: (AcceptedPlannerRoute) -> Boolean,
    initialSelection: AcceptedPlannerRoute? = null,
    initialFilter: RouteFindFilter = RouteFindFilter.ALL,
    importRequest: Int = 0,
    onExplore: (() -> Unit)? = null,
    onCreate: (() -> Unit)? = null,
    showClose: Boolean = true,
    onInteraction: () -> Unit = {},
    viewModel: FindRoutesViewModel = hiltViewModel(key = "unified_find_routes_${entry.name}"),
    presentationId: String = rememberSaveable(accountId, activity, entry) { java.util.UUID.randomUUID().toString() },
    heightFraction: Float = 1f,
    allowImport: Boolean = true,
    nearRadiusKm: Double = 10.0,
) {
    val observed by viewModel.state.collectAsStateWithLifecycle()
    val state = observed.takeIf { it.ownerId == accountId && it.presentationId == presentationId } ?: FindRoutesState(loading = true)
    val context = LocalContext.current
    val uriHandler = androidx.compose.ui.platform.LocalUriHandler.current
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    val selected = state.selected
    val preview = state.preview
    val showingPreview = selected != null
    val listState = rememberLazyListState()
    var pickingDestination by remember(presentationId) { mutableStateOf(false) }
    fun closeDestination() {
        focus.clearFocus()
        pickingDestination = false
        viewModel.closePlaceSearch(presentationId)
    }
    val closeOrBack = {
        if (showingPreview) viewModel.back()
        else { viewModel.dismiss(presentationId); onClose() }
    }
    var importSheet by rememberSaveable(presentationId) { mutableStateOf(false) }
    val openImport = {
        if (pickingDestination) closeDestination()
        onInteraction()
        focus.clearFocus()
        importSheet = true
    }
    var handledImport by rememberSaveable(accountId) { mutableIntStateOf(0) }
    LaunchedEffect(viewModel, accountId, activity, entry, presentationId) { viewModel.configure(accountId, activity, initialFilter, entry, presentationId) }
    LaunchedEffect(state.ownerId, importRequest) {
        if (allowImport && state.ownerId == accountId && importRequest > handledImport) {
            handledImport = importRequest
            openImport()
        }
    }
    LaunchedEffect(viewModel) {
        viewModel.feedback.collect { Toast.makeText(context, it, Toast.LENGTH_SHORT).show() }
    }
    BackHandler(enabled = !importSheet && (pickingDestination || showClose || showingPreview)) {
        if (pickingDestination) closeDestination() else closeOrBack()
    }

    var reverse by rememberSaveable(presentationId, selected?.identity, preview?.id, initialSelection?.reverse) {
        mutableStateOf(initialSelection?.let {
            preview != null && it.candidate.id == preview.id && it.candidate.source == preview.source && it.reverse
        } == true)
    }
    var confirmRemoval by remember(selected?.identity) { mutableStateOf(false) }
    var rename by remember(selected?.identity) { mutableStateOf<String?>(null) }

    if (pickingDestination && state.ownerId != null) {
        DisposableEffect(viewModel, presentationId) {
            onDispose { viewModel.closePlaceSearch(presentationId) }
        }
        FindDestinationPicker(viewModel.placeSearch, heightFraction, onClose = ::closeDestination) { place ->
            if (viewModel.chooseDestination(place, nearRadiusKm)) {
                closeDestination()
            }
        }
        return
    }

    Column(Modifier.testTag("find.routes.sheet").fillMaxWidth().fillMaxHeight(heightFraction).imePadding()) {
        Row(Modifier.fillMaxWidth().padding(start = 8.dp, end = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            if (showClose || showingPreview) TextButton(onClick = closeOrBack) {
                Text(stringResource(if (showingPreview) R.string.planner_back else R.string.routes_close))
            }
            Text(
                stringResource(when {
                    selected != null -> R.string.finder_route_preview
                    else -> R.string.finder_find
                }),
                Modifier.weight(1f),
                style = MaterialTheme.typography.titleLarge,
            )
            if (!showingPreview && onCreate != null) TextButton(onClick = onCreate) { Text(stringResource(R.string.finder_create)) }
            if (!showingPreview && allowImport) TextButton(onClick = openImport, enabled = state.ownerId != null) {
                Text(stringResource(R.string.finder_import))
            }
        }
        if (!showingPreview) {
            OutlinedTextField(
                value = state.query, onValueChange = { onInteraction(); viewModel.query(it) },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).testTag("find.routes.search"),
                singleLine = true, label = { Text(stringResource(R.string.finder_search_routes)) },
                leadingIcon = { Icon(Icons.Outlined.Search, null) },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { focus.clearFocus(); viewModel.submit() }),
            )
            FlowRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                listOf(
                    RouteFindFilter.ALL to R.string.finder_all,
                    RouteFindFilter.SAVED to R.string.route_discovery_saved,
                    RouteFindFilter.RACES to R.string.finder_race_courses,
                ).forEach { (filter, label) ->
                    FilterChip(selected = state.filter == filter, onClick = {
                        onInteraction()
                        focus.clearFocus()
                        viewModel.setFilter(filter)
                    }, label = { Text(stringResource(label)) })
                }
            }
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                val destination = state.destination
                val pickDestination = {
                    onInteraction()
                    focus.clearFocus()
                    pickingDestination = true
                }
                if (destination == null) {
                    AssistChip(
                        onClick = pickDestination,
                        enabled = state.ownerId != null,
                        label = { Text(stringResource(R.string.finder_near)) },
                        leadingIcon = { Icon(Icons.Outlined.Place, contentDescription = null, Modifier.size(18.dp)) },
                    )
                } else {
                    FilterChip(
                        selected = true,
                        onClick = pickDestination,
                        modifier = Modifier.weight(1f, fill = false),
                        label = {
                            Column(Modifier.padding(vertical = 4.dp)) {
                                Text(stringResource(R.string.finder_near_place, destination.place.name ?: stringResource(R.string.planner_map_point)))
                                destination.place.geographicContext?.let { geography ->
                                    Text(geography, style = MaterialTheme.typography.bodySmall)
                                }
                            }
                        },
                        leadingIcon = { Icon(Icons.Outlined.Place, contentDescription = null, Modifier.size(18.dp)) },
                    )
                    IconButton(onClick = { onInteraction(); viewModel.clearDestination() }) {
                        Icon(Icons.Outlined.Close, stringResource(R.string.finder_near_clear))
                    }
                }
            }
            val rows = state.visibleRoutes
            Box(Modifier.fillMaxWidth().height(4.dp)) { if (state.loading) LinearProgressIndicator(Modifier.fillMaxWidth()) }
            LazyColumn(Modifier.fillMaxWidth().weight(1f), state = listState, contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp)) {
                if (state.failed) item {
                    Text(stringResource(R.string.finder_search_failed))
                    OutlinedButton(onClick = { viewModel.refresh() }) { Text(stringResource(R.string.planner_retry)) }
                }
                if (!state.loading && !state.failed && rows.isEmpty()) item {
                    if (state.saved && state.query.isBlank() && state.destination == null) {
                        Text(stringResource(R.string.finder_saved_empty))
                    } else Text(stringResource(R.string.finder_search_empty))
                }
                items(rows, key = { it.identity }) { route ->
                    Column(
                        Modifier.fillMaxWidth().clickable { onInteraction(); focus.clearFocus(); viewModel.select(route) }
                            .heightIn(min = 48.dp).padding(vertical = 9.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(route.name, style = MaterialTheme.typography.titleMedium)
                        val metadata = findRouteMetadata(route, units)
                        if (metadata.isNotBlank()) Text(metadata, style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    HorizontalDivider()
                }
                if (state.nextCursor != null) item {
                    OutlinedButton(onClick = { viewModel.refresh(more = true) }, enabled = !state.loading) {
                        Text(stringResource(R.string.planner_more))
                    }
                }
                if (onExplore != null) item {
                    TextButton(onClick = onExplore) { Text(stringResource(R.string.finder_explore_routes)) }
                }
            }
        } else Column(
            Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            when {
                selected != null -> {
                    val canonical = preview?.points ?: remember(selected) { selected.previewCoordinates() }
                    val elevation by routeElevation(canonical)
                    FindPreviewMap(if (reverse) canonical.asReversed() else canonical)
                    Text(selected.name, style = MaterialTheme.typography.titleLarge)
                    val metadata = findRouteMetadata(selected, units)
                    if (metadata.isNotBlank()) Text(metadata, style = MaterialTheme.typography.bodyMedium)
                    val climb = if (reverse) preview?.elevationLossM ?: elevation?.lossM
                        else preview?.elevationGainM ?: selected.elevationGainM ?: elevation?.gainM
                    climb?.takeIf(Double::isFinite)?.let {
                        Text(stringResource(R.string.finder_route_climbing, formatRouteElevation(it, units)),
                            style = MaterialTheme.typography.bodyMedium)
                    }
                    elevation?.let {
                        RouteElevationChart(it, units, compact = false, reverse = reverse) {
                            viewModel.intent("find_preview_elevation")
                        }
                    }
                    if (state.resolving) LinearProgressIndicator(Modifier.fillMaxWidth())
                    selected.race?.let { race ->
                        Text(stringResource(when (race.access) {
                            "verified_public" -> R.string.finder_public_access
                            "race_day_only" -> R.string.finder_race_day_access
                            else -> R.string.finder_unknown_access
                        }))
                        race.attribution?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                        if (canonical.isEmpty() && !state.resolving) Text(stringResource(R.string.finder_geometry_unavailable))
                        OutlinedButton(onClick = {
                            runCatching { uriHandler.openUri(race.sourceUrl) }.onFailure {
                                Log.w("PlainstrideRoutes", "race_source_link failed type=${it.javaClass.simpleName}")
                                Toast.makeText(context, R.string.route_action_failed, Toast.LENGTH_SHORT).show()
                            }
                        }) { Text(stringResource(R.string.finder_organizer_map)) }
                    }
                    if (!state.resolving && preview == null && selected.race == null) {
                        Text(stringResource(R.string.route_library_detail_unavailable_title))
                    }
                    if (preview != null && selected.race == null) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Switch(checked = reverse, onCheckedChange = { reverse = it },
                                modifier = Modifier.semantics { contentDescription = context.getString(R.string.finder_reverse) })
                            Text(stringResource(R.string.finder_reverse))
                        }
                    }
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        if (preview != null) Button(onClick = {
                            viewModel.use(preview, reverse, onUse)
                        }, enabled = !state.changing) { Text(stringResource(R.string.finder_use)) }
                        if (selected.isSaved && !state.resolving) {
                            val privateRoute = selected.source == "imported" || selected.source == "generated"
                            if (privateRoute) OutlinedButton(onClick = { rename = selected.name }, enabled = !state.changing) {
                                Text(stringResource(R.string.finder_rename))
                            }
                            OutlinedButton(onClick = {
                                if (privateRoute || selected.isOwner) confirmRemoval = true else viewModel.removeSelected()
                            }, enabled = !state.changing) {
                                Text(stringResource(if (privateRoute || selected.isOwner) R.string.finder_delete else R.string.finder_remove_saved))
                            }
                        }
                    }
                }
            }
        }
    }
    if (confirmRemoval) AlertDialog(
        onDismissRequest = { confirmRemoval = false },
        title = { Text(stringResource(R.string.finder_delete_title)) },
        text = { Text(stringResource(if (selected?.isOwner == true) R.string.route_library_remove_published_confirmation_message else R.string.route_import_delete_confirmation_message)) },
        confirmButton = { TextButton(onClick = { confirmRemoval = false; viewModel.removeSelected() }) { Text(stringResource(R.string.finder_delete)) } },
        dismissButton = { TextButton(onClick = { confirmRemoval = false }) { Text(stringResource(R.string.planner_cancel)) } },
    )
    if (importSheet) RouteImportSheet(
        accountId, activity ?: PlannerActivity.RUNNING, units, entry,
        onClose = { importSheet = false },
        onSaved = {
            viewModel.back()
            viewModel.setFilter(RouteFindFilter.SAVED, clearQuery = true)
        },
    )
    rename?.let { name ->
        AlertDialog(
            onDismissRequest = { rename = null },
            title = { Text(stringResource(R.string.finder_rename)) },
            text = { OutlinedTextField(value = name, onValueChange = { rename = it.take(120) }, singleLine = true) },
            confirmButton = { TextButton(onClick = { rename = null; viewModel.renameSelected(name) }, enabled = name.isNotBlank()) {
                Text(stringResource(R.string.finder_save_name))
            } },
            dismissButton = { TextButton(onClick = { rename = null }) { Text(stringResource(R.string.planner_cancel)) } },
        )
    }
}

@Composable
private fun FindDestinationPicker(
    search: RoutePlaceSearch,
    heightFraction: Float,
    onClose: () -> Unit,
    onSelect: (PlannerPlace) -> Unit,
) {
    var query by remember { mutableStateOf("") }
    val results by search.state.collectAsStateWithLifecycle()
    Column(Modifier.fillMaxWidth().fillMaxHeight(heightFraction).statusBarsPadding().imePadding()) {
        Row(Modifier.fillMaxWidth().padding(start = 8.dp, end = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            TextButton(onClick = onClose) { Text(stringResource(R.string.planner_cancel)) }
            Text(stringResource(R.string.finder_near_title), Modifier.weight(1f).semantics { heading() },
                style = MaterialTheme.typography.titleLarge)
        }
        Column(
            Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            RoutePlaceSearchField(
                query,
                onQueryChange = { query = it.take(200); search.search(query) },
                onSubmit = { search.search(query) },
                label = stringResource(R.string.finder_near_prompt),
                modifier = Modifier.testTag("find.routes.near.search"),
            )
            RoutePlaceSearchResults(results, onRetry = { search.search(query) }, onSelect = onSelect)
        }
    }
}

@Composable
fun RouteFilePreview(route: CommunityRoute, units: MeasurementUnitSystem) {
    val points = remember(route) { route.asPlannerCandidate()?.points.orEmpty() }
    FindPreviewMap(points)
    Text(route.name, style = MaterialTheme.typography.titleLarge)
    Text(findRouteMetadata(route.findSummary(), units))
    Text(stringResource(R.string.route_library_imported_device_private), style = MaterialTheme.typography.bodyMedium)
}

@Composable
internal fun FindPreviewMap(points: List<PlannerCoordinate>) {
    if (points.isNotEmpty()) {
        PlainstrideRouteMap(points.map { MapCoordinate(it.latitude, it.longitude) }, Modifier.fillMaxWidth().height(240.dp))
    }
}
