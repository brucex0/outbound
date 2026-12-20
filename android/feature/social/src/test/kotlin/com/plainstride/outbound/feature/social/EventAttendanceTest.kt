package com.plainstride.outbound.feature.social

import com.plainstride.outbound.core.network.ApiResult
import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.core.network.apiCall
import java.time.Instant
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EventAttendanceTest {
    private val start = Instant.parse("2026-12-20T18:00:00Z")
    private val end = start.plusSeconds(3600)
    private val event = SocialEvent(
        id = "fixture-event",
        name = "Fixture run",
        startsAt = start.toString(),
        endsAt = end.toString(),
        joined = true,
        currentUserAttendanceMode = "in_person",
    )

    @Test fun attendanceWindowOpensAtThirtyMinutesBeforeStartAndEndsAtScheduledEnd() {
        val opens = start.minusSeconds(1800)
        assertNull(event.attendanceAction(opens.minusMillis(1)))
        assertEquals(EventAttendanceAction.CHECK_IN, event.attendanceAction(opens))
        assertEquals(EventAttendanceAction.CHECK_IN, event.copy(status = "active").attendanceAction(end.minusMillis(1)))
        assertNull(event.copy(status = "active").attendanceAction(end))
    }

    @Test fun onlyGoingInPersonParticipantsInOpenScheduledOccurrencesHaveActions() {
        listOf(
            event.copy(joined = false),
            event.copy(currentUserAttendanceMode = "virtual"),
            event.copy(currentUserAttendanceMode = null),
            event.copy(closedAt = start.toString()),
            event.copy(status = "cancelled"),
            event.copy(status = "reconciling"),
            event.copy(status = "completed"),
            event.copy(kind = "adhoc"),
            event.copy(endsAt = null),
        ).forEach { assertNull(it.attendanceAction(start)) }
    }

    @Test fun finishedAttendanceHasNoFurtherAction() {
        val arrived = event.copy(currentUserArrivedAt = start.toString())
        assertEquals(EventAttendanceAction.FINISH, arrived.attendanceAction(start))
        assertNull(arrived.copy(currentUserFinishedAt = start.toString()).attendanceAction(start))
        assertNull(event.copy(currentUserFinishedAt = start.toString()).attendanceAction(start))
        assertEquals(
            EventAttendanceAction.CHECK_IN,
            event.copy(currentUserOutcome = "completed").attendanceAction(start),
        )
    }

    @Test fun wireTotalsAreIndependentOfTheVisibleRosterAndGuestsHaveAttendanceStatus() {
        val detail = PlainstrideJson.decodeFromString<SocialEvent>(
            """
            {
              "id":"fixture-event","title":"Fixture run","startsAt":"$start","endsAt":"$end",
              "attendeeCount":9,"arrivedCount":6,"finishedCount":4,
              "currentUserArrivedAt":"$start","currentUserFinishedAt":null,
              "participants":[
                {"person":{"id":"guest:opaque","displayName":"Fixture guest","username":"","avatarUrl":null,"isGuest":true},
                 "arrivedAt":"$start","finishedAt":"$end","outcome":null}
              ]
            }
            """.trimIndent(),
        )
        assertEquals(listOf(9, 6, 4), listOf(detail.attendeeCount, detail.arrivedCount, detail.finishedCount))
        assertEquals(start.toString(), detail.currentUserArrivedAt)
        assertNull(detail.currentUserFinishedAt)
        val guest = detail.participants.single()
        assertTrue(guest.person.isGuest)
        assertEquals(start.toString(), guest.arrivedAt)
        assertEquals(end.toString(), guest.finishedAt)
        assertNull(guest.outcome)
    }

    @Test fun rosterPreviewUsesOneLimitForParticipantAndWeeklyGuestNames() {
        val person = SocialPerson("member", "Member")
        val guest = SocialPerson("guest:browser", "Browser guest", isGuest = true)
        val first = WeeklyRunGuest("weekly-1", "First weekly guest")
        val second = WeeklyRunGuest("weekly-2", "Second weekly guest")
        val roster = event.copy(
            attendeePreview = listOf(person, guest),
            weeklyGuests = WeeklyRunGuests(guestCount = 5, guests = listOf(first, second)),
        ).rosterEntries()
        val expectedPreview = listOf(
            EventRosterEntry.Participant(person, null),
            EventRosterEntry.Participant(guest, null),
            EventRosterEntry.WeeklyGuest(first),
        )
        assertEquals(expectedPreview, roster.rosterPreview(person.id))
        assertEquals(expectedPreview, roster.rosterPreview("unauthorized-viewer"))
        assertEquals(expectedPreview + EventRosterEntry.WeeklyGuest(second), roster)
    }

    @Test fun rosterPreviewKeepsViewerWhenTheyAreOutsideTheFirstThree() {
        val participants = (1..5).map { SocialEventParticipant(SocialPerson("person-$it", "Person $it")) }
        val roster = event.copy(participants = participants, attendeePreview = listOf(participants.first().person)).rosterEntries()
        val expected = participants.map { EventRosterEntry.Participant(it.person, it) }
        assertEquals(expected, roster)
        assertEquals(listOf(expected[0], expected[1], expected[4]), roster.rosterPreview(participants.last().person.id))
    }

    @Test fun attendancePostsUseBearerAndExplicitBooleanBodies() = runBlocking {
        MockWebServer().use { server ->
            val client = OkHttpClient()
            try {
                val api = createSocialApi(server.url("/").toString(), client)
                val bearer = "Bearer fixture-access"
                for (value in listOf(true, false)) {
                    val requests = mapOf<String, suspend () -> ApiResult<Unit>>(
                        "arrival" to { apiCall { api.setEventArrival(bearer, event.id, EventArrivalBody(value)) } },
                        "finish" to { apiCall { api.setEventFinish(bearer, event.id, EventFinishBody(value)) } },
                    )
                    for ((path, send) in requests) {
                        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("""{"ok":true}"""))
                        assertTrue(send() is ApiResult.Success)
                        val request = requireNotNull(server.takeRequest(5, TimeUnit.SECONDS))
                        assertEquals("POST", request.method)
                        assertEquals("/v1/social/activity-events/${event.id}/$path", request.path)
                        assertEquals(bearer, request.getHeader("Authorization"))
                        val field = if (path == "arrival") "arrived" else "finished"
                        assertEquals("""{"$field":$value}""", request.body.readUtf8())
                    }
                }
            } finally {
                client.connectionPool.evictAll()
                client.dispatcher.executorService.shutdown()
            }
        }
    }
}
