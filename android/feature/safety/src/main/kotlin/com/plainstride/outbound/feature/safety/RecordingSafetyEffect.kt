package com.plainstride.outbound.feature.safety

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import java.time.Instant
import com.plainstride.outbound.core.model.activity.SharedLiveParticipant
import com.plainstride.outbound.core.model.activity.SharedLiveRun
import com.plainstride.outbound.feature.recording.RecordingSnapshot
import com.plainstride.outbound.feature.recording.RecordingStatus
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.getValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle

data class HeardLiveCheer(val shareId:String,val cheerId:String,val senderName:String,val senderId:String)

@HiltViewModel class RecordingSafetyViewModel @Inject constructor(val coordinator:LiveShareCoordinator,private val audio:LiveCheerAudioPlayer,private val analytics:com.plainstride.outbound.core.analytics.ProductAnalytics):ViewModel(){
 init { viewModelScope.launch { coordinator.voicePolicy.collect { if (it.muted) cheerJob?.cancel() } } }
 private var voiceEnabled = true
 private var cheerJob: kotlinx.coroutines.Job? = null
 fun setVoiceEnabled(enabled: Boolean) {
  voiceEnabled = enabled
  if (!enabled || coordinator.socialVoiceMuted) cheerJob?.cancel()
 }
 private val mutableHeard=androidx.compose.runtime.mutableStateOf<HeardLiveCheer?>(null)
 val heard:HeardLiveCheer? get()=mutableHeard.value
 fun receivePendingCheer(manual: Boolean = false) {
  if (!voiceEnabled || coordinator.socialVoiceMuted || (!manual && !coordinator.socialVoiceAutomatic) || cheerJob?.isActive == true) return
  cheerJob = viewModelScope.launch { receiveCheer() }
 }
 private suspend fun receiveCheer(){
  if(!voiceEnabled || coordinator.socialVoiceMuted || mutableHeard.value!=null)return
  val cheer=coordinator.pendingVoiceCheer().getOrNull()?:return
  if (!voiceEnabled) return
  val bytes=runCatching{android.util.Base64.decode(cheer.audioBase64,android.util.Base64.DEFAULT)}.getOrNull()?:return
  if(audio.play(bytes)&&coordinator.markVoiceCheerPlayed(cheer).isSuccess){
   mutableHeard.value=HeardLiveCheer(coordinator.active.value?.id.orEmpty(),cheer.id,cheer.sender.displayName,cheer.sender.id)
   analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("live_voice_cheer_played",mapOf(com.plainstride.outbound.core.analytics.AnalyticsProperty.CountBucket to "1")))
  }
 }
 fun acknowledge(){val current=mutableHeard.value?:return;viewModelScope.launch{val ok=coordinator.acknowledgeVoiceCheer(current.shareId,current.cheerId).isSuccess;analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("live_voice_cheer_acknowledged",mapOf(com.plainstride.outbound.core.analytics.AnalyticsProperty.Result to if(ok)"success" else "failure")));if(ok&&mutableHeard.value==current){mutableHeard.value=null;receivePendingCheer()}}}
 fun dismiss(){mutableHeard.value=null;viewModelScope.launch{receivePendingCheer()}}
}

@Composable
fun RecordingSafetyEffect(
 snapshot:RecordingSnapshot,
 activityEventId:String?=null,
 voiceEnabled:Boolean=true,
 cheerRecipientRoster:CheerRecipientRoster?=null,
 onGroupRunState:(SharedLiveRun?)->Unit={},
 viewModel:RecordingSafetyViewModel=hiltViewModel(),
 voiceModel:LiveVoiceViewModel=hiltViewModel(),
){
 val context=androidx.compose.ui.platform.LocalContext.current
 androidx.compose.runtime.SideEffect { viewModel.setVoiceEnabled(voiceEnabled && snapshot.status == RecordingStatus.ACTIVE) }
 val coordinator=viewModel.coordinator;val share by coordinator.active.collectAsStateWithLifecycle();val prior=remember{mutableStateOf<RecordingStatus?>(null)};val heard=viewModel.heard
 LaunchedEffect(activityEventId) {
  coordinator.group.collect { group ->
   onGroupRunState(group?.takeIf { activityEventId != null && it.activityEventId == activityEventId }?.toSharedLiveRun())
  }
 }
 LaunchedEffect(snapshot.status,snapshot.sessionId,activityEventId){
  val previous=prior.value;prior.value=snapshot.status
  when(snapshot.status){
   RecordingStatus.AWAITING_SAVE->{activityEventId?.let{coordinator.endVoice(it)};coordinator.recordingEnded(snapshot.accountId);coordinator.finishRecordingGroupRun(snapshot.accountId)}
   RecordingStatus.IDLE->if(previous!=null&&previous!=RecordingStatus.IDLE){activityEventId?.let{coordinator.endVoice(it)};coordinator.recordingEnded(snapshot.accountId);coordinator.finishRecordingGroupRun(snapshot.accountId)}
   else->Unit
  }
 }
 // Roster readiness can arrive after ACTIVE, including after an offline refresh retry.
 LaunchedEffect(snapshot.status,snapshot.sessionId,snapshot.accountId,cheerRecipientRoster){
  if(snapshot.status!=RecordingStatus.ACTIVE && snapshot.status!=RecordingStatus.PAUSED)return@LaunchedEffect
  coordinator.recordingStarted(snapshot.sessionId,snapshot.accountId,cheerRecipientRoster).onFailure {
   android.widget.Toast.makeText(context,R.string.live_cheer_invitation_failed,android.widget.Toast.LENGTH_LONG).show()
  }
 }
 LaunchedEffect(snapshot.status,snapshot.sessionId,voiceEnabled){
  if(snapshot.status!=RecordingStatus.ACTIVE || !voiceEnabled)return@LaunchedEffect
  kotlinx.coroutines.coroutineScope {
   launch { while (isActive) { viewModel.receivePendingCheer(); delay(4_000) } }
   coordinator.cheerSignals.collect { viewModel.receivePendingCheer() }
  }
 }
 LaunchedEffect(snapshot.latestLocation?.capturedAtEpochMilliseconds,activityEventId){
  val p=snapshot.latestLocation?:return@LaunchedEffect
  // The Debug route clock can accelerate/jump; a newly emitted synthetic fix
  // was delivered now. Real GPS retains its original measurement timestamp.
  val measuredAt = if(BuildConfig.DEBUG && snapshot.runSimulation != null)
   Instant.ofEpochMilli(p.liveDeliveryEpochMilliseconds ?: return@LaunchedEffect)
   else Instant.ofEpochMilli(p.capturedAtEpochMilliseconds)
  if(snapshot.status==RecordingStatus.ACTIVE)coordinator.updateRecording(LiveLocation(measuredAt.toString(),p.latitude,p.longitude,p.altitudeMeters,p.horizontalAccuracyMeters,snapshot.elapsedSeconds.toInt(),snapshot.distanceMeters,snapshot.currentPaceSecondsPerKilometer),snapshot.currentPaceSecondsPerKilometer,activityEventId,isSimulated=BuildConfig.DEBUG && snapshot.runSimulation != null)
 }
 if(snapshot.status in setOf(RecordingStatus.ACTIVE, RecordingStatus.PAUSED)) {
  val voiceContexts = listOfNotNull(activityEventId?.let { VoiceContext("group", it) }, share?.takeIf { it.status == "active" }?.let { VoiceContext("cheer", it.id) })
  Box(Modifier.fillMaxSize().padding(start=12.dp, top=10.dp),contentAlignment=Alignment.TopStart) {
   LiveVoiceAccess(voiceContexts,snapshot.accountId,voiceEnabled,voiceModel,manualCheer={viewModel.receivePendingCheer(manual=true)},backgroundPlayback=true)
  }
 }
 if(snapshot.status==RecordingStatus.ACTIVE&&heard!=null)Box(Modifier.fillMaxSize().padding(horizontal=16.dp, vertical=54.dp),contentAlignment=Alignment.TopCenter){Surface(color=MaterialTheme.colorScheme.surface,shape=RoundedCornerShape(18.dp),shadowElevation=8.dp,modifier=Modifier.fillMaxWidth()){Row(Modifier.padding(12.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)){Text(stringResource(R.string.cheer_runner_heard_from,heard.senderName),Modifier.weight(1f),style=MaterialTheme.typography.bodyMedium);TextButton(onClick={voiceModel.reply(heard.shareId,heard.cheerId,heard.senderName,heard.senderId)}){Text(stringResource(R.string.voice_reply))};TextButton(onClick=viewModel::acknowledge){Text(stringResource(R.string.cheer_runner_acknowledge))};TextButton(onClick=viewModel::dismiss){Text(stringResource(R.string.cheer_runner_dismiss))}}}}
}

fun GroupRun.toSharedLiveRun()=SharedLiveRun(id=id,activityEventId=activityEventId,status=status,currentUserId=currentUserId,participants=participants.map{participant->SharedLiveParticipant(id=participant.id,userId=participant.userId,displayName=participant.displayName,status=participant.status,latitude=participant.lastLocation?.latitude,longitude=participant.lastLocation?.longitude,lastLocationAt=participant.lastLocationAt,accuracyMeters=participant.lastLocation?.accuracyM,elapsedSeconds=participant.lastActivitySnapshot?.elapsedSeconds?:0,distanceMeters=participant.lastActivitySnapshot?.distanceM?:0.0,paceSecondsPerKilometer=participant.lastActivitySnapshot?.paceSecondsPerKM)})
