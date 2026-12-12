package com.plainstride.outbound.feature.social

import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Test

class TodayGroupParticipationTest {
    private val now = Instant.parse("2026-12-11T12:00:00Z")
    private val event = SocialEvent(id = "selected", name = "Run", startsAt = now.toString(), joined = true)
    private fun eligible(event: SocialEvent) = event.isEligibleForTodayRecording(emptySet(), now, ZoneOffset.UTC)

    @Test fun selectedEventRemainsEligibleWhenAnotherCardAppearsFirst() {
        val events = listOf(event.copy(id = "first"), event)
        assertEquals("selected", events.firstOrNull { it.id == "selected" && eligible(it) }?.id)
    }
    @Test fun selectionCannotAttachClosedCompletedExpiredOrIneligibleEvents() {
        for (candidate in listOf(event.copy(closedAt = now.toString()), event.copy(currentUserOutcome = "completed"),
            event.copy(status = "cancelled"), event.copy(joined = false, canParticipate = false),
            event.copy(startsAt = now.minusSeconds(86400).toString()), event.copy(kind = "adhoc", endsAt = now.toString()))) assertFalse(eligible(candidate))
        assertFalse(event.isEligibleForTodayRecording(setOf(event.id), now, ZoneOffset.UTC))
        assertTrue(eligible(event.copy(joined = false, canParticipate = true)))
        assertTrue(eligible(event.copy(status = "active", startsAt = now.minusSeconds(86400).toString())))
        val adHoc = event.copy(kind = "adhoc", endsAt = now.plusSeconds(300).toString())
        assertFalse(eligible(adHoc))
        assertTrue(eligible(adHoc.copy(capabilities = EventCapabilities(mapJoin = true))))
        assertFalse(eligible(adHoc.copy(joined = false, canParticipate = true, capabilities = EventCapabilities(mapJoin = true))))
    }
}
