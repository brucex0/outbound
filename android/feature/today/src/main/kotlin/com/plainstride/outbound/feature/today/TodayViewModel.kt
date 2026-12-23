package com.plainstride.outbound.feature.today

import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.contentOrNull

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dagger.hilt.android.lifecycle.HiltViewModel
import java.time.Instant
import java.util.Locale
import java.util.UUID
import javax.inject.Inject
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.ensureActive
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.model.ActivitySuggestion
import com.plainstride.outbound.core.model.ActivitySuggestionEnvelope
import com.plainstride.outbound.core.model.isCurrent
import com.plainstride.outbound.core.model.planUnavailableToday
import java.time.ZoneOffset
import com.plainstride.outbound.core.model.AdjustmentProposal
import com.plainstride.outbound.core.model.Modality
import com.plainstride.outbound.core.model.PersonalizationSnapshot
import com.plainstride.outbound.core.model.PlanningState
import com.plainstride.outbound.core.model.StandaloneWorkoutCatalog
import com.plainstride.outbound.core.model.TrainingStimulus
import com.plainstride.outbound.core.network.WorkoutAdjustmentApplyRequest
import com.plainstride.outbound.core.network.PlanRecommendation
import com.plainstride.outbound.core.data.ActivityRepository
import com.plainstride.outbound.core.model.CalibrationStatus
import com.plainstride.outbound.core.model.activity.ActivityFacts
import com.plainstride.outbound.core.model.activity.PlannedCalorieEstimate
import com.plainstride.outbound.core.model.activity.WorkoutCalorieEstimator

enum class PlanTabStatus { None, Paused, RestDay }

enum class TodayConstraint(val wireValue: String) {
    LowEnergy("tired"),
    Soreness("sore"),
    LimitedTime("shortOnTime"),
}

data class TodayUiState(
    val planning: CachedResource<PlanningState> = CachedResource.Loading,
    val suggestion: CachedResource<ActivitySuggestionEnvelope> = CachedResource.Loading,
    val personalization: CachedResource<PersonalizationSnapshot> = CachedResource.Loading,
    val catalog: CachedResource<StandaloneWorkoutCatalog> = CachedResource.Loading,
    val refreshing: Boolean = false,
    val mutationInFlight: Boolean = false,
    val refreshError: TodayDataError? = null,
    val activeSession: Boolean = false,
    val completedToday: Boolean = false,
) {
    private fun ActivitySuggestionEnvelope.isCurrentForAccount(): Boolean =
        isCurrent(zone = planningSnapshot?.calendar?.zone() ?: ZoneOffset.UTC)

    val planningSnapshot: PlanningState?
        get() = when (planning) {
            is CachedResource.Available -> planning.value
            is CachedResource.Failed -> planning.cachedValue
            CachedResource.Loading -> null
        }
    val completedPlannedWorkoutToday: com.plainstride.outbound.core.model.PlannedWorkout?
        get() = planningSnapshot?.let { snapshot ->
            val today = java.time.LocalDate.now(snapshot.calendar?.zone() ?: java.time.ZoneOffset.UTC)
            val required = snapshot.workouts.filter { !it.isOptional && it.isFor(today) }
            if (required.any { it.status in setOf("planned", "pending") }) null else required.firstOrNull { it.status == "completed" }
        }
    val pendingWorkoutToday: com.plainstride.outbound.core.model.PlannedWorkout?
        get() = planningSnapshot?.let { snapshot ->
            val today = java.time.LocalDate.now(snapshot.calendar?.zone() ?: java.time.ZoneId.of("UTC")).toString()
            snapshot.workouts.firstOrNull { it.status == "pending" && it.scheduledDate.take(10) == today }
        }
    val currentRecommendationSnapshot: ActivitySuggestionEnvelope?
        get() {
            val snapshot = when (suggestion) {
                is CachedResource.Available -> suggestion.value
                is CachedResource.Failed -> suggestion.cachedValue
                CachedResource.Loading -> null
            } ?: return null
            return snapshot.takeIf {
                planningSnapshot?.planUnavailableToday() != true && completedPlannedWorkoutToday == null && it.primary != null && it.isCurrentForAccount() && !isSavedPlannedWorkout(it.primary?.plannedWorkoutId)
            }
        }
    val recoveryChangeRecommended: Boolean
        get() = currentRecommendationSnapshot?.decision?.reasons?.contains("recovery_change_recommended") == true
    val restRecommended: Boolean
        get() = (suggestion as? CachedResource.Available)?.value?.let { it.isCurrentForAccount() && it.status == "restRecommended" } == true
    val scheduledRestDay: Boolean
        get() = (suggestion as? CachedResource.Available)?.value?.let {
            it.isCurrentForAccount() && it.decision.reasons.contains("scheduled_rest_day")
        } == true
    /** Same authoritative policy drives the dock and redundant-card suppression. */
    val planTabStatus: PlanTabStatus get() = planTabStatusAt(Instant.now())

    fun planTabStatusAt(now: Instant): PlanTabStatus {
        val planning = planningSnapshot ?: return PlanTabStatus.None
        val plan = planning.plan ?: return PlanTabStatus.None
        val date = now.atZone(planning.calendar?.zone() ?: ZoneOffset.UTC).toLocalDate()
        val availability = planning.goal?.constraints?.planAvailability
        if (availability?.paused == true && date.toString() >= (availability.pausedOn ?: "")) return PlanTabStatus.Paused
        if (availability?.blocks(date) == true) return PlanTabStatus.None
        // Closed/current prescriptions and recovery advice retain their Today surfaces.
        if (planning.workouts.any { !it.isOptional && it.isFor(date) }) return PlanTabStatus.None
        val envelope = when (val resource = suggestion) {
            is CachedResource.Available -> resource.value
            is CachedResource.Failed -> resource.cachedValue
            CachedResource.Loading -> null
        } ?: return PlanTabStatus.None
        if (!envelope.isCurrent(now, planning.calendar?.zone() ?: ZoneOffset.UTC) ||
            envelope.planContext?.planId != plan.id || envelope.primary != null ||
            envelope.decision.safetyFlags.isNotEmpty() ||
            envelope.decision.reasons.any { it in setOf("plan_paused", "temporarily_unavailable", "planned_workout_completed_today", "recovery_change_recommended", "recovery_advised") } ||
            envelope.relationship == "optionalRecovery") return PlanTabStatus.None
        return if ("scheduled_rest_day" in envelope.decision.reasons) PlanTabStatus.RestDay else PlanTabStatus.None
    }
    val hasConfirmedNoPlan: Boolean
        get() {
            val snapshot = planning as? CachedResource.Available ?: return false
            val planSuggestion = when (suggestion) {
                is CachedResource.Available -> suggestion.value.takeUnless { suggestion.isStale }
                is CachedResource.Failed -> suggestion.cachedValue
                CachedResource.Loading -> null
            }
            val hasCurrentPlanSuggestion = planSuggestion?.planContext != null &&
                planSuggestion.isCurrentForAccount()
            return snapshot.value.plan == null && !hasCurrentPlanSuggestion
        }
    val primarySuggestion: ActivitySuggestion?
        get() = (suggestion as? CachedResource.Available)?.value?.takeIf { planningSnapshot?.planUnavailableToday() != true && completedPlannedWorkoutToday == null && it.isCurrentForAccount() }?.primary?.takeUnless { isSavedPlannedWorkout(it.plannedWorkoutId) }
    private fun isSavedPlannedWorkout(workoutId: String?): Boolean = workoutId != null &&
        planningSnapshot?.workouts?.any { it.id == workoutId && (it.status == "pending" || it.status == "completed") } == true
    val pendingAdjustment: AdjustmentProposal?
        get() = when (personalization) {
            is CachedResource.Available -> personalization.value.pendingAdjustment
            is CachedResource.Failed -> personalization.cachedValue?.pendingAdjustment
            CachedResource.Loading -> null
        }
    val isStale: Boolean
        get() = (suggestion as? CachedResource.Available)?.isStale == true
    val suggestionUpdatedAtEpochMs: Long?
        get() = (suggestion as? CachedResource.Available)?.updatedAtEpochMs
    val hasNoCachedSuggestion: Boolean
        get() = suggestion is CachedResource.Failed || (suggestion is CachedResource.Loading && refreshError != null) ||
            (suggestion is CachedResource.Available && suggestion.value.primary == null)
}

enum class PlanCatalogAvailability { ResolvingCache, Unavailable, Available }

data class PlanPickerUiState(
    val open: Boolean = false,
    val loading: Boolean = false,
    val isEmbeddedBrowse: Boolean = false,
    val catalogAvailability: PlanCatalogAvailability = PlanCatalogAvailability.ResolvingCache,
    val refreshRequestedByUser: Boolean = false,
    val recommendations: List<PlanRecommendation> = emptyList(),
    val selected: PlanRecommendation? = null,
    val replacing: Boolean = false,
    val error: Boolean = false,
    val loadingError: Boolean = false,
    val constraintError: TodayDataError? = null,
)

sealed interface TodayMessage {
    data object CouldNotRefresh : TodayMessage
    data object ReadinessSavedOffline : TodayMessage
    data object CouldNotAdjust : TodayMessage
    data object AdjustmentApplied : TodayMessage
    data object OriginalKept : TodayMessage
    data object PlanEnded : TodayMessage
    data object CouldNotEndPlan : TodayMessage
}

@HiltViewModel
class TodayViewModel @Inject constructor(
    private val repository: TodayRepository,
    private val analytics: ProductAnalytics,
    private val weatherPolicy: TodayWeatherPolicy,
    private val activities: ActivityRepository,
    private val musicProvider: com.plainstride.outbound.core.music.MusicProvider,
) : ViewModel() {
    // A single encrypted session is active at a time; account bootstrap can later provide the
    // opaque server account ID without exposing identity details to this feature.
    private val accountScope = MutableStateFlow("authenticated_account" to Locale.getDefault().toLanguageTag())
    private val refreshing = MutableStateFlow(false)
    private val mutationInFlight = MutableStateFlow(false)
    private val refreshError = MutableStateFlow<TodayDataError?>(null)
    private val sessionState = MutableStateFlow(false to false)
    val music = musicProvider.state
    val messages = MutableSharedFlow<TodayMessage>(extraBufferCapacity = 1)
    private val mutableWeather = MutableStateFlow<WeatherGuidance?>(null)
    val weather = mutableWeather
    private val mutablePlanPicker = MutableStateFlow(PlanPickerUiState())
    val planPicker = mutablePlanPicker
    // Embedded Plan browsing never opens Today’s contextual More Plans dialog.
    private val mutablePlanTabPicker = MutableStateFlow(PlanPickerUiState())
    val planTabPicker = mutablePlanTabPicker
    private val recommendationLoads = mutableMapOf<MutableStateFlow<PlanPickerUiState>, kotlinx.coroutines.Job>()

    val completedWorkoutIds = accountScope.flatMapLatest { activities.observeCompletedWorkoutIds(it.first) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptySet())

    fun trackCompletionChoice(action: String) = analytics.record(AnalyticsEvent("feature_exposed", mapOf(
        AnalyticsProperty.Feature to "manual_workout_completion", AnalyticsProperty.SelectionType to action,
        AnalyticsProperty.Result to "opened", AnalyticsProperty.EntrySource to "plan_workout_details")))

    val raceHistory = accountScope.flatMapLatest { activities.observeHistory(it.first) }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())

    private val mutableState = MutableStateFlow(TodayUiState())
    val state = mutableState.asStateFlow()
    private val mutableRailPhoto = MutableStateFlow<Pair<String, android.graphics.Bitmap>?>(null)
    internal val railPhoto = mutableRailPhoto.asStateFlow()
    private var observation: kotlinx.coroutines.Job? = null

    init { refreshWeather() }

    fun configure(accountId: String, localeTag: String, initialState: TodayUiState? = null) {
        if (accountScope.value == accountId to localeTag) return
        closePlanPicker()
        closePlanTabPicker()
        observation?.cancel()
        if (mutableRailPhoto.value?.first != accountId) mutableRailPhoto.value = null
        accountScope.value = accountId to localeTag
        refreshError.value = initialState?.refreshError
        mutableState.value = initialState ?: TodayUiState()
        observation = viewModelScope.launch {
            combine(repository.observePlanning(accountId, localeTag), repository.observeSuggestion(accountId, localeTag),
                repository.observePersonalization(accountId, localeTag), repository.observeStandaloneWorkouts(accountId, localeTag),
                combine(refreshing, mutationInFlight, refreshError, sessionState) { a, b, c, d -> Meta(a, b, c, d) }
            ) { planning, suggestion, personalization, catalog, meta ->
                val plannedCompletion = (planning as? CachedResource.Available)?.value?.today?.status == "completed"
                TodayUiState(planning, suggestion, personalization, catalog, meta.refreshing, meta.mutating,
                    meta.error, meta.session.first, plannedCompletion)
            }.collect { mutableState.value = it }
        }
        if (initialState == null) refresh()
    }

    fun refreshWeather() = viewModelScope.launch {
        when (val result = weatherPolicy.guidance()) {
            is TodayWeatherResult.Available -> mutableWeather.value = result.guidance
            TodayWeatherResult.PermissionRequired -> Unit
            TodayWeatherResult.Unavailable -> Unit
        }
    }

    fun updateSessionState(active: Boolean, completedToday: Boolean) {
        sessionState.value = active to completedToday
    }

    fun openPlanPicker(entrySource: String = "today_planned_card_change", refreshRequestedByUser: Boolean = false) =
        loadPlanRecommendations(mutablePlanPicker, entrySource, refreshRequestedByUser)

    fun openPlanTabPicker(entrySource: String = "plan_tab", refreshRequestedByUser: Boolean = false) =
        loadPlanRecommendations(mutablePlanTabPicker, entrySource, refreshRequestedByUser)

    private fun loadPlanRecommendations(
        picker: MutableStateFlow<PlanPickerUiState>, entrySource: String, refreshRequestedByUser: Boolean,
    ) {
        recommendationLoads.remove(picker)?.cancel()
        picker.value = picker.value.copy(open = true, loading = true, refreshRequestedByUser = refreshRequestedByUser, isEmbeddedBrowse = entrySource == "plan_tab", error = false, loadingError = false, selected = null, constraintError = null)
        analytics.record(AnalyticsEvent("planning_surface_opened", mapOf(
            AnalyticsProperty.SourceType to "plan_picker",
            AnalyticsProperty.EntrySource to entrySource,
        )))
        recommendationLoads[picker] = viewModelScope.launch {
            val scope = accountScope.value
            kotlinx.coroutines.coroutineScope {
                launch {
                    val failure = try { repository.refreshPublicPlanCatalog(scope.first, scope.second) }
                    catch (error: Exception) {
                        if (error is kotlinx.coroutines.CancellationException) throw error
                        android.util.Log.e("Planning", "public_catalog_load_failed category=${error.javaClass.simpleName}")
                        TodayDataError.InvalidServerResponse
                    }
                    ensureActive()
                    if (accountScope.value != scope) return@launch
                    picker.value = picker.value.copy(loading = false, error = failure != null, loadingError = failure != null)
                    analytics.record(AnalyticsEvent("feature_exposed", mapOf(
                        AnalyticsProperty.Feature to "public_plan_catalog",
                        AnalyticsProperty.Result to if (failure == null) "refreshed" else "failed",
                    )))
                }
                combine(repository.observePublicPlanCatalog(scope.first, scope.second), repository.observePlanning(scope.first, scope.second)) { resource, planningResource ->
                    val planning = when (planningResource) {
                        is CachedResource.Available -> planningResource.value
                        is CachedResource.Failed -> planningResource.cachedValue
                        CachedResource.Loading -> null
                    }
                    resource to planning?.takeIf { it.plan != null }?.goal?.constraints?.templateID
                }.catch { error ->
                    if (error is kotlinx.coroutines.CancellationException) throw error
                    android.util.Log.e("Planning", "public_catalog_observe_failed category=${error.javaClass.simpleName}")
                    if (accountScope.value == scope) picker.value = picker.value.copy(loading = false, error = true, loadingError = true,
                        catalogAvailability = if (picker.value.catalogAvailability == PlanCatalogAvailability.Available) PlanCatalogAvailability.Available else PlanCatalogAvailability.Unavailable)
                }.collect { (resource, activeTemplateId) ->
                    ensureActive()
                    if (accountScope.value != scope) return@collect
                    when (resource) {
                        is CachedResource.Available -> picker.value = picker.value.copy(
                            catalogAvailability = PlanCatalogAvailability.Available,
                            recommendations = resource.value.recommendations.filter { it.template["id"]?.jsonPrimitive?.contentOrNull != activeTemplateId },
                        )
                        is CachedResource.Failed -> picker.value = picker.value.copy(error = true, loadingError = true,
                            catalogAvailability = if (picker.value.catalogAvailability == PlanCatalogAvailability.Available) PlanCatalogAvailability.Available else PlanCatalogAvailability.Unavailable)
                        // This emission follows the first Room read; it means no cached catalog exists.
                        CachedResource.Loading -> picker.value = picker.value.copy(catalogAvailability = PlanCatalogAvailability.Unavailable)
                    }
                }
            }
        }
    }

    fun trackPlanDetailsOpened(workoutCount: Int, entrySource: String) {
        analytics.record(AnalyticsEvent("planning_surface_opened", mapOf(
            AnalyticsProperty.SourceType to "plan_details",
            AnalyticsProperty.EntrySource to entrySource,
            AnalyticsProperty.CountBucket to when (workoutCount) {
                0 -> "0"
                1 -> "1"
                in 2..3 -> "2_3"
                in 4..7 -> "4_7"
                else -> "8_plus"
            },
        )))
        val progress = (state.value.planning as? CachedResource.Available)?.value?.currentVersion?.engineDecision
        if (progress?.programmeDoseStatus == "needs_review" || progress?.programmeTimelineStatus == "needs_review") {
            analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "running_programme_review")))
        }
    }

    fun trackPlanScheduleWeekToggled(expanded: Boolean) = analytics.record(AnalyticsEvent(
        "feature_exposed", mapOf(
            AnalyticsProperty.Feature to "plan_schedule_week_toggled",
            AnalyticsProperty.Result to if (expanded) "expanded" else "collapsed",
        ),
    ))

    fun trackDailyRecommendationDetailsOpened(entrySource: String) = analytics.record(AnalyticsEvent("planning_surface_opened", mapOf(
        AnalyticsProperty.SourceType to "daily_recommendation_details",
        AnalyticsProperty.EntrySource to entrySource,
    )))

    fun trackEndPlanConfirmation() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(
        AnalyticsProperty.Feature to "plan_end_confirmation",
    )))

    fun endPlan() {
        if (mutationInFlight.value) return
        viewModelScope.launch {
            mutationInFlight.value = true
            val (accountId, localeTag) = accountScope.value
            try {
                val result = try {
                    repository.clearPlan(accountId, localeTag)
                } catch (error: Exception) {
                    if (error is kotlinx.coroutines.CancellationException) throw error
                    Result.failure(error)
                }
                result.fold(
                    onSuccess = {
                        analytics.record(AnalyticsEvent("training_plan_ended", mapOf(AnalyticsProperty.EntrySource to "plan_details")))
                        messages.emit(TodayMessage.PlanEnded)
                        refresh()
                    },
                    onFailure = { error ->
                        if (error is kotlinx.coroutines.CancellationException) throw error
                        kotlinx.coroutines.currentCoroutineContext().ensureActive()
                        val category = (error as? TodayRepositoryException)?.dataError?.javaClass?.simpleName ?: error.javaClass.simpleName
                        android.util.Log.w("PlainstridePlanning", "End plan failed category=$category")
                        analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "plan_end_failed")))
                        messages.emit(TodayMessage.CouldNotEndPlan)
                    },
                )
            } finally {
                mutationInFlight.value = false
            }
        }
    }

    fun selectPlanRecommendation(recommendation: PlanRecommendation?) {
        mutablePlanPicker.value = mutablePlanPicker.value.copy(selected = recommendation)
    }

    fun selectPlanTabRecommendation(recommendation: PlanRecommendation?) {
        mutablePlanTabPicker.value = mutablePlanTabPicker.value.copy(selected = recommendation)
    }

    fun confirmPlanRecommendation(recommendation: PlanRecommendation, replacing: Boolean) =
        activatePlanRecommendation(mutablePlanPicker, recommendation, replacing)

    fun confirmPlanTabRecommendation(recommendation: PlanRecommendation, replacing: Boolean) =
        activatePlanRecommendation(mutablePlanTabPicker, recommendation, replacing)

    private fun activatePlanRecommendation(
        picker: MutableStateFlow<PlanPickerUiState>, recommendation: PlanRecommendation, replacing: Boolean,
    ) {
        if (picker.value.replacing || !mutationInFlight.compareAndSet(false, true)) return
        picker.value = picker.value.copy(replacing = true, error = false, loadingError = false, constraintError = null)
        val scope = accountScope.value
        viewModelScope.launch {
            try {
                val result = try { repository.activatePlanRecommendation(scope.first, scope.second, recommendation) }
                catch (error: Exception) {
                    if (error is kotlinx.coroutines.CancellationException) throw error
                    Result.failure(error)
                }
                kotlinx.coroutines.currentCoroutineContext().ensureActive()
                if (accountScope.value != scope) return@launch
                result.fold(
                    onSuccess = {
                        recommendationLoads.remove(picker)?.cancel()
                        picker.value = PlanPickerUiState()
                        refresh()
                        analytics.record(AnalyticsEvent("training_plan_recommendation_selected", mapOf(
                            AnalyticsProperty.Result to "success",
                            AnalyticsProperty.SelectionType to if (replacing) "replace" else "new",
                        )))
                    },
                    onFailure = { error ->
                        val category = (error as? TodayRepositoryException)?.dataError
                        if (category in setOf(TodayDataError.DailyAvailabilityConflict, TodayDataError.RunningScheduleConflict, TodayDataError.ProgrammeTimelineConflict, TodayDataError.ProgrammeConstraintsConflict)) {
                            android.util.Log.i("Planning", "catalogue_activation_validation category=${category?.javaClass?.simpleName}")
                        } else android.util.Log.e("Planning", "catalogue_activation_failed category=${category?.javaClass?.simpleName ?: error.javaClass.simpleName}")
                        picker.value = picker.value.copy(replacing = false, error = true, constraintError = (error as? TodayRepositoryException)?.dataError)
                        if (category == TodayDataError.CatalogRefreshRequired) {
                            // Preserve the stale detail for inspection; Retry refreshes the list for a new choice.
                            picker.value = picker.value.copy(loadingError = true)
                        }
                        analytics.record(AnalyticsEvent("training_plan_recommendation_selected", mapOf(
                            AnalyticsProperty.Result to "failure",
                            AnalyticsProperty.SelectionType to if (replacing) "replace" else "new",
                        )))
                    },
                )
            } finally { mutationInFlight.value = false }
        }
    }

    suspend fun planChangeContext() = repository.planChangeContext()
    suspend fun previewPlanChange(request: com.plainstride.outbound.core.network.PlanChangeRequest) = repository.previewPlanChange(request)
    suspend fun applyPlanChange(request: com.plainstride.outbound.core.network.PlanChangeApplyRequest): Result<Unit> {
        if (mutationInFlight.value) return Result.failure(IllegalStateException("busy"))
        mutationInFlight.value = true
        return try { repository.applyPlanChange(accountScope.value.first, accountScope.value.second, request) }
        finally { mutationInFlight.value = false }
    }
    fun trackPlanAdjustment(operation: String, result: String) = analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "plan_adjustment_$operation", AnalyticsProperty.Result to result)))

    fun closePlanPicker() = closePlanRecommendations(mutablePlanPicker)
    fun closePlanTabPicker() = closePlanRecommendations(mutablePlanTabPicker)

    private fun closePlanRecommendations(picker: MutableStateFlow<PlanPickerUiState>) {
        recommendationLoads.remove(picker)?.cancel()
        picker.value = PlanPickerUiState()
    }

    fun refresh() {
        if (refreshing.value) return
        viewModelScope.launch {
            refreshing.value = true
            val (accountId, localeTag) = accountScope.value
            refreshError.value = repository.refresh(accountId, localeTag)
            refreshing.value = false
            if (refreshError.value != null) messages.emit(TodayMessage.CouldNotRefresh)
        }
    }

    fun canLaunch(expected: ActivitySuggestion): Boolean = state.value.let { latest ->
        !latest.restRecommended && !latest.mutationInFlight && latest.primarySuggestion == expected
    }

    fun launchIntent(suggestion: ActivitySuggestion, source: String): WorkoutLaunchIntent = suggestion.toWorkoutLaunchIntent(source)

    private var pendingWorkoutChange: WorkoutAdjustmentApplyRequest? = null

    fun submitConstraint(constraint: TodayConstraint, suggestion: ActivitySuggestion, note: String?, minutes: Int) {
        val envelope = (state.value.suggestion as? CachedResource.Available)?.value ?: return
        if (!mutationInFlight.compareAndSet(false, true)) return
        val scope = accountScope.value
        val candidate = WorkoutAdjustmentApplyRequest(
            idempotencyKey = pendingWorkoutChange?.idempotencyKey ?: UUID.randomUUID().toString(),
            workoutId = suggestion.plannedWorkoutId ?: suggestion.id, suggestionId = suggestion.id,
            validForDate = envelope.validForDate, choice = constraint.wireValue, minutes = minutes,
            note = note?.trim()?.take(160)?.takeIf(String::isNotEmpty),
        )
        val request = if (candidate == pendingWorkoutChange) candidate else candidate.copy(idempotencyKey = UUID.randomUUID().toString())
        pendingWorkoutChange = request
        val analyticsChoice = if (constraint == TodayConstraint.LimitedTime) "short_on_time" else constraint.wireValue
        analytics.record(AnalyticsEvent("today_adjustment_selected", mapOf(AnalyticsProperty.Result to analyticsChoice, AnalyticsProperty.SourceType to "workout_change")))
        analytics.record(AnalyticsEvent("today_adjustment_decided", mapOf(AnalyticsProperty.Result to "accepted", AnalyticsProperty.SourceType to "workout_change")))
        viewModelScope.launch {
            try {
                val result = repository.applyWorkoutAdjustment(scope.first, scope.second, request)
                if (accountScope.value != scope) return@launch
                if (result.isSuccess) {
                    pendingWorkoutChange = null
                    messages.emit(TodayMessage.AdjustmentApplied)
                } else reportWorkoutAdjustmentFailure("apply", result.exceptionOrNull() ?: IllegalStateException())
            } catch (error: Exception) {
                if (error is kotlinx.coroutines.CancellationException) throw error
                if (accountScope.value == scope) reportWorkoutAdjustmentFailure("apply", error)
            } finally {
                mutationInFlight.value = false
            }
        }
    }

    fun decideAdjustment(adjustmentId: String, accept: Boolean) {
        if (mutationInFlight.value) return
        val scope = accountScope.value
        analytics.record(AnalyticsEvent("today_adjustment_decided", mapOf(AnalyticsProperty.Result to if (accept) "accepted" else "kept_original", AnalyticsProperty.SourceType to "workout_change")))
        viewModelScope.launch {
            mutationInFlight.value = true
            try {
                val result = repository.decideAdjustment(scope.first, scope.second, adjustmentId, accept)
                if (accountScope.value != scope) return@launch
                if (result.isSuccess) {
                    messages.emit(if (accept) TodayMessage.AdjustmentApplied else TodayMessage.OriginalKept)
                } else {
                    reportWorkoutAdjustmentFailure("decision", result.exceptionOrNull() ?: IllegalStateException())
                }
            } catch (error: Exception) {
                if (error is kotlinx.coroutines.CancellationException) throw error
                if (accountScope.value == scope) reportWorkoutAdjustmentFailure("decision", error)
            } finally {
                mutationInFlight.value = false
            }
        }
    }

    private suspend fun reportWorkoutAdjustmentFailure(operation: String, error: Throwable, message: TodayMessage = TodayMessage.CouldNotAdjust) {
        if (error is kotlinx.coroutines.CancellationException) throw error
        val category = (error as? TodayRepositoryException)?.dataError?.javaClass?.simpleName ?: error.javaClass.simpleName
        android.util.Log.w("PlainstridePlanning", "Workout adjustment $operation failed category=$category")
        messages.emit(message)
    }

    suspend fun cachedCompletionCandidates(workout: com.plainstride.outbound.core.model.PlannedWorkout): List<com.plainstride.outbound.core.model.activity.WorkoutLinkCandidate> {
        val scope = accountScope.value
        val day = planningLogicalDate(workout.scheduledDate)
        val zone = state.value.planningSnapshot?.calendar?.zone() ?: ZoneOffset.UTC
        val result = activities.cachedCompletionCandidates(scope.first, workout.modality).filter {
            day != null && java.time.Instant.parse(it.startedAt).atZone(zone).toLocalDate() == day
        }
        if (accountScope.value != scope) throw kotlinx.coroutines.CancellationException()
        return result
    }

    suspend fun completionCandidates(workout: com.plainstride.outbound.core.model.PlannedWorkout): List<com.plainstride.outbound.core.model.activity.WorkoutLinkCandidate> {
        val scope = accountScope.value
        // Scheduled timestamps encode logical date labels; only activity instants use the account zone.
        val day = planningLogicalDate(workout.scheduledDate)
        val zone = state.value.planningSnapshot?.calendar?.zone() ?: ZoneOffset.UTC
        val result = activities.completionCandidates(scope.first, workout.modality).filter {
            day != null && java.time.Instant.parse(it.startedAt).atZone(zone).toLocalDate() == day
        }
        if (accountScope.value != scope) throw kotlinx.coroutines.CancellationException()
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "manual_workout_completion_picker", AnalyticsProperty.SourceType to "same_day", AnalyticsProperty.Result to if (result.isEmpty()) "empty" else "shown")))
        return result
    }

    suspend fun setManualCompletion(workoutId: String, action: String, activityId: String?): Boolean {
        if (mutationInFlight.value) return false
        val scope = accountScope.value
        mutationInFlight.value = true
        try {
            val result = repository.completeWorkout(scope.first, scope.second, workoutId, com.plainstride.outbound.core.network.PlannedWorkoutCompletionRequest(manualAction = action, activityId = activityId))
            kotlinx.coroutines.currentCoroutineContext().ensureActive()
            if (accountScope.value != scope) return false
            analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "manual_workout_completion", AnalyticsProperty.SelectionType to action, AnalyticsProperty.Result to if (result.isSuccess) "success" else "failure")))
            if (result.isFailure) android.util.Log.w("PlainstridePlanning", "manual_completion_failed category=${result.exceptionOrNull()?.javaClass?.simpleName ?: "unknown"}")
            if (result.isSuccess) {
                if (action == "link" && activityId != null) activities.invalidateCompletionCandidate(scope.first, activityId)
                // The accepted plan is already checkpointed; release controls before association reads.
                viewModelScope.launch {
                    try { if (accountScope.value == scope) activities.refreshCompletionAssociations(scope.first) }
                    catch (error: Exception) {
                        if (error is kotlinx.coroutines.CancellationException) throw error
                        android.util.Log.w("PlainstridePlanning", "manual_completion_refresh_failed category=${error.javaClass.simpleName}")
                    }
                }
            }
            return result.isSuccess
        } finally { mutationInFlight.value = false }
    }

    suspend fun updateRaceGoal(goalId: String, request: com.plainstride.outbound.core.network.RaceGoalUpdateRequest): Boolean {
        if (mutationInFlight.value) return false
        mutationInFlight.value = true
        val (accountId, localeTag) = accountScope.value
        val result = repository.updateRaceGoal(accountId, localeTag, goalId, request)
        mutationInFlight.value = false
        analytics.record(AnalyticsEvent("race_goal_updated", mapOf(AnalyticsProperty.Result to if (result.isSuccess) "success" else "failure", AnalyticsProperty.SelectionType to if (request.shortRunSessions) "short" else "standard")))
        if ((result.exceptionOrNull() as? TodayRepositoryException)?.dataError in setOf(TodayDataError.DailyAvailabilityConflict, TodayDataError.GoalTimelineUnrealistic, TodayDataError.RunningScheduleConflict, TodayDataError.ProgrammeTimelineConflict, TodayDataError.ProgrammeConstraintsConflict)) {
            android.util.Log.i("Planning", "race_goal_update_validation category=${(result.exceptionOrNull() as? TodayRepositoryException)?.dataError?.javaClass?.simpleName}")
            throw result.exceptionOrNull()!!
        }
        if (result.isFailure) android.util.Log.e("Planning", "race_goal_update_failed category=${(result.exceptionOrNull() as? TodayRepositoryException)?.dataError?.javaClass?.simpleName ?: "unknown"}")
        if (result.isSuccess) refresh()
        return result.isSuccess
    }

    suspend fun updateRunningBenchmark(goalId: String, report: com.plainstride.outbound.core.model.RunningBenchmarkReport?): Boolean {
        if (mutationInFlight.value) return false
        mutationInFlight.value = true
        try {
            val (accountId, localeTag) = accountScope.value
            val result = repository.updateRunningBenchmark(accountId, localeTag, goalId, com.plainstride.outbound.core.network.RunningBenchmarkUpdateRequest(report))
            kotlinx.coroutines.currentCoroutineContext().ensureActive()
            analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to if (report == null) "running_benchmark_removed" else "running_benchmark_saved", AnalyticsProperty.Result to if (result.isSuccess) "success" else "failure")))
            val validationError = (result.exceptionOrNull() as? TodayRepositoryException)?.dataError
            if (validationError in setOf(TodayDataError.DailyAvailabilityConflict, TodayDataError.RunningBenchmarkInvalid, TodayDataError.RunningScheduleConflict, TodayDataError.ProgrammeTimelineConflict, TodayDataError.ProgrammeConstraintsConflict, TodayDataError.GoalTimelineUnrealistic)) {
                android.util.Log.i("Planning", "running_benchmark_validation category=${validationError?.javaClass?.simpleName}")
                throw result.exceptionOrNull()!!
            }
            if (result.isFailure) {
                val failure = result.exceptionOrNull()
                val category = (failure as? TodayRepositoryException)?.dataError?.javaClass?.simpleName ?: failure?.javaClass?.simpleName ?: "unknown"
                android.util.Log.e("Planning", "running_benchmark_update_failed category=$category")
            }
            if (result.isSuccess) refresh()
            return result.isSuccess
        } finally { mutationInFlight.value = false }
    }

    fun trackRunningBenchmarkOpened() = analytics.record(AnalyticsEvent("planning_surface_opened", mapOf(AnalyticsProperty.SourceType to "running_benchmark", AnalyticsProperty.EntrySource to "plan_details")))

    fun trackRaceGoalOpened() = analytics.record(AnalyticsEvent("planning_surface_opened", mapOf(AnalyticsProperty.SourceType to "race_goal_edit", AnalyticsProperty.EntrySource to "plan_details")))

    fun trackEventUnitSelected(changeType: String) {
        if (changeType != "event_distance_unit" && changeType != "event_pace_unit") return
        analytics.record(AnalyticsEvent("preference_changed", mapOf(AnalyticsProperty.ChangeType to changeType)))
    }

    fun trackWorkoutStarted(source: String) = analytics.record(
        AnalyticsEvent("workout_started", mapOf(AnalyticsProperty.Source to source)),
    )

    fun trackCardDisplayChanged(minimized: Boolean) = analytics.record(
        AnalyticsEvent(
            "today_card_display_changed",
            mapOf(
                AnalyticsProperty.SourceType to "planned_workout",
                AnalyticsProperty.SelectionType to if (minimized) "minimized" else "expanded",
            ),
        ),
    )

    fun trackCompletedPlanActivityOpened() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(
        AnalyticsProperty.Feature to "plan_completed_activity", AnalyticsProperty.Result to "opened",
    )))

    fun trackRecoveryAdviceShown() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(
        AnalyticsProperty.Feature to "planned_workout_recovery_advice",
    )))

    fun trackRecoveryAdviceOpened() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(
        AnalyticsProperty.Feature to "planned_workout_recovery_advice",
        AnalyticsProperty.Result to "opened",
    )))

    fun trackWorkoutChangeOpened() {
        analytics.record(
        AnalyticsEvent("planning_surface_opened", mapOf(
            AnalyticsProperty.SourceType to "workout_change",
            AnalyticsProperty.EntrySource to "today_planned_card_change",
        )),
        )
    }

    fun trackPlannedWorkoutWarmupOpened() = analytics.record(
        AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "planned_workout_warmup",
            AnalyticsProperty.Result to "opened",
        )),
    )

    fun trackPlannedWorkoutDetailsOpened() = analytics.record(
        AnalyticsEvent("planning_surface_opened", mapOf(
            AnalyticsProperty.SourceType to "planned_workout_details",
            AnalyticsProperty.EntrySource to "today_planned_card",
        )),
    )

    fun trackScheduledPlanWorkoutOpened() = analytics.record(
        AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "plan_workout_details",
            AnalyticsProperty.Result to "opened",
        )),
    )

    fun trackPlanPhaseSummaryShown() = analytics.record(
        AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "plan_phase_summary",
            AnalyticsProperty.Result to "shown",
        )),
    )

    fun trackWeatherDetailsOpened() = analytics.record(
        AnalyticsEvent("today_weather_details_opened", mapOf(AnalyticsProperty.Source to "today_weather_pill")),
    )

    fun trackWeatherAttributionOpened() = analytics.record(
        AnalyticsEvent("weather_attribution_opened", mapOf(AnalyticsProperty.Source to "today_weather_details")),
    )

    fun trackRacePlannerOpened() = analytics.record(AnalyticsEvent("planning_surface_opened", mapOf(
        AnalyticsProperty.SourceType to "race", AnalyticsProperty.EntrySource to "manual_mode_row",
    )))

    fun trackRacePlanApplied(plan: TodayRacePlan) = analytics.record(AnalyticsEvent("activity_configuration_changed", mapOf(
        AnalyticsProperty.ChangeType to "race_plan",
        AnalyticsProperty.GoalType to "race",
        AnalyticsProperty.SourceType to plan.recommendationSource,
        AnalyticsProperty.PacingStrategy to plan.pacingStrategy,
        AnalyticsProperty.TargetBucket to when {
            plan.distanceMeters < 10_000 -> "5k_10k"
            plan.distanceMeters < 21_097.5 -> "10k_half"
            else -> "half_plus"
        },
    )))

    internal fun setRailPhoto(accountId: String, photo: android.graphics.Bitmap?) {
        if (accountScope.value.first == accountId) mutableRailPhoto.value = photo?.let { accountId to it }
    }

    fun trackTodayActionRail(event: TodayRailEvent) = analytics.record(
        AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "today_action_rail",
            AnalyticsProperty.Result to event.result,
        )),
    )

    fun trackLaunchFeatureExposed(feature: String) = analytics.record(
        AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to feature)),
    )

    fun trackLaunchConfiguration(changeType: String, selection: String) = analytics.record(
        AnalyticsEvent(
            "activity_configuration_changed",
            buildMap {
                put(AnalyticsProperty.ChangeType, if (changeType == "today_sport_selector_tip") "coordinated_tooltip" else changeType)
                if (changeType == "today_sport_selector_tip") put(AnalyticsProperty.SourceType, "today_sport_selector")
                put(AnalyticsProperty.SelectionType, selection)
                if (changeType == "goal_mode") put(AnalyticsProperty.EntrySource, "compact_goal_card")
            },
        ),
    )

    fun trackGoalEditorOpened(activity: TodayActivityChoice, goal: TodayGoalChoice, plannedSelected: Boolean) = analytics.record(
        AnalyticsEvent("goal_editor_opened", mapOf(AnalyticsProperty.ActivityType to activity.name.lowercase(),
            AnalyticsProperty.GoalType to if (plannedSelected) "planned" else goal.name.lowercase(), AnalyticsProperty.EntrySource to "compact_goal_card")),
    )

    fun trackManualWorkoutStarted(activity: TodayActivityChoice, goal: TodayGoalChoice) = analytics.record(
        AnalyticsEvent(
            "workout_started",
            mapOf(AnalyticsProperty.Source to "today_manual", AnalyticsProperty.ActivityType to activity.name.lowercase(), AnalyticsProperty.GoalType to goal.name.lowercase()),
        ),
    )

    suspend fun readGoalProfile(): com.plainstride.outbound.core.model.TrainingProfile? =
        readGoalProfile(allowCachedFallback = true)

    suspend fun readCurrentPrimaryMotivation(): com.plainstride.outbound.core.model.PrimaryMotivation? =
        readGoalProfile(allowCachedFallback = false)?.primaryMotivation

    private suspend fun readGoalProfile(allowCachedFallback: Boolean): com.plainstride.outbound.core.model.TrainingProfile? {
        val result = repository.trainingProfile(allowCachedFallback = allowCachedFallback)
        val error = result.exceptionOrNull()
        if (error is kotlinx.coroutines.CancellationException) throw error
        if (error != null) android.util.Log.w("PlainstrideToday", "goal_profile_read_failed type=${error.javaClass.simpleName}")
        return result.getOrNull()
    }

    suspend fun saveGoalWeight(kilograms: Double): Boolean {
        if (!kilograms.isFinite() || kilograms !in 25.0..350.0) return false
        // Re-read immediately before patching; never invent or overwrite unrelated profile values.
        val initiatingAccount = accountScope.value.first
        val fresh = repository.trainingProfile(allowCachedFallback = false)
        fresh.exceptionOrNull()?.let { error ->
            if (error is kotlinx.coroutines.CancellationException) throw error
            android.util.Log.w("PlainstrideToday", "goal_weight_profile_read_failed type=${error.javaClass.simpleName}")
        }
        val profile = fresh.getOrNull() ?: return false
        if (accountScope.value.first != initiatingAccount) return false
        val result = repository.updateTrainingProfile(com.plainstride.outbound.core.network.TrainingProfileRequest(
            sexAtBirth = profile.sexAtBirth, birthDate = profile.birthDate, heightCentimeters = profile.heightCentimeters,
            weightKilograms = kilograms, primaryMotivation = profile.primaryMotivation, preferredRunGoalType = profile.preferredRunGoalType,
        ))
        val error = result.exceptionOrNull()
        if (error is kotlinx.coroutines.CancellationException) throw error
        if (error != null) android.util.Log.w("PlainstrideToday", "goal_weight_save_failed type=${error.javaClass.simpleName}")
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "calorie_goal_weight", AnalyticsProperty.Result to if (result.isSuccess) "saved" else "failed")))
        return result.isSuccess && accountScope.value.first == initiatingAccount
    }

    suspend fun calorieEstimate(
        activity: TodayActivityChoice,
        target: Int,
    ): PlannedCalorieEstimate? {
        val profileResult = repository.trainingProfile(preferCached = true)
        profileResult.exceptionOrNull()?.let { error ->
            if (error is kotlinx.coroutines.CancellationException) throw error
            android.util.Log.w("PlainstrideToday", "calorie_estimate_profile_read_failed type=${error.javaClass.simpleName}")
        }
        val profile = profileResult.getOrNull() ?: return null
        if (activity == TodayActivityChoice.WALK) {
            return WorkoutCalorieEstimator.plannedWalk(target, profile.weightKilograms)
        }
        if (activity != TodayActivityChoice.RUN) return null

        val accountId = accountScope.value.first
        val saved = activities.observeHistory(accountId, limit = 30).first().map { item ->
            ActivityFacts(
                activityType = item.type,
                startedAt = item.startedAt,
                durationSeconds = item.durationSecs,
                distanceMeters = item.distanceM,
                averagePaceSecondsPerKilometer = item.averagePaceSecsPerKm,
                elevationGainMeters = item.elevationGainM ?: 0.0,
                energyKilocalories = item.energyKilocalories,
            )
        }
        val calibrationCompleted =
            (state.value.personalization as? CachedResource.Available)
                ?.value
                ?.calibration
                ?.status == CalibrationStatus.completed
        val pace = WorkoutCalorieEstimator
            .resolveLearnedRunPace(saved, calibrationCompleted)
            .secondsPerKilometer
        return WorkoutCalorieEstimator.plannedRunByCalories(
            target,
            profile.weightKilograms,
            pace,
        )
    }

    private data class Meta(
        val refreshing: Boolean,
        val mutating: Boolean,
        val error: TodayDataError?,
        val session: Pair<Boolean, Boolean>,
    )
}
