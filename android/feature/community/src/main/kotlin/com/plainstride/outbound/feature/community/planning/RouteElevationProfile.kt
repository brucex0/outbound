package com.plainstride.outbound.feature.community.planning

import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.ensureActive

internal data class RouteElevationSample(val distanceM: Double, val altitudeM: Double)

internal data class RouteElevationProfile(
    val series: List<List<RouteElevationSample>>,
    val distanceM: Double,
    val minimumM: Double,
    val maximumM: Double,
    val gainM: Double,
    val lossM: Double,
)

/** Unknown elevations still contribute distance. Different segments never do. */
internal suspend fun projectRouteElevation(segments: List<List<PlannerCoordinate>>): RouteElevationProfile? {
    val context = coroutineContext
    val series = mutableListOf<List<RouteElevationSample>>()
    var samples = mutableListOf<RouteElevationSample>()
    var distance = 0.0
    var gain = 0.0
    var loss = 0.0
    var minimum = Double.POSITIVE_INFINITY
    var maximum = Double.NEGATIVE_INFINITY

    fun finishSeries() {
        if (samples.isEmpty()) return
        if (samples.first().distanceM < samples.last().distanceM) {
            series.add(samples)
            for (sample in samples) {
                minimum = minOf(minimum, sample.altitudeM)
                maximum = maxOf(maximum, sample.altitudeM)
            }
        }
        samples = mutableListOf()
    }

    for (segment in segments) {
        var previous: PlannerCoordinate? = null
        for (point in segment) {
            context.ensureActive()
            if (!point.valid) {
                finishSeries()
                previous = null
                continue
            }
            val step = previous?.let { distanceBetween(it, point) } ?: 0.0
            distance += step
            val altitude = point.altitude?.takeIf(Double::isFinite)
            if (altitude == null) {
                finishSeries()
            } else {
                val last = samples.lastOrNull()
                if (step > 0 && last != null) {
                    gain += (altitude - last.altitudeM).coerceAtLeast(0.0)
                    loss += (last.altitudeM - altitude).coerceAtLeast(0.0)
                }
                samples.add(RouteElevationSample(distance, altitude))
            }
            previous = point
        }
        finishSeries()
    }

    if (series.isEmpty() || !(maximum - minimum).isFinite()) return null
    return RouteElevationProfile(series, distance, minimum, maximum, gain, loss)
}
