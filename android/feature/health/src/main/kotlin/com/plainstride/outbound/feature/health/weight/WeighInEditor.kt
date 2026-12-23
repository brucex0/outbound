package com.plainstride.outbound.feature.health.weight

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.StringRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.plainstride.outbound.core.data.AccountWeighIns
import com.plainstride.outbound.core.model.weight.WeighIn
import com.plainstride.outbound.core.model.weight.WeighInUnit
import com.plainstride.outbound.feature.health.R
import java.text.NumberFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun WeighInEditorSheet(
    journal: AccountWeighIns,
    entry: WeighIn?,
    today: LocalDate,
    preferredUnit: WeighInUnit,
    track: (WeightJournalAction) -> Unit,
    onDone: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val locale = LocalConfiguration.current.locales[0]
    val scope = rememberCoroutineScope()
    val state = remember(journal, entry) { WeighInEditorState(journal, entry, today, preferredUnit, locale, scope, track) }
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val unitSelectorLabel = stringResource(R.string.weight_unit)
    val unitSelectorValue = stringResource(
        if (state.requiresUnit) R.string.weight_unit_choose else state.unit.labelResource,
    )
    var showCamera by remember { mutableStateOf(false) }
    var showCameraPermission by remember { mutableStateOf(false) }
    var showDate by remember { mutableStateOf(false) }
    var showUnitMenu by remember { mutableStateOf(false) }

    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) showCamera = true
        else showCameraPermission = true
    }

    LaunchedEffect(state) {
        track(if (entry == null) WeightJournalAction.ADD_OPENED else WeightJournalAction.EDIT_OPENED)
    }
    LaunchedEffect(state.toast) {
        state.toast?.let {
            Toast.makeText(context, it, Toast.LENGTH_SHORT).show()
            state.clearToast()
        }
    }

    ModalBottomSheet(
        onDismissRequest = { if (!state.busy) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        sheetGesturesEnabled = !state.busy,
    ) {
        Column(
            Modifier.fillMaxWidth().imePadding().padding(horizontal = 20.dp).verticalScroll(rememberScrollState())
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                stringResource(if (state.entry == null) R.string.weight_add else R.string.weight_edit),
                style = MaterialTheme.typography.headlineSmall,
                modifier = Modifier.semantics { heading() },
            )
            TextField(
                value = state.text,
                onValueChange = state::editText,
                modifier = Modifier.fillMaxWidth().testTag("weighInValue"),
                label = { Text(stringResource(R.string.weight_title)) },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
                enabled = !state.busy,
                singleLine = true,
                isError = state.text.isNotBlank() && !state.requiresUnit && state.unit.parse(state.text, locale) == null,
                shape = RoundedCornerShape(16.dp),
                colors = TextFieldDefaults.colors(
                    focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                    unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                    disabledContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                    errorContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                    focusedIndicatorColor = Color.Transparent,
                    unfocusedIndicatorColor = Color.Transparent,
                    disabledIndicatorColor = Color.Transparent,
                    errorIndicatorColor = Color.Transparent,
                ),
                trailingIcon = {
                    Box {
                        Row(
                            Modifier.heightIn(min = 48.dp)
                                .clickable(enabled = !state.busy) { showUnitMenu = true }
                                .semantics(mergeDescendants = true) {
                                    role = Role.Button
                                    contentDescription = unitSelectorLabel
                                    stateDescription = unitSelectorValue
                                }
                                .padding(horizontal = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(stringResource(if (state.requiresUnit) R.string.weight_unit_choose else state.unit.labelResource))
                            Icon(Icons.Filled.ExpandMore, contentDescription = null)
                        }
                        DropdownMenu(expanded = showUnitMenu, onDismissRequest = { showUnitMenu = false }) {
                            WeighInUnit.entries.forEach { unit ->
                                DropdownMenuItem(
                                    text = { Text(stringResource(unit.labelResource)) },
                                    modifier = Modifier.semantics {
                                        selected = !state.requiresUnit && state.unit == unit
                                    },
                                    onClick = { state.selectUnit(unit); showUnitMenu = false },
                                    trailingIcon = if (!state.requiresUnit && state.unit == unit) {
                                        { Icon(Icons.Filled.Check, contentDescription = null) }
                                    } else null,
                                )
                            }
                        }
                    }
                },
            )
            if (state.requiresUnit) {
                Text(
                    stringResource(R.string.weight_unit_from_scale),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(stringResource(R.string.weight_date), style = MaterialTheme.typography.labelLarge)
                TextButton(enabled = !state.busy, onClick = { focus.clearFocus(); showDate = true }) {
                    Text(state.day.display(locale))
                }
            }
            PhotoActions(state, locale) {
                focus.clearFocus()
                track(WeightJournalAction.CAMERA_OPENED)
                if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                    showCamera = true
                } else {
                    permission.launch(Manifest.permission.CAMERA)
                }
            }
            if (state.stale) {
                TextButton(enabled = !state.busy, onClick = state::reload) {
                    Text(stringResource(R.string.weight_load_latest))
                }
            }
            if (state.entry != null) {
                TextButton(enabled = !state.busy && !state.stale, onClick = { state.confirmation = WeighInEditorState.Confirmation.Delete }) {
                    Text(stringResource(R.string.weight_delete), color = MaterialTheme.colorScheme.error)
                }
            }
            if (state.photoUploadFailed && state.keepPhoto) {
                TextButton(enabled = state.canSave, onClick = { focus.clearFocus(); state.save(withoutPhoto = true, onDone = onDone) }) {
                    Text(stringResource(if (state.entry?.hasPhoto == true) R.string.weight_photo_skip_replacement else R.string.weight_photo_skip))
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
                TextButton(enabled = !state.busy, onClick = onDismiss) { Text(stringResource(R.string.weight_action_cancel)) }
                if (state.busy) {
                    CircularProgressIndicator(modifier = Modifier.padding(horizontal = 12.dp))
                } else {
                    TextButton(
                        enabled = state.canSave,
                        onClick = { focus.clearFocus(); state.save(onDone = onDone) },
                        modifier = Modifier.testTag("weighInSave"),
                    ) { Text(stringResource(R.string.weight_action_save)) }
                }
            }
        }
    }

    state.confirmation?.let { confirmation ->
        val title: Int
        val message: String
        val action: Int
        when (confirmation) {
            WeighInEditorState.Confirmation.Delete -> {
                title = R.string.weight_delete_title
                message = stringResource(R.string.weight_delete_message)
                action = R.string.weight_delete
            }
            WeighInEditorState.Confirmation.Stale -> {
                title = R.string.weight_stale_title
                message = stringResource(R.string.weight_stale_message)
                action = R.string.weight_load_latest
            }
            is WeighInEditorState.Confirmation.Duplicate -> {
                title = R.string.weight_duplicate_title
                message = stringResource(R.string.weight_duplicate_message, confirmation.entry.day.display(locale))
                action = R.string.weight_duplicate_update
            }
        }
        AlertDialog(
            onDismissRequest = { state.confirmation = null },
            title = { Text(stringResource(title)) },
            text = { Text(message) },
            confirmButton = {
                TextButton(onClick = {
                    focus.clearFocus()
                    when (confirmation) {
                        WeighInEditorState.Confirmation.Delete -> state.delete(onDone)
                        WeighInEditorState.Confirmation.Stale -> state.reload()
                        is WeighInEditorState.Confirmation.Duplicate -> state.confirmDuplicate(confirmation, onDone)
                    }
                }) {
                    Text(
                        stringResource(action),
                        color = if (confirmation == WeighInEditorState.Confirmation.Delete) MaterialTheme.colorScheme.error
                            else MaterialTheme.colorScheme.primary,
                    )
                }
            },
            dismissButton = {
                TextButton(onClick = { state.confirmation = null }) { Text(stringResource(R.string.weight_action_cancel)) }
            },
        )
    }

    if (showDate) WeightDatePicker(state.day, today, onSelect = { state.day = it; showDate = false }, onDismiss = { showDate = false })
    if (showCamera) ScaleCamera(
        onClose = { showCamera = false },
        onFailure = { showCamera = false; state.showToast(R.string.weight_photo_capture_failed) },
        onCapture = { showCamera = false; state.capture(it) },
    )
    if (showCameraPermission) AlertDialog(
        onDismissRequest = { showCameraPermission = false },
        title = { Text(stringResource(R.string.weight_photo_take)) },
        text = { Text(stringResource(R.string.weight_photo_permission)) },
        confirmButton = {
            TextButton(onClick = {
                showCameraPermission = false
                try {
                    context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
                } catch (error: android.content.ActivityNotFoundException) {
                    android.util.Log.w("PlainstrideWeight", "camera_settings type=${error.javaClass.simpleName}")
                    state.showToast(R.string.weight_photo_permission)
                }
            }) { Text(stringResource(R.string.weight_action_open_settings)) }
        },
        dismissButton = {
            TextButton(onClick = { showCameraPermission = false }) { Text(stringResource(R.string.weight_action_cancel)) }
        },
    )
    state.storedPhoto?.let { photo ->
        AlertDialog(
            onDismissRequest = state::closeStoredPhoto,
            title = { Text(stringResource(R.string.weight_photo_title)) },
            text = {
                when (photo) {
                    WeighInEditorState.StoredPhoto.Loading -> Text(stringResource(R.string.weight_stored_photo_loading))
                    is WeighInEditorState.StoredPhoto.Image -> Image(
                        photo.bitmap.asImageBitmap(), stringResource(R.string.weight_photo_title),
                        Modifier.fillMaxWidth().heightIn(max = 360.dp), contentScale = ContentScale.Fit,
                    )
                    is WeighInEditorState.StoredPhoto.Failed -> Text(stringResource(photo.reason))
                }
            },
            confirmButton = {
                TextButton(onClick = state::closeStoredPhoto) { Text(stringResource(R.string.weight_action_done)) }
            },
            dismissButton = if (photo is WeighInEditorState.StoredPhoto.Failed && photo.reason != R.string.weight_stored_photo_missing) {
                { TextButton(onClick = state::viewStoredPhoto) { Text(stringResource(R.string.weight_action_retry)) } }
            } else null,
        )
    }
}

@Composable
private fun PhotoActions(state: WeighInEditorState, locale: Locale, onCamera: () -> Unit) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val captured = state.photo
            val hasStoredPhoto = state.entry?.hasPhoto == true && !state.removeStoredPhoto
            if (captured != null) {
                Image(captured.image.asImageBitmap(), stringResource(R.string.weight_photo_title),
                    Modifier.fillMaxWidth().heightIn(max = 220.dp), contentScale = ContentScale.Fit)
                val keepLabel = stringResource(R.string.weight_photo_keep)
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(keepLabel, modifier = Modifier.weight(1f))
                    Switch(checked = state.keepPhoto, onCheckedChange = { state.keepPhoto = it }, enabled = !state.busy,
                        modifier = Modifier.semantics { contentDescription = keepLabel })
                }
                TextButton(enabled = !state.busy, onClick = state::discardCapturedPhoto) {
                    Text(stringResource(R.string.weight_photo_discard_capture), color = MaterialTheme.colorScheme.error)
                }
            }
            if (hasStoredPhoto) {
                TextButton(enabled = !state.busy, onClick = state::viewStoredPhoto) {
                    Text(stringResource(R.string.weight_photo_view))
                }
            }
            TextButton(enabled = !state.busy && !state.reading, onClick = onCamera) {
                Icon(Icons.Filled.PhotoCamera, contentDescription = null, modifier = Modifier.padding(end = 8.dp))
                Text(stringResource(if (captured != null || hasStoredPhoto) R.string.weight_photo_replace else R.string.weight_photo_take))
            }
            if (hasStoredPhoto) {
                TextButton(enabled = !state.busy, onClick = state::removeSavedPhoto) {
                    Text(stringResource(R.string.weight_stored_photo_remove), color = MaterialTheme.colorScheme.error)
                }
            }
            if (state.reading) Text(stringResource(R.string.weight_photo_reading))
            if (state.manualFallback) Text(stringResource(R.string.weight_photo_manual), style = MaterialTheme.typography.bodySmall)
            state.suggestion?.let { reading ->
                val display = reading.unit?.let { unit ->
                    weightValue(unit, requireNotNull(unit.grams(reading.value)), locale)
                } ?: NumberFormat.getNumberInstance(locale).apply {
                    isGroupingUsed = false
                    maximumFractionDigits = 3
                }.format(reading.value)
                Text(stringResource(R.string.weight_photo_review_reading))
                TextButton(onClick = { state.accept(reading) }, enabled = !state.busy) {
                    Text(stringResource(R.string.weight_photo_reading_use, display))
                }
            }
            if (state.photoUploadFailed && state.keepPhoto) Text(stringResource(R.string.weight_photo_upload_failed))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WeightDatePicker(day: LocalDate, today: LocalDate, onSelect: (LocalDate) -> Unit, onDismiss: () -> Unit) {
    val maxDate = today.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    val state = rememberDatePickerState(
        initialSelectedDateMillis = day.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli(),
        yearRange = minOf(day.year, 1900)..today.year,
        selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis <= maxDate
            override fun isSelectableYear(year: Int) = year <= today.year
        },
    )
    DatePickerDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton(enabled = state.selectedDateMillis != null, onClick = {
                state.selectedDateMillis?.let { onSelect(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) }
            }) { Text(stringResource(R.string.weight_action_done)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.weight_action_cancel)) } },
    ) { DatePicker(state) }
}

private val WeighInUnit.labelResource: Int
    @StringRes get() = if (this == WeighInUnit.KILOGRAMS) R.string.weight_unit_kg else R.string.weight_unit_lb

@Composable
internal fun weightValue(unit: WeighInUnit, grams: Int, locale: Locale): String {
    val value = unit.value(grams.toDouble())
    val formatted = NumberFormat.getNumberInstance(locale).apply {
        isGroupingUsed = false
        maximumFractionDigits = if (value < .005) 3 else 2
    }.format(value)
    return stringResource(R.string.weight_value_with_unit, formatted, stringResource(unit.labelResource))
}

internal fun LocalDate.display(locale: Locale): String =
    format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale))
