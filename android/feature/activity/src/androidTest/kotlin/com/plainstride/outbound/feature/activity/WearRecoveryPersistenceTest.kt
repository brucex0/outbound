package com.plainstride.outbound.feature.activity

import androidx.test.platform.app.InstrumentationRegistry
import com.plainstride.outbound.core.data.*
import com.plainstride.outbound.core.model.activity.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import java.time.Instant

class WearRecoveryPersistenceTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val fake = FakeActivities()
    private fun store() = WearRecoveryRepository(context, fake, ActivitySyncScheduler {})
    private fun fixture(id: String, account: String = "fixture") = SavedActivity(id, account, type = ActivityType.running,
        title = "Synthetic run", createdAt = "2026-12-11T12:00:00Z", startedAt = "2026-12-11T12:00:00Z",
        endedAt = "2026-12-11T12:10:00Z", durationSecs = 600, distanceM = 1_000.0, localUpdatedAt = "2026-12-11T12:10:00Z")
    @Before fun resetSyntheticStorage() { context.getSharedPreferences("wear_recovery_v1", 0).edit().clear().commit() }
    @Test fun concurrentRetrySavesOneAndTerminalDecisionSurvivesRestartAndDeletion() = runBlocking {
        val repository = store()
        coroutineScope { repeat(12) { launch(Dispatchers.Default) { repository.recover(fixture("watch")) } } }
        assertEquals(1, fake.saves)
        fake.delete("fixture", "watch")
        store().recover(fixture("watch"))
        assertEquals(1, fake.saves)
    }
    @Test fun reviewStaysPendingAcrossReplayUntilExplicitImportOrSkip() = runBlocking {
        fake.save(fixture("phone"))
        val repository = store()
        assertEquals(WearRecoveryOutcome.REVIEW_REQUIRED, repository.recover(fixture("watch")))
        fake.delete("fixture", "phone")
        assertEquals(WearRecoveryOutcome.REVIEW_REQUIRED, store().recover(fixture("watch")))
        assertEquals(1, repository.observe("fixture").first().size)
        repository.resolve("fixture", "watch", true)
        assertEquals(2, fake.saves)
        store().recover(fixture("watch"))
        assertEquals(2, fake.saves)
        assertEquals(WearRecoveryOutcome.REVIEW_REQUIRED, repository.recover(fixture("skip"), requireReview = true))
        repository.resolve("fixture", "skip", false)
        store().recover(fixture("skip"))
        assertNull(fake.activity("fixture", "skip"))
    }
    @Test fun discardedWatchFinishReportsSkippedAndNeverCreatesActivity() = runBlocking {
        val repository = store()
        repository.skipSession("fixture", "discarded")
        assertEquals(WearRecoveryOutcome.SKIPPED, repository.recover(fixture("discarded")))
        assertEquals(WearRecoveryOutcome.SKIPPED, store().recover(fixture("discarded")))
        assertNull(fake.activity("fixture", "discarded"))
        assertEquals(0, fake.saves)
    }
    @Test fun reviewAndDecisionsAreAccountScoped() = runBlocking {
        val repository = store()
        repository.recover(fixture("watch"), requireReview = true)
        assertTrue(repository.observe("other").first().isEmpty())
        repository.resolve("other", "watch", true)
        assertNull(fake.activity("fixture", "watch"))
        repository.resolve("fixture", "watch", true)
        assertNotNull(fake.activity("fixture", "watch"))
    }
    private class FakeActivities : ActivityRepository {
        val rows = mutableMapOf<String, SavedActivity>(); var saves = 0
        override fun observeStatistics(accountId: String): Flow<kotlinx.serialization.json.JsonObject?> = flowOf(null)
        override suspend fun refreshStatistics(accountId: String) = false
        override suspend fun loadHistoryPage(accountId: String, targetCount: Int) = true
        override fun observeAll(accountId: String) = flowOf(rows.values.filter { it.accountId == accountId })
        override fun observePage(accountId: String, offset: Int, limit: Int) = flowOf(ActivityPage(emptyList(), offset, limit, false))
        override fun observePendingSyncCount(accountId: String) = flowOf(0)
        override suspend fun refreshActivity(accountId: String, activityId: String) {}
        override suspend fun activity(accountId: String, activityId: String) = rows["$accountId:$activityId"]
        override suspend fun save(activity: SavedActivity) { rows["${activity.accountId}:${activity.id}"] = activity; saves++ }
        override suspend fun correctElevationIfNeeded(accountId: String, activityId: String) = false
        override suspend fun edit(activity: SavedActivity) { save(activity) }
        override suspend fun delete(accountId: String, activityId: String, deletedAt: Instant) { rows.remove("$accountId:$activityId") }
        override suspend fun synchronize(accountId: String) = ActivitySyncResult(0, 0, 0)
    }
}
