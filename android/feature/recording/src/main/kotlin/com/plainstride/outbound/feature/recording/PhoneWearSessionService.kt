package com.plainstride.outbound.feature.recording

import android.util.Log
import com.google.android.gms.wearable.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import com.plainstride.outbound.core.model.activity.*
import dagger.hilt.android.AndroidEntryPoint
import javax.inject.Inject
import java.time.Instant
import com.plainstride.outbound.core.auth.SessionCoordinator
import com.plainstride.outbound.core.auth.SessionState
import com.plainstride.outbound.core.data.*

/** One recording owner; completed Watch records use one account-scoped durable recovery writer. */
@AndroidEntryPoint
class PhoneWearSessionService : WearableListenerService() {
    @Inject lateinit var recoveries: WearRecoveryRepository
    @Inject lateinit var sessions: SessionCoordinator
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val mutex = Mutex()
    private val client by lazy { RecordingSessionClient(this).apply { connect() } }
    private val prefs by lazy { getSharedPreferences(PREFS, MODE_PRIVATE) }
    @Volatile private var phoneState: SessionStateEnvelope? = null

    override fun onCreate() {
        super.onCreate()
        scope.launch { client.snapshots.collectLatest { snapshot ->
            if (snapshot.sessionId != null && !snapshot.watchOwned) {
                phoneState = snapshot.toPhoneProtocol()
            } else if (!snapshot.watchOwned) phoneState = null
        } }
        scope.launch { sessions.state.collectLatest { if (it is SessionState.SignedIn) runOperation { replayPending() } } }
    }
    override fun onMessageReceived(event: MessageEvent) {
        if (event.path != COMMAND_PATH) return
        val command = runCatching { Json.decodeFromString<SessionCommandEnvelope>(event.data.decodeToString()) }.getOrNull() ?: return
        // Only the recorder owning this exact ID can apply a control. Its state machine deduplicates commands.
        val current = phoneState ?: return
        if (command.owner != SessionOwner.PHONE || command.sessionId != current.sessionId) return
        when (command.command) {
            SessionProtocolCommand.PAUSE -> client.pause(command.commandId)
            SessionProtocolCommand.RESUME -> client.resume(command.commandId)
            SessionProtocolCommand.FINISH, SessionProtocolCommand.RELEASE_OWNER -> client.finish(command.commandId)
            else -> Unit
        }
    }
    override fun onDataChanged(events: DataEventBuffer) {
        events.forEach { event ->
            if (event.type != DataEvent.TYPE_CHANGED) return@forEach
            val map = DataMapItem.fromDataItem(event.dataItem).dataMap
            if (event.dataItem.uri.path?.startsWith(TRACK_PATH) == true) {
                val encoded = map.getString(TRACK_KEY) ?: return@forEach
                val chunk = runCatching { Json.decodeFromString<WearTrackChunk>(encoded) }.getOrNull() ?: return@forEach
                if (chunk.index < 0) return@forEach
                prefs.edit().putString("track_${chunk.sessionId}_${chunk.index}", encoded).commit()
                scope.launch { runOperation { replayPending() } }
            } else if (event.dataItem.uri.path == STATE_PATH || event.dataItem.uri.path?.startsWith(FINISHED_PATH) == true) {
                val encoded = map.getString(STATE_KEY) ?: return@forEach
                val state = runCatching { Json.decodeFromString<SessionStateEnvelope>(encoded) }.getOrNull() ?: return@forEach
                if (state.owner != SessionOwner.WATCH) return@forEach
                scope.launch { runOperation { mutex.withLock {
                    val old = prefs.getString("state_${state.sessionId}", null)?.let { Json.decodeFromString<SessionStateEnvelope>(it) }
                    if (old != null && old.revision >= state.revision) return@withLock
                    val accountId = (sessions.state.value as? SessionState.SignedIn)?.accountId
                    if (!prefs.contains("account_${state.sessionId}") && accountId != null) prefs.edit().putString("account_${state.sessionId}", accountId).commit()
                    prefs.edit().putString("state_${state.sessionId}", encoded).commit()
                    val current = phoneState
                    // A live response explicitly retires a provisional overlapping Watch recorder.
                    // Finished/offline records never take this path and remain independent review candidates.
                    if (current != null && WearSessionPolicy.canJoinPhoneOwner(current, state)) {
                        publish(current)
                    } else {
                        if (state.phase == SessionPhase.FINISHED) importFinished(state)
                        else if (accountId != null && prefs.getString("account_${state.sessionId}", null) == accountId) client.mirrorWatch(state, accountId)
                    }
                } } }
            }
        }
    }
    private suspend fun importFinished(state: SessionStateEnvelope) {
        val accountId = (sessions.state.value as? SessionState.SignedIn)?.accountId ?: return
        val owner = prefs.getString("account_${state.sessionId}", null)
        if (owner != null && owner != accountId) return
        if (owner == null) prefs.edit().putString("account_${state.sessionId}", accountId).commit()
        if (state.trackChunkCount !in 0..10_000) return
        val chunks = (0 until state.trackChunkCount).mapNotNull { index -> prefs.getString("track_${state.sessionId}_$index", null)?.let { Json.decodeFromString<WearTrackChunk>(it) } }
        if (chunks.size != state.trackChunkCount) return
        val fullTrack = (chunks.sortedBy { it.index }.flatMap { it.points } + state.track).distinctBy { it.timestampEpochMs }.sortedBy { it.timestampEpochMs }
        val elevation = ElevationGainCalculator.sanitizedElevationGainMeters(fullTrack.mapNotNull { point ->
            point.altitudeMeters?.let { ElevationLocation(point.latitude, point.longitude, it, 0.0, point.timestampEpochMs) }
        })
        val saved = RecordedActivityFactory.create(RecordedActivityDraft(
            sessionId = state.sessionId, accountId = accountId, type = state.activityType,
            title = getString(R.string.recording_default_activity_title), startedAtEpochMs = state.startedAtEpochMs,
            endedAtEpochMs = state.updatedAtEpochMs, durationSecs = state.elapsedSeconds.coerceIn(0, Int.MAX_VALUE.toLong()).toInt(),
            distanceM = state.distanceMeters, elevationGainM = elevation,
            track = fullTrack.mapIndexed { index, point -> RecordedTrackPointDraft(point.timestampEpochMs, point.latitude, point.longitude, point.altitudeMeters, null, index == 0) },
        ), Instant.now()).copy(averageHeartRateBpm = state.averageHeartRateBpm?.toInt(), maximumHeartRateBpm = state.maximumHeartRateBpm?.toInt(), heartRateSampleCount = state.heartRateSampleCount.takeIf { it > 0 })
        val live = client.currentSnapshot()
        val overlapsPhone = !live.watchOwned && live.sessionId != null && live.sessionId != state.sessionId &&
            live.status != RecordingStatus.IDLE && (live.startedAtEpochMilliseconds ?: Long.MAX_VALUE) < state.updatedAtEpochMs &&
            live.recordedAtEpochMilliseconds > state.startedAtEpochMs
        val outcome = recoveries.recover(saved, requireReview = overlapsPhone)
        if (live.watchOwned && live.sessionId == state.sessionId && outcome in setOf(WearRecoveryOutcome.SAVED, WearRecoveryOutcome.REVIEW_REQUIRED)) kotlinx.coroutines.withContext(Dispatchers.Main) {
            android.widget.Toast.makeText(this@PhoneWearSessionService, if (outcome == WearRecoveryOutcome.SAVED) R.string.recording_watch_saved else R.string.recording_watch_review, android.widget.Toast.LENGTH_LONG).show()
        }
        // The bridge is the sole Watch writer. Never expose the phone Save action for a held recovery.
        client.mirrorWatch(state, accountId)
    }
    private suspend fun replayPending() = mutex.withLock {
        prefs.all.filterKeys { it.startsWith("state_") }.values.filterIsInstance<String>().forEach { encoded ->
            val state = Json.decodeFromString<SessionStateEnvelope>(encoded)
            if (state.phase == SessionPhase.FINISHED) importFinished(state)
        }
    }
    override fun onPeerConnected(peer: Node) { scope.launch { runOperation { replayPending(); phoneState?.let { publish(it) } } } }
    private suspend fun publish(state: SessionStateEnvelope) = PhoneWearTransport.publish(this, state)
    private suspend fun runOperation(block: suspend () -> Unit) {
        try { block() } catch (cancelled: CancellationException) { throw cancelled }
        catch (error: Exception) { Log.e("PhoneWearSession", "wear_reconcile failed type=${error.javaClass.simpleName}") }
    }
    override fun onDestroy() { client.close(); scope.cancel(); super.onDestroy() }
    companion object {
        const val COMMAND_PATH = "/plainstride/session/command"; const val STATE_PATH = "/plainstride/session/state"; const val TRACK_PATH = "/plainstride/session/track"; const val FINISHED_PATH = "/plainstride/session/finished/"; const val STATE_KEY = "state"; const val TRACK_KEY = "track"
        private const val PREFS = "phone_wear_session"
    }
}

internal fun RecordingSnapshot.toPhoneProtocol() = SessionStateEnvelope(
        sessionId = requireNotNull(sessionId), owner = SessionOwner.PHONE,
        phase = when (status) { RecordingStatus.ACTIVE -> SessionPhase.ACTIVE; RecordingStatus.PAUSED -> SessionPhase.PAUSED; RecordingStatus.AWAITING_SAVE -> SessionPhase.FINISHED; RecordingStatus.IDLE -> SessionPhase.FINISHED },
        revision = revision, startedAtEpochMs = startedAtEpochMilliseconds ?: recordedAtEpochMilliseconds,
        elapsedSeconds = elapsedSeconds, distanceMeters = distanceMeters, updatedAtEpochMs = recordedAtEpochMilliseconds,
        activityType = when(activityKind) { ActivityKind.WALKING -> ActivityType.walking; ActivityKind.HIKING -> ActivityType.hiking; ActivityKind.CYCLING -> ActivityType.cycling; ActivityKind.SWIMMING -> ActivityType.swimming; else -> ActivityType.running }, isIndoor = isIndoor,
    )

internal object PhoneWearTransport {
    suspend fun publish(context: android.content.Context, state: SessionStateEnvelope) {
        val encoded = Json.encodeToString(state)
        val request = PutDataMapRequest.create(PhoneWearSessionService.STATE_PATH).apply {
            dataMap.putString(PhoneWearSessionService.STATE_KEY, encoded); dataMap.putLong("revision", state.revision)
        }.asPutDataRequest().setUrgent()
        Wearable.getDataClient(context).putDataItem(request).await()
        Wearable.getNodeClient(context).connectedNodes.await().forEach {
            Wearable.getMessageClient(context).sendMessage(it.id, PhoneWearSessionService.STATE_PATH, encoded.encodeToByteArray()).await()
        }
    }
}
