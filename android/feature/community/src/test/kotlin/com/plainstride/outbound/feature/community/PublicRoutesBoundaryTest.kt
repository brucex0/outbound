package com.plainstride.outbound.feature.community

import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.feature.community.planning.*
import org.junit.Assert.*
import org.junit.Test

class PublicRoutesBoundaryTest {
    @Test fun missingPublicCapabilityFailsClosedIndependentlyOfGenerationAndEnrichment() {
        val absent = PlainstrideJson.decodeFromString<RoutePlanningCapabilities>("""{"hybridEnabled":true,"enrichmentEnabled":true}""")
        assertFalse(absent.publicRoutesEnabled)
        val enabled = PlainstrideJson.decodeFromString<RoutePlanningCapabilities>("""{"publicRoutesEnabled":true}""")
        assertTrue(enabled.publicRoutesEnabled)
        assertFalse(enabled.hybridEnabled)
        assertFalse(enabled.enrichmentEnabled)
    }
    private fun trail() = NearbyTrail("public-fixture", "Fixture trail", listOf(
        GeneratedRouteCoordinate(47.67,-122.10), GeneratedRouteCoordinate(47.68,-122.11),
    ), 99999.0, attribution="OpenStreetMap contributors", start=GeneratedRouteCoordinate(47.67,-122.10), accessOffsetM=25.0, section=true)
    @Test fun publicAdoptionUsesActualGeometryAndRetainsSourceAndSectionWithoutWorkoutDistanceGate() {
        val result = requireNotNull(trail().publicTrail(PlannerActivity.WALKING))
        assertTrue(result.section)
        assertEquals("OpenStreetMap contributors",result.candidate.attribution)
        assertEquals(PlannerActivity.WALKING,result.candidate.activity)
        assertEquals("trail",result.candidate.shape)
        assertEquals(canonicalDistance(result.candidate.points),result.candidate.distanceM,0.001)
        assertTrue(result.candidate.distanceM in 1000.0..2000.0)
    }
    @Test fun invalidGeometryAndInvalidAccessOffsetCannotReachPreviewOrAdoption() {
        assertNull(trail().copy(points=listOf(GeneratedRouteCoordinate(47.67,-122.10))).publicTrail(PlannerActivity.RUNNING))
        assertNull(trail().copy(points=listOf(GeneratedRouteCoordinate(Double.NaN,-122.10),GeneratedRouteCoordinate(47.68,-122.11))).publicTrail(PlannerActivity.RUNNING))
        assertNull(trail().copy(accessOffsetM=Double.POSITIVE_INFINITY).publicTrail(PlannerActivity.RUNNING))
    }
}
