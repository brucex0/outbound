package com.plainstride.outbound

import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.auth.SessionCoordinator
import com.plainstride.outbound.core.auth.SessionState
import com.plainstride.outbound.feature.community.CommunityRoute
import com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute
import android.util.Log
import com.plainstride.outbound.feature.social.ActivityEventRoute
import com.plainstride.outbound.feature.social.ActivityEventRoomService
import kotlinx.coroutines.Job
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeout
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch

internal data class TodayRouteSelectionSnapshot(
    val accountId: String? = null,
    val generation: Long = 0,
    val route: CommunityRoute? = null,
    val planned: AcceptedPlannerRoute? = null,
    val reverse: Boolean = false,
    val groupEventId: String? = null,
    val availableGroupRoute: ActivityEventRoute? = null,
    val groupRouteSelected: Boolean = false,
    val groupRouteLoading: Boolean = false,
    val groupRouteFailed: Boolean = false,
    val routeEventHasGroup: Boolean = false,
)

/** Process-owned launch attachment. Never serialized; recording recovery owns its own route. */
@Singleton
internal class TodayRouteSelectionStore @Inject constructor(
    private val sessions: SessionCoordinator,
    private val analytics: ProductAnalytics,
    private val events: ActivityEventRoomService,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val mutableSelection = MutableStateFlow(TodayRouteSelectionSnapshot())
    val selection = mutableSelection.asStateFlow()
    private var soloChoice: TodayRouteSelectionSnapshot? = null
    private var groupReadJob: Job? = null
    private var groupReadGeneration = 0L
    private var choiceRevision = 0L
    private var mayAutoSelect = false

    init {
        scope.launch {
            sessions.state.collect { currentOwnerSelection() }
        }
    }

    private fun currentOwnerSelection(): TodayRouteSelectionSnapshot {
        val owner = emptySelection()
        val previous = mutableSelection.value
        if (previous.accountId == owner.accountId && previous.generation == owner.generation) return previous
        groupReadGeneration++
        groupReadJob?.cancel()
        soloChoice = null
        mayAutoSelect = false
        mutableSelection.value = owner
        if (owner.accountId != null) trackSessionOpened()
        return owner
    }

    fun commit(accountId: String?, generation: Long, route: CommunityRoute?, planned: AcceptedPlannerRoute?, reverse: Boolean): Boolean {
        val current = currentOwnerSelection()
        if (accountId == null || current.accountId != accountId || current.generation != generation ||
            (planned != null && planned.accountId != accountId)) return false
        choiceRevision++
        mayAutoSelect=false
        mutableSelection.value = current.copy(route=route,planned=planned,reverse=reverse,
            groupRouteSelected=current.groupRouteSelected && planned?.candidate?.id==current.planned?.candidate?.id && planned!=null)
        return true
    }

    /** Group choices are session-local; keep the exact solo choice for unjoin or event changes. */
    fun selectGroupEvent(eventId: String?, force: Boolean = false) {
        val current=currentOwnerSelection()
        if(current.groupEventId==eventId && !force)return
        groupReadGeneration++
        val request=groupReadGeneration
        val readChoice=choiceRevision
        groupReadJob?.cancel()
        val solo=soloChoice ?: current.copy(groupEventId=null,availableGroupRoute=null,groupRouteSelected=false,groupRouteLoading=false,groupRouteFailed=false,routeEventHasGroup=false)
        if(eventId==null) { mayAutoSelect=false;mutableSelection.value=solo;soloChoice=null;return }
        if(current.accountId==null)return
        if(current.groupEventId!=eventId) { soloChoice=solo;mayAutoSelect=solo.route==null && solo.planned==null }
        val base=if(current.groupEventId==eventId)current else solo
        mutableSelection.value=base.copy(groupEventId=eventId,availableGroupRoute=null,groupRouteSelected=base.groupRouteSelected,groupRouteLoading=true,groupRouteFailed=false)
        val account=current.accountId
        val generation=current.generation
        groupReadJob=scope.launch {
            try {
                val event=withTimeout(3_000) { events.detail(eventId).getOrThrow() }
                val latest=currentOwnerSelection()
                if(request!=groupReadGeneration || latest.accountId!=account || latest.generation!=generation || latest.groupEventId!=eventId)return@launch
                val route = event.route?.takeIf {
                    event.id == eventId && event.kind == "scheduled" &&
                        (event.activityType == null || event.activityType == "running") &&
                        event.closedAt == null && event.currentUserOutcome == null &&
                        event.status in setOf("scheduled", "active") && it.usable
                }
                val accepted=route?.asAcceptedPlannerRoute(account)
                val autoSelect=mayAutoSelect && readChoice==choiceRevision && latest.route==null && latest.planned==null && accepted!=null
                mutableSelection.value=latest.copy(availableGroupRoute=route,groupRouteLoading=false,groupRouteFailed=false,
                    planned=if(autoSelect)accepted else latest.planned,reverse=if(autoSelect)accepted!!.reverse else latest.reverse,groupRouteSelected=autoSelect || latest.groupRouteSelected, routeEventHasGroup=event.group != null)
                if(autoSelect) { mayAutoSelect=false;trackEventRoute("auto_selected", event.group != null) }
            } catch(error: Exception) {
                if(error is CancellationException && error !is kotlinx.coroutines.TimeoutCancellationException)throw error
                val latest=currentOwnerSelection()
                if(request!=groupReadGeneration || latest.accountId!=account || latest.generation!=generation || latest.groupEventId!=eventId)return@launch
                Log.w("PlainstrideGroups","today_group_route_read failed type=${error.javaClass.simpleName}")
                mutableSelection.value=latest.copy(groupRouteLoading=false,groupRouteFailed=true)
            }
        }
    }

    fun useGroupRoute() {
        val current=currentOwnerSelection()
        val account=current.accountId?:return
        val accepted=current.availableGroupRoute?.asAcceptedPlannerRoute(account)?:return
        choiceRevision++
        mayAutoSelect=false
        mutableSelection.value=current.copy(route=null,planned=accepted,reverse=accepted.reverse,groupRouteSelected=true)
        trackEventRoute("selected", current.routeEventHasGroup)
    }

    suspend fun awaitOptionalGroupRoute() {
        if(currentOwnerSelection().let { it.route==null && it.planned==null })groupReadJob?.join()
    }

    private fun trackEventRoute(result: String, groupLinked: Boolean) {
        analytics.record(AnalyticsEvent("route_selected", mapOf(
            AnalyticsProperty.SourceType to if (groupLinked) "today_group_run" else "today_scheduled_activity",
            AnalyticsProperty.SelectionType to result,
        )))
    }

    private fun trackSessionOpened() {
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "today_route_session",
            AnalyticsProperty.Result to "started_empty",
        )))
    }

    private fun emptySelection() = TodayRouteSelectionSnapshot(
        accountId = when (val session = sessions.state.value) {
            is SessionState.SignedIn -> session.accountId
            is SessionState.Refreshing -> session.accountId
            else -> null
        },
        generation = sessions.generation,
    )
}
