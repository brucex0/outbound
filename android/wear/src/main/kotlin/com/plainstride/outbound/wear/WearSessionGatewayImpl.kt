package com.plainstride.outbound.wear

import android.content.Context
import com.google.android.gms.wearable.PutDataMapRequest
import com.google.android.gms.wearable.Wearable
import java.util.UUID
import kotlinx.coroutines.tasks.await
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import com.plainstride.outbound.core.model.activity.*

class WearSessionGatewayImpl(private val context: Context) : WearSessionGateway {
    override suspend fun send(command: WearSessionCommand) {
        val state = WearSessionStateStore.state.value
        val wire = WearSessionPolicy.command(state, SessionProtocolCommand.valueOf(command.name.uppercase()), UUID.randomUUID().toString(), UUID.randomUUID().toString(), System.currentTimeMillis())
        if (wire.owner == SessionOwner.WATCH) {
            if (command == WearSessionCommand.Start) ExerciseService.start(context, wire) else ExerciseService.command(context, wire)
        }
        val bytes = Json.encodeToString(wire).encodeToByteArray()
        Wearable.getNodeClient(context).connectedNodes.await().forEach { Wearable.getMessageClient(context).sendMessage(it.id, COMMAND_PATH, bytes).await() }
    }
    companion object {
        const val COMMAND_PATH = "/plainstride/session/command"; const val STATE_PATH = "/plainstride/session/state"; const val TRACK_PATH = "/plainstride/session/track"; const val FINISHED_PATH = "/plainstride/session/finished/"; const val STATE_DATA_KEY = "state"; const val TRACK_DATA_KEY = "track"
        suspend fun publish(context: Context, state: SessionStateEnvelope) {
            val request = PutDataMapRequest.create(if (state.phase == SessionPhase.FINISHED && state.owner == SessionOwner.WATCH) "$FINISHED_PATH${state.sessionId}" else STATE_PATH).apply { dataMap.putString(STATE_DATA_KEY, Json.encodeToString(state)); dataMap.putLong("revision", state.revision) }.asPutDataRequest().setUrgent()
            Wearable.getDataClient(context).putDataItem(request).await()
        }
        suspend fun replayCompleted(context: Context) {
            val prefs = context.getSharedPreferences("wear_session", Context.MODE_PRIVATE)
            prefs.all.filterKeys { it.startsWith("completed_") }.values.filterIsInstance<String>().forEach { encoded ->
                val state = Json.decodeFromString<SessionStateEnvelope>(encoded)
                val file = java.io.File(context.filesDir, "track-${state.sessionId}.jsonl")
                val points = if (file.exists()) file.useLines { lines -> lines.map { Json.decodeFromString<WearTrackPoint>(it) }.toList() } else emptyList()
                points.chunked(200).forEachIndexed { index, chunk -> publishTrack(context, WearTrackChunk(state.sessionId, index, chunk)) }
                publish(context, state)
            }
        }
        suspend fun publishTrack(context: Context, chunk: WearTrackChunk) {
            val request = PutDataMapRequest.create("$TRACK_PATH/${chunk.sessionId}/${chunk.index}").apply { dataMap.putString(TRACK_DATA_KEY, Json.encodeToString(chunk)) }.asPutDataRequest().setUrgent()
            Wearable.getDataClient(context).putDataItem(request).await()
        }
    }
}

object WearSessionStateStore {
    val state = kotlinx.coroutines.flow.MutableStateFlow<SessionStateEnvelope?>(null)
    fun accept(bytes: ByteArray) = acceptJson(bytes.decodeToString())
    fun acceptJson(value: String) { runCatching { Json.decodeFromString<SessionStateEnvelope>(value) }.getOrNull()?.let { incoming -> val current = state.value
        if (current == null || (incoming.sessionId == current.sessionId && incoming.revision > current.revision) ||
            (current.phase == SessionPhase.FINISHED && incoming.startedAtEpochMs > current.startedAtEpochMs) ||
            WearSessionPolicy.canJoinPhoneOwner(incoming, current)) state.value = incoming } }
}
