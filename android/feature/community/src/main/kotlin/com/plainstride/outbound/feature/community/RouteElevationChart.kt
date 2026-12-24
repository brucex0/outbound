package com.plainstride.outbound.feature.community

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.onVisibilityChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.core.model.activity.SessionFormatting
import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import com.plainstride.outbound.feature.community.planning.RouteElevationProfile
import com.plainstride.outbound.feature.community.planning.projectRouteElevation
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun routeElevation(
    points: List<PlannerCoordinate>,
    active: Boolean = true,
): State<RouteElevationProfile?> {
    val result = remember(points) { mutableStateOf<RouteElevationProfile?>(null) }
    LaunchedEffect(points, active) {
        if (active && result.value == null && points.size > 1) {
            result.value = withContext(Dispatchers.Default) { projectRouteElevation(listOf(points)) }
        }
    }
    return result
}

@Composable
internal fun RouteElevationChart(
    profile: RouteElevationProfile,
    units: MeasurementUnitSystem,
    compact: Boolean,
    reverse: Boolean = false,
    active: Boolean = true,
    onVisible: () -> Unit,
) {
    val title = stringResource(R.string.finder_elevation_profile)
    val minimum = formatRouteElevation(profile.minimumM, units)
    val maximum = formatRouteElevation(profile.maximumM, units)
    val distance = formatProfileDistance(profile.distanceM, units)
    val range = if (minimum == maximum) {
        stringResource(R.string.finder_elevation_profile_flat, title, maximum, distance)
    } else {
        stringResource(R.string.finder_elevation_profile_range, title, minimum, maximum, distance)
    }
    val lineColor = MaterialTheme.colorScheme.onSurface
    val fillColor = MaterialTheme.colorScheme.primary.copy(alpha = 0.14f)
    val gridColor = MaterialTheme.colorScheme.outlineVariant
    val axisColor = MaterialTheme.colorScheme.onSurfaceVariant
    val axisStyle = MaterialTheme.typography.labelSmall
    val plotHeight = (if (compact) 52.dp else 120.dp) * LocalDensity.current.fontScale.coerceIn(1f, 2f)
    var tracked by remember(profile) { mutableStateOf(false) }
    var visible by remember { mutableStateOf(false) }
    LaunchedEffect(visible, active, profile) {
        if (visible && active && !tracked) {
            tracked = true
            onVisible()
        }
    }

    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        if (!compact) {
            Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleSmall)
        }
        Column(
            Modifier.fillMaxWidth().testTag("route.elevation_profile")
                .clearAndSetSemantics { contentDescription = range }
                .onVisibilityChanged(minFractionVisible = 0.25f) { visible = it },
        ) {
            Row(
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Column(Modifier.height(plotHeight), verticalArrangement = Arrangement.SpaceBetween) {
                    Text(maximum, color = axisColor, style = axisStyle)
                    if (minimum != maximum) Text(minimum, color = axisColor, style = axisStyle)
                }
                Column(Modifier.weight(1f)) {
                    Spacer(
                        Modifier.fillMaxWidth().height(plotHeight)
                            .padding(horizontal = 2.dp)
                            .drawWithCache {
                                val plotTop = size.height * 0.12f
                                val plotBottom = size.height * 0.88f
                                val altitudeRange = profile.maximumM - profile.minimumM
                                val paths = profile.series.map { series ->
                                    val line = Path()
                                    val area = Path()
                                    fun offset(sampleIndex: Int): Offset {
                                        val sample = series[sampleIndex]
                                        val distanceFraction = (sample.distanceM / profile.distanceM).toFloat()
                                        val altitudeFraction = if (altitudeRange == 0.0) .5f
                                            else ((sample.altitudeM - profile.minimumM) / altitudeRange).toFloat()
                                        return Offset(
                                            size.width * (if (reverse) 1 - distanceFraction else distanceFraction),
                                            plotBottom - (plotBottom - plotTop) * altitudeFraction,
                                        )
                                    }
                                    val first = offset(0)
                                    line.moveTo(first.x, first.y)
                                    area.moveTo(first.x, size.height)
                                    series.indices.forEach { index ->
                                        val point = offset(index)
                                        if (index > 0) line.lineTo(point.x, point.y)
                                        area.lineTo(point.x, point.y)
                                    }
                                    area.lineTo(offset(series.lastIndex).x, size.height)
                                    area.close()
                                    area to line
                                }
                                val breaks = profile.series.zipWithNext().mapNotNull { (before, after) ->
                                    val distance = before.last().distanceM
                                    if (distance == after.first().distanceM) {
                                        val fraction = (distance / profile.distanceM).toFloat()
                                        size.width * (if (reverse) 1 - fraction else fraction)
                                    } else null
                                }
                                val breakStyle = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx()))
                                val stroke = Stroke(width = 1.5.dp.toPx(), join = StrokeJoin.Round)
                                onDrawBehind {
                                    if (minimum != maximum) {
                                        drawLine(gridColor, Offset(0f, plotTop), Offset(size.width, plotTop))
                                        drawLine(gridColor, Offset(0f, plotBottom), Offset(size.width, plotBottom))
                                    }
                                    paths.forEach { (area, _) -> drawPath(area, fillColor) }
                                    paths.forEach { (_, line) -> drawPath(line, lineColor, style = stroke) }
                                    breaks.forEach { x ->
                                        drawLine(axisColor, Offset(x, 0f), Offset(x, size.height), pathEffect = breakStyle)
                                    }
                                }
                            },
                    )
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(formatProfileDistance(0.0, units), Modifier.weight(1f), color = axisColor, style = axisStyle)
                        Text(distance, Modifier.weight(1f), color = axisColor, style = axisStyle, textAlign = TextAlign.End)
                    }
                }
            }
        }
    }
}

@Composable
internal fun formatRouteElevation(meters: Double, units: MeasurementUnitSystem): String =
    stringResource(
        if (units == MeasurementUnitSystem.metric) R.string.finder_elevation_meters else R.string.finder_elevation_feet,
        SessionFormatting.elevation(meters, units).value,
    )

@Composable
private fun formatProfileDistance(meters: Double, units: MeasurementUnitSystem): String {
    val value = SessionFormatting.distance(meters, units).value
    val number = java.text.NumberFormat.getNumberInstance(Locale.getDefault()).apply { maximumFractionDigits = 2 }.format(value)
    return stringResource(
        if (units == MeasurementUnitSystem.metric) R.string.finder_distance_kilometers else R.string.finder_distance_miles,
        number,
    )
}
