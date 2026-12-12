package com.plainstride.outbound.feature.community

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.designsystem.*
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.planning.PlannerTrail

/** Mirrors the existing route library's map/metrics/explicit-use hierarchy. */
@Composable
internal fun PublicRoutesBrowser(
    state: PublicRoutesState, hasLocation: Boolean, units: MeasurementUnitSystem,
    onClose: () -> Unit, onPreview: (PlannerTrail?) -> Unit, onRetry: () -> Unit, onUse: () -> Unit,
) {
    val back = { if (state.selected != null) onPreview(null) else onClose() }
    BackHandler(onBack = back)
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = back, enabled = !state.accepting) {
                Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.planner_back))
            }
            Text(stringResource(R.string.public_routes_title), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
            com.plainstride.outbound.core.designsystem.ConnectionsAction()
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            val selected = state.selected
            if (selected != null) {
                item {
                    PlainstrideRouteMap(selected.candidate.points.map { MapCoordinate(it.latitude,it.longitude) },
                        Modifier.fillMaxWidth().height(280.dp))
                }
                item { TrailSummary(selected,units) }
                item {
                    Button(onClick = onUse, enabled = !state.accepting) {
                        if (state.accepting) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                        else Text(stringResource(R.string.route_library_action_use_selection))
                    }
                }
            } else if (state.loading) {
                item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
                item { Text(stringResource(R.string.public_routes_loading)) }
            } else if (!hasLocation) {
                item { Text(stringResource(R.string.public_routes_location)) }
            } else if (state.failed) {
                item { Text(stringResource(R.string.public_routes_failed)) }
                item { OutlinedButton(onClick = onRetry) { Text(stringResource(R.string.route_library_detail_retry)) } }
            } else if (!state.coverageAvailable || state.trails.isEmpty()) {
                item { Text(stringResource(if (state.coverageAvailable) R.string.public_routes_empty else R.string.public_routes_coverage)) }
            } else {
                items(state.trails,key = { it.candidate.id }) { trail ->
                    Card(Modifier.fillMaxWidth().clickable { onPreview(trail) }) {
                        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) { TrailSummary(trail,units) }
                    }
                }
            }
        }
    }
}

@Composable private fun TrailSummary(trail: PlannerTrail, units: MeasurementUnitSystem) {
    val name = trail.candidate.name ?: stringResource(R.string.public_routes_unnamed)
    Text(if (trail.section) stringResource(R.string.planner_trail_section,name) else name, style = MaterialTheme.typography.titleMedium)
    Text(publicDistance(trail.candidate.distanceM,units), style = MaterialTheme.typography.bodyMedium)
    trail.candidate.attribution?.let { Text(it,style = MaterialTheme.typography.bodySmall,color = MaterialTheme.colorScheme.onSurfaceVariant) }
    Text(stringResource(R.string.planner_trail_access,publicDistance(trail.accessOffsetM,units)),style = MaterialTheme.typography.bodySmall,color = MaterialTheme.colorScheme.onSurfaceVariant)
}
private fun publicDistance(meters: Double, units: MeasurementUnitSystem) = String.format(java.util.Locale.getDefault(),"%.1f %s",
    meters / if (units == MeasurementUnitSystem.metric) 1000.0 else 1609.344, if (units == MeasurementUnitSystem.metric) "km" else "mi")
