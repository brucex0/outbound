package com.plainstride.outbound.feature.health.weight

import android.content.Context
import android.os.SystemClock
import android.util.Log
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Card
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.data.AccountWeighIns
import com.plainstride.outbound.core.data.WeighInHistory
import com.plainstride.outbound.core.model.PrimaryMotivation
import com.plainstride.outbound.core.model.activity.ActivityType
import com.plainstride.outbound.core.model.activity.SavedActivity
import com.plainstride.outbound.feature.health.R
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeParseException
import java.time.temporal.TemporalAdjusters
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

internal data class WeighInPromptPeriod(val day: LocalDate, val zone: ZoneId) {
    val monday: LocalDate get() = day.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
    fun isCurrentDay(): Boolean = LocalDate.now(zone) == day
}

internal fun permitsWeighInPrompt(hidden: Boolean, lastWeek: LocalDate?, period: WeighInPromptPeriod): Boolean =
    !hidden && (lastWeek == null || lastWeek < period.monday)

internal enum class PostWorkoutWeighInAction(val wire: String) {
    SHOWN("shown"), OPENED("opened"), HIDDEN("hidden"),
}

private class PromptPreferences(context: Context, accountId: String) {
    private val values = context.getSharedPreferences("private_weigh_in_recap_v1", Context.MODE_PRIVATE)
    private val hiddenKey = "hidden:$accountId"
    private val weekKey = "lastWeek:$accountId"

    val hidden get() = values.getBoolean(hiddenKey, false)

    fun canPresent(period: WeighInPromptPeriod): Boolean {
        val lastWeek = try {
            values.getString(weekKey, null)?.let(LocalDate::parse)
        } catch (error: DateTimeParseException) {
            Log.w("PlainstrideWeight", "operation=recap_week_decode type=${error.javaClass.simpleName}")
            null
        }
        return permitsWeighInPrompt(hidden, lastWeek, period)
    }

    fun markVisible(period: WeighInPromptPeriod): Boolean {
        if (!canPresent(period)) return false
        values.edit().putString(weekKey, period.monday.toString()).apply()
        return true
    }

    fun hide() {
        values.edit().putBoolean(hiddenKey, true).apply()
    }
}

/** Owns one saved recap's presentation across the stretch header and editor. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PostWorkoutWeighInRecap(
    activity: SavedActivity,
    viewModel: WeightJournalViewModel,
    metric: Boolean,
    obscured: Boolean,
    readMotivation: suspend () -> PrimaryMotivation?,
    content: @Composable (@Composable () -> Unit) -> Unit,
) {
    if (activity.type != ActivityType.running) {
        content {}
        return
    }
    val account by viewModel.account.collectAsStateWithLifecycle()
    val activeJournal = account.journal?.takeIf { account.accountId == activity.accountId && it.isCurrent }
    var owner by remember(activity.id) { mutableStateOf<AccountWeighIns?>(null) }
    LaunchedEffect(activeJournal) {
        if (owner == null) owner = activeJournal
    }
    val journal = activeJournal?.takeIf { it === owner }
    val history = journal?.history?.collectAsStateWithLifecycle()?.value
    val context = LocalContext.current
    val preferences = remember(context, activity.accountId) { PromptPreferences(context, activity.accountId) }
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateFlow.collectAsStateWithLifecycle()
    val zone = account.zone.takeIf { journal != null }
    val today = accountDate(zone)
    val period = if (today != null && zone != null) WeighInPromptPeriod(today, zone) else null
    var completed by remember(activity.id) { mutableStateOf(false) }
    var eligible by remember(activity.id) { mutableStateOf<WeighInPromptPeriod?>(null) }
    var refreshingEligibility by remember(activity.id) { mutableStateOf(false) }
    var presented by remember(activity.id) { mutableStateOf<WeighInPromptPeriod?>(null) }
    var editorDay by remember(activity.id) { mutableStateOf<LocalDate?>(null) }
    val resumed = lifecycle == Lifecycle.State.RESUMED
    val canImpress = resumed && !obscured && editorDay == null

    fun permits(value: WeighInPromptPeriod): Boolean =
        journal?.isCurrent == true && !completed && !preferences.hidden &&
            (presented == value || preferences.canPresent(value))

    fun isEligible(value: WeighInPromptPeriod): Boolean =
        eligible == value && !refreshingEligibility && value.isCurrentDay() && permits(value) &&
            journal?.confirmedEmptyDayExpiry(value.day) != null

    LaunchedEffect(journal, resumed, zone) {
        if (journal == null) editorDay = null
        else if (resumed && zone == null && !completed && !preferences.hidden) viewModel.ensureCalendar()
    }
    LaunchedEffect(journal, period, canImpress) {
        if (journal == null || period == null || !canImpress) return@LaunchedEffect
        try {
            while (permits(period) && period.isCurrentDay()) {
                val expiry = journal.confirmedEmptyDayExpiry(period.day).takeIf { eligible == period }
                if (expiry != null) {
                    delay((expiry - SystemClock.elapsedRealtime()).coerceAtLeast(1L))
                    continue
                }
                refreshingEligibility = eligible == period
                val confirmedUntil = if (readMotivation() == PrimaryMotivation.weightLoss && permits(period)) {
                    journal.confirmNoEntry(period.day)
                } else null
                if (confirmedUntil == null || !permits(period) || !period.isCurrentDay()) {
                    eligible = null
                    break
                }
                eligible = period
                refreshingEligibility = false
                delay((confirmedUntil - SystemClock.elapsedRealtime()).coerceAtLeast(1L))
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            eligible = null
            if (journal.isCurrent) Log.w("PlainstrideWeight", "operation=recap_weigh_in_eligibility type=${error.javaClass.simpleName}")
        } finally {
            refreshingEligibility = false
        }
    }

    fun recordPresentation(value: WeighInPromptPeriod): Boolean {
        if (!canImpress || !isEligible(value)) return false
        if (presented == value) return true
        if (!preferences.markVisible(value)) return false
        presented = value
        viewModel.trackPostWorkoutWeighIn(PostWorkoutWeighInAction.SHOWN)
        return true
    }

    content {
        val hasFreshEvidence = period != null && isEligible(period)
        val keepsLayoutUntilRechecked = period != null && eligible == period && period.isCurrentDay() &&
            permits(period) && history?.failure != WeighInHistory.Failure.HISTORY &&
            history?.page?.entries?.none { it.day == period.day } == true
        if (period != null && (hasFreshEvidence || keepsLayoutUntilRechecked)) {
            var inViewport by remember(period) { mutableStateOf(false) }
            DisposableEffect(period) { onDispose { inViewport = false } }
            LaunchedEffect(period, inViewport, canImpress, hasFreshEvidence) {
                if (inViewport) recordPresentation(period)
            }
            Card(
                Modifier.padding(top = 16.dp).fillMaxWidth().testTag("PostWorkoutWeighInCard")
                    .onGloballyPositioned { coordinates ->
                        val bounds = coordinates.boundsInWindow()
                        val area = coordinates.size.height.toFloat() * coordinates.size.width
                        inViewport = area > 0f && bounds.height * bounds.width >= 0.25f * area
                    },
            ) {
                Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(stringResource(R.string.post_workout_weigh_in_message), style = MaterialTheme.typography.bodyMedium)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(
                            modifier = Modifier.testTag("PostWorkoutWeighInLog"),
                            enabled = canImpress && hasFreshEvidence,
                            onClick = {
                                if (recordPresentation(period)) {
                                    editorDay = period.day
                                    viewModel.trackPostWorkoutWeighIn(PostWorkoutWeighInAction.OPENED)
                                }
                            },
                        ) { Text(stringResource(R.string.post_workout_weigh_in_log)) }
                        TextButton(
                            modifier = Modifier.testTag("PostWorkoutWeighInHide"),
                            enabled = canImpress && hasFreshEvidence,
                            onClick = {
                                if (recordPresentation(period)) {
                                    preferences.hide()
                                    completed = true
                                    viewModel.trackPostWorkoutWeighIn(PostWorkoutWeighInAction.HIDDEN)
                                }
                            },
                        ) { Text(stringResource(R.string.post_workout_weigh_in_hide)) }
                    }
                }
            }
        }
    }
    val day = editorDay
    if (journal != null && day != null) {
        WeighInEditorSheet(
            journal, null, day, preferredUnit(metric),
            track = { if (journal.isCurrent) viewModel.track(it) },
            onDone = { message ->
                eligible = null
                completed = message == R.string.weight_saved
                editorDay = null
                if (journal.isCurrent) Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
            },
            onDismiss = { editorDay = null },
        )
    }
}
