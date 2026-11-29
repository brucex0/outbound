package com.plainstride.outbound.core.model.activity

import com.plainstride.outbound.core.model.GuideInstructions

/** The complete authored workout, never an estimated sum of mixed-unit blocks. */
@kotlinx.serialization.Serializable
data class WorkoutGoalEndpoint(val distanceMeters: Double? = null, val durationSeconds: Long? = null)

fun workoutGoalEndpoint(
    stepDurations: List<Int?>,
    instructions: GuideInstructions?,
    distanceMeters: Double?,
    durationSeconds: Long?,
): WorkoutGoalEndpoint? {
    if (stepDurations.isNotEmpty() && stepDurations.all { (it ?: 0) > 0 }) {
        return WorkoutGoalEndpoint(durationSeconds = stepDurations.sumOf { requireNotNull(it).toLong() })
    }
    val cues = instructions?.segments.orEmpty()
    if (cues.isNotEmpty()) {
        if (cues.all { it.trigger.type == "distance" && it.trigger.endMeters?.let { end -> end.isFinite() && end > 0 } == true }) {
            return WorkoutGoalEndpoint(distanceMeters = cues.maxOf { requireNotNull(it.trigger.endMeters) })
        }
        if (cues.all { it.trigger.type == "elapsed_time" && (it.trigger.endSeconds ?: 0) > 0 }) {
            return WorkoutGoalEndpoint(durationSeconds = cues.maxOf { requireNotNull(it.trigger.endSeconds) }.toLong())
        }
        return null
    }
    if (stepDurations.any { (it ?: 0) > 0 }) return null
    return distanceMeters?.takeIf { it.isFinite() && it > 0 }?.let { WorkoutGoalEndpoint(distanceMeters = it) }
        ?: durationSeconds?.takeIf { it > 0 }?.let { WorkoutGoalEndpoint(durationSeconds = it) }
}
