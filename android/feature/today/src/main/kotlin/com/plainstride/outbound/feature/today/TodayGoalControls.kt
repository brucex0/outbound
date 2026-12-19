package com.plainstride.outbound.feature.today

import android.util.Log
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.designsystem.LocalPlainstrideThemeColors
import com.plainstride.outbound.core.model.StandaloneWorkout
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.core.model.activity.PlannedCalorieEstimate
import com.plainstride.outbound.core.data.ActivityHistorySummary
import com.plainstride.outbound.core.model.activity.SessionFormatting
import org.json.JSONObject
import java.text.NumberFormat
import kotlin.math.roundToInt

@Composable
internal fun todayGoalDistance(meters: Double, units: MeasurementUnitSystem): String =
    stringResource(R.string.today_route_distance_format, SessionFormatting.distance(meters, units).value,
        stringResource(if (units == MeasurementUnitSystem.metric) R.string.today_goal_unit_km else R.string.today_goal_unit_mi))

@Composable
internal fun ManualGoalCard(goal: TodayGoalChoice, racePlan: TodayRacePlan?, unitSystem: MeasurementUnitSystem,
    curatedWorkout: StandaloneWorkout?, distanceMeters: Double, durationSeconds: Long, calories: Int,
    caloriePlan: PlannedCalorieEstimate?, autoStopAtGoal: Boolean, modifier: Modifier, plannedSelected: Boolean = false, plannedTitle: String? = null, plannedPauseAtGoalAvailable: Boolean = false, onEdit: () -> Unit,
) {
    val value = if (plannedSelected) plannedTitle ?: stringResource(R.string.today_planned) else when (goal) {
        TodayGoalChoice.DISTANCE -> todayGoalDistance(distanceMeters, unitSystem)
        TodayGoalChoice.TIME -> stringResource(R.string.today_time_format, durationSeconds / 60)
        TodayGoalChoice.CALORIES -> stringResource(R.string.today_calories_format, calories)
        TodayGoalChoice.CURATED -> curatedWorkout?.title ?: stringResource(R.string.today_curated_value)
        TodayGoalChoice.RACE -> todayGoalDistance(racePlan?.distanceMeters ?: distanceMeters, unitSystem)
        TodayGoalChoice.FREE -> stringResource(R.string.today_set_goal)
    }
    val title = if (goal == TodayGoalChoice.FREE && !plannedSelected) value else stringResource(if (plannedSelected) R.string.today_goal_summary else when (goal) {
        TodayGoalChoice.CURATED -> R.string.today_workout_summary
        TodayGoalChoice.RACE -> R.string.today_race_summary
        else -> R.string.today_goal_summary
    }, value)
    val summary = if (plannedSelected) "" else when (goal) {
        TodayGoalChoice.CURATED -> curatedWorkout?.detail.orEmpty()
        TodayGoalChoice.RACE -> if (racePlan?.pacingStrategy == "effort_based") stringResource(R.string.race_planner_effort)
            else listOfNotNull(racePlan?.goalTimeSeconds?.let(::raceDuration), stringResource(
                if (racePlan?.pacingStrategy == "negative_split") R.string.race_planner_negative_split else R.string.race_planner_even)).joinToString(" · ")
        TodayGoalChoice.CALORIES -> caloriePlan?.let { stringResource(R.string.today_calorie_estimate,
            todayGoalDistance(it.distanceMeters, unitSystem), (it.durationSeconds / 60.0).roundToInt().coerceAtLeast(1)) }.orEmpty()
        else -> ""
    }
    Surface(onClick = onEdit, modifier = modifier, shape = if (goal == TodayGoalChoice.FREE && !plannedSelected) CircleShape else RoundedCornerShape(20.dp),
        color = MaterialTheme.colorScheme.surface.copy(alpha = .96f)) {
        Row(Modifier.heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (goal == TodayGoalChoice.FREE && !plannedSelected) Icon(Icons.Default.Add, null, Modifier.size(18.dp))
            Column(Modifier.weight(1f, fill = false), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                if (summary.isNotEmpty()) Text(summary, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            val pauseAtGoalAvailable = if (plannedSelected) plannedPauseAtGoalAvailable else
                goal in setOf(TodayGoalChoice.DISTANCE, TodayGoalChoice.TIME, TodayGoalChoice.CALORIES) ||
                    goal == TodayGoalChoice.CURATED && curatedWorkout?.hasPauseAtGoalEndpoint() == true
            if (autoStopAtGoal && pauseAtGoalAvailable) {
                val onLabel = stringResource(R.string.today_control_on)
                Icon(Icons.Default.PauseCircle, stringResource(R.string.today_stop_at_goal), Modifier.size(24.dp).semantics {
                    stateDescription = onLabel
                }, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun GoalModeSheet(activity: TodayActivityChoice, goal: TodayGoalChoice, onDismiss: () -> Unit,
    plannedSelected: Boolean = false, hasUsablePlannedRun: Boolean = false, onSelectPlanned: () -> Unit = {}, onSelect: (TodayGoalChoice) -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp)) {
            if (hasUsablePlannedRun && activity == TodayActivityChoice.RUN) {
                TextButton(onClick = onSelectPlanned, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).semantics { selected = plannedSelected }) {
                    Icon(Icons.Default.CalendarMonth, null, Modifier.size(24.dp))
                    Spacer(Modifier.width(12.dp))
                    Text(stringResource(R.string.today_planned), Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurface)
                    if (plannedSelected) Icon(Icons.Default.Check, null)
                }
            }
            todayManualGoalChoices(activity, plannedSelected).forEach { choice ->
                    TextButton(onClick = { onSelect(choice) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).semantics { selected = !plannedSelected && choice == goal }) {
                        Icon(when(choice) {
                            TodayGoalChoice.FREE -> Icons.Default.AllInclusive
                            TodayGoalChoice.DISTANCE -> Icons.Default.Straighten
                            TodayGoalChoice.TIME -> Icons.Default.Timer
                            TodayGoalChoice.CALORIES -> Icons.Default.LocalFireDepartment
                            TodayGoalChoice.CURATED -> Icons.Default.Assignment
                            TodayGoalChoice.RACE -> Icons.Default.Flag
                        }, null, Modifier.size(24.dp))
                        Spacer(Modifier.width(12.dp))
                        Text(stringResource(when(choice) {
                            TodayGoalChoice.FREE -> R.string.today_free
                            TodayGoalChoice.DISTANCE -> R.string.today_distance
                            TodayGoalChoice.TIME -> R.string.today_time
                            TodayGoalChoice.CALORIES -> R.string.today_calories
                            TodayGoalChoice.CURATED -> R.string.today_curated
                            TodayGoalChoice.RACE -> R.string.race_planner_race_day
                        }), Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurface)
                        if (!plannedSelected && choice == goal) Icon(Icons.Default.Check, null)
                    }
                }
        }
    }
}

/** iOS recommendation policy: current goal payloads only, thirty recent activities, no network reads. */
internal fun todayGoalPresets(goal: TodayGoalChoice, history: List<ActivityHistorySummary>): List<Double> {
    if (goal == TodayGoalChoice.CALORIES) return listOf(150.0, 250.0, 300.0, 400.0, 500.0)
    val defaults = if (goal == TodayGoalChoice.DISTANCE) listOf(5000.0, 10000.0, 21097.5, 42195.0)
        else listOf(1200.0, 1800.0, 2700.0, 3600.0, 5400.0)
    val bucket = if (goal == TodayGoalChoice.DISTANCE) 100.0 else 60.0
    fun key(value: Double) = (value / bucket).roundToInt()
    val counts = linkedMapOf<Int, Int>()
    history.take(30).forEach { activity ->
        val payload = activity.goalJson ?: return@forEach
        val parsed = try { JSONObject(payload) } catch (error: org.json.JSONException) {
            Log.w("PlainstrideToday", "goal_presets_decode_failed type=${error.javaClass.simpleName}")
            return@forEach
        }
        val value = parsed.optDouble("value", Double.NaN)
        if (parsed.optString("kind") == if (goal == TodayGoalChoice.DISTANCE) "distance" else "time") {
            if (value.isFinite() && value >= (if (goal == TodayGoalChoice.DISTANCE) 1000.0 else 60.0) && value / bucket < Int.MAX_VALUE) {
                val normalized = key(value)
                counts[normalized] = (counts[normalized] ?: 0) + 1
            }
        }
    }
    val chosen = (if (counts.values.sum() >= 8) defaults.filter { counts.getOrDefault(key(it), 0) > 0 }
        .ifEmpty { defaults.take(if (goal == TodayGoalChoice.DISTANCE) 2 else 3) } else defaults).toMutableList()
    counts.entries.filter { it.value >= 3 && defaults.none { preset -> key(preset) == it.key } }
        .sortedByDescending { it.value }.forEach { chosen.add(0, it.key * bucket) }
    defaults.forEach { if (chosen.size < 4 && it !in chosen) chosen.add(it) }
    return chosen.take(6)
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun GoalValueDialog(goal: TodayGoalChoice, units: MeasurementUnitSystem, distanceMeters: Double, durationSeconds: Long,
    calories: Int, calorieEstimate: suspend (Int) -> PlannedCalorieEstimate?, history: List<ActivityHistorySummary>, onDismiss: () -> Unit,
    onApply: (Double, String) -> Unit,
) {
    val theme = LocalPlainstrideThemeColors.current
    val current = when (goal) { TodayGoalChoice.DISTANCE -> distanceMeters; TodayGoalChoice.TIME -> durationSeconds.toDouble(); else -> calories.toDouble() }
    val presets = remember(goal, history) { todayGoalPresets(goal, history) }
    var selected by rememberSaveable(goal) { mutableStateOf<Double?>(current.takeIf { it in presets }) }
    var custom by rememberSaveable(goal, units) { mutableStateOf(if (selected != null) "" else NumberFormat.getNumberInstance().apply { isGroupingUsed = false; maximumFractionDigits = 2 }.format(
        when (goal) { TodayGoalChoice.DISTANCE -> SessionFormatting.distance(current, units).value; TodayGoalChoice.TIME -> current / 60; else -> current })) }
    val numeric = custom.replace(',', '.').toDoubleOrNull()
    val target = selected ?: numeric?.takeIf { it.isFinite() && it > 0 }?.let {
        when (goal) { TodayGoalChoice.DISTANCE -> SessionFormatting.distanceMeters(it, units); TodayGoalChoice.TIME -> it * 60; else -> it }
    }?.takeIf { it.isFinite() && it > 0 && (goal == TodayGoalChoice.DISTANCE || it <= Int.MAX_VALUE) && (goal == TodayGoalChoice.DISTANCE || numeric == numeric?.toInt()?.toDouble()) }
    var caloriePlan by remember { mutableStateOf<PlannedCalorieEstimate?>(null) }
    LaunchedEffect(goal, target) {
        caloriePlan = null
        caloriePlan = if (goal == TodayGoalChoice.CALORIES && target != null) calorieEstimate(target.toInt()) else null
    }
    AlertDialog(onDismissRequest = onDismiss,
        title = { Text(stringResource(when(goal) { TodayGoalChoice.DISTANCE -> R.string.today_distance; TodayGoalChoice.TIME -> R.string.today_time; else -> R.string.today_calories })) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    presets.forEach { value ->
                        FilterChip(selected = selected == value, onClick = { selected = value; custom = "" },
                            label = { Text(when(goal) {
                                TodayGoalChoice.DISTANCE -> todayGoalDistance(value, units)
                                TodayGoalChoice.TIME -> stringResource(R.string.today_time_format, value.toLong() / 60)
                                else -> stringResource(R.string.today_calories_format, value.toInt())
                            }) }, leadingIcon = if (selected == value) ({ Icon(Icons.Default.Check, null, Modifier.size(16.dp)) }) else null,
                            shape = CircleShape, border = null,
                            colors = FilterChipDefaults.filterChipColors(containerColor = MaterialTheme.colorScheme.surfaceContainerHighest,
                                labelColor = MaterialTheme.colorScheme.onSurface, selectedContainerColor = theme.action,
                                selectedLabelColor = theme.actionForeground, selectedLeadingIconColor = theme.actionForeground),
                            modifier = Modifier.heightIn(min = 48.dp))
                    }
                }
                OutlinedTextField(custom, { custom = it.take(12); selected = null }, Modifier.fillMaxWidth(), singleLine = true,
                    label = { Text(stringResource(R.string.today_goal_custom)) },
                    trailingIcon = { Text(stringResource(when(goal) {
                        TodayGoalChoice.DISTANCE -> if (units == MeasurementUnitSystem.metric) R.string.today_goal_unit_km else R.string.today_goal_unit_mi
                        TodayGoalChoice.TIME -> R.string.today_goal_unit_minutes
                        else -> R.string.today_goal_unit_calories
                    }), Modifier.padding(horizontal = 12.dp)) }, keyboardOptions = KeyboardOptions(keyboardType = if (goal == TodayGoalChoice.DISTANCE) KeyboardType.Decimal else KeyboardType.Number))
                if (goal == TodayGoalChoice.CALORIES) caloriePlan?.let { estimate -> Text(stringResource(R.string.today_calorie_estimate,
                    todayGoalDistance(estimate.distanceMeters, units), (estimate.durationSeconds / 60.0).roundToInt().coerceAtLeast(1)), style = MaterialTheme.typography.bodyMedium) }
            }
        },
        confirmButton = { Button(onClick = { target?.let { onApply(it, if (selected != null) "preset" else "custom") } }, enabled = target != null,
            colors = ButtonDefaults.buttonColors(containerColor = theme.action, contentColor = theme.actionForeground)) { Text(stringResource(R.string.today_done)) } },
        dismissButton = { OutlinedButton(onClick = onDismiss) { Text(stringResource(R.string.today_goal_cancel)) } },
    )
}


@Composable
internal fun GoalWeightDialog(units: MeasurementUnitSystem, saving: Boolean, onDismiss: () -> Unit, onSave: (Double) -> Unit) {
    var text by rememberSaveable { mutableStateOf("") }
    val kilograms = text.replace(',', '.').toDoubleOrNull()?.let { if (units == MeasurementUnitSystem.metric) it else it * .45359237 }
    AlertDialog(onDismissRequest = { if (!saving) onDismiss() },
        title = { Text(stringResource(R.string.today_goal_weight_title)) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.today_goal_weight_body))
            OutlinedTextField(text, { text = it.take(8) }, Modifier.fillMaxWidth(), enabled = !saving, singleLine = true,
                label = { Text(stringResource(R.string.today_goal_weight)) },
                trailingIcon = { Text(stringResource(if (units == MeasurementUnitSystem.metric) R.string.today_goal_unit_kg else R.string.today_goal_unit_lb), Modifier.padding(horizontal = 12.dp)) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
        } },
        confirmButton = { Button(onClick = { kilograms?.let(onSave) }, enabled = !saving && kilograms != null && kilograms.isFinite() && kilograms in 25.0..350.0) {
            if (saving) CircularProgressIndicator(Modifier.size(20.dp)) else Text(stringResource(R.string.today_done))
        } },
        dismissButton = { OutlinedButton(onClick = onDismiss, enabled = !saving) { Text(stringResource(R.string.today_goal_cancel)) } },
    )
}


/** Measure each peer's ideal width before deciding row vs centered stack, matching iOS. */
@Composable
internal fun TodayLaunchSummaryLayout(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    androidx.compose.ui.layout.Layout(content = content, modifier = modifier) { measurables, constraints ->
        val gap = 12.dp.roundToPx()
        val widths = measurables.map { it.maxIntrinsicWidth(androidx.compose.ui.unit.Constraints.Infinity).coerceAtMost(constraints.maxWidth) }
        val row = widths.sum() + gap * (measurables.size - 1).coerceAtLeast(0) <= constraints.maxWidth
        val placeables = measurables.mapIndexed { index, measurable ->
            measurable.measure(androidx.compose.ui.unit.Constraints(maxWidth = widths[index], maxHeight = constraints.maxHeight))
        }
        val height = if (row) placeables.maxOfOrNull { it.height } ?: 0
            else placeables.sumOf { it.height } + gap * (placeables.size - 1).coerceAtLeast(0)
        layout(constraints.maxWidth, height.coerceIn(constraints.minHeight, constraints.maxHeight)) {
            var x = (constraints.maxWidth - placeables.sumOf { it.width } - gap * (placeables.size - 1).coerceAtLeast(0)) / 2
            var y = 0
            placeables.forEach { item ->
                if (row) { item.placeRelative(x, (height-item.height)/2); x += item.width + gap }
                else { item.placeRelative((constraints.maxWidth-item.width)/2, y); y += item.height + gap }
            }
        }
    }
}
