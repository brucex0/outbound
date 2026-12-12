package com.plainstride.outbound.feature.safety

import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.ApiFailure
import com.plainstride.outbound.core.network.ApiResult
import com.plainstride.outbound.core.network.apiCall
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import java.time.Instant
import javax.inject.Inject

class GroupCoachRepository @Inject constructor(private val api: SafetyApi, private val tokens: AccessTokenProvider) {
    suspend fun read(eventId: String, accountId: String): ApiResult<GroupCoachSnapshot> {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("coach_account_changed")
        val token = tokens.validAccessToken(owner) ?: throw CancellationException("coach_account_changed")
        val result = apiCall { api.groupCoach("Bearer $token", eventId) }
        if (!tokens.isCurrent(owner)) throw CancellationException("coach_account_changed")
        return result
    }
}

/** Scoped owner: retains useful content on transient reads, never persists private map snapshots. */
@HiltViewModel
class GroupCoachViewModel @Inject constructor(
    private val repository: GroupCoachRepository,
    private val analytics: ProductAnalytics,
) : ViewModel() {
    var snapshot by mutableStateOf<GroupCoachSnapshot?>(null); private set
    var terminal by mutableStateOf(false); private set
    var loading by mutableStateOf(false); private set
    var failed by mutableStateOf(false); private set
    var feedback by mutableStateOf(false)
    private var identity: Pair<String, String>? = null
    private var generation = 0L
    private var lastSuccess: Long? = null
    private var lease: GroupCoachSnapshotLease? = null
    private val lock = Mutex()

    fun bind(eventId: String, accountId: String?) {
        val next = accountId?.let { eventId to it }
        if (identity == next) return
        generation++
        identity = next
        snapshot = null; terminal = next == null; loading = false; failed = false; feedback = false; lastSuccess = null; lease = null
    }

    fun snapshotFor(eventId: String, accountId: String?): GroupCoachSnapshot? =
        snapshot.takeIf { identity == (accountId?.let { eventId to it }) }

    suspend fun refresh(force: Boolean = false): Boolean {
        val key = identity ?: return false
        if (terminal || !lock.tryLock()) return false
        var authorized = false
        val revision = generation
        try {
            val now = android.os.SystemClock.elapsedRealtime()
            expire(now)
            if (terminal || !force && lastSuccess?.let { now - it < 4_000 } == true) return false
            loading = snapshot == null
            when (val result = repository.read(key.first, key.second)) {
                is ApiResult.Success -> if (generation == revision) {
                    if (result.value.activityEventId != key.first) {
                        // A mismatched response must never publish another event's private roster.
                        handleFailure(ApiFailure(com.plainstride.outbound.core.network.ApiErrorCode.InvalidResponse, false))
                    } else {
                        snapshot = result.value; failed = false; lastSuccess = android.os.SystemClock.elapsedRealtime()
                        lease = GroupCoachSnapshotLease(result.value, lastSuccess!!)
                        expire()
                        authorized = !terminal
                    }
                }
                is ApiResult.Failure -> if (generation == revision) handleFailure(result.error)
            }
        } finally {
            if (generation == revision) loading = false
            lock.unlock()
        }
        return authorized
    }

    fun serverNow(): Instant = lease?.serverNow(android.os.SystemClock.elapsedRealtime()) ?: Instant.now()

    fun expire(now: Long = android.os.SystemClock.elapsedRealtime()) {
        val currentLease = lease ?: return
        if (currentLease.expired(now)) { snapshot = null; terminal = true; lease = null }
        else if (currentLease.preciseSnapshotStale(now)) snapshot = snapshot?.withoutPreciseSnapshots()
    }

    private fun handleFailure(error: ApiFailure) {
        Log.w("PlainstrideCoach", "operation=coach_snapshot status=${error.httpStatus} category=${error.code}")
        if (error.httpStatus in setOf(401, 403, 404, 410)) {
            snapshot = null; terminal = true; lastSuccess = null; lease = null
        } else {
            if (!failed) feedback = true
            failed = true
        }
    }

    fun track(feature: String, result: String, source: String = "coach") {
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to feature, AnalyticsProperty.Result to result, AnalyticsProperty.SourceType to source,
        )))
    }
}
