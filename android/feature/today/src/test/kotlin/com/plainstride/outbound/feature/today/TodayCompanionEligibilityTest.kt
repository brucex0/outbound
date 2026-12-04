package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.Modality
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TodayCompanionEligibilityTest {
    @Test fun restAndNoPlanAllowPreselectionWithoutAPrescription() {
        assertTrue(TodayActivityChoice.PLANNED.isCompanionEligible(null, true))
        // Explicit rest takes precedence over any non-launchable recommendation.
        Modality.entries.forEach { assertTrue(TodayActivityChoice.PLANNED.isCompanionEligible(it, true)) }
    }

    @Test fun actualPrescriptionsRetainTheirEligibility() {
        Modality.entries.forEach { modality ->
            val eligible = TodayActivityChoice.PLANNED.isCompanionEligible(modality, false)
            if (modality in setOf(Modality.run, Modality.walk, Modality.bike)) assertTrue(eligible)
            else assertFalse(eligible)
        }
        // Missing/loading/completed context does not implicitly allow preselection.
        assertFalse(TodayActivityChoice.PLANNED.isCompanionEligible(null, false))
    }

    @Test fun selectingAManualSportRetainsPreselectionRegardlessOfPlan() {
        TodayActivityChoice.entries.filter { it != TodayActivityChoice.PLANNED }.forEach { sport ->
            assertTrue(sport.isCompanionEligible(null, false))
            Modality.entries.forEach { assertTrue(sport.isCompanionEligible(it, false)) }
        }
    }
}
