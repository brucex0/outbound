package com.plainstride.outbound.feature.today

import android.app.DatePickerDialog
import android.util.Log
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.network.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.UUID

@Serializable private data class AdjustmentDraft(
    val workout: String = "", val move: String = "", val from: String = "", val through: String = "",
    val reminder: String = "", val hasReminder: Boolean = false, val days: List<Int> = listOf(2,4,6),
    val reason: String = "none", val ready: Boolean = false,
)
@Serializable private data class AdjustmentScreenState(
    val action: String? = null, val drafts: Map<String, AdjustmentDraft> = emptyMap(),
    val preview: PlanChangePreview? = null, val key: String = "", val more: Boolean = false,
)

/** Server-authored before/after review; only explicit online Apply changes the plan. */
@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun PlanAdjustmentSheet(
    planId: String, viewModel: TodayViewModel, onDismiss: () -> Unit,
    onEventEditor: () -> Unit, hasEventGoal: Boolean,
) {
    val androidContext = LocalContext.current
    val scope = rememberCoroutineScope()
    var context by remember(planId) { mutableStateOf<PlanChangeContext?>(null) }
    var busy by remember { mutableStateOf(false) }
    var ui by rememberSaveable(planId, stateSaver = Saver<AdjustmentScreenState, String>(
        save = { PlainstrideJson.encodeToString(it) }, restore = { PlainstrideJson.decodeFromString(it) },
    )) { mutableStateOf(AdjustmentScreenState()) }
    fun report(error: Throwable, operation: String) {
        if (error is CancellationException) throw error
        val category = (error as? TodayRepositoryException)?.dataError?.javaClass?.simpleName ?: error.javaClass.simpleName
        val apiError = error as? TodayRepositoryException
        Log.w("PlainstridePlanning", "plan_change operation=$operation category=$category status=${apiError?.httpStatus}")
        val message = when(apiError?.wireCode) {
            "daily_availability_conflict" -> com.plainstride.outbound.core.designsystem.R.string.event_flex_daily_conflict
            "preview_stale", "preview_expired", "plan_changed", "undo_changed" -> R.string.plan_adjust_stale
            "invalid_move", "closed_day", "recovery_spacing", "event_boundary" -> R.string.plan_adjust_move_invalid
            "rebuild_unavailable" -> R.string.plan_adjust_rebuild_unavailable
            else -> if (operation == "context") R.string.plan_adjust_load_failed else R.string.plan_adjust_failed
        }
        Toast.makeText(androidContext, message, Toast.LENGTH_LONG).show()
    }
    suspend fun load() {
        busy = true
        try {
            viewModel.planChangeContext().fold(onSuccess = {
                if (it.planId == planId) context = it else {
                    Log.w("PlainstridePlanning", "plan_change operation=context category=plan_changed")
                    Toast.makeText(androidContext, R.string.plan_adjust_stale, Toast.LENGTH_LONG).show()
                }
            }, onFailure = { report(it, "context") })
        } finally { busy = false }
    }
    LaunchedEffect(planId) { load() }
    fun back() { if (!busy) ui = if (ui.preview != null) ui.copy(preview = null) else ui.copy(action = null) }
    BackHandler(enabled = ui.action != null || busy) { back() }
    val value = context
    val today = value?.today ?: LocalDate.now(java.time.ZoneOffset.UTC).toString()
    val action = ui.action
    val draft = ui.drafts[action] ?: AdjustmentDraft()
    fun update(new: AdjustmentDraft) { action?.let { ui = ui.copy(drafts = ui.drafts + (it to new)) } }
    fun choose(operation: String) {
        val available = value?.availability
        val default = AdjustmentDraft(
            workout = value?.workouts?.firstOrNull { it.status == "planned" && !it.optional }?.id.orEmpty(),
            move = LocalDate.parse(today).plusDays(1).toString(),
            from = if (operation in setOf("pause", "edit_pause")) available?.pausedOn ?: today else maxOf(available?.unavailableFrom ?: today, today),
            through = maxOf(available?.unavailableThrough ?: LocalDate.parse(today).plusDays(6).toString(), today),
            reminder = available?.reminderDate ?: LocalDate.parse(today).plusDays(7).toString(),
            hasReminder = available?.reminderDate != null, days = available?.availableDays ?: listOf(2,4,6),
        )
        ui = ui.copy(action = operation, preview = null, drafts = ui.drafts + (operation to (ui.drafts[operation] ?: default)))
        viewModel.trackPlanAdjustment(operation, "opened")
    }
    val canPreview = value != null && action != null && when(action) {
        "move" -> draft.workout.isNotBlank() && draft.move >= today && value.workouts.firstOrNull { it.id == draft.workout }?.date != draft.move
        "availability" -> draft.from >= today && draft.through >= draft.from
        "pause", "edit_pause" -> !draft.hasReminder || draft.reminder >= draft.from
        "resume" -> draft.ready
        else -> true
    }
    fun preview() {
        if (busy || !canPreview || value == null || action == null) return
        val change = when(action) {
            "move" -> PlanChangeOperation("move", workoutId = draft.workout, toDate = draft.move)
            "availability" -> PlanChangeOperation("availability", fromDate = draft.from, throughDate = draft.through, availableDays = draft.days.sorted())
            "pause", "edit_pause" -> PlanChangeOperation("pause", fromDate = draft.from, reminderDate = draft.reminder.takeIf { draft.hasReminder })
            "end" -> PlanChangeOperation("availability", availableDays = emptyList())
            "undo" -> PlanChangeOperation("undo", commandId = value.undoCommandId)
            else -> PlanChangeOperation(action)
        }
        val request = PlanChangeRequest(planId, UUID.randomUUID().toString(), draft.reason.takeUnless { it == "none" }, change)
        busy = true
        scope.launch {
            try {
                viewModel.previewPlanChange(request).fold(onSuccess = {
                    ui = ui.copy(preview = it, key = request.idempotencyKey)
                    viewModel.trackPlanAdjustment(action, "previewed")
                }, onFailure = { report(it, "preview"); viewModel.trackPlanAdjustment(action, "failed") })
            } finally { busy = false }
        }
    }
    fun apply() {
        val preview = ui.preview ?: return
        if (busy) return
        busy = true
        scope.launch {
            try {
                // Retain both receipt and key after ambiguous failure; retry the identical Apply.
                viewModel.applyPlanChange(PlanChangeApplyRequest(preview.previewId, ui.key)).fold(
                    onSuccess = {
                        viewModel.trackPlanAdjustment(action ?: preview.operation, "applied")
                        Toast.makeText(androidContext, R.string.plan_adjust_applied, Toast.LENGTH_SHORT).show()
                        onDismiss()
                    }, onFailure = { report(it, "apply"); viewModel.trackPlanAdjustment(action ?: preview.operation, "failed") },
                )
            } finally { busy = false }
        }
    }
    PlanPage(
        title = stringResource(if (ui.preview != null) R.string.plan_adjust_review_title else adjustmentTitle(action)),
        onDismiss = { if (!busy) onDismiss() }, onDone = { if (ui.preview != null) apply() else onDismiss() },
        doneLabel = stringResource(if (ui.preview != null) R.string.plan_adjust_apply else R.string.plan_adjust_cancel),
        dismissEnabled = !busy, onBack = if (action != null || ui.preview != null) ({ back() }) else null,
        bottomActions = if (action != null && ui.preview == null) ({
            Row(Modifier.fillMaxWidth().padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(onClick = ::preview, enabled = !busy && canPreview) { Text(stringResource(R.string.plan_adjust_preview)) }
                if (busy) CircularProgressIndicator(Modifier.size(24.dp))
            }
        }) else null,
    ) {
        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (ui.preview != null) {
            val receipt = requireNotNull(ui.preview)
            Text(stringResource(R.string.plan_adjust_review_detail))
            receipt.availability.pausedOn?.takeIf { receipt.availability.paused == true }?.let { Text(stringResource(R.string.plan_adjust_pause_scheduled, displayDate(it))) }
            receipt.availability.reminderDate?.let { Text(stringResource(R.string.plan_adjust_reminder_summary, displayDate(it))) }
            receipt.availability.unavailableFrom?.let { from -> receipt.availability.unavailableThrough?.let { through ->
                Text(stringResource(R.string.plan_adjust_availability_summary, displayDate(from), displayDate(through)))
                Text(receipt.availability.availableDays.orEmpty().joinToString(", ") { weekday(it) }.ifBlank { androidContext.getString(R.string.plan_adjust_none_available) })
            } }
            val before = receipt.before.filter { it.status == "planned" }.associateBy { it.id }
            val after = receipt.after.filter { it.status == "planned" }.associateBy { it.id }
            val changed = (before.keys + after.keys).filter { before[it] != after[it] }.sortedBy { before[it]?.date ?: after[it]?.date }
            if (changed.isEmpty()) Text(stringResource(R.string.plan_adjust_no_rows))
            changed.forEach { id -> Card(Modifier.fillMaxWidth()) { Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                before[id]?.let { Text(stringResource(R.string.plan_adjust_before), style = MaterialTheme.typography.labelMedium); AdjustmentWorkout(it) }
                Text(stringResource(R.string.plan_adjust_after), style = MaterialTheme.typography.labelMedium)
                after[id]?.let { AdjustmentWorkout(it) } ?: Text(stringResource(R.string.plan_adjust_removed))
            } } }
            if (receipt.operation in setOf("resume", "rebuild")) Text(stringResource(R.string.plan_adjust_no_catchup))
            Text(stringResource(R.string.plan_adjust_expiry), style = MaterialTheme.typography.bodySmall)
        } else if (value == null) {
            Text(stringResource(if (busy) R.string.plan_adjust_loading else R.string.plan_adjust_load_failed))
            if (!busy) OutlinedButton(onClick = { scope.launch { load() } }) { Text(stringResource(R.string.today_retry)) }
        } else if (action == null) {
            Text(stringResource(R.string.plan_adjust_menu_detail))
            val paused = value.availability.paused == true
            val activePause = paused && (value.availability.pausedOn ?: "") <= today
            if (paused) {
                Text(stringResource(if (activePause) R.string.plan_adjust_paused_since else R.string.plan_adjust_pause_scheduled, displayDate(value.availability.pausedOn ?: today)))
                value.availability.reminderDate?.let { Text(stringResource(R.string.plan_adjust_reminder_summary, displayDate(it))) }
                AdjustmentAction("edit_pause", !busy, ::choose)
                AdjustmentAction("resume", !busy, ::choose)
            }
            AdjustmentAction("move", !busy && !activePause && value.workouts.any { it.status == "planned" && !it.optional }, ::choose)
            AdjustmentAction("availability", !busy, ::choose)
            if (!paused) AdjustmentAction("pause", !busy, ::choose)
            value.availability.unavailableThrough?.takeIf { it >= today }?.let {
                Text(stringResource(R.string.plan_adjust_availability_summary, displayDate(value.availability.unavailableFrom ?: today), displayDate(it)))
                OutlinedButton(onClick = { choose("end") }, enabled = !busy) { Text(stringResource(R.string.plan_adjust_end_adjustment)) }
            }
            if (value.undoCommandId != null) AdjustmentAction("undo", !busy, ::choose)
            OutlinedButton(onClick = { ui = ui.copy(more = !ui.more) }, enabled = !busy) { Text(stringResource(R.string.plan_adjust_more)) }
            if (ui.more) {
                AdjustmentAction("rebuild", !busy && !activePause, ::choose)
                if (hasEventGoal) OutlinedButton(onClick = onEventEditor, enabled = !busy) { Text(stringResource(R.string.plan_adjust_event)) }
            }
            Text(stringResource(R.string.plan_adjust_workout_hint), style = MaterialTheme.typography.bodySmall)
        } else {
            Text(stringResource(when(action) {
                "move" -> R.string.plan_adjust_move_detail; "availability" -> R.string.plan_adjust_availability_detail
                "pause", "edit_pause" -> R.string.plan_adjust_pause_detail; "resume" -> R.string.plan_adjust_resume_detail
                "undo" -> R.string.plan_adjust_undo_detail; "end" -> R.string.plan_adjust_end_detail; else -> R.string.plan_adjust_rebuild_detail
            }))
            when(action) {
                "move" -> {
                    AdjustmentChoice(stringResource(R.string.plan_adjust_workout), draft.workout, value.workouts.filter { it.status == "planned" && !it.optional }.map { it.id to "${displayDate(it.date)} · ${it.title}" }, !busy) { update(draft.copy(workout = it)) }
                    AdjustmentDate(stringResource(R.string.plan_adjust_to_date), draft.move, today, !busy) { update(draft.copy(move = it)) }
                    Text(stringResource(R.string.plan_adjust_move_guard), style = MaterialTheme.typography.bodySmall)
                }
                "availability" -> {
                    AdjustmentDate(stringResource(R.string.plan_adjust_from_date), draft.from, today, !busy) { update(draft.copy(from = it, through = maxOf(draft.through, it))) }
                    AdjustmentDate(stringResource(R.string.plan_adjust_through_date), draft.through, draft.from, !busy) { update(draft.copy(through = it)) }
                    Text(stringResource(R.string.plan_adjust_available_days), style = MaterialTheme.typography.titleSmall)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(2,3,4,5,6,7,1).forEach { day -> FilterChip(selected = day in draft.days, onClick = { update(draft.copy(days = if (day in draft.days) draft.days - day else draft.days + day)) }, enabled = !busy, label = { Text(weekday(day)) }) } }
                    Text(stringResource(R.string.plan_adjust_zero_days), style = MaterialTheme.typography.bodySmall)
                }
                "pause", "edit_pause" -> {
                    if (draft.from < today) Text(stringResource(R.string.plan_adjust_paused_since, displayDate(draft.from)))
                    else AdjustmentDate(stringResource(R.string.plan_adjust_pause_from), draft.from, today, !busy) { update(draft.copy(from = it)) }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) { Text(stringResource(R.string.plan_adjust_has_reminder), Modifier.weight(1f)); Switch(draft.hasReminder, { update(draft.copy(hasReminder = it)) }, enabled = !busy, modifier = Modifier.semantics { contentDescription = androidContext.getString(R.string.plan_adjust_has_reminder) }) }
                    if (draft.hasReminder) AdjustmentDate(stringResource(R.string.plan_adjust_return_date), draft.reminder, draft.from, !busy) { update(draft.copy(reminder = it)) }
                    Text(stringResource(R.string.plan_adjust_reminder_detail), style = MaterialTheme.typography.bodySmall)
                }
                "resume" -> {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) { Text(stringResource(R.string.plan_adjust_ready), Modifier.weight(1f)); Switch(draft.ready, { update(draft.copy(ready = it)) }, enabled = !busy, modifier = Modifier.semantics { contentDescription = androidContext.getString(R.string.plan_adjust_ready) }) }
                    Text(stringResource(R.string.plan_adjust_not_ready), style = MaterialTheme.typography.bodySmall)
                }
            }
            if (action != "undo") {
                AdjustmentChoice(stringResource(R.string.plan_adjust_reason), draft.reason, listOf("none", "schedule", "travel", "weather", "illness", "recovery", "other").map { it to androidContext.getString(reasonTitle(it)) }, !busy) { update(draft.copy(reason = it)) }
                Text(stringResource(R.string.plan_adjust_reason_detail), style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@Composable private fun AdjustmentWorkout(row: PlanChangeWorkout) {
    Text(row.title, style = MaterialTheme.typography.titleSmall)
    Text("${displayDate(row.date)} · ${stringResource(R.string.plan_adjust_minutes, (row.durationSeconds + 59) / 60)}")
    if (row.optional) Text(stringResource(R.string.plan_adjust_optional), style = MaterialTheme.typography.labelMedium)
}
@Composable private fun AdjustmentAction(operation: String, enabled: Boolean, choose: (String) -> Unit) {
    OutlinedButton(onClick = { choose(operation) }, enabled = enabled) { Text(stringResource(adjustmentTitle(operation))) }
}
@Composable private fun AdjustmentChoice(label: String, selected: String, choices: List<Pair<String, String>>, enabled: Boolean, onSelect: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Column { Text(label, style = MaterialTheme.typography.labelLarge)
        Box { OutlinedButton(onClick = { expanded = true }, enabled = enabled) { Text(choices.firstOrNull { it.first == selected }?.second.orEmpty()) }
            DropdownMenu(expanded, onDismissRequest = { expanded = false }) { choices.forEach { (id, text) -> DropdownMenuItem(text = { Text(text) }, onClick = { expanded = false; onSelect(id) }) } }
        }
    }
}
@Composable private fun AdjustmentDate(label: String, value: String, minimum: String, enabled: Boolean, onSelect: (String) -> Unit) {
    val context = LocalContext.current
    OutlinedButton(onClick = {
        val date = LocalDate.parse(value)
        DatePickerDialog(context, { _, year, month, day -> onSelect(LocalDate.of(year, month + 1, day).toString()) }, date.year, date.monthValue - 1, date.dayOfMonth).apply {
            datePicker.minDate = LocalDate.parse(minimum).atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli()
        }.show()
    }, enabled = enabled) { Text("$label: ${displayDate(value)}") }
}
private fun displayDate(value: String): String = LocalDate.parse(value.take(10)).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM))
private fun weekday(day: Int): String = java.time.DayOfWeek.of(if (day == 1) 7 else day - 1).getDisplayName(java.time.format.TextStyle.FULL, java.util.Locale.getDefault())
private fun adjustmentTitle(action: String?): Int = when(action) {
    "move" -> R.string.plan_adjust_move; "availability" -> R.string.plan_adjust_availability
    "pause" -> R.string.plan_adjust_pause; "edit_pause" -> R.string.plan_adjust_edit_pause; "resume" -> R.string.plan_adjust_resume
    "rebuild" -> R.string.plan_adjust_rebuild; "undo" -> R.string.plan_adjust_undo; "end" -> R.string.plan_adjust_end_adjustment
    else -> R.string.plan_adjust_title
}
private fun reasonTitle(reason: String): Int = when(reason) {
    "schedule" -> R.string.plan_adjust_reason_schedule; "travel" -> R.string.plan_adjust_reason_travel
    "weather" -> R.string.plan_adjust_reason_weather; "illness" -> R.string.plan_adjust_reason_illness
    "recovery" -> R.string.plan_adjust_reason_recovery; "other" -> R.string.plan_adjust_reason_other
    else -> R.string.plan_adjust_reason_none
}
