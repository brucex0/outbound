package com.plainstride.outbound.core.designsystem

import android.content.Context
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.model.*
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.core.model.activity.SessionFormatting
import java.time.DayOfWeek
import java.time.format.TextStyle
import java.util.Locale

@Composable
fun EventDistanceInput(
    meters: Double?,
    defaultUnits: MeasurementUnitSystem,
    onChange: (Double?) -> Unit,
    onUnitSelected: () -> Unit,
    onConfirm: (() -> Unit)? = null,
    enabled: Boolean = true,
) {
    val preferences = rememberEventGoalUnitPreferences()
    val control = EventGoalUnitPreferences.Control.Distance
    var units by rememberSaveable { mutableStateOf(preferences.unitsFor(control, defaultUnits)) }
    var input by rememberSaveable { mutableStateOf(meters?.let { eventDistanceText(it, units) }.orEmpty()) }
    fun parseDistance(text: String) = eventNumber(text)
        ?.let { SessionFormatting.distanceMeters(it, units) }
        ?.takeIf { it > 0 && it <= 2_000_000 }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedTextField(
            value = input,
            onValueChange = { input = it; onChange(parseDistance(it)) },
            label = { Text(stringResource(R.string.event_flex_custom_distance)) },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
            enabled = enabled,
        )
        EventGoalUnitChips(units, pace = false, enabled = enabled) { selected ->
            preferences.save(control, selected)
            onUnitSelected()
            if (selected != units) {
                units = selected
                meters?.let { input = eventDistanceText(it, selected) }
            }
        }
        Text(stringResource(R.string.event_flex_distance_help), style = MaterialTheme.typography.bodySmall)
        if (onConfirm != null) {
            Button(onClick = onConfirm, enabled = enabled && meters != null && meters > 0 && meters <= 2_000_000) {
                Text(stringResource(R.string.event_flex_use_distance))
            }
        }
    }
}

@Composable
fun EventTargetInput(
    seconds: Int?,
    meters: Double,
    defaultUnits: MeasurementUnitSystem,
    onUnitSelected: () -> Unit,
    enabled: Boolean = true,
    onChange: (Int?) -> Unit,
) {
    val preferences = rememberEventGoalUnitPreferences()
    val control = EventGoalUnitPreferences.Control.Pace
    var units by rememberSaveable { mutableStateOf(preferences.unitsFor(control, defaultUnits)) }
    var pace by rememberSaveable { mutableStateOf(false) }
    var input by rememberSaveable { mutableStateOf(seconds?.let(::eventClock).orEmpty()) }
    var previousMeters by rememberSaveable { mutableStateOf(meters) }
    fun parsePace(text: String) = eventPaceSeconds(text, meters, units == MeasurementUnitSystem.imperial)
    LaunchedEffect(meters) {
        if (enabled && previousMeters != meters && pace) onChange(parsePace(input))
        previousMeters = meters
    }
    fun displayPace(selected: MeasurementUnitSystem) = seconds?.let { total ->
        val perUnit = (total / SessionFormatting.distance(meters, selected).value).toInt()
        String.format(Locale.ROOT, "%d:%02d", perUnit / 60, perUnit % 60)
    }.orEmpty()

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(false to R.string.event_flex_finish_time, true to R.string.event_flex_pace).forEach { (value, label) ->
                FilterChip(
                    enabled = enabled,
                    selected = pace == value,
                    onClick = {
                        pace = value
                        input = if (value) displayPace(units) else seconds?.let(::eventClock).orEmpty()
                    },
                    label = { Text(stringResource(label)) },
                )
            }
        }
        OutlinedTextField(
            value = input,
            onValueChange = { input = it; onChange(if (pace) parsePace(it) else eventSeconds(it)) },
            label = { Text(stringResource(if (pace) R.string.event_flex_pace_input else R.string.event_flex_time_input)) },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii),
            enabled = enabled,
        )
        if (pace) {
            EventGoalUnitChips(units, pace = true, enabled = enabled) { selected ->
                preferences.save(control, selected)
                onUnitSelected()
                if (selected != units) {
                    units = selected
                    input = displayPace(selected)
                }
            }
        }
        Text(stringResource(R.string.event_flex_time_help), style = MaterialTheme.typography.bodySmall)
    }
}

private fun eventDistanceText(meters: Double, units: MeasurementUnitSystem): String =
    SessionFormatting.distance(meters, units).value.toString()

@Composable
private fun EventGoalUnitChips(
    units: MeasurementUnitSystem,
    pace: Boolean,
    enabled: Boolean,
    onSelect: (MeasurementUnitSystem) -> Unit,
) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        MeasurementUnitSystem.entries.forEach { option ->
            val metric = option == MeasurementUnitSystem.metric
            val unitLabel = if (metric) "km" else "mi"
            val spokenUnit = stringResource(when {
                pace && metric -> R.string.event_flex_minutes_per_kilometer
                pace -> R.string.event_flex_minutes_per_mile
                metric -> R.string.event_flex_kilometers
                else -> R.string.event_flex_miles
            })
            FilterChip(
                enabled = enabled,
                selected = units == option,
                onClick = { onSelect(option) },
                modifier = Modifier.semantics { contentDescription = spokenUnit },
                label = {
                    Text(if (pace) "/$unitLabel" else unitLabel, Modifier.clearAndSetSemantics {})
                },
            )
        }
    }
}

@Composable
private fun rememberEventGoalUnitPreferences(): EventGoalUnitPreferences {
    val context = LocalContext.current.applicationContext
    return remember(context) { EventGoalUnitPreferences(context) }
}

private class EventGoalUnitPreferences(context: Context) {
    private val storage = context.getSharedPreferences("event_goal_units", Context.MODE_PRIVATE)

    enum class Control(val key: String) { Distance("distance"), Pace("pace") }

    fun unitsFor(control: Control, defaultUnits: MeasurementUnitSystem): MeasurementUnitSystem {
        val saved = storage.getString(control.key, null)
        return MeasurementUnitSystem.entries.firstOrNull { it.name == saved } ?: defaultUnits
    }

    fun save(control: Control, units: MeasurementUnitSystem) {
        storage.edit().putString(control.key, units.name).apply()
    }
}

@Composable fun SessionLimitInput(title: String, minutes: Int, enabled: Boolean = true, onChange: (Int) -> Unit) {
    val increaseHours = stringResource(R.string.event_flex_increase_hours)
    val decreaseHours = stringResource(R.string.event_flex_decrease_hours)
    val increaseMinutes = stringResource(R.string.event_flex_increase_minutes)
    val decreaseMinutes = stringResource(R.string.event_flex_decrease_minutes)
    Column {
        Text(title, style = MaterialTheme.typography.titleSmall)
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Column { Text("${minutes / 60} ${stringResource(R.string.event_flex_hours)}"); Row { OutlinedButton(modifier = Modifier.semantics { contentDescription = "$title: $decreaseHours" }, onClick = { onChange(minutes - 60) }, enabled = enabled && minutes >= 60) { Text("−") }; OutlinedButton(modifier = Modifier.semantics { contentDescription = "$title: $increaseHours" }, onClick = { onChange(minutes + 60) }, enabled = enabled && minutes + 60 <= 1440) { Text("+") } } }
            Column { Text("${minutes % 60} ${stringResource(R.string.event_flex_minutes)}"); Row { OutlinedButton(modifier = Modifier.semantics { contentDescription = "$title: $decreaseMinutes" }, onClick = { onChange(minutes - 1) }, enabled = enabled && minutes > 0) { Text("−") }; OutlinedButton(modifier = Modifier.semantics { contentDescription = "$title: $increaseMinutes" }, onClick = { onChange(minutes + 1) }, enabled = enabled && minutes < 1440) { Text("+") } } }
        }
    }
}
@Composable fun WeekdayLimitsInput(days: List<String>, usualMinutes: Int, limits: Map<String, Int>, enabled: Boolean = true, onChange: (Map<String, Int>) -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    OutlinedButton(enabled = enabled, onClick = { expanded = !expanded }) { Text(stringResource(R.string.event_flex_weekday_limits)) }
    days.filter { it in limits }.forEach { day ->
        val label = DayOfWeek.of(listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun").indexOf(day) + 1).getDisplayName(TextStyle.FULL, Locale.getDefault())
        Text("$label: ${eventClock((limits[day] ?: 0) * 60)}", style = MaterialTheme.typography.bodySmall)
    }
    if (expanded) {
        Text(stringResource(R.string.event_flex_availability_help), style = MaterialTheme.typography.bodySmall)
        days.forEach { day ->
            val label = DayOfWeek.of(listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun").indexOf(day) + 1).getDisplayName(TextStyle.FULL, Locale.getDefault())
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(enabled = enabled, value = day in limits, role = Role.Switch, onValueChange = { onChange(if (it) limits + (day to usualMinutes) else limits - day) }), horizontalArrangement = Arrangement.SpaceBetween) { Text(label, Modifier.weight(1f)); Switch(modifier = Modifier.clearAndSetSemantics {}, checked = day in limits, onCheckedChange = null, enabled = enabled) }
            limits[day]?.let { value -> SessionLimitInput(label, value, enabled = enabled) { onChange(limits + (day to it)) } }
        }
    }
}
@OptIn(ExperimentalLayoutApi::class)
@Composable fun EnduranceContextInput(draft: EnduranceContextDraft, meters: Double, enabled: Boolean = true, onChange: (EnduranceContextDraft) -> Unit) {
    Text(stringResource(R.string.event_flex_event_mode), style = MaterialTheme.typography.titleSmall)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("road" to R.string.event_flex_road, "trail" to R.string.event_flex_trail, "hike" to R.string.event_flex_hike, "runHike" to R.string.event_flex_run_hike).forEach { (value, title) -> FilterChip(enabled = enabled, selected = draft.mode == value, onClick = { onChange(draft.copy(mode = value)) }, label = { Text(stringResource(title)) }) } }
    if (!draft.valid) Text(stringResource(R.string.event_flex_invalid_context), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
    if (meters > 42195 || draft.mode != "road" || !draft.valid) {
        EnduranceContextSummary(draft)
        var expanded by rememberSaveable { mutableStateOf(false) }
        OutlinedButton(enabled = enabled, onClick = { expanded = !expanded }) { Text(stringResource(R.string.event_flex_course_details)) }
        if (expanded) {
            Text(stringResource(R.string.event_flex_terrain), style = MaterialTheme.typography.titleSmall)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("unknown" to R.string.event_flex_unknown, "smooth" to R.string.event_flex_smooth, "mixed" to R.string.event_flex_mixed, "technical" to R.string.event_flex_technical).forEach { (value, title) -> FilterChip(enabled = enabled, selected = draft.terrain == value, onClick = { onChange(draft.copy(terrain = value)) }, label = { Text(stringResource(title)) }) } }
            OutlinedTextField(draft.totalAscent, { onChange(draft.copy(totalAscent = it)) }, label = { Text(stringResource(R.string.event_flex_total_ascent)) }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), enabled = enabled)
            OutlinedTextField(draft.longestAscent, { onChange(draft.copy(longestAscent = it)) }, label = { Text(stringResource(R.string.event_flex_longest_ascent)) }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), enabled = enabled)
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(enabled = enabled, value = draft.altitude, role = Role.Checkbox, onValueChange = { onChange(draft.copy(altitude = it)) })) { Text(stringResource(R.string.event_flex_altitude), Modifier.weight(1f)); Checkbox(draft.altitude, enabled = enabled, onCheckedChange = null, modifier = Modifier.clearAndSetSemantics {}) }
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(enabled = enabled, value = draft.heat, role = Role.Checkbox, onValueChange = { onChange(draft.copy(heat = it)) })) { Text(stringResource(R.string.event_flex_heat), Modifier.weight(1f)); Checkbox(draft.heat, enabled = enabled, onCheckedChange = null, modifier = Modifier.clearAndSetSemantics {}) }
            OutlinedTextField(draft.cutoff, { onChange(draft.copy(cutoff = it)) }, label = { Text(stringResource(R.string.event_flex_cutoff)) }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii), enabled = enabled)
            OutlinedTextField(draft.longestOuting, { onChange(draft.copy(longestOuting = it)) }, label = { Text(stringResource(R.string.event_flex_longest_outing)) }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii), enabled = enabled)
            Text(stringResource(R.string.event_flex_experience), style = MaterialTheme.typography.titleSmall)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("unknown" to R.string.event_flex_unknown, "first" to R.string.event_flex_first, "some" to R.string.event_flex_some, "experienced" to R.string.event_flex_experienced).forEach { (value, title) -> FilterChip(enabled = enabled, selected = draft.experience == value, onClick = { onChange(draft.copy(experience = value)) }, label = { Text(stringResource(title)) }) } }
            Text(stringResource(R.string.event_flex_context_help), style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable fun EventWeekdaysInput(maximum: Int, days: List<String>, enabled: Boolean = true, onChange: (List<String>) -> Unit) {
    Text(stringResource(R.string.event_flex_preferred_days), style = MaterialTheme.typography.titleSmall)
    listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun").chunked(4).forEach { row ->
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { row.forEach { day ->
            val number = listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun").indexOf(day) + 1
            FilterChip(enabled = enabled, modifier = Modifier.semantics { contentDescription = DayOfWeek.of(number).getDisplayName(TextStyle.FULL, Locale.getDefault()) }, selected = day in days, onClick = { if (day in days) onChange(days - day) else if (days.size < maximum) onChange(days + day) }, label = { Text(DayOfWeek.of(number).getDisplayName(TextStyle.SHORT, Locale.getDefault())) })
        } }
    }
}

@Composable private fun EnduranceContextSummary(draft: EnduranceContextDraft) {
    val terrain = when (draft.terrain) { "smooth" -> R.string.event_flex_smooth; "mixed" -> R.string.event_flex_mixed; "technical" -> R.string.event_flex_technical; else -> null }
    val experience = when (draft.experience) { "first" -> R.string.event_flex_first; "some" -> R.string.event_flex_some; "experienced" -> R.string.event_flex_experienced; else -> null }
    if (terrain != null) Text("${stringResource(R.string.event_flex_terrain)}: ${stringResource(terrain)}", style = MaterialTheme.typography.bodySmall)
    listOf(R.string.event_flex_total_ascent to draft.totalAscent, R.string.event_flex_longest_ascent to draft.longestAscent, R.string.event_flex_cutoff to draft.cutoff, R.string.event_flex_longest_outing to draft.longestOuting).filter { it.second.isNotEmpty() }.forEach { (label, value) -> Text("${stringResource(label)}: $value", style = MaterialTheme.typography.bodySmall) }
    if (draft.altitude) Text(stringResource(R.string.event_flex_altitude), style = MaterialTheme.typography.bodySmall)
    if (draft.heat) Text(stringResource(R.string.event_flex_heat), style = MaterialTheme.typography.bodySmall)
    if (experience != null) Text("${stringResource(R.string.event_flex_experience)}: ${stringResource(experience)}", style = MaterialTheme.typography.bodySmall)
}
