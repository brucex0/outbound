package com.plainstride.outbound.feature.social

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.designsystem.MapCoordinate
import com.plainstride.outbound.core.designsystem.PlainstrideRouteMap
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.core.model.activity.SessionFormatting

/** Call with the authorized detail response; discovery summaries do not grant route access. */
@Composable
fun GroupEventRoutePreview(route: ActivityEventRoute, unitSystem: MeasurementUnitSystem = MeasurementUnitSystem.metric) {
    if (!route.usable) return
    val distance = remember(route.points) { route.distanceMeters }
    val points = remember(route.points, route.direction) { route.directedPoints.map { MapCoordinate(it.latitude, it.longitude) } }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.testTag("group.activity.route.preview")) {
        Text(route.name, style = MaterialTheme.typography.titleMedium)
        Text(stringResource(R.string.group_event_route_distance, SessionFormatting.distance(distance, unitSystem).value,
            if (unitSystem == MeasurementUnitSystem.metric) "km" else "mi"), style = MaterialTheme.typography.bodyMedium)
        PlainstrideRouteMap(points,
            Modifier.fillMaxWidth().height(180.dp), interactive = false)
    }
}
