package com.plainstride.outbound.feature.today

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import com.plainstride.outbound.core.model.TrainingStimulus
import com.plainstride.outbound.core.model.Modality
import com.plainstride.outbound.core.model.activity.PlannedCalorieEstimate
import com.plainstride.outbound.core.model.ActivitySuggestion
import com.plainstride.outbound.core.model.PlannedWorkout
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import java.util.Locale
import kotlin.math.roundToInt

internal data class TodayWorkoutPhase(val duration: String, val title: String)
internal data class TodayWorkoutPresentation(val title: String, val target: String, val phases: List<TodayWorkoutPhase>)

// Presentation-only normalization matches Today's iOS adapter. Canonical targets and
// authored labels remain unchanged for launch, details elsewhere, storage and analytics.
private val leadingMinutes = Regex("^\\s*([0-9]+(?:\\.[0-9]+)?)\\s*(?:minutes|minute|mins|min|分钟)\\s+(.+?)\\s*$", RegexOption.IGNORE_CASE)
private fun leadingDose(label: String): Pair<Int, String>? = leadingMinutes.matchEntire(label)?.let {
    (it.groupValues[1].toDouble() * 60).roundToInt() to it.groupValues[2]
}
private fun displayCopy(label: String): String = label.trim().replaceFirstChar { it.titlecase(Locale.getDefault()) }

@Composable
internal fun todayWorkoutPresentation(
    suggestion: ActivitySuggestion?, workout: PlannedWorkout?, completed: Boolean, units: MeasurementUnitSystem,
    calorieEstimate: PlannedCalorieEstimate? = null,
): TodayWorkoutPresentation {
    val rawTitle = if (completed) workout?.title.orEmpty() else suggestion?.effectiveWorkout?.title ?: suggestion?.title ?: workout?.title.orEmpty()
    val title = if (completed) rawTitle else displayCopy(leadingDose(rawTitle.substringBefore(" · "))?.second ?: rawTitle.substringBefore(" · "))
    val effective = suggestion?.effectiveWorkout
    val seconds = if (completed) workout?.durationSeconds ?: 0 else effective?.steps?.sumOf { it.durationSeconds }?.takeIf { it > 0 }
        ?: suggestion?.durationSeconds ?: effective?.targetDurationSeconds ?: suggestion?.durationMinutes?.times(60) ?: workout?.durationSeconds ?: 30 * 60
    val distance = effective?.targetDistanceMeters ?: suggestion?.distanceMeters
    val calories = suggestion?.targetCalories
    val target = when {
        completed -> workoutDuration(seconds)
        calories != null -> {
            val dose = stringResource(R.string.plan_workout_calories, calories)
            if (calorieEstimate != null) stringResource(R.string.today_calorie_summary, dose, workoutDistance(calorieEstimate.distanceMeters, units), maxOf(1, (calorieEstimate.durationSeconds / 60.0).roundToInt())) else dose
        }
        distance != null -> workoutDistance(distance, units)
        else -> workoutDuration(seconds)
    }
    val phases = when {
        completed && workout != null -> mappedTodayWorkoutSteps(workout).map { phase(it.label, it.seconds) }
        !completed && calories != null -> listOf(TodayWorkoutPhase(stringResource(R.string.plan_workout_calories, calories), stringResource(R.string.today_continuous_easy_run)))
        !completed && effective?.targetDistanceMeters != null -> listOf(TodayWorkoutPhase(target, title))
        !completed && effective != null -> effective.steps.map { phase(it.label, it.durationSeconds) }
        workout != null && workout.blocks.any { it.steps.isNotEmpty() } -> mappedTodayWorkoutSteps(workout).map { phase(it.label, it.seconds) }
        suggestion != null && suggestion.steps.isNotEmpty() -> suggestion.steps.map { phase(it, null) }
        !completed -> listOf(
            TodayWorkoutPhase(workoutDuration(5 * 60), stringResource(R.string.today_phase_warmup)),
            TodayWorkoutPhase(workoutDuration(20 * 60), stringResource(R.string.today_phase_relaxed)),
            TodayWorkoutPhase(workoutDuration(5 * 60), stringResource(R.string.today_phase_cooldown)),
        )
        else -> emptyList()
    }
    return TodayWorkoutPresentation(title, target, phases)
}

@Composable
private fun phase(label: String, seconds: Int?): TodayWorkoutPhase {
    val parsed = leadingDose(label)
    val duration = (parsed?.first ?: seconds)?.let { workoutDuration(it) }.orEmpty()
    return TodayWorkoutPhase(duration, displayCopy(parsed?.second ?: label))
}

@Composable
internal fun TodayPhasePreview(phases: List<TodayWorkoutPhase>, bottomPadding: Dp = 0.dp) {
    if (phases.isEmpty()) return
    val fontScale = LocalDensity.current.fontScale
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val minimumWidth = maxOf(104.dp * fontScale, maxWidth * .38f)
        Row(Modifier.horizontalScroll(rememberScrollState()).padding(top = 4.dp, bottom = bottomPadding), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            phases.forEachIndexed { index, phase ->
                Column(Modifier.widthIn(min = minimumWidth).width(IntrinsicSize.Max).semantics(mergeDescendants = true) {}, verticalArrangement = Arrangement.spacedBy(3.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    if (phase.duration.isNotEmpty()) Text(phase.duration, style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum"), fontWeight = FontWeight.SemiBold)
                    Text(phase.title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (index < phases.lastIndex) Icon(Icons.Default.ChevronRight, null, Modifier.size(12.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun TodayWorkoutDetailsSheet(
    suggestion: ActivitySuggestion?, workout: PlannedWorkout?, completed: Boolean, units: MeasurementUnitSystem,
    recoveryChangeRecommended: Boolean, calorieEstimate: PlannedCalorieEstimate? = null, allowsChange: Boolean = true,
    onDismiss: () -> Unit, onChange: () -> Unit,
) {
    val presentation = todayWorkoutPresentation(suggestion, workout, completed, units, calorieEstimate)
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(24.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.today_details), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.today_done)) }
            }
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(presentation.title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                Text(presentation.target, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            TodayPhasePreview(presentation.phases)
            val purpose = todayWorkoutPurpose(suggestion, workout, completed)
            val showsRecoveryCaution = !completed && recoveryChangeRecommended
            if (!purpose.isNullOrBlank() || showsRecoveryCaution) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(stringResource(R.string.today_purpose), style = MaterialTheme.typography.titleMedium)
                    if (showsRecoveryCaution) Text(stringResource(R.string.today_recovery_caution), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                    if (!purpose.isNullOrBlank()) Text(purpose, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            TodayWorkoutExecutionNotes(suggestion, workout, completed)
            if (!completed && allowsChange) OutlinedButton(onClick = onChange, modifier = Modifier.heightIn(min = 48.dp)) { Text(stringResource(R.string.today_change_workout)) }
        }
    }
}


@Composable
private fun TodayWorkoutExecutionNotes(suggestion: ActivitySuggestion?, workout: PlannedWorkout?, completed: Boolean) {
    val effective = suggestion?.effectiveWorkout.takeUnless { completed }
    val phases = effective?.steps?.mapNotNull { it.coachingTarget?.phase }?.takeIf { it.isNotEmpty() }
        ?: workout?.let { mappedTodayWorkoutSteps(it).map { step -> step.coachingPhase } }?.takeIf { it.isNotEmpty() }
        ?: listOf(effective?.coachingTarget?.phase ?: "open")
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(stringResource(R.string.workout_coaching_heading), style = MaterialTheme.typography.titleMedium)
        CoachingNote(R.string.workout_coaching_success, R.string.workout_coaching_success_body)
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(stringResource(R.string.workout_coaching_feel), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            phases.distinct().forEach { phase ->
                val instruction = when (phase) {
                    "warmup" -> R.string.workout_coaching_warmup
                    "easy" -> R.string.workout_coaching_easy
                    "work" -> R.string.workout_coaching_work
                    "recovery" -> R.string.workout_coaching_recovery
                    "cooldown" -> R.string.workout_coaching_cooldown
                    "walk" -> R.string.workout_coaching_walk
                    else -> R.string.workout_coaching_open
                }
                Text(stringResource(instruction), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        if ((if (completed) workout?.modality else suggestion?.modality ?: workout?.modality) == Modality.run) {
            CoachingNote(R.string.workout_coaching_form, R.string.workout_coaching_form_body)
        }
    }
}

@Composable
private fun CoachingNote(title: Int, body: Int) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(stringResource(title), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
        Text(stringResource(body), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}


/** Match APIClient.swift's PlanningAPIWorkout -> TrainingPlanWorkout purpose mapping.
 * Completed iOS cards use the stimulus policy, not the original authoredContext,
 * whose dose/purpose may precede an adaptation. Missing active explanation stays absent.
 */
@Composable
private fun todayWorkoutPurpose(suggestion: ActivitySuggestion?, workout: PlannedWorkout?, completed: Boolean): String? {
    if (!completed) return suggestion?.why?.takeIf { it.isNotBlank() }
    val stimulus = workout?.stimulus ?: return null
    return stringResource(when (stimulus) {
        TrainingStimulus.longEndurance -> R.string.today_purpose_endurance
        TrainingStimulus.threshold -> R.string.today_purpose_threshold
        TrainingStimulus.speed -> R.string.today_purpose_speed
        TrainingStimulus.recovery, TrainingStimulus.mobility -> R.string.today_purpose_recovery
        TrainingStimulus.strength, TrainingStimulus.hypertrophy -> R.string.today_purpose_strength
        else -> R.string.today_purpose_aerobic
    })
}


private data class TodayMappedWorkoutStep(val label: String, val seconds: Int, val coachingPhase: String)

/** Today-only equivalent of iOS PlanningAPIWorkout/Block.trainingPlanSteps. */
@Composable
private fun mappedTodayWorkoutSteps(workout: PlannedWorkout): List<TodayMappedWorkoutStep> {
    // iOS applies this filter after mapping; raw blocks never restore calorie phases.
    if (workout.targetCalories != null) return emptyList()
    val mapped = workout.blocks.flatMap { block ->
        val blockSeconds = block.durationSeconds
        if (block.steps.isEmpty() && blockSeconds != null) {
            val label = when (block.blockType.lowercase(Locale.ROOT)) {
                "warmup" -> stringResource(R.string.today_block_warmup)
                "main" -> stringResource(R.string.today_block_main)
                "cooldown" -> stringResource(R.string.today_block_cooldown)
                "recovery" -> stringResource(R.string.today_block_recovery)
                else -> block.blockType.lowercase(Locale.getDefault()).split(" ").joinToString(" ") { displayCopy(it) }
            }
            listOf(TodayMappedWorkoutStep(label, blockSeconds, todayCoachingPhase(block.stimulus.name)))
        } else block.steps.map { step ->
            TodayMappedWorkoutStep(step.label, step.durationSeconds ?: blockSeconds ?: 0, todayCoachingPhase(step.kind))
        }
    }
    return mapped.ifEmpty { listOf(TodayMappedWorkoutStep(workout.title, workout.durationSeconds, todayCoachingPhase(workout.stimulus.name))) }
}

/** Exact iOS String.stepKind followed by sessionCoachingTarget; no label inference. */
private fun todayCoachingPhase(kind: String): String = when (kind) {
    "threshold", "speed", "race" -> "work"
    "warmup", "cooldown", "walk", "recovery" -> kind
    "mobility", "strength", "hypertrophy", "crossTrain" -> "open"
    else -> "easy"
}
