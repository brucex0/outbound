package com.plainstride.outbound.core.data

import android.content.Context
import android.util.Log

internal interface AppReviewMilestoneStorage {
    fun recordingIds(): Set<String>
    fun requested(): Boolean
    fun saveRecordingIds(ids: Set<String>): Boolean
    fun saveRequested(value: Boolean): Boolean
}

/** Installation-local, independent of account state and server/history reconciliation. */
class AppReviewRequestPolicy internal constructor(
    private val storage: AppReviewMilestoneStorage,
    private val diagnostic: (String) -> Unit = { Log.w("AppReview", it); Unit },
) {
    constructor(context: Context) : this(context.getSharedPreferences("app_review_milestone", Context.MODE_PRIVATE))

    constructor(preferences: android.content.SharedPreferences) : this(object : AppReviewMilestoneStorage {
        override fun recordingIds() = preferences.getStringSet("recording_ids", emptySet()).orEmpty().toSet()
        override fun requested() = preferences.getBoolean("requested", false)
        override fun saveRecordingIds(ids: Set<String>): Boolean {
            val previous = recordingIds()
            val saved = preferences.edit().putStringSet("recording_ids", ids).commit()
            if (!saved) preferences.edit().putStringSet("recording_ids", previous).commit()
            return saved
        }
        override fun saveRequested(value: Boolean): Boolean {
            val previous = requested()
            val saved = preferences.edit().putBoolean("requested", value).commit()
            // commit(false) changes the in-memory map too; restore it before returning.
            if (!saved) preferences.edit().putBoolean("requested", previous).commit()
            return saved
        }
    })

    /** Call only after the recording repository's durable save, on an IO dispatcher. */
    @Synchronized fun recordSuccessfulSave(id: String) {
        val ids = storage.recordingIds()
        if (ids.size >= 3 || id in ids) return
        if (!storage.saveRecordingIds(ids + id)) diagnostic("Persist recording milestone failed")
    }

    @Synchronized fun restoreEligibility() {
        if (!storage.saveRequested(false)) diagnostic("Restore request eligibility failed")
    }

    @Synchronized fun isEligible() = !storage.requested() && storage.recordingIds().size >= 3

    /** The caller must persist this immediately before invoking the native launch. */
    @Synchronized fun consumeEligibleRequest(): Boolean {
        if (!isEligible()) return false
        return storage.saveRequested(true).also { if (!it) diagnostic("Persist request consumption failed") }
    }
}
