package com.plainstride.outbound.feature.safety

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import com.plainstride.outbound.core.analytics.*
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.withLock
import java.time.Instant
import java.util.UUID
import javax.inject.Inject

data class VoiceContext(val kind: String, val id: String)
data class VoicePending(val roomId: String, val message: VoiceMessage)

@HiltViewModel
class LiveVoiceViewModel @Inject constructor(
    val coordinator: LiveShareCoordinator,
    private val audio: LiveCheerAudioPlayer,
    private val analytics: ProductAnalytics,
    @ApplicationContext context: Context,
) : ViewModel() {
    var rooms by mutableStateOf<Map<String, VoiceRoom>>(emptyMap()); private set
    var pending by mutableStateOf<List<VoicePending>>(emptyList()); private set
    var sent by mutableStateOf<List<VoiceSent>>(emptyList()); private set
    var showsPanel by mutableStateOf(false)
    var selectedKind by mutableStateOf("group"); private set
    var recipientId by mutableStateOf<String?>(null); private set
    var broadcast by mutableStateOf(false); private set
    var replyName by mutableStateOf<String?>(null); private set
    private var replyCheerId: String? = null
    private var playbackPolicy by mutableStateOf(coordinator.voicePolicy.value)
    val automatic get() = playbackPolicy.automatic
    val muted get() = playbackPolicy.muted
    init { viewModelScope.launch { coordinator.voicePolicy.collect { value -> playbackPolicy = value; if(value.muted) playback?.cancel() } } }
    var voiceEnabled = true; private set
    private var foreground = true
    private var backgroundPlayback = false
    var recording by mutableStateOf(false); private set
    var sending by mutableStateOf(false); private set
    var feedback by mutableStateOf<Int?>(null)
    private var transports = mutableMapOf<String, AblySessionTransport>()
    private val refreshLock = kotlinx.coroutines.sync.Mutex()
    private var contexts = emptyList<VoiceContext>()
    private var accountId: String? = null
    private var generation = 0L
    private var playback: Job? = null
    private var playingId: String? = null
    private var capture = VoiceClipRecorder(context)
    private var recordingDestination: Pair<String, VoiceUpload>? = null
    val room get() = rooms[selectedKind]
    fun configure(contexts: List<VoiceContext>, accountId: String?) {
        if (this.contexts != contexts || this.accountId != accountId) {
            stop(); this.contexts = contexts; this.accountId = accountId
            selectedKind = contexts.firstOrNull()?.kind ?: "group"
        }
    }
    fun setBackgroundPlayback(enabled: Boolean) { backgroundPlayback = enabled }
    fun setForeground(visible: Boolean) {
        foreground = visible
        if (!visible) { cancelRecording(); if (!backgroundPlayback) playback?.cancel() }
        else viewModelScope.launch { refresh() }
    }
    fun setVoice(enabled: Boolean) { voiceEnabled = enabled; if (!enabled) interrupt() }
    fun setAutomatic(enabled: Boolean) { coordinator.setSocialVoiceAutomatic(enabled); track(if (enabled) "automatic" else "manual", "settings") }
    fun setMuted(enabled: Boolean) { coordinator.setSocialVoiceMuted(enabled); if (enabled) playback?.cancel(); track(if (enabled) "muted" else "unmuted", "settings") }
    fun selectKind(kind: String) { cancelRecording(); selectedKind = kind; recipientId = null; broadcast = false; replyName = null; replyCheerId = null }
    fun selectRecipient(person: VoicePerson) { cancelRecording(); recipientId = person.id; broadcast = false; replyName = null; replyCheerId = null }
    fun updateBroadcast(enabled: Boolean) { cancelRecording(); broadcast = enabled; replyName = null; replyCheerId = null }
    fun reply(shareId: String, cheerId: String, senderName: String, senderId: String) { selectKind("cheer"); recipientId = senderId; replyCheerId = cheerId; replyName = senderName; showsPanel = true }
    suspend fun refresh() = refreshLock.withLock { refreshCurrent() }
    private suspend fun refreshCurrent() {
        if(!foreground && !backgroundPlayback) return
        val revision = generation
        for (context in contexts) {
            val response = coordinator.voiceContext(context.kind, context.id, accountId)
            if (revision != generation) return
            val value = response.getOrNull()
            if (value == null) {
                log("context", response.exceptionOrNull()); rooms = rooms - context.kind
                pending = pending.filter { item -> rooms.values.any { it.id == item.roomId } }; interrupt(); continue
            }
            rooms = rooms + (context.kind to value)
            if(recording && recordingDestination?.first == value.id) {
                val draft = recordingDestination?.second
                if(draft != null && ((draft.audience == "broadcast" && !value.canBroadcast) || ((value.kind == "group" || value.kind == "cheer" && value.isHost) && draft.audience == "private" && value.participants.none { it.id == draft.recipientId }))) cancelRecording()
            }
            if (!transports.containsKey(value.id)) transports[value.id] = coordinator.voiceRealtime(value.id) { viewModelScope.launch { refresh() } }
            if (value.participants.size == 1 && recipientId == null && context.kind == selectedKind) recipientId = value.participants[0].id
            val result = coordinator.voiceMessages(value.id, accountId)
            if (revision != generation) return
            val feed = result.getOrNull()
            if (feed == null) { log("fetch", result.exceptionOrNull()); interrupt(); continue }
            if (playingId != null && pending.any { it.roomId == value.id && it.message.id == playingId } && feed.messages.none { it.id == playingId }) playback?.cancel()
            pending = pending.filterNot { it.roomId == value.id } + feed.messages.map { VoicePending(value.id, it) }
            if (context.kind == selectedKind) sent = feed.sent
        }
        pending = pending.filter { Instant.parse(it.message.expiresAt).isAfter(Instant.now()) }
        if (automatic && !muted && voiceEnabled && !recording && playback?.isActive != true) pending.firstOrNull()?.let(::play)
    }
    fun play(value: VoicePending) {
        if ((!foreground && !backgroundPlayback) || !voiceEnabled || muted || recording || playback?.isActive == true) return
        val revision = generation
        val playbackAccount = accountId
        playingId = value.message.id
        playback = viewModelScope.launch {
            try {
                if(revision != generation) return@launch
                val feed = coordinator.voiceMessages(value.roomId, playbackAccount).getOrElse { log("authorize_play", it); return@launch }
                val fresh = feed.messages.firstOrNull { it.id == value.message.id } ?: return@launch
                if (revision != generation || muted || !voiceEnabled) return@launch
                val remaining = java.time.Duration.between(Instant.now(), Instant.parse(fresh.expiresAt)).toMillis()
                if (remaining <= 0) return@launch
                val played = withTimeoutOrNull(remaining) { audio.play(Base64.decode(fresh.audioBase64, Base64.DEFAULT)) } == true
                if (played && revision == generation && !muted && voiceEnabled) {
                    val result = coordinator.voicePlayed(value.roomId, fresh.id, playbackAccount)
                    if (result.isSuccess) { pending = pending.filterNot { it.message.id == fresh.id }; track("played", fresh.audience) } else log("played", result.exceptionOrNull())
                }
            } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { log("play", error) }
            finally { if (revision == generation) playingId = null }
        }
    }
    fun beginRecording() {
        val destination = room ?: return
        if (!foreground || accountId != coordinator.voiceAccountId || recording || sending || !voiceEnabled || (broadcast && !destination.canBroadcast)) return
        if ((destination.kind == "group" || destination.kind == "cheer" && destination.isHost) && !broadcast && destination.participants.none { it.id == recipientId }) return
        if (destination.kind == "cheer" && destination.isHost && replyCheerId == null) return
        playback?.cancel()
        val draft = VoiceUpload(UUID.randomUUID().toString(), if (broadcast) "broadcast" else "private", recipientId, replyCheerId, "", 250)
        recordingDestination = destination.id to draft
        recording = capture.start(onLimit = { finishRecording(true) }, onCancel = { recording = false; recordingDestination = null })
        if (!recording) feedback = R.string.voice_record_failed
    }
    fun finishRecording(send: Boolean) {
        if (!recording) return
        recording = false
        val destination = recordingDestination; recordingDestination = null
        if (!send) { capture.cancel(); return }
        val clip = capture.finish() ?: run { feedback = R.string.voice_record_failed; return }
        if (destination == null || accountId != coordinator.voiceAccountId) return
        sending = true; val revision = generation; val senderAccount = accountId
        viewModelScope.launch {
            val result = coordinator.sendVoice(destination.first, destination.second.copy(audioBase64 = Base64.encodeToString(clip.bytes, Base64.NO_WRAP), durationMs = clip.durationMs), senderAccount)
            if (revision != generation) return@launch
            sending = false; feedback = if (result.isSuccess) R.string.voice_sent else R.string.voice_send_failed
            track(if (result.isSuccess) "sent" else "failed", destination.second.audience)
            if (result.isFailure) log("send", result.exceptionOrNull()) else refresh()
        }
    }
    fun cancelRecording() { capture.cancel(); recording = false; recordingDestination = null }
    fun retry() { viewModelScope.launch { refresh() } }
    fun leader(person: VoicePerson) { val current = room ?: return; val revision = generation; val roleAccount = accountId; viewModelScope.launch { val result = coordinator.voiceLeader(current.id, person.id, !person.isLeader, roleAccount); if(revision != generation) return@launch; if (result.isSuccess) { track("leader_changed", "broadcast"); refresh() } else { feedback = R.string.voice_action_failed; log("leader", result.exceptionOrNull()) } } }
    fun interrupt() { cancelRecording(); playback?.cancel() }
    fun stop() { generation++; transports.values.forEach { it.close() }; transports.clear(); interrupt(); contexts = emptyList(); rooms = emptyMap(); pending = emptyList(); sent = emptyList(); replyCheerId = null; replyName = null; recipientId = null; sending = false }
    override fun onCleared() { stop() }
    private fun track(result: String, audience: String) { analytics.record(AnalyticsEvent("live_voice_message", mapOf(AnalyticsProperty.Result to result, AnalyticsProperty.SelectionType to audience, AnalyticsProperty.SourceType to selectedKind))) }
    private fun log(operation: String, error: Throwable?) { if (error !is CancellationException) android.util.Log.w("PlainstrideVoice", "operation=$operation category=${(error as? SafetyRequestException)?.category ?: error?.javaClass?.simpleName} status=${(error as? SafetyRequestException)?.status}") }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LiveVoiceAccess(contexts: List<VoiceContext>, accountId: String?, voiceEnabled: Boolean = true, model: LiveVoiceViewModel = hiltViewModel(), manualCheer: (() -> Unit)? = null, backgroundPlayback: Boolean = false) {
    SideEffect { model.setBackgroundPlayback(backgroundPlayback); model.setVoice(voiceEnabled) }
    LaunchedEffect(contexts, accountId) { model.configure(contexts, accountId); while (isActive) { model.refresh(); delay(4_000) } }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(model, lifecycle) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_STOP) model.setForeground(false) else if(event == Lifecycle.Event.ON_START) model.setForeground(true) }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer); model.stop() }
    }
    if (contexts.isNotEmpty()) TextButton(onClick = { model.showsPanel = true }) { Text(stringResource(R.string.voice_title)) }
    if (model.showsPanel) ModalBottomSheet(onDismissRequest = { model.cancelRecording(); model.showsPanel = false }) {
        val context = LocalContext.current
        LaunchedEffect(model.feedback) { model.feedback?.let { android.widget.Toast.makeText(context, it, android.widget.Toast.LENGTH_SHORT).show(); model.feedback = null } }
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.voice_title), style = MaterialTheme.typography.titleLarge)
            VoicePlaybackToggle(stringResource(R.string.voice_automatic), model.automatic, model::setAutomatic)
            VoicePlaybackToggle(stringResource(R.string.voice_mute), model.muted, model::setMuted)
            Text(stringResource(R.string.voice_freshness), style = MaterialTheme.typography.bodySmall)
            if (model.rooms.size > 1) Row { TextButton({ model.selectKind("group") }) { Text(stringResource(R.string.voice_group)) }; TextButton({ model.selectKind("cheer") }) { Text(stringResource(R.string.voice_cheer)) } }
            val room = model.room
            if (room == null) { Text(stringResource(R.string.voice_unavailable)); TextButton(model::retry) { Text(stringResource(R.string.voice_retry)) } }
            else {
                if (room.kind == "group") room.participants.forEach { person ->
                    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        TextButton({ model.selectRecipient(person) }, Modifier.weight(1f)) { Text(person.displayName + if (model.recipientId == person.id && !model.broadcast) " ✓" else "") }
                        if (room.isHost) TextButton({ model.leader(person) }) { Text(stringResource(if (person.isLeader) R.string.voice_revoke_leader else R.string.voice_make_leader)) }
                    }
                }
                if (room.canBroadcast) VoicePlaybackToggle(stringResource(R.string.voice_broadcast), model.broadcast, model::updateBroadcast)
                val target = model.replyName ?: room.participants.firstOrNull { it.id == model.recipientId }?.displayName ?: stringResource(if (room.kind == "cheer") R.string.voice_cheer_counterpart else R.string.voice_choose_runner)
                Text(if (model.broadcast) stringResource(R.string.voice_audience_all) else stringResource(R.string.voice_to, target), style = MaterialTheme.typography.titleSmall)
                if (room.kind == "cheer" && room.isHost) Text(stringResource(R.string.voice_reply_help), style = MaterialTheme.typography.bodySmall)
                VoiceRecordingControl(model.recording, !model.sending && voiceEnabled, model::beginRecording, { model.finishRecording(true) }, model::cancelRecording)
            }
            if (manualCheer != null && !model.automatic) TextButton(manualCheer, enabled = !model.muted && voiceEnabled) { Text(stringResource(R.string.voice_listen_cheer)) }
            model.pending.forEach { value ->
                Text(value.message.sender.displayName, style = MaterialTheme.typography.titleSmall)
                Text(stringResource(if (value.message.audience == "broadcast") R.string.voice_audience_all else R.string.voice_audience_private), style = MaterialTheme.typography.bodySmall)
                TextButton({ model.play(value) }, enabled = !model.muted && voiceEnabled) { Text(stringResource(R.string.voice_listen)) }
            }
            model.sent.forEach { value -> Text(stringResource(R.string.voice_receipt, value.recipients.size, value.recipients.count { it.deliveredAt != null }, value.recipients.count { it.playedAt != null }), style = MaterialTheme.typography.bodySmall) }
            Spacer(Modifier.height(20.dp))
        }
    }
}

/** Hold/release/slide cancel plus explicit start/send/cancel for accessible input. */
@Composable
fun VoiceRecordingControl(recording: Boolean, enabled: Boolean, start: () -> Unit, send: () -> Unit, cancel: () -> Unit) {
    val context = LocalContext.current
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed -> android.widget.Toast.makeText(context, if (allowed) R.string.cheer_microphone_ready else R.string.voice_microphone, android.widget.Toast.LENGTH_SHORT).show() }
    val currentStart by rememberUpdatedState(start); val currentSend by rememberUpdatedState(send); val currentCancel by rememberUpdatedState(cancel)
    val startWithPermission = {
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) currentStart() else permission.launch(Manifest.permission.RECORD_AUDIO)
    }
    val currentBegin by rememberUpdatedState(startWithPermission)
    Column {
        Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainerHighest, modifier = Modifier.pointerInput(enabled) {
            if (enabled) awaitEachGesture {
                val down = awaitFirstDown(); currentBegin()
                var cancelled = false
                while (true) {
                    val event = awaitPointerEvent(); val change = event.changes.firstOrNull { it.id == down.id }
                    if (change == null) { cancelled = true; break }
                    if ((change.position - down.position).getDistance() > 70.dp.toPx()) { cancelled = true; currentCancel(); break }
                    if (!change.pressed) break
                }
                if (cancelled) currentCancel() else currentSend()
            }
        }) { Text(stringResource(if (recording) R.string.voice_release else R.string.voice_hold), Modifier.padding(horizontal = 16.dp, vertical = 14.dp)) }
        Row {
            TextButton({ if (recording) currentSend() else startWithPermission() }, enabled = enabled) { Text(stringResource(if (recording) R.string.voice_send else R.string.voice_record)) }
            if (recording) TextButton(currentCancel) { Text(stringResource(R.string.voice_cancel)) }
        }
    }
}

@Composable
private fun VoicePlaybackToggle(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(checked, role = Role.Switch, onValueChange = onChange), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(checked, onCheckedChange = null)
    }
}
