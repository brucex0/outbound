package com.plainstride.outbound.core.model

import com.plainstride.outbound.core.model.activity.*
import org.junit.Assert.*
import org.junit.Test

class WearSessionPolicyTest {
    private fun session(owner: SessionOwner, id: String = "session", start: Long = 1_000_000, phase: SessionPhase = SessionPhase.ACTIVE) =
        SessionStateEnvelope(id, owner, phase, 10, start, 600, 1_000.0, updatedAtEpochMs = start + 600_000)
    @Test fun phoneFirstWatchControlsRetainCanonicalOwnerAndId() {
        val phone = session(SessionOwner.PHONE)
        for (command in listOf(SessionProtocolCommand.START, SessionProtocolCommand.PAUSE, SessionProtocolCommand.RESUME, SessionProtocolCommand.FINISH)) {
            val sent = WearSessionPolicy.command(phone, command, "command", "unused", 2_000_000)
            assertEquals(phone.sessionId, sent.sessionId); assertEquals(SessionOwner.PHONE, sent.owner)
        }
    }
    @Test fun watchFirstControlsRemainWatchOwned() {
        val watch = session(SessionOwner.WATCH)
        assertEquals(SessionOwner.WATCH, WearSessionPolicy.command(watch, SessionProtocolCommand.FINISH, "cmd", "unused", 0).owner)
    }
    @Test fun newWatchWorkoutAfterFinishUsesFreshIdentity() {
        val sent = WearSessionPolicy.command(session(SessionOwner.WATCH, phase = SessionPhase.FINISHED), SessionProtocolCommand.START, "cmd", "new", 0)
        assertEquals("new", sent.sessionId); assertEquals(1, sent.revision)
    }
    @Test fun activeOverlappingStartsConvergeButCompletedOrIncompatibleDoNot() {
        val phone = session(SessionOwner.PHONE, "phone")
        val watch = session(SessionOwner.WATCH, "watch", start = phone.startedAtEpochMs + 30_000)
        assertTrue(WearSessionPolicy.canJoinPhoneOwner(phone, watch))
        assertFalse(WearSessionPolicy.canJoinPhoneOwner(phone, watch.copy(startedAtEpochMs = phone.startedAtEpochMs + 30_001)))
        assertFalse(WearSessionPolicy.canJoinPhoneOwner(phone, watch.copy(phase = SessionPhase.FINISHED)))
        assertFalse(WearSessionPolicy.canJoinPhoneOwner(phone, watch.copy(isIndoor = true)))
        assertFalse(WearSessionPolicy.canJoinPhoneOwner(phone, watch.copy(activityType = ActivityType.walking)))
    }
    @Test fun heartRateAverageCountsUniqueValidReadingsAcrossRepeatedBatches() {
        val first = WearHeartRateStatistics().adding(listOf(1L to 100.0, 2L to 140.0, 2L to 140.0))
        val repeated = first.adding(listOf(1L to 100.0, 2L to 140.0, 3L to 180.0, 4L to Double.NaN, 5L to 400.0))
        assertEquals(3, repeated.count); assertEquals(140.0, repeated.average!!, 0.001); assertEquals(180.0, repeated.maximum!!, .001)
        assertEquals(repeated, repeated.adding(listOf(1L to 100.0, 2L to 140.0)))
        assertNull(WearHeartRateStatistics().average)
    }
}
