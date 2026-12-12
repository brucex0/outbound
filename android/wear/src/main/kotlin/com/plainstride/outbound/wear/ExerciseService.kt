package com.plainstride.outbound.wear

import android.app.*
import android.content.*
import androidx.core.app.NotificationCompat
import androidx.health.services.client.ExerciseUpdateCallback
import androidx.health.services.client.HealthServices
import androidx.health.services.client.data.*
import androidx.lifecycle.LifecycleService
import androidx.lifecycle.lifecycleScope
import java.util.concurrent.Executors
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import com.plainstride.outbound.core.model.activity.*

class ExerciseService : LifecycleService() {
    private val client by lazy { HealthServices.getClient(this).exerciseClient }
    private val prefs by lazy { getSharedPreferences("wear_session", MODE_PRIVATE) }
    private val executor = Executors.newSingleThreadExecutor()
    private val mutex = Mutex()
    private var state: SessionStateEnvelope? = null
    private var finishServiceStartId: Int? = null
    private val callback = object : ExerciseUpdateCallback {
        override fun onExerciseUpdateReceived(update: ExerciseUpdate) {
            lifecycleScope.launch { mutex.withLock {
                val old = state ?: return@withLock
                if (old.owner != SessionOwner.WATCH || old.phase == SessionPhase.FINISHED) return@withLock
                val distance = update.latestMetrics.getData(DataType.DISTANCE_TOTAL)?.total ?: old.distanceMeters
                val samples = update.latestMetrics.getData(DataType.HEART_RATE_BPM).filter { it.value.isFinite() && it.value in 30.0..240.0 }
                val previous = prefs.getString("hr_statistics", null)?.let { Json.decodeFromString<WearHeartRateStatistics>(it) } ?: WearHeartRateStatistics()
                val statistics = previous.adding(samples.map { it.timeDurationFromBoot.toMillis() to it.value })
                val latest = samples.maxByOrNull { it.timeDurationFromBoot }?.value ?: old.heartRateBpm
                val stats = update.latestMetrics.getData(DataType.HEART_RATE_BPM_STATS)
                val now = System.currentTimeMillis()
                val bootEpoch = now - android.os.SystemClock.elapsedRealtime()
                val locations = update.latestMetrics.getData(DataType.LOCATION)
                withContext(Dispatchers.IO) {
                    locations.forEach { point -> point.value.let { fix ->
                        trackFile(old.sessionId).appendText(Json.encodeToString(WearTrackPoint(bootEpoch + point.timeDurationFromBoot.toMillis(), fix.latitude, fix.longitude, fix.altitude.takeIf { it.isFinite() && it in -500.0..10_000.0 })) + "\n")
                    } }
                    prefs.edit().putString("hr_statistics", Json.encodeToString(statistics)).commit()
                }
                store(old.copy(distanceMeters = distance, heartRateBpm = latest,
                    averageHeartRateBpm = stats?.average?.takeIf { it.isFinite() && it in 30.0..240.0 } ?: statistics.average ?: old.averageHeartRateBpm,
                    maximumHeartRateBpm = stats?.max?.takeIf { it.isFinite() && it in 30.0..240.0 } ?: statistics.maximum, heartRateSampleCount = statistics.count,
                    elapsedSeconds = maxOf(old.elapsedSeconds, update.activeDurationCheckpoint?.activeDuration?.seconds ?: 0,
                        samples.maxOfOrNull { update.getActiveDurationAtDataPoint(it).seconds } ?: 0,
                        locations.maxOfOrNull { update.getActiveDurationAtDataPoint(it).seconds } ?: 0),
                    revision = old.revision + 1, updatedAtEpochMs = now))
                if (update.exerciseStateInfo.state.isEnded) {
                    val command = prefs.getString("pending_finish", null)?.let { Json.decodeFromString<SessionCommandEnvelope>(it) }
                        ?: SessionCommandEnvelope(java.util.UUID.randomUUID().toString(), old.sessionId, SessionOwner.WATCH, SessionProtocolCommand.FINISH, old.revision + 1, now)
                    try { withContext(Dispatchers.IO) { finish(command) } }
                    catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                    catch (error: Exception) { Log.e("WearExercise", "finish_publish failed type=${error.javaClass.simpleName}") }
                    finishServiceStartId?.let { stopSelf(it) }
                }
            } }
        }
        override fun onLapSummaryReceived(lapSummary: ExerciseLapSummary) = Unit
        override fun onAvailabilityChanged(dataType: DataType<*, *>, availability: Availability) = Unit
        override fun onRegistered() = Unit
        override fun onRegistrationFailed(throwable: Throwable) = stopSelf()
    }

    override fun onCreate() {
        super.onCreate(); createChannel()
        state = prefs.getString("state", null)?.let { runCatching { Json.decodeFromString<SessionStateEnvelope>(it) }.getOrNull() }
        state?.let { WearSessionStateStore.state.value = it }
        client.setUpdateCallback(executor, callback)
        lifecycleScope.launch(Dispatchers.IO) {
            try { WearSessionGatewayImpl.replayCompleted(this@ExerciseService) }
            catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) { Log.w("WearExercise", "replay_completed failed type=${error.javaClass.simpleName}") }
        }
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        super.onStartCommand(intent, flags, startId); startForeground(10, notification())
        intent?.getStringExtra("phone_state")?.let { encoded ->
            runCatching { Json.decodeFromString<SessionStateEnvelope>(encoded) }.getOrNull()?.let { incoming ->
                lifecycleScope.launch { mutex.withLock {
                    val old = state
                    if (old != null && WearSessionPolicy.canJoinPhoneOwner(incoming, old)) {
                        try { withContext(Dispatchers.IO) { client.endExerciseAsync().get() } }
                        catch (error: Exception) { Log.e("WearExercise", "retire_provisional failed type=${error.javaClass.simpleName}"); return@withLock }
                        state = incoming
                        prefs.edit().putString("state", Json.encodeToString(incoming)).commit()
                        WearSessionStateStore.state.value = incoming
                        stopSelf()
                    }
                } }
            }
        }
        intent?.getStringExtra(EXTRA)?.let { runCatching { Json.decodeFromString<SessionCommandEnvelope>(it) }.getOrNull() }?.let { handle(it, startId) }
        return START_STICKY
    }
    private fun handle(command: SessionCommandEnvelope, serviceStartId: Int) {
        lifecycleScope.launch { mutex.withLock {
            val old = state
            if (command.commandId in (old?.handledCommandIds ?: emptyList())) return@withLock
            if (command.owner != SessionOwner.WATCH) return@withLock
            val starts = command.command == SessionProtocolCommand.START || command.command == SessionProtocolCommand.CLAIM_OWNER
            if (!starts && (old == null || old.phase == SessionPhase.FINISHED || old.sessionId != command.sessionId)) return@withLock
            if (old != null && old.phase != SessionPhase.FINISHED && old.phase != SessionPhase.IDLE &&
                (old.owner != SessionOwner.WATCH || old.sessionId != command.sessionId || starts)) return@withLock
            try { withContext(Dispatchers.IO) { when (command.command) {
                SessionProtocolCommand.START, SessionProtocolCommand.CLAIM_OWNER -> {
                    trackFile(command.sessionId).delete()
                    prefs.edit().remove("hr_statistics").remove("pending_finish").commit()
                    client.startExerciseAsync(ExerciseConfig.builder(ExerciseType.RUNNING).setDataTypes(setOf(DataType.DISTANCE_TOTAL, DataType.HEART_RATE_BPM, DataType.LOCATION)).setIsAutoPauseAndResumeEnabled(false).build()).get()
                    store(SessionStateEnvelope(command.sessionId, SessionOwner.WATCH, SessionPhase.ACTIVE, command.revision, System.currentTimeMillis(), 0, 0.0, null, System.currentTimeMillis(), listOf(command.commandId)))
                }
                SessionProtocolCommand.PAUSE -> { client.pauseExerciseAsync().get(); transition(command, SessionPhase.PAUSED) }
                SessionProtocolCommand.RESUME -> { client.resumeExerciseAsync().get(); transition(command, SessionPhase.ACTIVE) }
                SessionProtocolCommand.FINISH, SessionProtocolCommand.RELEASE_OWNER -> {
                    if (old?.phase == SessionPhase.FINISHED) return@withContext
                    finishServiceStartId = serviceStartId
                    prefs.edit().putString("pending_finish", Json.encodeToString(command)).commit()
                    // The ENDED callback owns finalization so its final metrics are included.
                    client.endExerciseAsync().get()
                }
            } } } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) { Log.e("WearExercise", "exercise_command failed command=${command.command} type=${error.javaClass.simpleName}") }
        } }
    }
    private fun transition(command: SessionCommandEnvelope, phase: SessionPhase) = state?.let { store(it.copy(phase = phase, revision = maxOf(it.revision + 1, command.revision), updatedAtEpochMs = System.currentTimeMillis(), handledCommandIds = (it.handledCommandIds + command.commandId).takeLast(64))) }
    private suspend fun finish(command: SessionCommandEnvelope) {
        val current = state ?: return
        val points = trackFile(current.sessionId).takeIf { it.exists() }?.useLines { lines -> lines.mapNotNull { runCatching { Json.decodeFromString<WearTrackPoint>(it) }.getOrNull() }.toList() }.orEmpty()
        val chunks = points.chunked(200)
        val finished = current.copy(phase = SessionPhase.FINISHED, revision = maxOf(current.revision + 1, command.revision), updatedAtEpochMs = System.currentTimeMillis(), handledCommandIds = (current.handledCommandIds + command.commandId).takeLast(64), trackChunkCount = chunks.size)
        state = finished
        WearSessionStateStore.state.value = finished
        prefs.edit().putString("state", Json.encodeToString(finished)).putString("completed_${finished.sessionId}", Json.encodeToString(finished)).commit()
        // Commit before transport: a disconnected finish remains replayable across new workouts.
        chunks.forEachIndexed { index, chunk -> WearSessionGatewayImpl.publishTrack(this, WearTrackChunk(current.sessionId, index, chunk)) }
        WearSessionGatewayImpl.publish(this, finished)
    }
    private fun trackFile(sessionId: String) = java.io.File(filesDir, "track-$sessionId.jsonl")
    private fun store(value: SessionStateEnvelope) {
        state = value; WearSessionStateStore.state.value = value
        prefs.edit().putString("state", Json.encodeToString(value)).apply()
        lifecycleScope.launch { runCatching { WearSessionGatewayImpl.publish(this@ExerciseService, value) } }
    }
    private fun notification() = NotificationCompat.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_plainstride).setContentTitle(getString(R.string.workout_in_progress)).setOngoing(true).setContentIntent(PendingIntent.getActivity(this, 0, Intent(this, WearMainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)).build()
    private fun createChannel() = getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.workout_channel), NotificationManager.IMPORTANCE_LOW))
    override fun onDestroy() { client.clearUpdateCallbackAsync(callback); executor.shutdown(); super.onDestroy() }
    companion object {
        private const val EXTRA = "command"; private const val CHANNEL = "workout"
        fun acceptPhoneState(context: Context, state: SessionStateEnvelope) {
            context.startService(Intent(context, ExerciseService::class.java).putExtra("phone_state", Json.encodeToString(state)))
        }
        fun start(context: Context, command: SessionCommandEnvelope) { context.startForegroundService(intent(context, command)) }
        fun command(context: Context, command: SessionCommandEnvelope) { context.startService(intent(context, command)) }
        private fun intent(context: Context, command: SessionCommandEnvelope) = Intent(context, ExerciseService::class.java).putExtra(EXTRA, Json.encodeToString(command))
    }
}
