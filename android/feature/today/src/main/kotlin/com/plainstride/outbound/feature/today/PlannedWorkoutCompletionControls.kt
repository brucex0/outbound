package com.plainstride.outbound.feature.today

import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ButtonDefaults
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import com.plainstride.outbound.core.designsystem.PlainstrideButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.model.PlannedWorkout
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.core.model.activity.WorkoutLinkCandidate
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PlannedWorkoutCompletionControls(
    workout: PlannedWorkout,
    dateEligible: Boolean,
    accountZone: ZoneId,
    units: MeasurementUnitSystem,
    loadCandidates: suspend (PlannedWorkout) -> List<WorkoutLinkCandidate>,
    complete: suspend (String, String, String?) -> Boolean,
    todayFooter: Boolean = false,
    hasRecordedAssociation: Boolean = false,
    completedActivityId: String? = null,
    onOpenCompletedActivity: (String) -> Unit = {},
    onChoice: (String) -> Unit = {},
    loadCachedCandidates: suspend (PlannedWorkout) -> List<WorkoutLinkCandidate> = { emptyList() },
) {
    val completed = workout.status == "completed"
    val canLinkUnrecorded = completed && workout.completionMode == "manual_unrecorded" && !hasRecordedAssociation
    val eligible = dateEligible && (workout.status in setOf("planned", "missed") || workout.completionMode?.startsWith("manual_") == true)
    if (todayFooter && (!eligible || !canLinkUnrecorded)) return
    if (!todayFooter && !completed && !eligible) return
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var expanded by remember(workout.id) { mutableStateOf(false) }
    var saving by remember(workout.id) { mutableStateOf(false) }
    var loadingCandidates by remember(workout.id) { mutableStateOf(false) }
    var candidateGeneration by remember(workout.id) { mutableStateOf(0) }
    val busy = saving || loadingCandidates
    var candidates by remember(workout.id) { mutableStateOf<List<WorkoutLinkCandidate>?>(null) }
    var confirming by remember(workout.id) { mutableStateOf(false) }
    val feedback = remember(workout.id) { arrayOfNulls<Toast>(1) }
    val feedbackHandler = remember { android.os.Handler(android.os.Looper.getMainLooper()) }
    fun clearFeedback() { feedbackHandler.post { feedback[0]?.cancel(); feedback[0] = null } }
    fun showToast(success: Boolean) {
        feedbackHandler.post {
            feedback[0]?.cancel()
            feedback[0] = Toast.makeText(context, if (success) R.string.plan_completion_saved else R.string.plan_completion_failed, Toast.LENGTH_LONG).also { it.show() }
        }
    }
    fun apply(action: String, activityId: String? = null) {
        if (saving || loadingCandidates || !eligible || (completed && (action != "link" || !canLinkUnrecorded))) return
        clearFeedback()
        candidateGeneration++
        saving = true
        scope.launch {
            try { showToast(complete(workout.id, action, activityId)) }
            catch (error: Exception) {
                if (error is CancellationException) throw error
                android.util.Log.w("PlainstridePlanning", "manual_completion_failed category=${error.javaClass.simpleName}")
                showToast(false)
            } finally { saving = false }
        }
    }
    val openCandidates = {
        if (!saving && !loadingCandidates && eligible && (!completed || canLinkUnrecorded)) {
            clearFeedback()
            loadingCandidates = true
            val generation = ++candidateGeneration
            onChoice("link")
            scope.launch {
                var warm = false
                try {
                    val cached = loadCachedCandidates(workout)
                    if (generation != candidateGeneration) return@launch
                    warm = cached.isNotEmpty()
                    if (warm) { candidates = cached; loadingCandidates = false }
                    val refreshed = loadCandidates(workout)
                    // Preserve an explicitly dismissed warm sheet while its refresh completes.
                    if (generation == candidateGeneration && (cached.isEmpty() || candidates != null)) candidates = refreshed
                }
                catch (error: Exception) {
                    if (error is CancellationException) throw error
                    android.util.Log.w("PlainstridePlanning", "manual_candidates_failed category=${error.javaClass.simpleName}")
                    if (generation == candidateGeneration && !warm) showToast(false)
                } finally { if (generation == candidateGeneration) loadingCandidates = false }
            }
        }
        Unit
    }
    val loading = stringResource(R.string.plan_completion_loading)
    val viewLabel = stringResource(R.string.plan_view_completed_activity_accessibility)
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        when {
            todayFooter -> TextButton(enabled = !busy, onClick = openCandidates,
                colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface)) {
                Text(stringResource(R.string.plan_completion_link_action))
            }
            completed && !canLinkUnrecorded -> {
                FilledTonalButton(onClick = { completedActivityId?.let(onOpenCompletedActivity) }, enabled = completedActivityId != null,
                    modifier = PlainstrideButtonDefaults.CompactModifier.semantics { contentDescription = viewLabel },
                    contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
                    colors = ButtonDefaults.filledTonalButtonColors(containerColor = MaterialTheme.colorScheme.surfaceContainerHigh, contentColor = MaterialTheme.colorScheme.onSurface)) {
                    Text(stringResource(R.string.plan_view_completed_activity))
                }
                if (completedActivityId == null) Text(stringResource(R.string.plan_completed_activity_unavailable), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            else -> {
                if (canLinkUnrecorded) Text(stringResource(R.string.plan_completion_unrecorded), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Box {
                    FilledTonalButton(onClick = { clearFeedback(); if (canLinkUnrecorded) openCandidates() else expanded = true }, enabled = !busy,
                        modifier = PlainstrideButtonDefaults.CompactModifier.semantics { if (busy) stateDescription = loading },
                        contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
                    colors = ButtonDefaults.filledTonalButtonColors(containerColor = MaterialTheme.colorScheme.surfaceContainerHigh, contentColor = MaterialTheme.colorScheme.onSurface)) {
                        Box(contentAlignment = Alignment.Center) {
                            Text(stringResource(if (canLinkUnrecorded) R.string.plan_completion_link_action else R.string.plan_completion_complete_action), modifier = Modifier.alpha(if (busy) 0f else 1f))
                            if (busy) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                        }
                    }
                    DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                        DropdownMenuItem(text = { Text(stringResource(R.string.plan_completion_link_action)) }, onClick = { expanded = false; openCandidates() })
                        DropdownMenuItem(text = { Text(stringResource(R.string.plan_completion_manual_menu_action)) }, onClick = { expanded = false; confirming = true; onChoice("complete") })
                    }
                }
            }
        }
    }
    if (confirming) {
        AlertDialog(onDismissRequest = { confirming = false },
            title = { Text(stringResource(R.string.plan_completion_manual_title)) },
            text = { Text(stringResource(R.string.plan_completion_manual_message)) },
            confirmButton = { TextButton(onClick = { confirming = false; apply("complete") }) { Text(stringResource(R.string.plan_completion_manual)) } },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text(stringResource(android.R.string.cancel)) } })
    }
    candidates?.let { rows ->
        ModalBottomSheet(onDismissRequest = { candidateGeneration++; candidates = null }) {
            Column(Modifier.verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.plan_completion_link), style = MaterialTheme.typography.titleLarge)
                Text(stringResource(R.string.plan_completion_choose_message), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (rows.isEmpty()) Text(stringResource(R.string.plan_completion_empty), style = MaterialTheme.typography.bodyMedium)
                rows.forEach { candidate ->
                    OutlinedButton(onClick = { candidates = null; apply("link", candidate.id) }) {
                        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(candidate.title, style = MaterialTheme.typography.titleMedium)
                            Text(Instant.parse(candidate.startedAt).atZone(accountZone).format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)), style = MaterialTheme.typography.bodyMedium)
                            Text(workoutDistance(candidate.distanceM, units) + " · " + "%d:%02d".format(candidate.durationSecs / 60, candidate.durationSecs % 60), style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
            }
        }
    }
}
