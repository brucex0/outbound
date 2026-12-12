package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.StandaloneWorkout
import com.plainstride.outbound.core.model.activity.workoutGoalEndpoint

internal fun StandaloneWorkout.hasPauseAtGoalEndpoint(): Boolean = workoutGoalEndpoint(
    steps.map { it.durationSeconds }, guideInstructions, targetDistanceMeters, targetDurationSeconds?.toLong(),
) != null
