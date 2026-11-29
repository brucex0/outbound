package com.plainstride.outbound

import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.auth.SessionCoordinator
import com.plainstride.outbound.core.auth.SessionState
import com.plainstride.outbound.feature.community.CommunityRoute
import com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute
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
)

/** Process-owned launch attachment. Never serialized; recording recovery owns its own route. */
@Singleton
internal class TodayRouteSelectionStore @Inject constructor(
    private val sessions: SessionCoordinator,
    private val analytics: ProductAnalytics,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val mutableSelection = MutableStateFlow(TodayRouteSelectionSnapshot())
    val selection = mutableSelection.asStateFlow()

    init {
        scope.launch {
            sessions.state.collect {
                val empty = emptySelection()
                val previous = mutableSelection.value
                if (previous.accountId != empty.accountId || previous.generation != empty.generation) {
                    mutableSelection.value = empty
                    if (empty.accountId != null) trackSessionOpened()
                }
            }
        }
    }

    fun commit(accountId: String?, generation: Long, route: CommunityRoute?, planned: AcceptedPlannerRoute?, reverse: Boolean): Boolean {
        val current = emptySelection()
        if (accountId == null || current.accountId != accountId || current.generation != generation ||
            (planned != null && planned.accountId != accountId)) return false
        mutableSelection.value = current.copy(route = route, planned = planned, reverse = reverse)
        return true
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
