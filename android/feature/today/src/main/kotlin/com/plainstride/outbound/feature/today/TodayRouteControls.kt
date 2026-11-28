package com.plainstride.outbound.feature.today

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material.icons.filled.Sync
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.designsystem.MapCoordinate
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import kotlin.math.*

internal fun routePointDistance(a: MapCoordinate, b: MapCoordinate): Double {
    val lat1 = Math.toRadians(a.latitude)
    val lat2 = Math.toRadians(b.latitude)
    val delta = Math.toRadians(b.longitude - a.longitude)
    val haversine = sin((lat2 - lat1) / 2).pow(2) + cos(lat1) * cos(lat2) * sin(delta / 2).pow(2)
    return 12742000 * asin(sqrt(haversine.coerceIn(0.0, 1.0)))
}

@Composable
internal fun SelectedRoutePill(route: TodayRouteSelection, modifier: Modifier, onChange: () -> Unit, onRemove: () -> Unit,
    onDirectionChanged: (Boolean) -> Unit, goalMeters: Double? = null, units: MeasurementUnitSystem = MeasurementUnitSystem.metric,
) {
    var showsDetails by rememberSaveable(route.id) { mutableStateOf(false) }
    val distance = route.distanceLabel.replace(Regex("(?<=\\d)[\\s\\u00a0\\u202f]+(?=[\\p{L}])"), "").replace(Regex("([.,])0(?=[\\p{L}])"), "")
    Surface(onClick = { showsDetails = true }, modifier = modifier, shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surface.copy(alpha = .96f)) {
        Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(route.name, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.titleSmall)
            Text(distance, style = MaterialTheme.typography.titleSmall)
        }
    }
    val routeMeters = route.distanceMeters
    val advisory = if (goalMeters != null && goalMeters.isFinite() && goalMeters > 0 && routeMeters.isFinite() && routeMeters > 0 && abs(goalMeters - routeMeters) > max(500.0, routeMeters * .1)) {
        val goal = todayGoalDistance(goalMeters, units)
        val remainder = routeAdvisoryDistance(abs(goalMeters - routeMeters), units)
        when {
            goalMeters > routeMeters && route.points.size > 1 && routePointDistance(route.points.first(), route.points.last()) <= 20 && goalMeters / routeMeters < Long.MAX_VALUE -> {
                val loops = floor(goalMeters / routeMeters).toLong()
                val remaining = goalMeters - loops * routeMeters
                if (remaining < .01) stringResource(R.string.today_route_goal_loops, loops, goal)
                else stringResource(R.string.today_route_goal_loops_remaining, loops, routeAdvisoryDistance(remaining, units), goal)
            }
            goalMeters > routeMeters -> stringResource(R.string.today_route_goal_after, remainder, goal)
            else -> stringResource(R.string.today_route_goal_before, goal, remainder)
        }
    } else null
    if (showsDetails) AlertDialog(onDismissRequest = { showsDetails = false }, title = { Text(route.name) }, text = {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(route.distanceLabel, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally)) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    FilledTonalIconToggleButton(checked = route.reverse, onCheckedChange = onDirectionChanged, modifier = Modifier.size(48.dp)) { Icon(Icons.Default.SwapHoriz, stringResource(R.string.today_route_reverse)) }
                    Text(stringResource(R.string.today_route_reverse), style = MaterialTheme.typography.labelMedium)
                }
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    FilledTonalIconButton(onClick = { showsDetails = false; onChange() }, modifier = Modifier.size(48.dp)) { Icon(Icons.Default.Sync, stringResource(R.string.today_change_route)) }
                    Text(stringResource(R.string.today_change_route), style = MaterialTheme.typography.labelMedium)
                }
                FilledTonalIconButton(onClick = { showsDetails = false; onRemove() }, modifier = Modifier.size(48.dp)) {
                    Icon(Icons.Default.Delete, stringResource(R.string.today_remove_route), tint = MaterialTheme.colorScheme.error)
                }
            }
            if (advisory != null) Text(advisory, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }, confirmButton = { TextButton(onClick = { showsDetails = false }) { Text(stringResource(R.string.today_done)) } })
}


@Composable
private fun routeAdvisoryDistance(meters: Double, units: MeasurementUnitSystem): String {
    val threshold = if (units == MeasurementUnitSystem.metric) 1000.0 else 1609.344
    val small = meters < threshold
    val value = if (!small) meters / threshold else if (units == MeasurementUnitSystem.metric) meters else meters / .3048
    val formatted = java.text.NumberFormat.getNumberInstance().apply { maximumFractionDigits = if (small) 0 else 2 }.format(if (small) value.coerceAtLeast(1.0) else value)
    val label = stringResource(if (small) {
        if (units == MeasurementUnitSystem.metric) R.string.today_goal_unit_meters else R.string.today_goal_unit_feet
    } else if (units == MeasurementUnitSystem.metric) R.string.today_goal_unit_km else R.string.today_goal_unit_mi)
    return stringResource(R.string.today_goal_distance_advisory, formatted, label)
}
