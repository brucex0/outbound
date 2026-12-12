package com.plainstride.outbound.core.model

import com.plainstride.outbound.core.model.activity.*
import org.junit.Assert.*
import org.junit.Test

class WearRecoveryDuplicateMatcherTest {
    private fun activity(id: String = "a", start: Long = 1_000_000, duration: Int = 600, distance: Double = 1_000.0) = SavedActivity(
        id = id, accountId = "fixture", type = ActivityType.running, title = "Synthetic run", createdAt = "2026-12-11T12:00:00Z",
        startedAt = java.time.Instant.ofEpochSecond(start).toString(), endedAt = java.time.Instant.ofEpochSecond(start + duration).toString(), durationSecs = duration, distanceM = distance, localUpdatedAt = "2026-12-11T12:00:00Z")
    @Test fun exactIdentityIsNotSimilarityAndDistinctOverlapNeedsReview() {
        assertFalse(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(), activity()))
        assertTrue(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(), activity("b", start = 1_000_030)))
    }
    @Test fun disjointWorkoutsAndDifferentSportsDoNotMatch() {
        assertFalse(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(), activity("b", start = 1_000_700)))
        assertFalse(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(), activity("b").copy(type = ActivityType.walking)))
    }
    @Test fun missingDistanceUsesStricterTimeAndDuration() {
        assertTrue(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(distance = 0.0), activity("b", start = 1_000_030)))
        assertFalse(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(distance = 0.0), activity("b", start = 1_000_031)))
        assertFalse(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(distance = 0.0), activity("b", duration = 550)))
    }
    @Test fun overlapUsesActualElapsedIntervalsAndMalformedDatesAreSafe() {
        assertFalse(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(), activity("b").copy(endedAt = java.time.Instant.ofEpochSecond(1_002_000).toString())))
        assertFalse(WearRecoveryDuplicateMatcher.likelyDuplicate(activity(), activity("b").copy(startedAt = "bad")))
    }
}
