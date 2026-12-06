package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.*
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Test

class PlanTabStatusTest {
    private val now = Instant.parse("2026-12-06T08:30:00Z")
    private val plan = PlanningState(
        calendar = PlanningCalendarContext("monday-v1", "America/Los_Angeles", 2, "2026-11-30", "2026-12-06"),
        goal = TrainingGoal("goal", "consistency", listOf(Modality.run)),
        plan = TrainingPlan("plan", "base", "template"), workouts = emptyList(), planningStatus = PlanningStatus.stable)
    private val rest = ActivitySuggestionEnvelope("restRecommended", "plan", "planned", guideLine = "Rest",
        planningStatus = PlanningStatus.stable, generatedAt = now.minusSeconds(30).toString(), validForDate = "2026-12-06",
        validUntil = now.plusSeconds(3600).toString(), planContext = SuggestionPlanContext("plan"),
        activityWatermark = ActivityWatermark(), decision = SuggestionDecision("v1", listOf("scheduled_rest_day"), emptyList()))
    private fun state(p: PlanningState = plan, s: ActivitySuggestionEnvelope = rest) = TodayUiState(
        planning = CachedResource.Available(p, false, 0), suggestion = CachedResource.Available(s, false, 0))
    private fun paused(from: String) = plan.copy(goal = plan.goal!!.copy(constraints = PlanGoalConstraints(PlanAvailability(true, from))))

    @Test fun activePauseWinsAndFuturePauseKeepsOrdinaryRest() {
        assertEquals(PlanTabStatus.Paused, state(paused("2026-12-06")).planTabStatusAt(now))
        assertEquals(PlanTabStatus.RestDay, state(paused("2026-12-07")).planTabStatusAt(now))
        assertEquals(PlanTabStatus.None, state(plan.copy(plan = null)).planTabStatusAt(now))
        assertEquals(PlanTabStatus.None, state(paused("2026-12-06"), rest.copy(decision = rest.decision.copy(reasons = emptyList())))
            .planTabStatusAt(Instant.parse("2026-12-06T06:00:00Z")))
    }
    @Test fun replacementExpiredSafetyRecoveryAndUnavailableRemainUnbadged() {
        for (s in listOf(rest.copy(planContext = null), rest.copy(planContext = SuggestionPlanContext("old-plan")),
            rest.copy(validUntil = now.minusSeconds(1).toString()), rest.copy(relationship = "optionalRecovery"),
            rest.copy(decision = rest.decision.copy(safetyFlags = listOf("pain"))),
            rest.copy(decision = rest.decision.copy(reasons = listOf("scheduled_rest_day", "recovery_change_recommended"))))) {
            assertEquals(PlanTabStatus.None, state(s = s).planTabStatusAt(now))
        }
        val unavailable = plan.copy(goal = plan.goal!!.copy(constraints = PlanGoalConstraints(PlanAvailability(
            unavailableFrom = "2026-12-06", unavailableThrough = "2026-12-06", availableDays = emptyList()))))
        assertEquals(PlanTabStatus.None, state(unavailable).planTabStatusAt(now))
    }
    @Test fun workoutPendingAndCompletedRetainTodayCards() {
        for (status in listOf("planned", "pending", "completed")) {
            val workout = PlannedWorkout("workout", "2026-12-06", Modality.run, TrainingStimulus.easyAerobic, "Easy", 1800, isKeyWorkout = false, status = status)
            assertEquals(PlanTabStatus.None, state(plan.copy(workouts = listOf(workout))).planTabStatusAt(now))
        }
        assertEquals(PlanTabStatus.RestDay, state().planTabStatusAt(now))
        assertEquals(PlanTabStatus.RestDay, state().copy(suggestion = CachedResource.Failed(TodayDataError.Offline, rest)).planTabStatusAt(now))
    }
}
