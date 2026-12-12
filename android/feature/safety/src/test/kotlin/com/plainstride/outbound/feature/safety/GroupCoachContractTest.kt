package com.plainstride.outbound.feature.safety

import com.plainstride.outbound.core.network.*
import com.plainstride.outbound.feature.social.EventCapabilities
import com.plainstride.outbound.feature.social.SocialEvent
import com.plainstride.outbound.feature.social.SocialPerson
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.*
import org.junit.Test
import java.time.Instant

class GroupCoachContractTest {
    private val now = Instant.parse("2026-12-11T12:00:00Z")
    private fun event() = SocialEvent(id = "event", name = "Club run", startsAt = now.minusSeconds(3600).toString(), creator = SocialPerson("organizer", "Coach"), currentUserCanCancel = true, capabilities = EventCapabilities())
    private fun participant() = GroupCoachParticipant("participant", "runner", "Runner", "consent:epoch", "sharing", "available", now.minusSeconds(8).toString(), GroupRunPoint(47.0, -122.0, accuracyM = 7.0), GroupRunProgress(300, 500.0))
    private fun snapshot() = GroupCoachSnapshot("event", "Club run", status = "scheduled", serverTime = now.toString(), accessExpiresAt = now.plusSeconds(120).toString(), participants = listOf(participant()))

    @Test fun onlyExactCreatorGetsEntryRegardlessOfManageCapability() {
        assertTrue(groupCoachEligible(event(), "organizer", now))
        assertFalse(groupCoachEligible(event(), "group-admin", now))
        assertFalse(groupCoachEligible(event().copy(creator = null), "organizer", now))
        assertFalse(groupCoachEligible(event().copy(closedAt = now.toString()), "organizer", now))
        assertFalse(groupCoachEligible(event().copy(status = "cancelled"), "organizer", now))
        assertFalse(groupCoachEligible(event().copy(startsAt = now.minusSeconds(8 * 3600).toString()), "organizer", now))
        // Adhoc access is its own deadline, independent of map-join capability.
        assertTrue(groupCoachEligible(event().copy(kind = "adhoc", endsAt = now.plusSeconds(1).toString()), "organizer", now))
        assertFalse(groupCoachEligible(event().copy(kind = "adhoc", endsAt = now.toString()), "organizer", now))
    }

    @Test fun consentAndCoordinateValidationFenceEveryMapPin() {
        assertNotNull(participant().visibleLocation)
        assertNull(participant().copy(locationState = "off").visibleLocation)
        assertNull(participant().copy(locationState = "finished").visibleLocation)
        assertNull(participant().copy(lastLocation = GroupRunPoint(Double.NaN, 1.0)).visibleLocation)
        assertNull(participant().copy(lastLocation = GroupRunPoint(91.0, 1.0)).visibleLocation)
        assertEquals(8L, participant().locationAge(now))
    }

    @Test fun leaseUsesServerIntervalAndMonotonicAgeRatherThanDeviceWallClock() {
        val lease = GroupCoachSnapshotLease(snapshot(), 1_000)
        assertFalse(lease.expired(120_999))
        assertTrue(lease.expired(121_000))
        assertEquals(now.plusSeconds(30), lease.serverNow(31_000))
        assertFalse(lease.preciseSnapshotStale(30_999))
        assertTrue(lease.preciseSnapshotStale(31_000))
        assertTrue(GroupCoachSnapshotLease(snapshot().copy(serverTime = "invalid"), 0).expired(1))
    }

    @Test fun readOutageRedactsPreciseCoordinatesAndMetricsButKeepsSafeRoster() {
        val safe = snapshot().withoutPreciseSnapshots().participants.single()
        assertEquals("runner", safe.userId)
        assertEquals("available", safe.voiceState)
        assertNull(safe.lastLocation)
        assertNull(safe.lastLocationAt)
        assertNull(safe.lastActivitySnapshot)
        assertNull(safe.visibleLocation)
    }

    @Test fun organizerGetUsesExistingEndpointWithoutJoiningOrRecording() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setBody(PlainstrideJson.encodeToString(GroupCoachSnapshot.serializer(), snapshot())))
            val repository = GroupCoachRepository(createSafetyApi(server.url("/").toString(), OkHttpClient()), Tokens())
            val result = repository.read("event", "organizer")
            assertTrue(result is ApiResult.Success)
            val request = server.takeRequest()
            assertEquals("GET", request.method)
            assertEquals("/v1/live/group-runs/activity-events/event/coach-view", request.path)
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun responseFromSupersededAccountIsDiscarded() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setBody(PlainstrideJson.encodeToString(GroupCoachSnapshot.serializer(), snapshot())))
            val tokens = Tokens().apply { stillCurrent = false }
            val repository = GroupCoachRepository(createSafetyApi(server.url("/").toString(), OkHttpClient()), tokens)
            try { repository.read("event", "organizer"); fail("Superseded account response must be cancelled") }
            catch (_: java.util.concurrent.CancellationException) { }
        }
    }

    @Test fun organizerVoiceContractRetainsRoleAndCanonicalRunnerReplyTarget() {
        val room = PlainstrideJson.decodeFromString<VoiceRoom>("""{"id":"room","kind":"group","expiresAt":"2026-12-11T13:00:00Z","isHost":false,"canBroadcast":false,"coachId":"organizer","role":"runner","replyTargetId":"organizer","state":"ready","participants":[{"id":"organizer","displayName":"Coach","role":"coach"}]}""")
        assertEquals("organizer", room.replyTargetId)
        assertEquals("coach", room.participants.single().role)
        assertFalse(room.canBroadcast)
    }

    @Test fun groupHeardRetrySurvivesCoachHandoffWithinAccountAndClipExpiry() {
        val history = GroupVoicePlaybackHistory()
        val receipt = GroupVoicePlaybackHistory.Receipt("group-voice", "clip")
        val expiresAt = now.plusSeconds(120)
        history.bind("organizer")
        history.record("organizer", receipt, expiresAt)

        assertEquals(setOf("clip"), history.playedIds("organizer", receipt.roomId, now))
        assertEquals(listOf(receipt), history.pending("organizer", receipt.roomId, now))
        assertTrue(history.pending("organizer", "another-event", now).isEmpty())
        assertTrue(history.playedIds("runner", receipt.roomId, now).isEmpty())

        history.acknowledge("organizer", receipt)
        assertTrue(history.pending("organizer", receipt.roomId, now).isEmpty())
        assertEquals(setOf("clip"), history.playedIds("organizer", receipt.roomId, now))
        assertTrue(history.playedIds("organizer", receipt.roomId, expiresAt).isEmpty())

        history.record("organizer", receipt, expiresAt)
        history.bind("runner")
        history.record("organizer", receipt, expiresAt)
        history.bind("organizer")
        assertTrue(history.playedIds("organizer", receipt.roomId, now).isEmpty())
    }

    private class Tokens : AccessTokenProvider {
        var stillCurrent = true
        override suspend fun validAccessToken() = "fixture-token"
        override suspend fun validAccessToken(context: AccountRequestContext) = "fixture-token"
        override fun isCurrent(context: AccountRequestContext) = stillCurrent
    }
}
