package com.plainstride.outbound.feature.community

import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.plainstride.outbound.core.analytics.*
import com.plainstride.outbound.feature.community.planning.*
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

data class PublicRoutesState(
    val enabled: Boolean = false, val open: Boolean = false, val loading: Boolean = false,
    val trails: List<PlannerTrail> = emptyList(), val coverageAvailable: Boolean = true,
    val failed: Boolean = false, val selected: PlannerTrail? = null, val accepting: Boolean = false,
)

/** A discovery-only draft: neither browsing nor previewing persists or attaches a route. */
@HiltViewModel
class PublicRoutesViewModel @Inject constructor(
    private val services: AndroidPlannerServices, private val analytics: ProductAnalytics,
) : ViewModel() {
    private val mutable = MutableStateFlow(PublicRoutesState())
    val state = mutable.asStateFlow()
    private var context: Triple<String, PlannerCoordinate?, PlannerActivity>? = null
    private var guard: () -> Boolean = { false }
    private var job: Job? = null
    private var generation = 0

    fun configure(account: String, start: PlannerCoordinate?, activity: PlannerActivity, visible: Boolean) {
        val next = if (visible && activity != PlannerActivity.CYCLING) Triple(account, start, activity) else null
        if (context == next) return
        deactivate()
        context = next ?: return
        guard = services.accountGuard(account)
        val revision = generation
        job = viewModelScope.launch {
            try {
                val enabled = services.publicRoutesEnabled(account)
                if (valid(revision)) mutable.value = PublicRoutesState(enabled = enabled)
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) { Log.w("PlainstrideRoutes", "public_routes_capabilities failed type=${error.javaClass.simpleName}") }
        }
    }
    fun deactivate() {
        generation++
        job?.cancel()
        context = null
        mutable.value = PublicRoutesState()
    }
    private fun valid(revision: Int) = revision == generation && guard()
    private fun event(result: String) {
        val activity = context?.third ?: return
        analytics.record(AnalyticsEvent("public_routes_result", mapOf(AnalyticsProperty.Result to result,
            AnalyticsProperty.ActivityType to activity.name.lowercase(), AnalyticsProperty.EntrySource to "nearby")))
    }
    fun open() {
        if (!mutable.value.enabled || !guard()) return
        event("opened")
        mutable.value = mutable.value.copy(open = true)
        load()
    }
    fun close() {
        event("cancelled")
        generation++
        job?.cancel()
        mutable.value = PublicRoutesState(enabled = mutable.value.enabled)
    }
    fun preview(trail: PlannerTrail?) {
        if (!guard() || mutable.value.accepting) return
        mutable.value = mutable.value.copy(selected = trail)
        if (trail != null) event("previewed")
    }
    fun load() {
        val (account, start, activity) = context ?: return
        if (!mutable.value.enabled || !mutable.value.open || !guard()) return
        job?.cancel()
        val revision = ++generation
        mutable.value = mutable.value.copy(loading = start != null, failed = false, trails = emptyList(), selected = null)
        if (start == null) return
        job = viewModelScope.launch {
            try {
                val response = services.publicRoutes(account, start, activity)
                val trails = withContext(Dispatchers.Default) { response.trails.mapNotNull { it.publicTrail(activity) } }
                if (valid(revision)) {
                    mutable.value = mutable.value.copy(loading = false, trails = trails, coverageAvailable = response.coverage == "available")
                    event(if (response.coverage != "available") "outside_coverage" else if (trails.isEmpty()) "empty" else "loaded")
                }
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) {
                Log.w("PlainstrideRoutes", "public_routes_load failed type=${error.javaClass.simpleName}")
                if (valid(revision)) {
                    if ((error as? RouteRequestException)?.status == 404) mutable.value = PublicRoutesState()
                    else mutable.value = mutable.value.copy(loading = false, failed = true)
                    event("failure")
                }
            }
        }
    }
    fun use(onAccepted: (CommunityRoute) -> Unit) {
        val (account, _, _) = context ?: return
        val trail = mutable.value.selected ?: return
        if (!guard() || mutable.value.accepting) return
        val revision = generation
        mutable.value = mutable.value.copy(accepting = true)
        job = viewModelScope.launch {
            try {
                // Recheck the independent server control before durable adoption.
                if (!services.publicRoutesEnabled(account)) {
                    if (valid(revision)) mutable.value = PublicRoutesState()
                    return@launch
                }
                val accepted = services.accept(account, trail.candidate)
                if (valid(revision)) {
                    event("selected")
                    onAccepted(accepted.candidate.asCommunityRoute())
                    mutable.value = PublicRoutesState(enabled = true)
                }
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) {
                Log.w("PlainstrideRoutes", "public_routes_accept failed type=${error.javaClass.simpleName}")
                if (valid(revision)) { mutable.value = mutable.value.copy(accepting = false); feedback.emit(Unit) }
            }
        }
    }
    val feedback = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
}

/** Reject invalid geometry at the boundary; public trail lengths never constrain workout goals. */
internal fun NearbyTrail.publicTrail(activity: PlannerActivity): PlannerTrail? {
    val coordinates = points.map { PlannerCoordinate(it.latitude, it.longitude, it.altitude) }
    if (coordinates.size !in 2..100000 || coordinates.any { !it.valid } || quality?.restricted == true) return null
    val length = canonicalDistance(coordinates)
    if (!length.isFinite() || length <= 0 || !accessOffsetM.isFinite() || accessOffsetM < 0) return null
    return PlannerTrail(PlannerCandidate(id, PlannerSource.GENERATED, name, activity, coordinates, length,
        elevationGainM, attribution, coordinates.first(), coordinates.first(), shape ?: "trail", quality, provenance), accessOffsetM, section == true)
}
