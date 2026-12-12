package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.Modality

/** A prescription is a goal source, never an item in Today's sport picker. */
internal val todaySports = listOf(TodayActivityChoice.RUN, TodayActivityChoice.WALK, TodayActivityChoice.HIKE, TodayActivityChoice.BIKE)

internal fun TodayActivityChoice.resolvedSport(modality: Modality?): TodayActivityChoice =
    if (this != TodayActivityChoice.PLANNED) this else when (modality) {
        Modality.walk -> TodayActivityChoice.WALK
        Modality.bike -> TodayActivityChoice.BIKE
        else -> TodayActivityChoice.RUN
    }

internal val TodayUiState.hasUsablePlannedWorkout: Boolean
    get() = planningSnapshot?.plan != null && primarySuggestion?.modality in setOf(Modality.run, Modality.walk, Modality.bike) && !scheduledRestDay && !restRecommended &&
        completedPlannedWorkoutToday == null && pendingWorkoutToday == null && planTabStatus != PlanTabStatus.Paused &&
        currentRecommendationSnapshot?.planContext?.planId.let { it == null || it == planningSnapshot?.plan?.id }

internal val TodayUiState.hasUsablePlannedRun: Boolean
    get() = hasUsablePlannedWorkout && primarySuggestion?.modality == Modality.run

internal fun TodayUiState.showsScheduleCard(activity: TodayActivityChoice): Boolean {
    val selectedRun = activity.resolvedSport(primarySuggestion?.modality) == TodayActivityChoice.RUN
    return (completedPlannedWorkoutToday != null ||
        (planTabStatus != PlanTabStatus.Paused && planTabStatus != PlanTabStatus.RestDay && !scheduledRestDay)) &&
        (activity == TodayActivityChoice.PLANNED || selectedRun && planningSnapshot?.plan != null)
}

internal fun todayManualGoalChoices(sport: TodayActivityChoice, plannedSelected: Boolean): List<TodayGoalChoice> =
    listOf(TodayGoalChoice.FREE, TodayGoalChoice.DISTANCE, TodayGoalChoice.TIME, TodayGoalChoice.CALORIES, TodayGoalChoice.CURATED, TodayGoalChoice.RACE)
        .filter { it != TodayGoalChoice.RACE || sport == TodayActivityChoice.RUN && !plannedSelected }
        .filter { it != TodayGoalChoice.CURATED || !plannedSelected }
        .filter { it != TodayGoalChoice.CALORIES || sport in setOf(TodayActivityChoice.RUN, TodayActivityChoice.WALK) }

internal fun TodayUiState.selectionForSport(sport: TodayActivityChoice): TodayActivityChoice =
    if (sport == TodayActivityChoice.RUN && hasUsablePlannedRun) TodayActivityChoice.PLANNED else sport

internal fun TodayUiState.initialSelection(lastSport: TodayActivityChoice): TodayActivityChoice =
    if (hasUsablePlannedWorkout) TodayActivityChoice.PLANNED else lastSport
