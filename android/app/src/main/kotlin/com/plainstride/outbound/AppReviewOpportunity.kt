package com.plainstride.outbound

import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.delay
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.coroutines.isActive

/** One explicit post-save exit. Cancellation never creates a resume-time request. */
internal class AppReviewOpportunity(
    private val isSafe: () -> Boolean,
    private val isEligible: () -> Boolean,
    private val prepare: suspend () -> (() -> Unit)?,
    private val consume: suspend () -> Boolean,
    private val restore: suspend () -> Unit,
    private val requested: () -> Unit,
    private val settle: suspend () -> Unit = { delay(1_000) },
) {
    suspend fun request() {
        settle()
        if (!isSafe() || !isEligible()) return
        val launch = prepare() ?: return
        currentCoroutineContext().ensureActive()
        if (!isSafe() || !isEligible()) return
        val caller = currentCoroutineContext()
        // Finish persistence/rollback even if navigation or backgrounding cancels the host.
        withContext(NonCancellable) {
            if (!consume()) return@withContext
            if (!caller.isActive || !isSafe()) {
                restore()
                return@withContext
            }
            // Back on the UI executor, with no suspension between revalidation and launch.
            launch()
            requested()
        }
    }
}
