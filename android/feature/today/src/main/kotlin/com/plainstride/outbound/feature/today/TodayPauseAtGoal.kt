package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.StandaloneWorkout
import com.plainstride.outbound.core.model.activity.workoutGoalEndpoint

internal fun StandaloneWorkout.hasPauseAtGoalEndpoint(): Boolean = workoutGoalEndpoint(
    steps.map { it.durationSeconds }, guideInstructions, targetDistanceMeters, targetDurationSeconds?.toLong(),
) != null

internal fun supportsTodayPauseAtGoal(
    activity: TodayActivityChoice, goal: TodayGoalChoice, workout: StandaloneWorkout?,
    suggestion: com.plainstride.outbound.core.model.ActivitySuggestion?,
): Boolean {
    if (activity == TodayActivityChoice.PLANNED) {
        val intent = suggestion?.toWorkoutLaunchIntent("today_planned") ?: return false
        if (intent.targetCalories != null) return intent.targetCalories > 0
        return workoutGoalEndpoint(intent.structuredSteps.map { it.durationSeconds }, intent.guideInstructions,
            intent.distanceMeters, intent.durationSeconds.toLong()) != null
    }
    return when (goal) {
        TodayGoalChoice.DISTANCE, TodayGoalChoice.TIME, TodayGoalChoice.CALORIES -> true
        TodayGoalChoice.CURATED -> workout?.hasPauseAtGoalEndpoint() == true
        else -> false
    }
}
