package com.plainstride.outbound.core.designsystem

import androidx.compose.ui.unit.IntSize
import com.google.android.gms.maps.model.LatLng
import com.google.android.gms.maps.model.LatLngBounds
import kotlin.math.ln
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class RouteFramingBoundsTest {
    private fun y(latitude: Double): Double {
        val sine = sin(Math.toRadians(latitude))
        return .5 - ln((1 + sine) / (1 - sine)) / (4 * Math.PI)
    }

    @Test fun nativePaddingAndUnavailableViewportKeepOriginalBounds() {
        val bounds = LatLngBounds(LatLng(47.5, -122.4), LatLng(47.6, -122.3))
        assertSame(bounds, routeFramingBounds(bounds, IntSize(400, 800), 60.0, 200.0, 200.0, 48.0))
        assertSame(bounds, routeFramingBounds(bounds, IntSize.Zero, 60.0, 0.0, 200.0, 48.0))
        assertSame(bounds, routeFramingBounds(bounds, IntSize(400, 250), 60.0, 0.0, 200.0, 48.0))
    }

    @Test fun routeKeepsFitScaleWithIndependentAttribution() {
        // Cover both width-constrained and height-constrained route shapes.
        listOf(
            LatLngBounds(LatLng(47.5, -122.6), LatLng(47.51, -122.0)),
            LatLngBounds(LatLng(47.0, -122.4), LatLng(47.6, -122.39)),
            LatLngBounds(LatLng(47.5, 179.7), LatLng(47.6, -179.8)),
        ).forEach { bounds ->
            val framed = routeFramingBounds(bounds, IntSize(400, 800), 60.0, 0.0, 220.0, 48.0)
            val width = (bounds.northeast.longitude - bounds.southwest.longitude + 360) % 360 / 360
            val originalScale = maxOf(width / 304, (y(bounds.southwest.latitude) - y(bounds.northeast.latitude)) / 424)
            val framedScale = maxOf(width / 304, (y(framed.southwest.latitude) - y(framed.northeast.latitude)) / 644)
            assertEquals(originalScale, framedScale, 1e-12)
            assertEquals(220 * originalScale, y(framed.southwest.latitude) - y(bounds.southwest.latitude), 1e-12)
            assertEquals(bounds.northeast, framed.northeast)
            assertEquals(bounds.southwest.longitude, framed.southwest.longitude, 0.0)
        }
    }

    @Test fun polarAndPointBoundsStillContainOriginalRoute() {
        listOf(
            LatLngBounds(LatLng(-89.0, 0.0), LatLng(-87.0, 1.0)),
            LatLngBounds(LatLng(87.0, 0.0), LatLng(89.0, 1.0)),
            LatLngBounds(LatLng(47.5, -122.4), LatLng(47.5, -122.4)),
        ).forEach { bounds ->
            val framed = routeFramingBounds(bounds, IntSize(400, 800), 60.0, 0.0, 220.0, 48.0)
            assertTrue(framed.contains(bounds.southwest))
            assertTrue(framed.contains(bounds.northeast))
        }
    }
}
