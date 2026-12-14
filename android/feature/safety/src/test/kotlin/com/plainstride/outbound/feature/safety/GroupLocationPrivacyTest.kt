package com.plainstride.outbound.feature.safety

import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.feature.social.EventCapabilities
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test

class GroupLocationPrivacyTest {
    private fun run() = GroupRun(
        id = "room", status = "active", locationAuthorizationVersion = 1, creatorUserId = "me", currentUserId = "me",
        startedAt = "2026-12-13T12:00:00Z", expiresAt = "2026-12-14T12:00:00Z",
        activityEventId = "event", activityEventKind = "scheduled", capabilities = EventCapabilities(mapJoin = true),
        participants = listOf("me", "other").map {
            GroupRunParticipant(it, it, it, "active", "2026-12-13T12:00:00Z", GroupRunPoint(47.0, -122.0), GroupRunProgress(300, 500.0))
        },
    )

    @Test fun revokedViewerKeepsRosterButNoCoordinatesOrWorkoutMetrics() {
        val source = run().let { it.copy(participants = it.participants.map { p -> if (p.userId == "me") p.copy(status = "left") else p }) }
        val scrubbed = source.withAuthorizedGroupLocations()
        assertEquals(listOf("me", "other"), scrubbed.participants.map { it.userId })
        assertEquals("active", scrubbed.participants.last().status)
        scrubbed.participants.forEach { assertNull(it.lastLocation); assertNull(it.lastLocationAt); assertNull(it.lastActivitySnapshot) }
    }

    @Test fun inactiveParticipantAndClosedRoomCannotRetainPoints() {
        val source = run().let { it.copy(participants = it.participants.map { p -> if (p.userId == "other") p.copy(status = "left") else p }) }
        assertNotNull(source.withAuthorizedGroupLocations().participants.first().lastLocation)
        assertNull(source.withAuthorizedGroupLocations().participants.last().lastLocation)
        assertTrue(run().copy(eventClosedAt = "2026-12-13T12:01:00Z").withAuthorizedGroupLocations().participants.all { it.lastLocation == null })
        assertTrue(run().copy(capabilities = EventCapabilities()).withAuthorizedGroupLocations().participants.all { it.lastLocation == null })
    }

    @Test fun oldOrUnknownAuthorizationVersionCannotRestoreConsentOrCoordinates() {
        listOf(null, 0, 2).forEach { version ->
            val snapshot = run().copy(locationAuthorizationVersion = version).withAuthorizedGroupLocations()
            assertEquals("left", snapshot.participants.first().status)
            assertTrue(snapshot.participants.all { it.lastLocation == null && it.lastActivitySnapshot == null })
        }
    }

    @Test fun onlyCurrentExplicitAuthorizationCanReportAnActiveMap() {
        assertTrue(run().hasAuthorizedMapConsent())
        assertTrue(run().let { it.copy(participants = it.participants.map { p -> p.copy(status = "stale") }) }.hasAuthorizedMapConsent())
        listOf(null, 0, 2).forEach { assertFalse(run().copy(locationAuthorizationVersion = it).hasAuthorizedMapConsent()) }
        assertFalse(run().copy(status = "expired").hasAuthorizedMapConsent())
        assertFalse(run().copy(eventClosedAt = "2026-12-13T12:01:00Z").hasAuthorizedMapConsent())
        assertFalse(run().copy(capabilities = EventCapabilities()).hasAuthorizedMapConsent())
        assertFalse(run().copy(currentUserId = "another").hasAuthorizedMapConsent())
        assertFalse(run().let { it.copy(participants = it.participants.map { p -> if (p.userId == "me") p.copy(status = "left") else p }) }.hasAuthorizedMapConsent())
    }

    @Test fun persistenceScrubKeepsOnlyRosterContext() {
        val source = run()
        val stored = source.withoutGroupLocations()
        assertEquals(source.activityEventId, stored.activityEventId)
        assertEquals(source.participants.map { it.status }, stored.participants.map { it.status })
        assertTrue(stored.participants.all { it.lastLocation == null && it.lastLocationAt == null && it.lastActivitySnapshot == null })
    }

    @Test fun explicitJoinSendsConsentBody() = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setBody(PlainstrideJson.encodeToString(GroupRun.serializer(), run())))
            val result = createSafetyApi(server.url("/").toString(), OkHttpClient())
                .joinActivityGroupRun("Bearer fixture", "event", GroupMapConsent(true))
            assertTrue(result.isSuccessful)
            val request = server.takeRequest()
            assertEquals("POST", request.method)
            assertEquals("/v1/live/group-runs/activity-events/event", request.path)
            assertEquals("{\"explicitLocationConsent\":true}", request.body.readUtf8())
        } finally { server.shutdown() }
    }
}
