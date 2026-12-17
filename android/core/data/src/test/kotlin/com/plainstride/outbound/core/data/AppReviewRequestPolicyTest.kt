package com.plainstride.outbound.core.data

import org.junit.Assert.*
import org.junit.Test

class AppReviewRequestPolicyTest {
    private class Storage : AppReviewMilestoneStorage {
        var ids = emptySet<String>()
        var consumed = false
        var writesSucceed = true
        override fun recordingIds() = ids
        override fun requested() = consumed
        override fun saveRecordingIds(ids: Set<String>): Boolean { if (writesSucceed) this.ids = ids; return writesSucceed }
        override fun saveRequested(value: Boolean): Boolean { if (writesSucceed) consumed = value; return writesSucceed }
    }
    @Test fun distinctDurableSavesSurviveOwnerRecreationAndConsumeOnce() {
        val storage = Storage()
        val policy = AppReviewRequestPolicy(storage) {}
        policy.recordSuccessfulSave("one")
        policy.recordSuccessfulSave("one")
        policy.recordSuccessfulSave("two")
        assertFalse(policy.isEligible())
        AppReviewRequestPolicy(storage) {}.recordSuccessfulSave("three")
        policy.recordSuccessfulSave("four")
        assertEquals(3, storage.ids.size)
        assertTrue(policy.consumeEligibleRequest())
        assertFalse(AppReviewRequestPolicy(storage) {}.consumeEligibleRequest())
    }
    @Test fun failedConsumptionAndCancelledLaunchRetainEligibility() {
        val storage = Storage().apply { ids = setOf("one", "two", "three") }
        val policy = AppReviewRequestPolicy(storage) {}
        storage.writesSucceed = false
        assertFalse(policy.consumeEligibleRequest())
        assertTrue(policy.isEligible())
        storage.writesSucceed = true
        assertTrue(policy.consumeEligibleRequest())
        policy.restoreEligibility()
        assertTrue(AppReviewRequestPolicy(storage) {}.isEligible())
    }
}
