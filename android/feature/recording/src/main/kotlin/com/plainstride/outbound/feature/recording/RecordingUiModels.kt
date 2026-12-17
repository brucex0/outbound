package com.plainstride.outbound.feature.recording

import com.plainstride.outbound.core.model.activity.ActivityCompanionType
import kotlinx.serialization.Serializable

enum class RecordingGoalType { FREESTYLE, DISTANCE, TIME, CALORIES, WORKOUT }

@Serializable data class RecordingGoal(
    val type: RecordingGoalType = RecordingGoalType.FREESTYLE,
    val targetDistanceMeters: Double? = null,
    val targetDurationSeconds: Long? = null,
    val targetCalories: Int? = null,
)

@Serializable data class StructuredWorkoutStep(
    val title: String,
    val detail: String? = null,
    val durationSeconds:Int?=null,
    val phase:String?=null,
    val targetPaceSecondsPerKilometer:Double?=null,
    val fasterToleranceSeconds:Double?=null,
    val slowerToleranceSeconds:Double?=null,
    val recognizesTargetLock:Boolean=false,
)

@Serializable enum class FollowedRouteSource { COMMUNITY, IMPORTED, GENERATED, RACE_COURSE }
@Serializable data class FollowedRouteConfiguration(val id:String,val name:String,val source:FollowedRouteSource,val attribution:String?=null,val shape:String?=null,val distanceMeters:Double?=null,val elevationGainMeters:Double?=null,val reverse:Boolean=false,val points:List<RecordingRoutePoint> = emptyList(),val quality:com.plainstride.outbound.core.model.RoutePlanningQuality?=null,val provenance:com.plainstride.outbound.core.model.RoutePlanningProvenance?=null,val elevationLossMeters:Double?=null)
@Serializable data class RecordingRoutePoint(val latitude:Double,val longitude:Double,val altitudeMeters:Double?=null)

@Serializable data class RecordingRaceIntent(
    val distanceMeters: Double,
    val goalMode: String,
    val goalTimeSeconds: Int? = null,
    val targetPaceSecondsPerKilometer: Double? = null,
    val pacingStrategy: String,
    val recommendationSource: String,
) {
    val hasValidatedPaceTarget: Boolean
        get() = targetPaceSecondsPerKilometer?.let { it.isFinite() && it in 120.0..1_200.0 } == true
}

@Serializable data class RecordingLaunchConfiguration(
    val activityKind: ActivityKind = ActivityKind.RUNNING,
    val title: String? = null,
    val goal: RecordingGoal = RecordingGoal(),
    val manualGoalMode: RecordingGoalType? = null,
    val workoutSteps: List<StructuredWorkoutStep> = emptyList(),
    val workoutPauseEndpoint: com.plainstride.outbound.core.model.activity.WorkoutGoalEndpoint? = null,
    val guideInstructions: com.plainstride.outbound.core.model.GuideInstructions? = null,
    val entrySource: String = "quick_start",
    val suggestionId: String? = null,
    val plannedWorkoutId: String? = null,
    val performedWorkoutReference: com.plainstride.outbound.core.model.PerformedWorkoutReference? = null,
    val standaloneWorkoutId: String? = null,
    val standaloneWorkoutCatalogVersion: Int? = null,
    val gearId: String? = null,
    val workoutDetail: String? = null,
    val workoutGuideline: String? = null,
    val privateTrainingSignal: String? = null,
    val workoutPhase: String? = null,
    val workoutTargetPaceSecondsPerKilometer: Double? = null,
    val workoutFasterToleranceSeconds: Double? = null,
    val workoutSlowerToleranceSeconds: Double? = null,
    val workoutRecognizesTargetLock: Boolean = false,
    val raceIntent: RecordingRaceIntent? = null,
    val followedRoute:FollowedRouteConfiguration?=null,
    val simulatedRunEnabled:Boolean=false,
    val indoor: Boolean = false,
    val voiceGuideEnabled: Boolean = true,
    val aiCoachEnabled: Boolean = true,
    val autoStopAtGoal: Boolean? = null,
    val startImmediately: Boolean = false,
    val companionType: ActivityCompanionType? = null,
    val activityEventId: String? = null,
    val activityEventTitle: String? = null,
)

internal val RecordingLaunchConfiguration.supportsPauseAtGoal: Boolean
    get() = pauseAtGoalTarget != null

internal val RecordingLaunchConfiguration.pauseAtGoalTarget: RecordingGoal?
    get() {
        if (raceIntent != null || manualGoalMode == RecordingGoalType.FREESTYLE) return null
        val explicitGoals = setOf(RecordingGoalType.DISTANCE, RecordingGoalType.TIME, RecordingGoalType.CALORIES)
        if (manualGoalMode in explicitGoals) return goal.takeIf { it.hasPauseEndpoint }
        val isWorkout = manualGoalMode == RecordingGoalType.WORKOUT || plannedWorkoutId != null ||
            standaloneWorkoutId != null || workoutPauseEndpoint != null || goal.type == RecordingGoalType.WORKOUT || workoutSteps.isNotEmpty()
        if (!isWorkout) return goal.takeIf { it.type in explicitGoals && it.hasPauseEndpoint }
        if (goal.type == RecordingGoalType.CALORIES) return goal.takeIf { it.hasPauseEndpoint }
        return (workoutPauseEndpoint ?: com.plainstride.outbound.core.model.activity.workoutGoalEndpoint(
            workoutSteps.map { it.durationSeconds }, guideInstructions, goal.targetDistanceMeters, goal.targetDurationSeconds,
        ))?.let { endpoint ->
            endpoint.distanceMeters?.let { RecordingGoal(RecordingGoalType.DISTANCE, targetDistanceMeters = it) }
                ?: RecordingGoal(RecordingGoalType.TIME, targetDurationSeconds = endpoint.durationSeconds)
        }
    }

private val RecordingGoal.hasPauseEndpoint: Boolean
    get() = when (type) {
        RecordingGoalType.DISTANCE -> targetDistanceMeters?.let { it.isFinite() && it > 0 } == true
        RecordingGoalType.TIME, RecordingGoalType.WORKOUT -> (targetDurationSeconds ?: 0) > 0
        RecordingGoalType.CALORIES -> (targetCalories ?: 0) > 0
        RecordingGoalType.FREESTYLE -> false
    }

enum class RecordingSurfaceMode { MAP, CAMERA }

enum class ReflectionChoice { EASY, ABOUT_RIGHT, TOO_HARD }
enum class ContinuationCapacity { NONE, TEN_MINUTES, MUCH_LONGER }
