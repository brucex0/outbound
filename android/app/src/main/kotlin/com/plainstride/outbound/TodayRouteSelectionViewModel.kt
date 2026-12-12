package com.plainstride.outbound

import androidx.lifecycle.ViewModel
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject

@HiltViewModel
internal class TodayRouteSelectionViewModel @Inject constructor(
    private val store: TodayRouteSelectionStore,
) : ViewModel() {
    val selection = store.selection
    fun selectGroupEvent(eventId:String?,force:Boolean=false)=store.selectGroupEvent(eventId,force)
    fun useGroupRoute()=store.useGroupRoute()
    suspend fun awaitOptionalGroupRoute()=store.awaitOptionalGroupRoute()
    fun commit(accountId: String?, generation: Long, route: com.plainstride.outbound.feature.community.CommunityRoute?,
        planned: com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute?, reverse: Boolean) =
        store.commit(accountId, generation, route, planned, reverse)
}
