package com.plainstride.outbound

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.*
import org.junit.Assert.*
import org.junit.Test

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class AppReviewOpportunityTest {
    private class Fixture {
        var safe = true
        var eligible = true
        var launches = 0
        var events = 0
        var preparations = 0
        var prepare: suspend () -> Unit = {}
        var commit: suspend () -> Unit = {}
        fun owner() = AppReviewOpportunity(
            isSafe = { safe }, isEligible = { eligible },
            prepare = { preparations++; prepare(); { launches++ } },
            consume = { commit(); eligible = false; true }, restore = { eligible = true },
            requested = { events++ },
        )
    }
    @Test fun settlesThenLaunchesAndEmitsOnlyOnce() = runTest {
        val fixture = Fixture()
        launch { fixture.owner().request() }
        advanceTimeBy(999)
        assertEquals(0, fixture.preparations)
        advanceUntilIdle()
        fixture.owner().request()
        assertEquals(1, fixture.launches)
        assertEquals(1, fixture.events)
    }
    @Test fun unsafeDuringSettleOrPreparationRetainsEligibility() = runTest {
        val fixture = Fixture()
        launch { fixture.owner().request() }
        fixture.safe = false
        advanceUntilIdle()
        assertEquals(0, fixture.preparations)
        fixture.safe = true
        fixture.prepare = { fixture.safe = false }
        fixture.owner().request()
        assertTrue(fixture.eligible)
        assertEquals(0, fixture.launches)
    }
    @Test fun cancellationDuringPreparationNeverConsumes() = runTest {
        val fixture = Fixture()
        val preparing = CompletableDeferred<Unit>()
        fixture.prepare = { preparing.complete(Unit); CompletableDeferred<Unit>().await() }
        val job = launch { fixture.owner().request() }
        preparing.await()
        job.cancel()
        advanceUntilIdle()
        assertTrue(fixture.eligible)
        assertEquals(0, fixture.launches)
    }
    @Test fun guardChangeOrCancellationDuringCommitRestoresEligibility() = runTest {
        for (cancel in listOf(false, true)) {
            val fixture = Fixture()
            val committing = CompletableDeferred<Unit>()
            val finishCommit = CompletableDeferred<Unit>()
            fixture.commit = { committing.complete(Unit); finishCommit.await() }
            val job = launch { fixture.owner().request() }
            committing.await()
            if (cancel) job.cancel() else fixture.safe = false
            finishCommit.complete(Unit)
            advanceUntilIdle()
            assertTrue(fixture.eligible)
            assertEquals(0, fixture.launches)
            assertEquals(0, fixture.events)
        }
    }
}
