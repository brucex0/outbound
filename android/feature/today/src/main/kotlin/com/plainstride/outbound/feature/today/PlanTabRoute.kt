package com.plainstride.outbound.feature.today

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem

/** The shell owns one Plan tab; contextual editors retain that actual caller. */
@Composable
fun PlanTabRoute(
    accountId: String, localeTag: String, unitSystem: MeasurementUnitSystem,
    viewModel: TodayViewModel, onBuildPlan: () -> Unit,
    onOpenCompletedActivity: (String) -> Unit, onMessage: suspend (TodayMessage) -> Unit,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val picker by viewModel.planTabPicker.collectAsStateWithLifecycle()
    val completedWorkoutIds by viewModel.completedWorkoutIds.collectAsStateWithLifecycle()
    val activities by viewModel.raceHistory.collectAsStateWithLifecycle()
    var adjusting by rememberSaveable(accountId) { mutableStateOf(false) }
    var eventEditor by rememberSaveable(accountId) { mutableStateOf(false) }
    LaunchedEffect(accountId, localeTag) { viewModel.configure(accountId, localeTag); viewModel.refresh() }
    LaunchedEffect(viewModel) { viewModel.messages.collect(onMessage) }
    LaunchedEffect(accountId, localeTag, state.hasConfirmedNoPlan) {
        if (state.hasConfirmedNoPlan && !picker.open) viewModel.openPlanTabPicker("plan_tab")
    }
    LaunchedEffect(state.planningSnapshot?.plan?.id) {
        if (state.planningSnapshot?.plan != null && picker.isEmbeddedBrowse) viewModel.closePlanTabPicker()
        state.planningSnapshot?.plan?.let { viewModel.trackPlanDetailsOpened(state.planningSnapshot?.workouts?.size ?: 0, "plan_tab") }
    }
    val planning = state.planningSnapshot
    if (planning?.plan != null) {
        ActivePlanDetailsSheet(
            planning = planning, embedded = true, headerActions = { com.plainstride.outbound.core.designsystem.ConnectionsAction() }, onAdjustPlan = { adjusting = true },
            suggestion = (state.suggestion as? CachedResource.Available)?.value,
            suggestionStale = state.isStale, units = unitSystem,
            busy = state.mutationInFlight, stale = (state.planning as? CachedResource.Available)?.isStale == true,
            onDismiss = {}, onChangePlan = { viewModel.openPlanTabPicker("plan_details_change") },
            onEndPlan = viewModel::endPlan, onEndConfirmation = viewModel::trackEndPlanConfirmation,
            onRefresh = viewModel::refresh, onManualCompletion = viewModel::setManualCompletion,
            completedWorkoutIds = completedWorkoutIds, onCompletionChoice = viewModel::trackCompletionChoice,
            onCachedCompletionCandidates = viewModel::cachedCompletionCandidates,
            onCompletionCandidates = viewModel::completionCandidates,
            onOpenCompletedActivity = onOpenCompletedActivity, completedActivities = activities,
            onWorkoutDetailsOpened = viewModel::trackScheduledPlanWorkoutOpened,
            onPhaseSummaryShown = viewModel::trackPlanPhaseSummaryShown,
            onRunningBenchmarkOpened = viewModel::trackRunningBenchmarkOpened,
            onPlanScheduleWeekToggled = viewModel::trackPlanScheduleWeekToggled,
            onUpdateRunningBenchmark = viewModel::updateRunningBenchmark,
            onRaceGoalOpened = viewModel::trackRaceGoalOpened, onUpdateRaceGoal = viewModel::updateRaceGoal,
            onEventUnitSelected = viewModel::trackEventUnitSelected,
        )
        if (adjusting) PlanAdjustmentSheet(requireNotNull(planning.plan).id, viewModel, onDismiss = { adjusting = false },
            onEventEditor = { adjusting = false; eventEditor = true }, hasEventGoal = planning.goal?.targetDate != null)
        if (eventEditor) PlanPage(title = stringResource(R.string.plan_workout_race_goal_details), onDismiss = { eventEditor = false }) {
            RaceGoalCard(planning, unitSystem, viewModel::trackRaceGoalOpened, viewModel::trackEventUnitSelected, viewModel::updateRaceGoal)
        }
    } else if (state.hasConfirmedNoPlan) {
        PlanPickerDialog(picker = picker.copy(selected = null), embedded = true, headerActions = { com.plainstride.outbound.core.designsystem.ConnectionsAction() }, hasActivePlan = false,
            onDismiss = viewModel::closePlanTabPicker, onRetry = { viewModel.openPlanTabPicker("plan_tab", refreshRequestedByUser = true) },
            onSelect = viewModel::selectPlanTabRecommendation, onUse = viewModel::confirmPlanTabRecommendation,
            onBuild = onBuildPlan)
    } else {
        PlanPage(title = stringResource(R.string.plan_details_title), asDialog = false, showsDismissButton = false, headerActions = { com.plainstride.outbound.core.designsystem.ConnectionsAction() }, onDismiss = {}) {
            Text(stringResource(R.string.plan_details_loading), color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (state.refreshing || state.planning is CachedResource.Loading) LinearProgressIndicator(Modifier.fillMaxWidth())
            OutlinedButton(onClick = viewModel::refresh, enabled = !state.refreshing) { Text(stringResource(R.string.today_retry)) }
        }
    }
    if (planning?.plan == null && state.hasConfirmedNoPlan && picker.selected != null) PlanPickerDialog(picker, hasActivePlan = false,
        onDismiss = { viewModel.selectPlanTabRecommendation(null) }, onRetry = { viewModel.openPlanTabPicker("plan_tab", refreshRequestedByUser = true) },
        onSelect = viewModel::selectPlanTabRecommendation, onUse = viewModel::confirmPlanTabRecommendation,
        onBuild = onBuildPlan)
    if (picker.open && !picker.isEmbeddedBrowse && planning?.plan != null) PlanPickerDialog(picker, hasActivePlan = true,
        onDismiss = viewModel::closePlanTabPicker, onRetry = { viewModel.openPlanTabPicker("plan_details_change", refreshRequestedByUser = true) },
        onSelect = viewModel::selectPlanTabRecommendation, onUse = viewModel::confirmPlanTabRecommendation,
        onBuild = { viewModel.closePlanTabPicker(); onBuildPlan() })
}
