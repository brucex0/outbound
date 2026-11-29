package com.plainstride.outbound.feature.today

import kotlinx.coroutines.flow.Flow
import com.plainstride.outbound.core.model.ActivitySuggestionEnvelope
import com.plainstride.outbound.core.model.PersonalizationSnapshot
import com.plainstride.outbound.core.model.PlanningState
import com.plainstride.outbound.core.model.StandaloneWorkoutCatalog
import com.plainstride.outbound.core.model.TrainingProfile
import com.plainstride.outbound.core.network.CreateTrainingGoalRequest
import com.plainstride.outbound.core.network.PlanRecommendation
import com.plainstride.outbound.core.network.PlanRecommendationsResponse
import com.plainstride.outbound.core.network.PlannedWorkoutCompletionRequest
import com.plainstride.outbound.core.network.PlanningReadinessRequest
import com.plainstride.outbound.core.network.ReadinessCheckInRequest
import com.plainstride.outbound.core.network.RunnerProfileRequest
import com.plainstride.outbound.core.network.TrainingProfileRequest
import com.plainstride.outbound.core.network.WorkoutFeedbackRequest

sealed interface CachedResource<out T> {
    data object Loading : CachedResource<Nothing>
    data class Available<T>(val value: T, val isStale: Boolean, val updatedAtEpochMs: Long) : CachedResource<T>
    data class Failed<T>(val error: TodayDataError, val cachedValue: T? = null) : CachedResource<T>
}

sealed interface TodayDataError {
    data object SignedOut : TodayDataError
    data object Offline : TodayDataError
    data object DailyAvailabilityConflict : TodayDataError
    data object RunningScheduleConflict : TodayDataError
    data object ProgrammeTimelineConflict : TodayDataError
    data object ProgrammeConstraintsConflict : TodayDataError
    data object GoalTimelineUnrealistic : TodayDataError
    data object RunningBenchmarkInvalid : TodayDataError
    data object InvalidServerResponse : TodayDataError
    data object PermissionDenied : TodayDataError
    data object NotFound : TodayDataError
    data object CatalogRefreshRequired : TodayDataError
    data object Conflict : TodayDataError
    data object RateLimited : TodayDataError
    data object ServerUnavailable : TodayDataError
    data class Unexpected(val requestId: String? = null) : TodayDataError
}

interface TodayRepository {
    suspend fun planChangeContext(): Result<com.plainstride.outbound.core.network.PlanChangeContext> = Result.failure(IllegalStateException("unsupported"))
    suspend fun previewPlanChange(request: com.plainstride.outbound.core.network.PlanChangeRequest): Result<com.plainstride.outbound.core.network.PlanChangePreview> = Result.failure(IllegalStateException("unsupported"))
    suspend fun applyPlanChange(accountId: String, localeTag: String, request: com.plainstride.outbound.core.network.PlanChangeApplyRequest): Result<Unit> = Result.failure(IllegalStateException("unsupported"))
    fun observePlanning(accountId: String, localeTag: String): Flow<CachedResource<PlanningState>>
    fun observeSuggestion(accountId: String, localeTag: String): Flow<CachedResource<ActivitySuggestionEnvelope>>
    fun observePersonalization(accountId: String, localeTag: String): Flow<CachedResource<PersonalizationSnapshot>>
    fun observeStandaloneWorkouts(accountId: String, localeTag: String): Flow<CachedResource<StandaloneWorkoutCatalog>>
    suspend fun refresh(accountId: String, localeTag: String): TodayDataError?
    suspend fun createGoal(accountId: String, localeTag: String, request: CreateTrainingGoalRequest): Result<PlanningState>
    suspend fun updateRunningBenchmark(accountId: String, localeTag: String, goalId: String, request: com.plainstride.outbound.core.network.RunningBenchmarkUpdateRequest): Result<PlanningState>
    suspend fun updateRaceGoal(accountId: String, localeTag: String, goalId: String, request: com.plainstride.outbound.core.network.RaceGoalUpdateRequest): Result<PlanningState>
    fun observePublicPlanCatalog(accountId: String, localeTag: String): Flow<CachedResource<com.plainstride.outbound.core.network.PublicPlanCatalogResponse>>
    suspend fun refreshPublicPlanCatalog(accountId: String, localeTag: String): TodayDataError?
    suspend fun planRecommendations(): Result<PlanRecommendationsResponse>
    suspend fun activatePlanRecommendation(accountId: String, localeTag: String, recommendation: PlanRecommendation): Result<PlanningState>
    suspend fun submitPlanningReadiness(accountId: String, localeTag: String, request: PlanningReadinessRequest): Result<PlanningState>
    suspend fun skipWorkout(accountId: String, localeTag: String, workoutId: String): Result<PlanningState>
    suspend fun completeWorkout(accountId: String, localeTag: String, workoutId: String, request: PlannedWorkoutCompletionRequest): Result<PlanningState>
    suspend fun clearPlan(accountId: String, localeTag: String): Result<PlanningState>
    suspend fun updateRunnerProfile(accountId: String, localeTag: String, request: RunnerProfileRequest): Result<PersonalizationSnapshot>
    suspend fun submitReadiness(accountId: String, localeTag: String, request: ReadinessCheckInRequest): Result<PersonalizationSnapshot>
    suspend fun applyWorkoutAdjustment(accountId: String, localeTag: String, request: com.plainstride.outbound.core.network.WorkoutAdjustmentApplyRequest): Result<Unit>
    suspend fun previewWorkoutAdjustment(request: com.plainstride.outbound.core.network.WorkoutAdjustmentPreviewRequest): Result<com.plainstride.outbound.core.model.AdjustmentProposal?>
    suspend fun decideAdjustment(accountId: String, localeTag: String, adjustmentId: String, accept: Boolean): Result<Unit>
    suspend fun submitFeedback(accountId: String, localeTag: String, request: WorkoutFeedbackRequest): Result<PersonalizationSnapshot>
    suspend fun trainingProfile(preferCached: Boolean = false, allowCachedFallback: Boolean = true): Result<TrainingProfile>
    suspend fun updateTrainingProfile(request: TrainingProfileRequest): Result<TrainingProfile>
}

class TodayRepositoryException(val dataError: TodayDataError, val httpStatus: Int? = null, val wireCode: String? = null) : Exception()
