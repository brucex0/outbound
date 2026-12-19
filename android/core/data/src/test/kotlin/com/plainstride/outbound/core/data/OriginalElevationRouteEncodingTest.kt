package com.plainstride.outbound.core.data

import com.plainstride.outbound.core.model.activity.ActivityTrackPoint
import com.plainstride.outbound.core.network.PlainstrideJson
import java.time.Instant
import java.util.zip.GZIPInputStream
import kotlinx.serialization.encodeToString
import org.junit.Assert.assertEquals
import org.junit.Test

class OriginalElevationRouteEncodingTest {
    @Test
    fun streamedGzipKeepsTheOriginalRouteJson() {
        val start = Instant.parse("2026-12-18T00:00:00Z")
        val route = List(20_000) { index ->
            ActivityTrackPoint(
                timestamp = start.plusSeconds(index.toLong()).toString(),
                latitude = 47.5 + index / 1_000_000.0,
                longitude = -122.3,
                altitude = if (index % 2 == 0) 100.5 else null,
                verticalAccuracy = if (index % 2 == 0) 6.5 else null,
                startsNewSegment = index == 10_000,
            )
        }
        val json = GZIPInputStream(encodeOriginalElevationRoute(route).inputStream()).bufferedReader().use { it.readText() }

        assertEquals(PlainstrideJson.encodeToString(route), json)
        assertEquals(route, PlainstrideJson.decodeFromString<List<ActivityTrackPoint>>(json))
    }
}
