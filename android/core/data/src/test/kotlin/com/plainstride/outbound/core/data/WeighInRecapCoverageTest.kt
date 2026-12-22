package com.plainstride.outbound.core.data

import com.plainstride.outbound.core.model.weight.WeighIn
import com.plainstride.outbound.core.model.weight.WeighInPage
import java.time.LocalDate
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class WeighInRecapCoverageTest {
    private val today = LocalDate.parse("2026-12-21")
    private val reading = WeighIn(UUID.randomUUID(), today.minusDays(1), 72000, 1, false)
    private val page = WeighInPage(listOf(reading), reading.day)

    @Test fun cacheAndFailedOrExpiredHistoryDoNotProveAbsence() {
        assertNull(WeighInHistory(page).emptyDayExpiry(today, now = 2_000))
        val fresh = WeighInHistory(page, refreshedAt = 1_000)
        assertEquals(61_000L, fresh.emptyDayExpiry(today, now = 60_999))
        assertNull(fresh.emptyDayExpiry(today, now = 61_000))
        assertNull(fresh.copy(failure = WeighInHistory.Failure.HISTORY).emptyDayExpiry(today, now = 2_000))
        assertEquals(
            61_000L,
            fresh.copy(failure = WeighInHistory.Failure.OLDER).emptyDayExpiry(today, now = 2_000),
        )
    }

    @Test fun aCoveredDayMustBeEmptyAndAChangedPageNeedsNewProof() {
        val fresh = WeighInHistory(page, refreshedAt = 1_000)
        assertNull(fresh.emptyDayExpiry(reading.day, now = 2_000))
        assertNull(fresh.emptyDayExpiry(reading.day.minusDays(1), now = 2_000))
        val updated = WeighInPage(listOf(reading.copy(day = today), reading), null)
        assertNull(fresh.copy(page = updated).emptyDayExpiry(today, now = 2_000))
        assertNull(WeighInHistory(updated).emptyDayExpiry(today.minusDays(2), now = 2_000))
    }
}
