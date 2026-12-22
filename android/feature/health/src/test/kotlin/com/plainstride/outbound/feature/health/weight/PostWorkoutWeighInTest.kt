package com.plainstride.outbound.feature.health.weight

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PostWorkoutWeighInTest {
    @Test fun mondayResetUsesTheAccountDayAndDoesNotReplayAnAlreadySeenOrHiddenWeek() {
        val now = Instant.parse("2026-03-09T04:00:00Z")
        val california = ZoneId.of("America/Los_Angeles")
        val shanghai = ZoneId.of("Asia/Shanghai")
        val sunday = WeighInPromptPeriod(now.atZone(california).toLocalDate(), california)
        val monday = WeighInPromptPeriod(now.atZone(shanghai).toLocalDate(), shanghai)
        val lastSeen = LocalDate.parse("2026-03-02")

        assertEquals(lastSeen, sunday.monday)
        assertEquals(LocalDate.parse("2026-03-09"), monday.monday)
        assertFalse(permitsWeighInPrompt(false, lastSeen, sunday))
        assertTrue(permitsWeighInPrompt(false, lastSeen, monday))
        assertFalse(permitsWeighInPrompt(false, monday.monday, sunday))
        assertFalse(permitsWeighInPrompt(true, lastSeen, monday))
        assertTrue(permitsWeighInPrompt(false, null, sunday))
    }
}
