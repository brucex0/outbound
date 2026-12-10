package com.plainstride.outbound.core.model

import com.plainstride.outbound.core.model.activity.*
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class IndoorWorkoutTest {
    @Test fun coarseCellsContainLocationAndStayPublicAtEdges() {
        for (lat in listOf(-90.0, -89.97, -85.0, 0.0, 47.67342, 85.0, 89.97, 90.0)) {
            for (lon in listOf(-180.0, -122.12345, 0.0, 180.0)) {
                val area = IndoorWorkoutArea.coarsened(IndoorWorkoutLocation(lat, lon, 5.0, "private"))!!
                assertTrue(area.isValid)
                assertTrue(lat >= area.south - 1e-10 && lat <= area.north + 1e-10)
                assertTrue(lon >= area.west && lon <= area.east)
                assertTrue((area.north - area.south) * 111000 >= 2199)
                val publicJson = Json.encodeToString(IndoorWorkoutArea.serializer(), area)
                assertFalse(publicJson.contains("capturedAt"))
                assertFalse(publicJson.contains("horizontalAccuracy"))
                assertFalse(publicJson.contains("47.67342"))
            }
        }
        assertNull(IndoorWorkoutArea.coarsened(IndoorWorkoutLocation(Double.NaN, 0.0, 5.0, "private")))
    }

    @Test fun indoorIdentitySurvivesRoundTripAndMalformedLocation() {
        fun saved(metadata: String) = SavedActivity(id = "id", accountId = "account", type = ActivityType.cycling,
            title = "ride", createdAt = "", startedAt = "", endedAt = "", durationSecs = 300,
            distanceM = 0.0, localUpdatedAt = "", indoorJson = metadata)
        for (metadata in listOf("{\"isIndoor\":true}", "{\"indoor\":true}",
            "{\"isIndoor\":true,\"workoutLocation\":{\"latitude\":0}}")) {
            val recovered = Json.decodeFromString(SavedActivity.serializer(), Json.encodeToString(SavedActivity.serializer(), saved(metadata)))
            assertTrue(recovered.indoorMetadata()!!.isIndoor)
            assertNull(recovered.indoorMetadata()!!.workoutLocation)
        }
        assertFalse(saved("{\"isIndoor\":false}").indoorMetadata()!!.isIndoor)
    }
}
