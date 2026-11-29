package com.plainstride.outbound.core.designsystem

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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.model.*
import java.time.DayOfWeek
import java.time.format.TextStyle
import java.util.Locale

@Composable fun EventDistanceInput(meters: Double?, onChange: (Double?) -> Unit, onConfirm: (() -> Unit)? = null, enabled: Boolean = true) {
    var input by rememberSaveable { mutableStateOf(meters?.let { (it / 1000).toString() }.orEmpty()) }
    var miles by rememberSaveable { mutableStateOf(false) }
    val parsed = eventNumber(input)?.let { it * if (miles) 1609.344 else 1000.0 }?.takeIf { it > 0 && it <= 2000000 }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        OutlinedTextField(input, { input = it; onChange(eventNumber(it)?.let { n -> n * if (miles) 1609.344 else 1000.0 }?.takeIf { n -> n > 0 && n <= 2000000 }) }, label = { Text(stringResource(R.string.event_flex_custom_distance)) }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), enabled = enabled)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(false to "km", true to "mi").forEach { (value, title) -> FilterChip(enabled = enabled, selected = miles == value, onClick = { miles = value; meters?.let { input = String.format(Locale.ROOT, "%.12g", it / if (value) 1609.344 else 1000.0) } }, label = { Text(title) }) } }
        Text(stringResource(R.string.event_flex_distance_help), style = MaterialTheme.typography.bodySmall)
        if (onConfirm != null) Button(onClick = onConfirm, enabled = enabled && parsed != null) { Text(stringResource(R.string.event_flex_use_distance)) }
    }
}

@Composable fun EventTargetInput(seconds: Int?, meters: Double, enabled: Boolean = true, onChange: (Int?) -> Unit) {
    var pace by rememberSaveable { mutableStateOf(false) }; var miles by rememberSaveable { mutableStateOf(false) }
    var input by rememberSaveable { mutableStateOf(seconds?.let(::eventClock).orEmpty()) }
    var previousMeters by rememberSaveable { mutableStateOf(meters) }
    LaunchedEffect(meters) {
        if (enabled && previousMeters != meters && pace) onChange(eventPaceSeconds(input, meters, miles))
        previousMeters = meters
    }
    fun displayPace(value: Int?, useMiles: Boolean) = value?.let { total -> val perUnit = (total / (meters / if (useMiles) 1609.344 else 1000.0)).toInt(); String.format(Locale.ROOT, "%d:%02d", perUnit / 60, perUnit % 60) }.orEmpty()
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(false to R.string.event_flex_finish_time, true to R.string.event_flex_pace).forEach { (value, label) -> FilterChip(enabled = enabled, selected = pace == value, onClick = { pace = value; input = if (value) displayPace(seconds, miles) else seconds?.let(::eventClock).orEmpty() }, label = { Text(stringResource(label)) }) } }
        OutlinedTextField(input, { input = it; onChange(if (pace) eventPaceSeconds(it, meters, miles) else eventSeconds(it)) }, label = { Text(stringResource(if (pace) R.string.event_flex_pace_input else R.string.event_flex_time_input)) }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii), enabled = enabled)
        if (pace) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(false to "/km", true to "/mi").forEach { (value, label) -> FilterChip(enabled = enabled, selected = miles == value, onClick = { miles = value; input = displayPace(seconds, value) }, label = { Text(label) }) } }
        Text(stringResource(R.string.event_flex_time_help), style = MaterialTheme.typography.bodySmall)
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
