package com.plainstride.outbound.feature.health.weight

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.widget.Toast
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.plainstride.outbound.core.data.WeighInHistory
import com.plainstride.outbound.core.designsystem.PlainstrideIcons
import com.plainstride.outbound.core.model.weight.WeighIn
import com.plainstride.outbound.core.model.weight.WeighInUnit
import com.plainstride.outbound.core.model.weight.weeklyWeighInAverages
import com.plainstride.outbound.feature.health.R
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

@Composable
fun WeightHistoryLink(onOpen: () -> Unit) {
    Card(onClick = onOpen, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag("progressWeight")) {
        Row(
            Modifier.fillMaxWidth().padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(PlainstrideIcons.BathroomScale, contentDescription = null)
            Text(stringResource(R.string.weight_title), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TodayWeighInSheet(viewModel: WeightJournalViewModel, metric: Boolean, onDismiss: () -> Unit) {
    val account by viewModel.account.collectAsStateWithLifecycle()
    val journal = account.journal ?: return
    val context = LocalContext.current
    val today = accountDate(account.zone)
    LaunchedEffect(journal) {
        viewModel.track(WeightJournalAction.TODAY_OPENED)
        viewModel.ensureCalendar()
    }
    if (today != null) {
        key(journal) {
            WeighInEditorSheet(
                journal, null, today, preferredUnit(metric), viewModel::track,
                onDone = { message -> Toast.makeText(context, message, Toast.LENGTH_SHORT).show(); onDismiss() },
                onDismiss = onDismiss,
            )
        }
    } else {
        ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.weight_add), style = MaterialTheme.typography.headlineSmall)
                if (account.loadingCalendar) CircularProgressIndicator()
                else {
                    Text(stringResource(R.string.weight_calendar_failed))
                    TextButton(onClick = viewModel::ensureCalendar) { Text(stringResource(R.string.weight_action_retry)) }
                }
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.weight_action_cancel)) }
            }
        }
    }
}

private data class EditorRequest(val entry: WeighIn?, val today: LocalDate)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WeightHistoryScreen(viewModel: WeightJournalViewModel, metric: Boolean, onBack: () -> Unit) {
    val account by viewModel.account.collectAsStateWithLifecycle()
    val journal = account.journal
    val locale = LocalConfiguration.current.locales[0]
    val context = LocalContext.current
    val today = accountDate(account.zone)
    val unit = preferredUnit(metric)
    var range by rememberSaveable { mutableIntStateOf(30) }
    var editor by remember(journal) { mutableStateOf<EditorRequest?>(null) }
    val history = if (journal != null) journal.history.collectAsStateWithLifecycle().value else WeighInHistory()
    val page = history.page

    LaunchedEffect(journal) {
        if (journal != null) {
            viewModel.track(WeightJournalAction.HISTORY_OPENED)
            journal.requestHistory()
            viewModel.ensureCalendar()
        }
    }

    fun open(entry: WeighIn?) {
        today?.let { editor = EditorRequest(entry, it) }
    }
    fun refresh() {
        journal?.requestHistory(force = true)
        viewModel.ensureCalendar()
    }

    Column(Modifier.fillMaxSize()) {
        TopAppBar(
            title = { Text(stringResource(R.string.weight_title), Modifier.semantics { heading() }) },
            navigationIcon = {
                IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.weight_action_back)) }
            },
            actions = {
                if (journal != null && page?.entries?.isEmpty() != true) {
                    IconButton(onClick = { open(null) }, enabled = today != null, modifier = Modifier.testTag("weighInAdd")) {
                        Icon(Icons.Filled.Add, stringResource(R.string.weight_add))
                    }
                }
            },
        )
        PullToRefreshBox(
            isRefreshing = history.loading && page != null && history.failure == null,
            onRefresh = ::refresh,
            modifier = Modifier.fillMaxSize(),
        ) {
            LazyColumn(
                Modifier.fillMaxSize().padding(horizontal = 16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (journal == null) {
                    item { Text(stringResource(R.string.weight_signed_out)) }
                } else {
                    if (history.failure == WeighInHistory.Failure.HISTORY) {
                        item { HistoryRetry(
                            if (page?.entries?.isNotEmpty() == true) R.string.weight_refresh_failed else R.string.weight_load_failed,
                            ::refresh,
                        ) }
                    } else if (today == null && page != null && !account.loadingCalendar) {
                        item { HistoryRetry(R.string.weight_calendar_failed, viewModel::ensureCalendar) }
                    }
                    if (page == null && history.failure == null) {
                        item { Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            CircularProgressIndicator()
                            Text(stringResource(R.string.weight_load))
                        } }
                    }
                    if (page?.entries?.isEmpty() == true && history.failure == null) {
                        item { Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(stringResource(R.string.weight_empty))
                            if (today != null) Button(onClick = { open(null) }) { Text(stringResource(R.string.weight_add)) }
                        } }
                    }
                    page?.entries?.firstOrNull()?.let { latest ->
                        item {
                            WeightSummary(latest, page.entries, today, range, unit, locale) {
                                range = it
                                viewModel.track(if (it == 30) WeightJournalAction.RANGE_30 else WeightJournalAction.RANGE_90)
                            }
                        }
                        item {
                            Text(stringResource(R.string.weight_history), style = MaterialTheme.typography.titleLarge,
                                modifier = Modifier.semantics { heading() })
                        }
                        items(page.entries, key = { it.id }) {
                            WeighInRow(it, unit, locale, enabled = today != null, onClick = { open(it) })
                        }
                    }
                    if (history.failure == WeighInHistory.Failure.OLDER) {
                        item { HistoryRetry(R.string.weight_older_failed) { journal.requestHistory(older = true) } }
                    } else if (page?.nextBefore != null) {
                        item {
                            TextButton(onClick = { journal.requestHistory(older = true) }, enabled = !history.loading) {
                                Text(stringResource(R.string.weight_older))
                            }
                        }
                    }
                }
            }
        }
    }
    editor?.let { request ->
        if (journal != null) key(request) {
            WeighInEditorSheet(
                journal, request.entry, request.today, unit, viewModel::track,
                onDone = { message -> Toast.makeText(context, message, Toast.LENGTH_SHORT).show(); editor = null },
                onDismiss = { editor = null },
            )
        }
    }
}

@Composable
private fun HistoryRetry(reason: Int, onRetry: () -> Unit) {
    Column {
        Text(stringResource(reason), color = MaterialTheme.colorScheme.onSurfaceVariant)
        TextButton(onClick = onRetry) { Text(stringResource(R.string.weight_action_retry)) }
    }
}

@Composable
private fun WeighInRow(entry: WeighIn, unit: WeighInUnit, locale: Locale, enabled: Boolean, onClick: () -> Unit) {
    Card(onClick = onClick, enabled = enabled, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val date = entry.day.display(locale)
            val value = weightValue(unit, entry.grams, locale)
            if (LocalDensity.current.fontScale >= 1.45f) {
                Column(Modifier.weight(1f)) { Text(date); Text(value) }
            } else {
                Text(date, Modifier.weight(1f))
                Text(value)
            }
            if (entry.hasPhoto) Icon(Icons.Outlined.Photo, stringResource(R.string.weight_photo_attached))
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null)
        }
    }
}

@Composable
private fun WeightSummary(
    latest: WeighIn,
    entries: List<WeighIn>,
    today: LocalDate?,
    range: Int,
    unit: WeighInUnit,
    locale: Locale,
    onRange: (Int) -> Unit,
) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.weight_latest), style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(weightValue(unit, latest.grams, locale), style = MaterialTheme.typography.headlineMedium)
            Text(latest.day.display(locale), style = MaterialTheme.typography.bodySmall)
            if (today != null) {
                val rangeLabel = stringResource(R.string.weight_range)
                Row(Modifier.semantics { contentDescription = rangeLabel }, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected = range == 30, onClick = { if (range != 30) onRange(30) },
                        label = { Text(stringResource(R.string.weight_range_30)) })
                    FilterChip(selected = range == 90, onClick = { if (range != 90) onRange(90) },
                        label = { Text(stringResource(R.string.weight_range_90)) })
                }
                val start = today.minusDays(range.toLong() - 1)
                val visible = entries.filter { it.day in start..today }
                if (visible.isEmpty()) Text(stringResource(R.string.weight_range_empty))
                else WeightChart(visible, start, today, unit, locale)
            }
        }
    }
}

@Composable
private fun WeightChart(entries: List<WeighIn>, start: LocalDate, end: LocalDate, unit: WeighInUnit, locale: Locale) {
    val averages = weeklyWeighInAverages(entries).filter { it.monday in start..end }
    val accent = MaterialTheme.colorScheme.primary
    val ink = MaterialTheme.colorScheme.onSurface
    val grid = MaterialTheme.colorScheme.outlineVariant
    val minimum = entries.minOf { unit.value(it.grams.toDouble()) }
    val maximum = entries.maxOf { unit.value(it.grams.toDouble()) }
    val margin = ((maximum - minimum) * .15).coerceAtLeast(.25)
    val low = (minimum - margin).coerceAtLeast(0.0)
    val high = maximum + margin
    val dayCount = (end.toEpochDay() - start.toEpochDay()).toDouble()
    val chartLabel = buildList {
        entries.forEach { entry ->
            add(stringResource(
                R.string.weight_chart_reading_value_accessibility,
                entry.day.display(locale),
                weightValue(unit, entry.grams, locale),
            ))
        }
        averages.forEach { average ->
            add(stringResource(R.string.weight_chart_average_week_accessibility, average.monday.display(locale)))
            add(weightValue(unit, average.grams.roundToInt(), locale))
        }
    }.joinToString(". ")
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.height(154.dp), verticalArrangement = Arrangement.SpaceBetween) {
            val ticks = listOf(high, (high + low) / 2, low)
            for (tick in ticks) {
                Text(java.text.NumberFormat.getNumberInstance(locale).apply { maximumFractionDigits = 2 }.format(tick),
                    style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        Column(Modifier.weight(1f)) {
            Canvas(Modifier.fillMaxWidth().height(154.dp).semantics { contentDescription = chartLabel }) {
                val inset = 6.dp.toPx()
                fun point(day: LocalDate, grams: Double): Offset {
                    val x = ((day.toEpochDay() - start.toEpochDay()) / dayCount).toFloat()
                    val y = ((high - unit.value(grams)) / (high - low)).toFloat()
                    return Offset(inset + x * (size.width - 2 * inset), inset + y * (size.height - 2 * inset))
                }
                for (step in 0..2) {
                    val y = inset + step * (size.height - 2 * inset) / 2
                    drawLine(grid, Offset(0f, y), Offset(size.width, y))
                }
                entries.forEach { drawCircle(accent, 3.5.dp.toPx(), point(it.day, it.grams.toDouble())) }
                averages.forEach {
                    val center = point(it.monday, it.grams)
                    val radius = 5.dp.toPx()
                    drawPath(Path().apply {
                        moveTo(center.x, center.y - radius)
                        lineTo(center.x + radius, center.y)
                        lineTo(center.x, center.y + radius)
                        lineTo(center.x - radius, center.y)
                        close()
                    }, ink)
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(start.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.SHORT).withLocale(locale)), style = MaterialTheme.typography.labelSmall)
                Text(end.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.SHORT).withLocale(locale)), style = MaterialTheme.typography.labelSmall)
            }
        }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        ChartLegendItem(
            markerColor = accent,
            diamond = false,
            label = stringResource(R.string.weight_chart_reading),
        )
        if (averages.isNotEmpty()) ChartLegendItem(
            markerColor = ink,
            diamond = true,
            label = stringResource(R.string.weight_chart_average),
        )
    }
}

@Composable
private fun ChartLegendItem(markerColor: androidx.compose.ui.graphics.Color, diamond: Boolean, label: String) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier.semantics(mergeDescendants = true) {},
    ) {
        Canvas(Modifier.size(12.dp)) {
            if (diamond) {
                val half = size.minDimension / 2
                drawPath(Path().apply {
                    moveTo(half, 0f)
                    lineTo(size.width, half)
                    lineTo(half, size.height)
                    lineTo(0f, half)
                    close()
                }, markerColor)
            } else {
                drawCircle(markerColor, size.minDimension / 2)
            }
        }
        Text(label, color = markerColor, style = MaterialTheme.typography.labelMedium)
    }
}

@Composable
internal fun accountDate(zone: ZoneId?): LocalDate? {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current
    var clockChange by remember { mutableIntStateOf(0) }
    DisposableEffect(context, zone) {
        if (zone == null) return@DisposableEffect onDispose {}
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                clockChange++
            }
        }
        val filter = IntentFilter(Intent.ACTION_TIME_CHANGED).apply {
            addAction(Intent.ACTION_DATE_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
        }
        ContextCompat.registerReceiver(context, receiver, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        onDispose { context.unregisterReceiver(receiver) }
    }
    return produceState(zone?.let(LocalDate::now), zone, lifecycle, clockChange) {
        value = zone?.let(LocalDate::now)
        if (zone != null) lifecycle.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                val now = Instant.now()
                val today = now.atZone(zone).toLocalDate()
                value = today
                delay(Duration.between(now, today.plusDays(1).atStartOfDay(zone).toInstant()).toMillis().coerceAtLeast(1))
            }
        }
    }.value
}

internal fun preferredUnit(metric: Boolean) = if (metric) WeighInUnit.KILOGRAMS else WeighInUnit.POUNDS
