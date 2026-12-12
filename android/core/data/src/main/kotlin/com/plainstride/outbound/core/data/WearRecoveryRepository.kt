package com.plainstride.outbound.core.data

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import com.plainstride.outbound.core.model.activity.SavedActivity

enum class WearRecoveryOutcome { SAVED, REVIEW_REQUIRED, ALREADY_SAVED, SKIPPED }

/** Account-scoped durable review queue. Terminal decisions survive retries and deletion of saved rows. */
class WearRecoveryRepository(
    context: Context,
    private val activities: ActivityRepository,
    private val sync: ActivitySyncScheduler,
    private val analytics: com.plainstride.outbound.core.analytics.ProductAnalytics? = null,
) {
    private val prefs = context.getSharedPreferences("wear_recovery_v1", Context.MODE_PRIVATE)
    private val mutex = Mutex()
    private val changes = MutableStateFlow(0L)
    fun observe(accountId: String) = changes.map { pending(accountId) }.flowOn(kotlinx.coroutines.Dispatchers.IO)
    private fun prefix(accountId: String) = "pending:$accountId:"
    private fun key(activity: SavedActivity) = "${activity.accountId}:${activity.id}"
    private fun pending(accountId: String) = prefs.all.filterKeys { it.startsWith(prefix(accountId)) }.values.mapNotNull {
        (it as? String)?.let { raw -> runCatching { Json.decodeFromString<SavedActivity>(raw) }.getOrNull() }
    }.sortedBy { it.startedAt }

    suspend fun recover(activity: SavedActivity, requireReview: Boolean = false): WearRecoveryOutcome = mutex.withLock {
        val key = key(activity)
        when (prefs.getString("decision:$key", null)) {
            "saved" -> return@withLock WearRecoveryOutcome.ALREADY_SAVED
            "skipped" -> return@withLock WearRecoveryOutcome.SKIPPED
        }
        if (prefs.contains("pending:$key")) return@withLock WearRecoveryOutcome.REVIEW_REQUIRED
        activities.activity(activity.accountId, activity.id)?.let { existing ->
            val skipped = existing.deletedAt != null
            if (!skipped) sync.schedule(activity.accountId)
            terminal(activity, if (skipped) "skipped" else "saved")
            return@withLock if (skipped) WearRecoveryOutcome.SKIPPED else WearRecoveryOutcome.ALREADY_SAVED
        }
        if (requireReview || activities.observeAll(activity.accountId).first().any { com.plainstride.outbound.core.model.activity.WearRecoveryDuplicateMatcher.likelyDuplicate(activity, it) }) {
            check(prefs.edit().putString("pending:$key", Json.encodeToString(activity)).commit())
            changes.value++
            track("review_required")
            WearRecoveryOutcome.REVIEW_REQUIRED
        } else {
            activities.save(activity)
            sync.schedule(activity.accountId)
            terminal(activity, "saved")
            track("saved")
            WearRecoveryOutcome.SAVED
        }
    }
    suspend fun skipSession(accountId: String, sessionId: String) = mutex.withLock {
        check(prefs.edit().putString("decision:$accountId:$sessionId", "skipped").remove("pending:$accountId:$sessionId").commit())
        changes.value++
    }
    suspend fun resolve(accountId: String, sessionId: String, importAnyway: Boolean) = mutex.withLock {
        val activity = pending(accountId).firstOrNull { it.id == sessionId } ?: return@withLock
        if (importAnyway && activities.activity(accountId, sessionId) == null) {
            activities.save(activity)
            sync.schedule(accountId)
        }
        terminal(activity, if (importAnyway) "saved" else "skipped")
    }
    private fun track(result: String) { analytics?.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("wear_activity_recovery", mapOf(com.plainstride.outbound.core.analytics.AnalyticsProperty.Result to result))) }
    private fun terminal(activity: SavedActivity, decision: String) {
        check(prefs.edit().putString("decision:${key(activity)}", decision).remove("pending:${key(activity)}").commit())
        changes.value++
    }
}
