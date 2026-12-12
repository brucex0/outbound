package com.plainstride.outbound

import com.plainstride.outbound.feature.social.*

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.*
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.LocalViewModelStoreOwner
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.*
import com.plainstride.outbound.feature.community.planning.*

/** Independent VM store prevents sharing planner state with Today or another composer opening. */
@Composable
fun GroupEventRoutePicker(
    accountId: String, request: GroupEventRoutePickerRequest, unitSystem: MeasurementUnitSystem,
    onSelect: (ActivityEventRoute?) -> Unit, onCancel: () -> Unit,
) {
    val parent = requireNotNull(LocalViewModelStoreOwner.current) as HasDefaultViewModelProviderFactory
    val owner = remember(accountId, parent) {
        object : ViewModelStoreOwner, HasDefaultViewModelProviderFactory {
            override val viewModelStore = ViewModelStore()
            override val defaultViewModelProviderFactory = parent.defaultViewModelProviderFactory
            override val defaultViewModelCreationExtras = parent.defaultViewModelCreationExtras
        }
    }
    DisposableEffect(owner) { onDispose { owner.viewModelStore.clear() } }
    CompositionLocalProvider(LocalViewModelStoreOwner provides owner) {
        GroupEventRoutePickerContent(accountId, request, unitSystem, onSelect, onCancel)
    }
}

@Composable
private fun GroupEventRoutePickerContent(
    accountId: String, request: GroupEventRoutePickerRequest, units: MeasurementUnitSystem,
    onSelect: (ActivityEventRoute?) -> Unit, onCancel: () -> Unit,
) {
    var mode by rememberSaveable { mutableStateOf("generate") }
    var detailId by rememberSaveable { mutableStateOf<String?>(null) }
    val planner: RoutePlannerViewModel = hiltViewModel()
    val libraryModel: PlannerSavedRoutesViewModel = hiltViewModel()
    val detailModel: RouteDestinationViewModel = hiltViewModel()
    val library by libraryModel.library.collectAsStateWithLifecycle()
    val routeScope by libraryModel.routeScope.collectAsStateWithLifecycle()
    val detail by detailModel.detail.collectAsStateWithLifecycle()
    val detailLoading by detailModel.loading.collectAsStateWithLifecycle()
    val fallbackRouteName=androidx.compose.ui.res.stringResource(com.plainstride.outbound.feature.community.R.string.route_mode_title)
    val initial = remember(accountId, request.selectedRoute) { request.selectedRoute?.asAcceptedPlannerRoute(accountId) }
    val initialCommunity = remember(initial) { initial?.candidate?.asCommunityRoute() }
    LaunchedEffect(accountId, request.startPlace) { libraryModel.configure(accountId, java.util.Locale.getDefault().toLanguageTag(), request.startPlace?.coordinate) }
    fun select(route: CommunityRoute?, reverse: Boolean) {
        if (route == null) onSelect(null)
        else route.asPlannerCandidate()?.let { onSelect(AcceptedPlannerRoute(accountId, it, reverse).asActivityEventRoute(request.selectedRoute,fallbackRouteName)) }
    }
    Dialog(onDismissRequest = { if (detailId != null) detailId = null else onCancel() }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            val opened = detailId
            if (opened != null) {
                BackHandler { detailId = null }
                CommunityRouteDetailDestination(accountId, opened, units, onFollow = { route, reverse -> select(route, reverse) },
                    onBack = { detailId = null }, onChanged = { libraryModel.refresh() }, onImportedDelete = { libraryModel.refresh() },
                    selectionMode = true, initialReverse = initial?.reverse == true && initialCommunity?.id == opened, viewModel = detailModel)
            } else {
                BackHandler(onBack = onCancel)
                UnifiedRouteScreen(mode, onMode = { value ->
                    mode = value
                    if (value != "generate") libraryModel.scope(if (value == "nearby") RouteScope.NEARBY else RouteScope.MINE)
                }, onBack = onCancel) {
                    if (mode == "generate") {
                        RoutePlannerScreen(accountId, PlannerActivity.RUNNING, initial?.plannerTargetDistanceM, units,
                            onAccepted = { onSelect(it.asActivityEventRoute(request.selectedRoute,fallbackRouteName)) }, onCancel = onCancel, initialAccepted = initial,
                            embedded = true, viewModel = planner, initialStart = request.startPlace)
                    } else {
                        CommunityRouteScreen(accountId, { route -> detailModel.open(accountId, route) { detailId = it.id } },
                            library, routeScope, libraryModel::scope, libraryModel::refresh, libraryModel::search,
                            routeDetail = detail, routeDetailLoading = detailLoading, onLoadDetail = { detailModel.load(accountId, it) },
                            unitSystem = units, searchQuery = libraryModel.query, selectionMode = true,
                            initialSelection = initialCommunity, initialSelectionReverse = initial?.reverse == true,
                            onSelectRoute = ::select, onDismissSelection = onCancel, embeddedSelection = true,
                            publicRoutesStart = request.startPlace?.coordinate, publicRoutesActivity = PlannerActivity.RUNNING)
                    }
                }
            }
        }
    }
}

private val GroupEventRoutePickerRequest.startPlace: PlannerPlace? get() {
    val lat = latitude ?: return null
    val lon = longitude ?: return null
    return PlannerCoordinate(lat, lon).takeIf { it.valid }?.let { PlannerPlace(it, locationName) }
}

fun ActivityEventRoute.asAcceptedPlannerRoute(accountId: String): AcceptedPlannerRoute? {
    if (!usable) return null
    val coordinates = points.map { PlannerCoordinate(it.latitude, it.longitude, it.altitude) }
    val plannerSource = PlannerSource.entries.firstOrNull { it.name.equals(source, true) } ?: return null
    val candidate = PlannerCandidate(id, plannerSource, name, plannerActivity(activityType.orEmpty()) ?: PlannerActivity.RUNNING,
        coordinates, canonicalDistance(coordinates), elevationGainM, attribution, coordinates.first(), coordinates.first(), routeShape,
        elevationLossM = elevationLossM)
    return AcceptedPlannerRoute(accountId, candidate, direction == "reverse", plannerTargetDistanceM)
}

fun AcceptedPlannerRoute.asActivityEventRoute(original: ActivityEventRoute? = null, fallbackName: String): ActivityEventRoute {
    val points = candidate.points.map { EventRoutePoint(it.latitude, it.longitude, it.altitude) }
    // The planner has a narrower sport model. Preserve the exact snapshot provenance on reselection.
    if (original != null && original.id == candidate.id && original.points == points && original.source.equals(candidate.source.name, true)) {
        return original.copy(direction = if (reverse) "reverse" else "forward", plannerTargetDistanceM = plannerTargetDistanceM ?: original.plannerTargetDistanceM)
    }
    return ActivityEventRoute(
    id = candidate.id, name = candidate.name?.takeIf { it.isNotBlank() } ?: fallbackName,
    points = points,
    source = candidate.source.name.lowercase(), direction = if (reverse) "reverse" else "forward",
    activityType = candidate.activity.name.lowercase(), routeShape = candidate.shape, attribution = candidate.attribution,
    plannerTargetDistanceM = plannerTargetDistanceM, elevationGainM = candidate.elevationGainM, elevationLossM = candidate.elevationLossM,
)
}
