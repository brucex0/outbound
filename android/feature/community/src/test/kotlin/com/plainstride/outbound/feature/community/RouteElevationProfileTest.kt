package com.plainstride.outbound.feature.community

import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import com.plainstride.outbound.feature.community.planning.distanceBetween
import com.plainstride.outbound.feature.community.planning.projectRouteElevation
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RouteElevationProfileTest {
    @Test
    fun missingAltitudeAdvancesDistanceWithoutConnectingThePlot() = runBlocking {
        val points = listOf(point(0, 20.0), point(1, 35.0), point(2, null), point(3, 100.0), point(4, 96.0))
        val profile = requireNotNull(projectRouteElevation(listOf(points)))
        val step = distanceBetween(points[0], points[1])

        assertEquals(listOf(2, 2), profile.series.map { it.size })
        assertEquals(3 * step, profile.series[1].first().distanceM, 0.001)
        assertEquals(4 * step, profile.distanceM, 0.001)
        assertEquals(20.0, profile.minimumM, 0.0)
        assertEquals(100.0, profile.maximumM, 0.0)
        assertEquals(15.0, profile.gainM, 0.0)
        assertEquals(4.0, profile.lossM, 0.0)
    }

    @Test
    fun segmentBoundariesKeepOneDistanceAndNeverAddTransferClimb() = runBlocking {
        val first = listOf(point(0, 0.0), point(1, 10.0))
        val second = listOf(point(99, 200.0), point(100, 195.0))
        val forward = requireNotNull(projectRouteElevation(listOf(first, second)))
        val reverse = requireNotNull(projectRouteElevation(listOf(second.reversed(), first.reversed())))

        assertEquals(forward.series[0].last().distanceM, forward.series[1].first().distanceM, 0.0)
        assertEquals(forward.distanceM, reverse.distanceM, 0.001)
        assertEquals(10.0, forward.gainM, 0.0)
        assertEquals(5.0, reverse.gainM, 0.0)
        assertEquals(195.0, reverse.series.first().first().altitudeM, 0.0)
    }

    @Test
    fun flatRouteIsPlottableAndInvalidOrIsolatedAltitudesAreNot() = runBlocking {
        assertNull(projectRouteElevation(listOf(listOf(
            point(0, 2.0), point(0, 5.0), point(2, Double.NaN), point(3, 7.0),
        ))))
        val flat = requireNotNull(projectRouteElevation(listOf(listOf(point(0, 7.0), point(1, 7.0)))))
        assertEquals(flat.minimumM, flat.maximumM, 0.0)
        assertEquals(0.0, flat.gainM, 0.0)
    }

    private fun point(index: Int, altitude: Double?) = PlannerCoordinate(0.0, index * 0.001, altitude)
}
