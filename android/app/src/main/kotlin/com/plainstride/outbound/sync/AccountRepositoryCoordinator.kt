package com.plainstride.outbound.sync

import android.app.Activity
import android.app.Application
import android.os.Bundle
import android.util.Log
import android.content.Context
import com.plainstride.outbound.core.auth.*
import com.plainstride.outbound.core.data.*
import com.plainstride.outbound.connectivity.NetworkConnectivityMonitor
import com.plainstride.outbound.feature.today.TodayRepository
import dagger.hilt.android.qualifiers.ApplicationContext
import java.time.Instant
import java.util.Locale
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.*

/** App-owned reconciliation resumes durable work without requiring a particular screen. */
@Singleton
class AccountRepositoryCoordinator @Inject constructor(
    @ApplicationContext private val context: Context,
    private val sessions: SessionCoordinator,
    private val activities: ActivityRepository,
    private val reads: AccountReadRepository,
    private val today: TodayRepository,
    private val connectivity: NetworkConnectivityMonitor,
    private val configuration: com.plainstride.outbound.preferences.AccountConfigurationSync,
    private val analytics: com.plainstride.outbound.core.analytics.ProductAnalytics,
    private val gear: com.plainstride.outbound.feature.progress.GearRepository,
    private val music: com.plainstride.outbound.core.music.MusicProvider,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val signals = Channel<Unit>(Channel.CONFLATED)
    data class LaunchState(val accountId: String, val today: com.plainstride.outbound.feature.today.TodayUiState,
        val gear: com.plainstride.outbound.feature.progress.GearCollection)
    val launchState = MutableStateFlow<LaunchState?>(null)
    private var started = false
    fun start() {
        if (started) return
        started = true
        (context.applicationContext as Application).registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityResumed(activity: Activity) { signals.trySend(Unit) }
            override fun onActivityCreated(activity: Activity, state: Bundle?) {}
            override fun onActivityStarted(activity: Activity) {}
            override fun onActivityPaused(activity: Activity) {}
            override fun onActivityStopped(activity: Activity) {}
            override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
            override fun onActivityDestroyed(activity: Activity) {}
        })
        scope.launch { connectivity.isOffline.collect { if (!it) signals.trySend(Unit) } }
        scope.launch { while (isActive) { delay(60_000); signals.trySend(Unit) } }
        scope.launch {
            sessions.state.map { state ->
                when (state) {
                    is SessionState.SignedIn -> state.accountId
                    is SessionState.Refreshing -> state.accountId
                    else -> null
                } to sessions.generation
            }.distinctUntilChanged().collectLatest { (accountId, _) ->
                launchState.value = null
                if (accountId == null) return@collectLatest
                val locale = Locale.getDefault().toLanguageTag()
                var resolved = false
                var usesCachedPlan = false
                val initial = try {
                    // Await actual local reads, then bound only required remote work.
                    val localPlan = today.observePlanning(accountId, locale).first()
                    usesCachedPlan = localPlan is com.plainstride.outbound.feature.today.CachedResource.Available
                    today.observeSuggestion(accountId, locale).first()
                    configuration.awaitLocal(accountId)
                    resolved = if (usesCachedPlan) true else {
                        configuration.awaitInitial(accountId)
                        withTimeoutOrNull(3_000) {
                        supervisorScope {
                            val upload = async {
                                try { activities.synchronize(accountId) }
                                catch (error: CancellationException) { throw error }
                                catch (error: Exception) { Log.w("PlainstrideRepository", "startup_outbox_failed type=${error.javaClass.simpleName}") }
                            }
                            val planning = async { today.refresh(accountId, locale) }
                            val failure = planning.await()
                            upload.await()
                            failure == null
                        }
                        } ?: false
                    }
                    currentCoroutineContext().ensureActive()
                    combine(today.observePlanning(accountId, locale), today.observeSuggestion(accountId, locale),
                        today.observePersonalization(accountId, locale), today.observeStandaloneWorkouts(accountId, locale)) { p, s, personal, catalog ->
                        com.plainstride.outbound.feature.today.TodayUiState(planning = p, suggestion = s, personalization = personal, catalog = catalog,
                            refreshError = if (resolved) null else com.plainstride.outbound.feature.today.TodayDataError.Offline)
                    }.first()
                } catch (error: CancellationException) { throw error }
                catch (error: Exception) {
                    Log.w("PlainstrideRepository", "startup_snapshot_failed type=${error.javaClass.simpleName}")
                    com.plainstride.outbound.feature.today.TodayUiState(
                        planning = com.plainstride.outbound.feature.today.CachedResource.Failed(com.plainstride.outbound.feature.today.TodayDataError.Offline),
                        suggestion = com.plainstride.outbound.feature.today.CachedResource.Failed(com.plainstride.outbound.feature.today.TodayDataError.Offline),
                        refreshError = com.plainstride.outbound.feature.today.TodayDataError.Offline)
                }
                currentCoroutineContext().ensureActive()
                val launchGear = try {
                    gear.configure(accountId)
                    (music as? com.plainstride.outbound.core.music.SpotifyMusicProvider)?.restore()
                    gear.collection()
                } catch (error: CancellationException) { throw error }
                catch (error: Exception) {
                    Log.w("PlainstrideRepository", "startup_launch_preferences_failed type=${error.javaClass.simpleName}")
                    com.plainstride.outbound.feature.progress.GearCollection()
                }
                currentCoroutineContext().ensureActive()
                launchState.value = LaunchState(accountId, initial, launchGear)
                analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("feature_exposed", mapOf(
                    com.plainstride.outbound.core.analytics.AnalyticsProperty.Feature to "activity_launch_bootstrap",
                    com.plainstride.outbound.core.analytics.AnalyticsProperty.Result to if (resolved) "resolved" else "cached_fallback")))
                // Consume startup signals; later lifecycle/connectivity/outbox changes still reconcile.
                while (signals.tryReceive().isSuccess) { }
                // Refresh cached data after reveal; current Today selection stays pinned.
                if (usesCachedPlan) signals.trySend(Unit)
                coroutineScope {
                    launch {
                        combine(reads.observe(accountId), activities.observePendingSyncCount(accountId)) { row, pending ->
                            listOf(row?.baseline?.planningDirty, row?.baseline?.statisticsDirty, row?.baseline?.statisticsTicket, pending)
                        }.distinctUntilChanged().collect { values ->
                            // Clean initial baselines need no duplicate startup request.
                            if (values[0] == true || values[1] == true || (values[3] as? Int ?: 0) > 0) signals.trySend(Unit)
                        }
                    }
                    var previousDay: String? = null
                    for (signal in signals) {
                        reads.updateCalendar()
                        val owner = reads.context(accountId) ?: break
                        val planning = reads.observePlanning(accountId).first()?.value
                        val day = Instant.now().atZone(planning?.calendar?.zone() ?: java.time.ZoneId.of("UTC")).toLocalDate().toString()
                        if (previousDay != null && previousDay != day) reads.invalidate(owner)
                        previousDay = day
                        if (connectivity.isOffline.value) continue
                        for (attempt in 0..2) {
                            if (!reads.isCurrent(owner)) break
                            try {
                                activities.synchronize(accountId)
                                if (!reads.isCurrent(owner)) break
                                today.refresh(accountId, Locale.getDefault().toLanguageTag())
                                val row = reads.observe(accountId).first()?.baseline
                                if (row != null && !row.planningDirty && !row.statisticsDirty) break
                            } catch (error: CancellationException) { throw error }
                            catch (error: Exception) { Log.w("PlainstrideRepository", "reconcile_failed type=${error.javaClass.simpleName}") }
                            delay(if (attempt == 0) 1_000 else 5_000)
                        }
                    }
                }
            }
        }
    }
}
