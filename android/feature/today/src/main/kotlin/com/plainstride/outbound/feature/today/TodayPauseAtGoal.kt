package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.StandaloneWorkout
import com.plainstride.outbound.core.model.activity.workoutGoalEndpoint

internal fun StandaloneWorkout.hasPauseAtGoalEndpoint(): Boolean = workoutGoalEndpoint(
    steps.map { it.durationSeconds }, guideInstructions, targetDistanceMeters, targetDurationSeconds?.toLong(),
) != null

internal fun com.plainstride.outbound.core.model.ActivitySuggestion.hasPauseAtGoalEndpoint(): Boolean {
    if ((targetCalories ?: 0) > 0) return true
    val intent = toWorkoutLaunchIntent("today_planned")
    return workoutGoalEndpoint(intent.structuredSteps.map { it.durationSeconds }, intent.guideInstructions,
        intent.distanceMeters, intent.durationSeconds.toLong()) != null
}
