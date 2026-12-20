package com.plainstride.outbound

import com.plainstride.outbound.feature.social.*

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.hilt.navigation.compose.hiltViewModel
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.*
import com.plainstride.outbound.feature.community.planning.*

/** Use the composer’s retained owner, with a planner distinct from the other route entries. */
@Composable
fun GroupEventRoutePicker(
    accountId: String, request: GroupEventRoutePickerRequest, units: MeasurementUnitSystem,
    onSelect: (ActivityEventRoute?) -> Unit, onCancel: () -> Unit,
) {
    val planner: RoutePlannerViewModel = hiltViewModel(key = "group_route_planner")
    val dismiss = { planner.clearSession(); onCancel() }
    val fallbackRouteName = androidx.compose.ui.res.stringResource(com.plainstride.outbound.feature.community.R.string.route_mode_title)
    val initial = remember(accountId, request.selectedRoute) { request.selectedRoute?.asAcceptedPlannerRoute(accountId) }
    Dialog(onDismissRequest = dismiss, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Surface(Modifier.fillMaxSize()) {
            RouteFinderHost(
                accountId, initial?.candidate?.activity ?: PlannerActivity.RUNNING, initial?.plannerTargetDistanceM, units,
                onAccepted = {
                    planner.clearSession()
                    onSelect(it.asActivityEventRoute(request.selectedRoute, fallbackRouteName))
                    true
                },
                onCancel = dismiss, initialAccepted = initial,
                viewModel = planner, initialStart = request.startPlace, entry = RouteFinderEntry.PLANNED_ACTIVITY,
            )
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
