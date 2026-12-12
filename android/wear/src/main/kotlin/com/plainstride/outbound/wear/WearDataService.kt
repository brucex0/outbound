package com.plainstride.outbound.wear

import kotlinx.coroutines.launch
import kotlinx.coroutines.cancel
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.WearableListenerService

class WearDataService : WearableListenerService() {
    private val scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.IO)
    override fun onPeerConnected(peer: com.google.android.gms.wearable.Node) {
        scope.launch {
            try { WearSessionGatewayImpl.replayCompleted(this@WearDataService) }
            catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (error: Exception) { android.util.Log.w("WearDataService", "replay_completed failed type=${error.javaClass.simpleName}") }
        }
    }
    override fun onDestroy() { scope.cancel(); super.onDestroy() }
    private fun accept(encoded: String) {
        val incoming = runCatching { kotlinx.serialization.json.Json.decodeFromString<com.plainstride.outbound.core.model.activity.SessionStateEnvelope>(encoded) }.getOrNull() ?: return
        val current = WearSessionStateStore.state.value
        WearSessionStateStore.acceptJson(encoded)
        if (incoming.owner == com.plainstride.outbound.core.model.activity.SessionOwner.PHONE && WearSessionStateStore.state.value == incoming && current?.owner != com.plainstride.outbound.core.model.activity.SessionOwner.WATCH) {
            getSharedPreferences("wear_session", MODE_PRIVATE).edit().putString("state", encoded).commit()
        }
        if (current?.owner == com.plainstride.outbound.core.model.activity.SessionOwner.WATCH && incoming.owner == com.plainstride.outbound.core.model.activity.SessionOwner.PHONE && WearSessionStateStore.state.value == incoming) ExerciseService.acceptPhoneState(this, incoming)
    }
    override fun onMessageReceived(event: MessageEvent) {
        if (event.path == WearSessionGatewayImpl.COMMAND_PATH) {
            val command = runCatching { kotlinx.serialization.json.Json.decodeFromString<com.plainstride.outbound.core.model.activity.SessionCommandEnvelope>(event.data.decodeToString()) }.getOrNull() ?: return
            ExerciseService.command(this, command)
        }
        if (event.path == WearSessionGatewayImpl.STATE_PATH) accept(event.data.decodeToString())
    }
    override fun onDataChanged(events: DataEventBuffer) {
        events.forEach { event -> if (event.dataItem.uri.path == WearSessionGatewayImpl.STATE_PATH) com.google.android.gms.wearable.DataMapItem.fromDataItem(event.dataItem).dataMap.getString(WearSessionGatewayImpl.STATE_DATA_KEY)?.let(::accept) }
    }
}
