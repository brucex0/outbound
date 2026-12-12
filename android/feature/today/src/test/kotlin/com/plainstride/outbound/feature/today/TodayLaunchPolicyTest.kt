package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.*
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import org.junit.Assert.*
import org.junit.Test

class TodayLaunchPolicyTest {
    private val now = Instant.now()
    private val day = LocalDate.now(ZoneOffset.UTC).toString()
    private val workout = PlannedWorkout("workout", day, Modality.run, TrainingStimulus.easyAerobic, "Easy", 1800, isKeyWorkout = false, status = "planned")
    private val plan = PlanningState(plan = TrainingPlan("plan", "base", "template"), workouts = listOf(workout), planningStatus = PlanningStatus.stable)
    private val suggestion = ActivitySuggestion("suggestion", "Easy", Modality.run, TrainingStimulus.easyAerobic, 30,
        effortLabel = "Easy", intensityModel = "easy", why = "Easy", steps = emptyList(), startLabel = "Start", optional = false,
        plannedWorkoutId = workout.id)
    private val envelope = ActivitySuggestionEnvelope("ready", "plan", "planned", suggestion, guideLine = "Easy", planningStatus = PlanningStatus.stable,
        generatedAt = now.toString(), validForDate = day, validUntil = now.plusSeconds(3600).toString(), planContext = SuggestionPlanContext("plan"),
        activityWatermark = ActivityWatermark(), decision = SuggestionDecision("v1", emptyList(), emptyList()))
    private fun state(p: PlanningState = plan, e: ActivitySuggestionEnvelope = envelope) = TodayUiState(
        planning = CachedResource.Available(p, false, 0), suggestion = CachedResource.Available(e, false, 0))

    @Test fun runDefaultsToUsablePrescriptionAndKeepsScheduleDuringManualOverride() {
        val state = state()
        assertTrue(state.hasUsablePlannedRun)
        assertEquals(TodayActivityChoice.PLANNED, state.selectionForSport(TodayActivityChoice.RUN))
        assertTrue(state.showsScheduleCard(TodayActivityChoice.PLANNED))
        assertTrue(state.showsScheduleCard(TodayActivityChoice.RUN))
        assertFalse(state.showsScheduleCard(TodayActivityChoice.WALK))
        assertEquals(TodayActivityChoice.WALK, state.selectionForSport(TodayActivityChoice.WALK))
        assertEquals(TodayActivityChoice.RUN, TodayActivityChoice.PLANNED.resolvedSport(Modality.run))
        assertEquals(TodayActivityChoice.WALK, TodayActivityChoice.PLANNED.resolvedSport(Modality.walk))
    }

    @Test fun noPlanStaleReplacedAndNonRunningRecommendationsCannotBecomePlannedRun() {
        for (state in listOf(state(plan.copy(plan = null)), state(e = envelope.copy(validUntil = now.minusSeconds(1).toString())),
            state(e = envelope.copy(planContext = SuggestionPlanContext("replaced"))), state(e = envelope.copy(primary = suggestion.copy(modality = Modality.walk))))) {
            assertFalse(state.hasUsablePlannedRun)
            assertEquals(TodayActivityChoice.RUN, state.selectionForSport(TodayActivityChoice.RUN))
        }
    }

    @Test fun restPausePendingAndCompletionNeverReusePrescription() {
        val paused = plan.copy(goal = TrainingGoal("goal", "consistency", listOf(Modality.run), constraints = PlanGoalConstraints(PlanAvailability(true, day))))
        val rest = envelope.copy(primary = null, status = "restRecommended", decision = envelope.decision.copy(reasons = listOf("scheduled_rest_day")))
        for (state in listOf(state(paused), state(e = rest), state(plan.copy(workouts = listOf(workout.copy(status = "pending")))),
            state(plan.copy(workouts = listOf(workout.copy(status = "completed")))))) {
            assertFalse(state.hasUsablePlannedRun)
            assertEquals(TodayActivityChoice.RUN, state.selectionForSport(TodayActivityChoice.RUN))
        }
        assertFalse(state(paused).showsScheduleCard(TodayActivityChoice.RUN))
        assertFalse(state(e = rest).showsScheduleCard(TodayActivityChoice.RUN))
        assertTrue(state(plan.copy(workouts = listOf(workout.copy(status = "completed")))).showsScheduleCard(TodayActivityChoice.RUN))
    }

    @Test fun temporaryUnavailabilityRetainsAdviceCardWithoutUsablePrescription() {
        val unavailable = plan.copy(goal = TrainingGoal("goal", "consistency", listOf(Modality.run), constraints = PlanGoalConstraints(PlanAvailability(
            unavailableFrom = day, unavailableThrough = day, availableDays = emptyList()))))
        val state = state(unavailable)
        assertFalse(state.hasUsablePlannedRun)
        assertTrue(state.showsScheduleCard(TodayActivityChoice.RUN))
    }

    @Test fun coldLaunchWithoutPrescriptionRestoresLastSportRatherThanForcingRun() {
        val noPlan = state(plan.copy(plan = null))
        assertEquals(TodayActivityChoice.WALK, noPlan.initialSelection(TodayActivityChoice.WALK))
        assertEquals(TodayActivityChoice.RUN, noPlan.initialSelection(TodayActivityChoice.RUN))
        assertEquals(TodayActivityChoice.PLANNED, state().initialSelection(TodayActivityChoice.WALK))
    }

    @Test fun prescribedRunGoalMenuRestrictsCatalogAndRaceUntilManualOverride() {
        assertEquals(listOf(TodayGoalChoice.FREE, TodayGoalChoice.DISTANCE, TodayGoalChoice.TIME, TodayGoalChoice.CALORIES), todayManualGoalChoices(TodayActivityChoice.RUN, true))
        assertTrue(TodayGoalChoice.CURATED in todayManualGoalChoices(TodayActivityChoice.RUN, false))
        assertTrue(TodayGoalChoice.RACE in todayManualGoalChoices(TodayActivityChoice.RUN, false))
        assertFalse(TodayGoalChoice.RACE in todayManualGoalChoices(TodayActivityChoice.WALK, false))
        assertFalse(TodayGoalChoice.CALORIES in todayManualGoalChoices(TodayActivityChoice.BIKE, false))
    }
}
