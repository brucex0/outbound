package com.plainstride.outbound.core.model

import com.plainstride.outbound.core.model.activity.ActivitySource
import com.plainstride.outbound.core.model.activity.garminAttribution
import org.junit.Assert.*
import org.junit.Test

class GarminAttributionTest {
    @Test fun preservesValidatedDeviceAndProviderAttribution() {
        assertEquals("Garmin Forerunner 965", ActivitySource(kind = "garmin", deviceName = "Forerunner 965").garminAttribution)
        assertEquals("Garmin Forerunner 965", ActivitySource(kind = "garmin", deviceName = "GARMIN Forerunner 965").garminAttribution)
        for (name in listOf(null, "unknown", "garmin", "n/a", "bad\nmodel", "x".repeat(201))) {
            assertEquals("Garmin", ActivitySource(kind = "garmin", deviceName = name).garminAttribution)
        }
        assertNull(ActivitySource(kind = "health_connect", deviceName = "Garmin").garminAttribution)
    }
}
