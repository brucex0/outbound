package com.plainstride.outbound.core.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.ZoneOffset

@Serializable data class PlanAvailability(
    val paused: Boolean? = null, val pausedOn: String? = null, val reminderDate: String? = null,
    val unavailableFrom: String? = null, val unavailableThrough: String? = null, val availableDays: List<Int>? = null,
) {
    fun blocks(date: LocalDate): Boolean {
        val day = date.toString()
        if (paused == true && day >= (pausedOn ?: "")) return true
        return unavailableFrom?.let { from -> unavailableThrough?.let { through ->
            day >= from && day <= through && ((date.dayOfWeek.value % 7) + 1) !in availableDays.orEmpty()
        } } == true
    }
}
@Serializable data class PlanGoalConstraints(val planAvailability: PlanAvailability? = null, val templateID: String? = null)
val PlanningState.planAvailability: PlanAvailability? get() = goal?.constraints?.planAvailability
fun PlanningState.planUnavailableToday(): Boolean = planAvailability?.blocks(LocalDate.now(calendar?.zone() ?: ZoneOffset.UTC)) == true

fun PlanningState.planUnavailableAt(now: java.time.Instant): Boolean = planAvailability?.blocks(now.atZone(calendar?.zone() ?: ZoneOffset.UTC).toLocalDate()) == true
