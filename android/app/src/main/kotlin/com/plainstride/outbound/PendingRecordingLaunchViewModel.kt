package com.plainstride.outbound

import android.content.Context
import android.util.AtomicFile
import android.util.Log
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import com.plainstride.outbound.core.model.ActivitySuggestion
import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.feature.recording.RecordingLaunchConfiguration
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import java.io.File
import java.util.UUID
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

@Serializable
internal data class PendingRecordingLaunch(
    val accountId: String,
    val launch: RecordingLaunchConfiguration,
    // IDs alone cannot detect a personalized prescription changing in place.
    val expectedSuggestion: ActivitySuggestion? = null,
    val tracksWorkoutStart: Boolean = false,
)

/** Only a bounded UUID enters saved state; route geometry and prescriptions stay on disk. */
@HiltViewModel
internal class PendingRecordingLaunchViewModel @Inject constructor(
    @ApplicationContext context: Context,
    private val savedState: SavedStateHandle,
) : ViewModel() {
    private val directory = File(context.noBackupFilesDir, "pending-recording")
    private val mutex = Mutex()
    private var loadedAccount: String? = null
    var pending: PendingRecordingLaunch? = null
        private set

    suspend fun load(accountId: String): PendingRecordingLaunch? = mutex.withLock {
        if (loadedAccount == accountId) return@withLock pending
        if (loadedAccount != null) { deleteFile(); pending = null; loadedAccount = null }
        val id = savedState.get<String>(KEY)?.takeIf { it.matches(ID_PATTERN) }
        pending = withContext(Dispatchers.IO) {
            if (id == null) return@withContext null
            val file = AtomicFile(File(directory, id))
            try {
                PlainstrideJson.decodeFromString<PendingRecordingLaunch>(file.openRead().bufferedReader().use { it.readText() })
                    .takeIf { it.accountId == accountId }
            } catch (error: CancellationException) { throw error
            } catch (error: Exception) {
                Log.w("PlainstrideNavigation", "restore_pending_recording failed type=${error.javaClass.simpleName}")
                null
            }
        }
        if (pending == null) deleteFile()
        loadedAccount = accountId
        pending
    }

    suspend fun prepare(value: PendingRecordingLaunch, isCurrent: () -> Boolean = { true }): Boolean = mutex.withLock {
        if (!isCurrent()) return@withLock false
        if (loadedAccount != value.accountId) { deleteFile(); loadedAccount = value.accountId }
        write(value, isCurrent, replaceIdentity = true)
    }

    suspend fun update(launch: RecordingLaunchConfiguration) = mutex.withLock {
        val value = pending ?: return@withLock
        if (value.launch != launch) write(value.copy(launch = launch))
    }

    fun takeWorkoutStartSource(): String? {
        val value = pending?.takeIf { it.tracksWorkoutStart } ?: return null
        pending = value.copy(tracksWorkoutStart = false)
        return value.launch.entrySource
    }

    suspend fun clearPending() = mutex.withLock { pending = null; deleteFile() }

    private suspend fun write(value: PendingRecordingLaunch, isCurrent: () -> Boolean = { true }, replaceIdentity: Boolean = false): Boolean {
        val previousId = savedState.get<String>(KEY)?.takeIf { it.matches(ID_PATTERN) }
        val id = if (replaceIdentity) UUID.randomUUID().toString() else previousId ?: UUID.randomUUID().toString()
        val success = withContext(Dispatchers.IO) {
            val file = AtomicFile(File(directory, id))
            var stream: java.io.FileOutputStream? = null
            try {
                check(directory.isDirectory || directory.mkdirs())
                stream = file.startWrite()
                stream.write(PlainstrideJson.encodeToString(value).toByteArray(Charsets.UTF_8))
                file.finishWrite(stream)
                true
            } catch (error: CancellationException) { throw error
            } catch (error: Exception) {
                stream?.let(file::failWrite)
                Log.w("PlainstrideNavigation", "persist_pending_recording failed type=${error.javaClass.simpleName}")
                false
            }
        }
        if (success && isCurrent()) {
            savedState[KEY] = id
            pending = value
            if (previousId != null && previousId != id) withContext(Dispatchers.IO) { AtomicFile(File(directory, previousId)).delete() }
            return true
        }
        if (id != previousId) withContext(Dispatchers.IO) { AtomicFile(File(directory, id)).delete() }
        return false
    }

    private suspend fun deleteFile() {
        val id = savedState.remove<String>(KEY)?.takeIf { it.matches(ID_PATTERN) } ?: return
        withContext(Dispatchers.IO) { AtomicFile(File(directory, id)).delete() }
    }

    internal companion object {
        const val KEY = "pending_recording_identity"
        private val ID_PATTERN = Regex("[a-f0-9-]{36}")
    }
}
