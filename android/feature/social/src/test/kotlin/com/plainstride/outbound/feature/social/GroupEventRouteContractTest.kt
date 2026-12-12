package com.plainstride.outbound.feature.social

import com.plainstride.outbound.core.network.PlainstrideJson
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class GroupEventRouteContractTest {
    private val route = ActivityEventRoute("event-route", "Canal loop", listOf(EventRoutePoint(47.0, -122.0, 4.0), EventRoutePoint(47.01, -122.01, 8.0)), "imported", "reverse")
    private val body = CreateEventBody("Morning run", "2026-12-20T18:00:00Z")
    private fun encoded(body: CreateEventBody) = PlainstrideJson.parseToJsonElement(PlainstrideJson.encodeToString(body)).jsonObject

    @Test fun scheduledRunsSupportRoutesWithoutGroupLinkage() {
        assertTrue(supportsEventRoute("running", "scheduled"))
        assertFalse(supportsEventRoute("running", "adhoc"))
        assertFalse(supportsEventRoute("cycling", "scheduled"))
        assertNull(body.groupId)
        assertNotNull(encoded(body.copy(route = eventRouteMutation(true, true, route, null)))["route"])
    }

    @Test fun unrelatedEditOmitsRouteDespiteEncodeDefaultsAndExplicitNulls() {
        assertFalse(encoded(body).containsKey("route"))
        assertNull(eventRouteMutation(true, false, route, route))
        assertFalse(encoded(body.copy(route = eventRouteMutation(true, false, route, route))).containsKey("route"))
    }
    @Test fun deliberateRemovalSerializesExplicitNullAndNonRunClearsOriginal() {
        assertEquals(JsonNull, encoded(body.copy(route = eventRouteMutation(true, true, null, route)))["route"])
        assertEquals(JsonNull, eventRouteMutation(false, false, route, route))
        assertNull(eventRouteMutation(false, false, null, null))
    }
    @Test fun attachmentRoundTripRetainsCanonicalOrderAltitudeAndDirection() {
        val saved = encoded(body.copy(route = eventRouteMutation(true, true, route, null))).getValue("route")
        val restored = PlainstrideJson.decodeFromJsonElement<ActivityEventRoute>(saved)
        assertEquals(route, restored)
        assertEquals(route.points.reversed(), restored.directedPoints)
        assertEquals(route.points, restored.copy(direction = "forward").directedPoints)
        assertTrue(restored.usable)
    }
    @Test fun invalidGeometryCannotBeFollowed() {
        assertFalse(route.copy(points = listOf(route.points.first())).usable)
        assertFalse(route.copy(points = listOf(EventRoutePoint(Double.NaN, 2.0), route.points.last())).usable)
        assertFalse(route.copy(direction = "unknown").usable)
    }
    @Test fun authorizedDetailDecodesSnapshotAndSummaryCanOmitIt() {
        val detail = buildJsonObject { put("id", "event"); put("title", "Morning run"); put("startsAt", "2026-12-20T18:00:00Z"); put("route", PlainstrideJson.encodeToJsonElement(route)) }
        assertEquals(route, PlainstrideJson.decodeFromJsonElement<SocialEvent>(detail).route)
        assertNull(PlainstrideJson.decodeFromJsonElement<SocialEvent>(JsonObject(detail - "route")).route)
    }
}
