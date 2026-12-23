package com.plainstride.outbound.feature.health.weight

import android.graphics.Bitmap
import android.util.Log
import androidx.annotation.StringRes
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.plainstride.outbound.core.data.AccountWeighIns
import com.plainstride.outbound.core.data.WeighInPhotoChange
import com.plainstride.outbound.core.data.WeighInRequestException
import com.plainstride.outbound.core.model.weight.WeighIn
import com.plainstride.outbound.core.model.weight.WeighInUnit
import com.plainstride.outbound.feature.activity.decodeActivityPhoto
import com.plainstride.outbound.feature.health.R
import java.text.NumberFormat
import java.time.LocalDate
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal class WeighInEditorState(
    private val journal: AccountWeighIns,
    entry: WeighIn?,
    private val today: LocalDate,
    appUnit: WeighInUnit,
    private val locale: Locale,
    private val scope: CoroutineScope,
    private val track: (WeightJournalAction) -> Unit,
) {
    private val createId = UUID.randomUUID()
    private var preferredUnit = journal.selectedUnit() ?: appUnit
    var entry by mutableStateOf(entry)
        private set
    var day by mutableStateOf(entry?.day ?: today)
    var unit by mutableStateOf(preferredUnit)
        private set
    var text by mutableStateOf(entry?.let { unit.number(it.grams, locale) }.orEmpty())
        private set
    private var enteredValueHasKnownUnit = entry != null
    var needsScaleUnitReview by mutableStateOf(false)
        private set
    private val grams get() = unit.parse(text, locale)
    val canSave get() = !busy && !reading && !stale && day <= today && grams != null

    var busy by mutableStateOf(false)
        private set
    var stale by mutableStateOf(false)
        private set
    var confirmation by mutableStateOf<Confirmation?>(null)
    var toast by mutableStateOf<Int?>(null)
        private set

    var photo by mutableStateOf<ScalePhoto?>(null)
        private set
    var removeStoredPhoto by mutableStateOf(false)
        private set
    var keepPhoto by mutableStateOf(false)
    var photoUploadFailed by mutableStateOf(false)
        private set
    private var stagedPhoto: UUID? = null

    var reading by mutableStateOf(false)
        private set
    var manualFallback by mutableStateOf(false)
        private set
    var suggestion by mutableStateOf<ScaleSuggestion?>(null)
        private set
    private var readJob: Job? = null
    private var storedPhotoJob: Job? = null
    var storedPhoto by mutableStateOf<StoredPhoto?>(null)
        private set

    sealed interface Confirmation {
        data object Delete : Confirmation
        data object Stale : Confirmation
        data class Duplicate(val entry: WeighIn, val withoutPhoto: Boolean) : Confirmation
    }

    sealed interface StoredPhoto {
        data object Loading : StoredPhoto
        data class Image(val bitmap: Bitmap) : StoredPhoto
        data class Failed(@get:StringRes val reason: Int) : StoredPhoto
    }

    fun editText(value: String) {
        if (value.length > 24) return
        text = value
        enteredValueHasKnownUnit = false
    }

    fun selectUnit(selected: WeighInUnit) {
        if (selected != unit && enteredValueHasKnownUnit) {
            grams?.let { text = selected.number(it, locale) }
        }
        unit = selected
        preferredUnit = selected
        needsScaleUnitReview = false
        journal.rememberUnit(selected)
        track(WeightJournalAction.UNIT_SELECTED)
    }

    fun accept(reading: ScaleSuggestion) {
        unit = reading.unit ?: preferredUnit
        text = NumberFormat.getNumberInstance(locale).apply {
            isGroupingUsed = false
            maximumFractionDigits = 3
        }.format(reading.value)
        enteredValueHasKnownUnit = reading.unit != null
        needsScaleUnitReview = reading.unit == null
        suggestion = null
        track(WeightJournalAction.SUGGESTION_ACCEPTED)
    }

    fun capture(jpeg: ByteArray) {
        readJob?.cancel()
        reading = true
        readJob = scope.launch {
            val prepared = try {
                prepareScalePhoto(jpeg)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                log("photo_prepare", error)
                showToast(R.string.weight_photo_prepare_failed)
                null
            }
            if (prepared == null) {
                reading = false
                return@launch
            }
            photo = prepared
            keepPhoto = false
            stagedPhoto = null
            photoUploadFailed = false
            manualFallback = false
            suggestion = null
            track(WeightJournalAction.READ_STARTED)
            suggestion = try {
                recognizeScale(prepared)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                log("scale_read", error)
                null
            }
            reading = false
            manualFallback = suggestion == null
            if (manualFallback) Log.i("PlainstrideWeight", "scale_read no_unambiguous_reading")
            track(if (manualFallback) WeightJournalAction.MANUAL_FALLBACK else WeightJournalAction.READ)
        }
    }

    fun discardCapturedPhoto() {
        readJob?.cancel()
        photo = null
        keepPhoto = false
        stagedPhoto = null
        photoUploadFailed = false
        reading = false
        manualFallback = false
        suggestion = null
    }

    fun removeSavedPhoto() {
        if (entry?.hasPhoto == true) removeStoredPhoto = true
    }

    fun viewStoredPhoto() {
        val current = entry ?: return
        if (storedPhoto == StoredPhoto.Loading) return
        storedPhoto = StoredPhoto.Loading
        storedPhotoJob = scope.launch {
            try {
                val bytes = journal.photo(current.id)
                val image = withContext(Dispatchers.IO) { decodeActivityPhoto(bytes, maxPixelSize = 2_048) }
                if (storedPhoto != StoredPhoto.Loading) return@launch
                storedPhoto = if (image == null) StoredPhoto.Failed(R.string.weight_stored_photo_load_failed)
                    else StoredPhoto.Image(image)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                log("stored_photo", error)
                if (storedPhoto == StoredPhoto.Loading) {
                    val code = (error as? WeighInRequestException)?.failure?.httpStatus
                    storedPhoto = StoredPhoto.Failed(
                        if (code == 404) R.string.weight_stored_photo_missing else R.string.weight_stored_photo_load_failed,
                    )
                }
            }
        }
    }

    fun closeStoredPhoto() {
        storedPhotoJob?.cancel()
        storedPhoto = null
    }

    fun confirmDuplicate(duplicate: Confirmation.Duplicate, onDone: (Int) -> Unit) {
        if (busy) return
        if (duplicate.entry.id == createId && duplicate.entry.hasPhoto && (!keepPhoto || duplicate.withoutPhoto)) {
            removeStoredPhoto = true
        }
        entry = duplicate.entry
        confirmation = null
        save(duplicate.withoutPhoto, onDone)
    }

    fun save(withoutPhoto: Boolean = false, onDone: (Int) -> Unit) {
        val weight = grams ?: return
        if (!canSave) return
        val current = entry
        val selectedDay = day
        busy = true
        scope.launch {
            try {
                val photoChange = resolvePhoto(withoutPhoto) ?: return@launch
                journal.save(createId, current, selectedDay, weight, photoChange)
                track(WeightJournalAction.SAVED)
                onDone(R.string.weight_saved)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: WeighInRequestException) {
                when (error.failure.wireCode) {
                    "day_conflict" -> {
                        track(WeightJournalAction.DUPLICATE_DAY)
                        if (current == null) offerDuplicate(selectedDay, withoutPhoto)
                        else showToast(R.string.weight_day_unavailable)
                    }
                    "weigh_in_create_conflict" -> {
                        track(WeightJournalAction.CREATE_CONFLICT)
                        offerDuplicate(selectedDay, withoutPhoto, savedCreate = true)
                    }
                    "measurement_photo_not_found" -> markPhotoFailure(error)
                    else -> mutationFailed(error, deleting = false)
                }
            } catch (error: Exception) {
                mutationFailed(error, deleting = false)
            } finally {
                busy = false
            }
        }
    }

    private suspend fun resolvePhoto(withoutPhoto: Boolean): WeighInPhotoChange? {
        val captured = photo
        if (!withoutPhoto && keepPhoto && captured != null) {
            return try {
                val upload = stagedPhoto ?: journal.upload(captured.clientId, captured.jpeg).also { stagedPhoto = it }
                photoUploadFailed = false
                WeighInPhotoChange.Attach(upload)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                markPhotoFailure(error)
                null
            }
        }
        return if (removeStoredPhoto) WeighInPhotoChange.Remove else WeighInPhotoChange.Unchanged
    }

    private suspend fun offerDuplicate(day: LocalDate, withoutPhoto: Boolean, savedCreate: Boolean = false) {
        try {
            val duplicate = if (savedCreate) journal.entry(createId) else journal.entry(day)
            if (duplicate != null) confirmation = Confirmation.Duplicate(duplicate, withoutPhoto)
            else showToast(R.string.weight_day_changed)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            log("find_duplicate", error)
            showToast(R.string.weight_day_lookup_failed)
        }
    }

    fun delete(onDone: (Int) -> Unit) {
        val current = entry ?: return
        if (busy || stale) return
        confirmation = null
        busy = true
        scope.launch {
            try {
                journal.delete(current)
                track(WeightJournalAction.DELETED)
                onDone(R.string.weight_deleted)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                mutationFailed(error, deleting = true)
            } finally {
                busy = false
            }
        }
    }

    fun reload() {
        val previous = entry ?: return
        if (busy) return
        confirmation = null
        busy = true
        scope.launch {
            try {
                val latest = journal.entry(previous.id)
                if (day == previous.day) day = latest.day
                if (enteredValueHasKnownUnit && grams == previous.grams) text = unit.number(latest.grams, locale)
                entry = latest
                stale = false
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                log("reload", error)
                val missing = (error as? WeighInRequestException)?.failure?.httpStatus == 404
                showToast(if (missing) R.string.weight_load_latest_unavailable else R.string.weight_load_latest_failed)
                if (missing) journal.requestHistory(force = true)
            } finally {
                busy = false
            }
        }
    }

    private fun markPhotoFailure(error: Exception) {
        log("photo_save", error)
        stagedPhoto = null
        photoUploadFailed = true
        track(WeightJournalAction.PHOTO_UPLOAD_FAILED)
    }

    private fun mutationFailed(error: Exception, deleting: Boolean) {
        log(if (deleting) "delete" else "save", error)
        val status = (error as? WeighInRequestException)?.failure?.httpStatus
        if (entry != null && (status == 404 || status == 412)) {
            stale = true
            confirmation = Confirmation.Stale
            track(WeightJournalAction.REVISION_CONFLICT)
        } else {
            track(if (deleting) WeightJournalAction.DELETE_FAILED else WeightJournalAction.SAVE_FAILED)
            showToast(if (deleting) R.string.weight_delete_failed else R.string.weight_save_failed)
        }
    }

    private fun log(operation: String, error: Exception) {
        val failure = (error as? WeighInRequestException)?.failure
        Log.w("PlainstrideWeight", "$operation type=${error.javaClass.simpleName} status=${failure?.httpStatus}")
    }

    fun showToast(@StringRes message: Int) { toast = message }
    fun clearToast() { toast = null }
}
