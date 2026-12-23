package com.plainstride.outbound.feature.health.weight

import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.auth.SessionCoordinator
import com.plainstride.outbound.core.auth.SessionState
import com.plainstride.outbound.core.data.AccountWeighIns
import com.plainstride.outbound.core.data.ActivityRepository
import com.plainstride.outbound.core.data.WeighInRepository
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.ZoneId
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive

data class WeightJournalAccount(
    val accountId: String? = null,
    val journal: AccountWeighIns? = null,
    val zone: ZoneId? = null,
    val loadingCalendar: Boolean = false,
)

@HiltViewModel
class WeightJournalViewModel @Inject constructor(
    private val repository: WeighInRepository,
    private val activities: ActivityRepository,
    private val analytics: ProductAnalytics,
    sessions: SessionCoordinator,
) : ViewModel() {
    private val mutableAccount = MutableStateFlow(WeightJournalAccount())
    val account = mutableAccount.asStateFlow()
    private var accountId: String? = null
    private var calendarObservation: Job? = null
    private var calendarRequest: Job? = null

    init {
        viewModelScope.launch {
            sessions.state.collect { session ->
                val id = when (session) {
                    is SessionState.SignedIn -> session.accountId
                    is SessionState.Refreshing -> session.accountId
                    else -> null
                }
                bind(id)
            }
        }
    }

    private fun bind(id: String?) {
        val journal = repository.account(id)
        if (accountId == id && mutableAccount.value.journal === journal) return
        calendarObservation?.cancel()
        calendarRequest?.cancel()
        accountId = id
        mutableAccount.value = WeightJournalAccount(id, journal)
        if (id == null || journal == null) return
        calendarObservation = viewModelScope.launch {
            activities.observeStatistics(id).collect { result ->
                val zone = try {
                    result?.get("timeZone")?.jsonPrimitive?.contentOrNull?.let(ZoneId::of)
                } catch (error: Exception) {
                    Log.w("PlainstrideWeight", "calendar_decode type=${error.javaClass.simpleName}")
                    null
                }
                mutableAccount.update { state -> if (state.journal === journal) state.copy(zone = zone) else state }
            }
        }
    }

    fun ensureCalendar() {
        val id = accountId ?: return
        val current = mutableAccount.value
        if (current.journal == null || current.zone != null || calendarRequest?.isActive == true) return
        calendarRequest = viewModelScope.launch {
            mutableAccount.update { it.copy(loadingCalendar = true) }
            try {
                if (!activities.refreshStatistics(id)) Log.w("PlainstrideWeight", "calendar_refresh unavailable")
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Log.w("PlainstrideWeight", "calendar_refresh type=${error.javaClass.simpleName}")
            } finally {
                mutableAccount.update { state ->
                    if (state.journal === current.journal) state.copy(loadingCalendar = false) else state
                }
            }
        }
    }

    fun track(action: WeightJournalAction) = analytics.record(AnalyticsEvent(
        "feature_exposed",
        mapOf(AnalyticsProperty.Feature to "weigh_in", AnalyticsProperty.Result to action.wire),
    ))

    internal fun trackPostWorkoutWeighIn(action: PostWorkoutWeighInAction) = analytics.record(AnalyticsEvent(
        "feature_exposed",
        mapOf(AnalyticsProperty.Feature to "post_workout_weigh_in_prompt", AnalyticsProperty.Result to action.wire),
    ))
}

enum class WeightJournalAction(internal val wire: String) {
    TODAY_OPENED("opened_from_today"),
    HISTORY_OPENED("opened"),
    ADD_OPENED("add_opened"),
    EDIT_OPENED("edit_opened"),
    RANGE_30("range_30_days"),
    RANGE_90("range_90_days"),
    CAMERA_OPENED("camera_opened"),
    READ_STARTED("read_started"),
    READ("read"),
    MANUAL_FALLBACK("manual_fallback"),
    SUGGESTION_ACCEPTED("suggestion_accepted"),
    UNIT_SELECTED("unit_selected"),
    DUPLICATE_DAY("day_conflict"),
    CREATE_CONFLICT("create_conflict"),
    REVISION_CONFLICT("revision_conflict"),
    PHOTO_UPLOAD_FAILED("photo_upload_failed"),
    SAVE_FAILED("save_failed"),
    DELETE_FAILED("delete_failed"),
    SAVED("saved"),
    DELETED("deleted"),
}
