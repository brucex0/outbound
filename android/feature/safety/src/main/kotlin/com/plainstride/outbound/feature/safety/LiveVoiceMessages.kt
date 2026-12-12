package com.plainstride.outbound.feature.safety

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.automirrored.outlined.Reply
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import com.plainstride.outbound.core.analytics.*
import com.plainstride.outbound.core.model.activity.LiveSpeechArbiter
import com.plainstride.outbound.feature.social.SocialAvatar
import com.plainstride.outbound.feature.social.SocialPerson
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.time.Instant
import java.util.UUID
import javax.inject.Inject

data class VoiceContext(val kind: String, val id: String)
data class InlineVoiceItem(val id:String,val roomId:String,val contextId:String,val kind:String,val sender:VoicePerson,val audience:String,val createdAt:Instant,val expiresAt:Instant,val bytes:ByteArray,val durationMs:Int,val original:Boolean)
data class InlineVoiceTarget(val roomId:String,val contextId:String,val kind:String,val peerId:String?,val name:String,val audience:String,val expiresAt:Instant)

/** Sole owner for original cheers, room audio, current card and a capture target frozen before permission. */
@HiltViewModel
class LiveVoiceViewModel @Inject constructor(val coordinator:LiveShareCoordinator,private val audio:LiveCheerAudioPlayer,private val analytics:ProductAnalytics,@ApplicationContext context:Context):ViewModel(){
 var unavailableRooms by mutableStateOf<Set<String>>(emptySet());private set
 var groupWaitingForRunner by mutableStateOf(false);private set
 var rooms by mutableStateOf<Map<String,VoiceRoom>>(emptyMap());private set
 var current by mutableStateOf<InlineVoiceItem?>(null);private set
 var outgoing by mutableStateOf<InlineVoiceTarget?>(null);private set
 var selectedParticipant by mutableStateOf<VoicePerson?>(null);private set
 var speaking by mutableStateOf<InlineVoiceItem?>(null);private set
 var recording by mutableStateOf(false);private set
 var permissionPending by mutableStateOf(false);private set
 var sending by mutableStateOf(false);private set
 var heartReady by mutableStateOf<Set<String>>(emptySet());private set
 var heartSelected by mutableStateOf<String?>(null);private set
 var feedback by mutableStateOf<Int?>(null)
 private var contexts=emptyList<VoiceContext>();private var accountId:String?=null
 private var generation=0L;private var foreground=true;private var backgroundPlayback=false
 private var voiceEnabled=true;private var queue by mutableStateOf(emptyList<InlineVoiceItem>())
 private var coachPresentation=false;private var coachBaselinePending=false;private val coachBaselineIds=mutableSetOf<String>();private val manualPlaybackIds=mutableSetOf<String>()
 val coachReplies get()=queue.filter{it.kind=="group"&&it.id in coachBaselineIds&&it.id !in suppressed&&it.id !in completed&&it.expiresAt>Instant.now()}
 fun playCoachReply(id:String){if(!busy&&voiceEnabled&&foreground){manualPlaybackIds.add(id);pump()}}
 private val suppressed=mutableMapOf<String,Instant>();private val receiptRetries=mutableMapOf<String,InlineVoiceItem>()
 private val completed=mutableMapOf<String,Instant>()
 private var permissionToken=UUID.randomUUID().toString()
 private var frozen:InlineVoiceTarget?=null;private var permissionLease:Long?=null
 private var receiptJob:Job?=null
 private var playback:Job?=null;private var playingId:String?=null
 private val capture=VoiceClipRecorder(context);private val refreshLock=Mutex()
 private val transports=mutableMapOf<String,AblySessionTransport>()
 val currentUserId get()=accountId
 val pinnedTarget get()=frozen
 val busy get()=frozen!=null||sending
 fun configure(values:List<VoiceContext>,account:String?,background:Boolean,coachMode:Boolean=false){
  if(accountId!=account){stop();accountId=account}
  else if(contexts!=values){
   val removed=contexts.filter{it !in values}
   if(removed.isNotEmpty()){
    generation++;receiptJob?.cancel();sending=false;playback?.cancel();speaking=null;capture.cancel();permissionLease?.let(LiveSpeechArbiter::endSocial);permissionLease=null;frozen=null;permissionPending=false;recording=false
    removed.forEach{context->
     rooms[context.kind]?.let{room->transports.remove(room.id)?.close();unavailableRooms=unavailableRooms-room.id}
     rooms=rooms-context.kind;queue=queue.filterNot{it.kind==context.kind&&it.contextId==context.id}
     receiptRetries.entries.removeAll{it.value.kind==context.kind&&it.value.contextId==context.id}
     current?.takeIf{it.kind==context.kind&&it.contextId==context.id}?.let{current=null}
     outgoing?.takeIf{it.kind==context.kind&&it.contextId==context.id}?.let{outgoing=null}
    }
   }
  }
  if(coachMode!=coachPresentation) {
   playback?.cancel()
   coachBaselinePending=coachMode
   coachBaselineIds.clear()
   manualPlaybackIds.clear()
  }
  coachPresentation=coachMode
  contexts=values;backgroundPlayback=background
  if(!foreground&&!backgroundPlayback)playback?.cancel()
 }
 fun setVoice(enabled:Boolean){if(voiceEnabled==enabled)return;voiceEnabled=enabled;if(!enabled){playback?.cancel();cancelRecording()}}
 fun setForeground(visible:Boolean){if(visible&&!foreground&&coachPresentation){coachBaselinePending=true;coachBaselineIds.clear();manualPlaybackIds.clear()};foreground=visible;if(!visible){cancelRecording();if(!backgroundPlayback)playback?.cancel()}else viewModelScope.launch{refresh()}}
 fun expire(){val now=Instant.now();suppressed.entries.removeAll{it.value<=now};completed.entries.removeAll{it.value<=now};receiptRetries.entries.removeAll{it.value.expiresAt<=now};heartReady=heartReady.intersect(suppressed.keys);queue=queue.filter{it.expiresAt>now&&it.id !in suppressed&&it.id !in completed&&it.roomId !in unavailableRooms};if(current?.expiresAt?.let{it<=now}==true&&!busy)current=null;if(outgoing?.expiresAt?.let{it<=now}==true)outgoing=null;if(frozen?.expiresAt?.let{it<=now}==true&&!sending)cancelRecording()}
 suspend fun refresh():Unit=refreshLock.withLock{
  if(!foreground&&!backgroundPlayback)return@withLock
  val revision=generation;val owner=accountId
  for(context in contexts){
   val result=coordinator.voiceContext(context.kind,context.id,owner);if(revision!=generation)return@withLock
   val room=result.getOrNull();if(context.kind=="group")groupWaitingForRunner=room==null&&(result.exceptionOrNull() as? SafetyRequestException)?.status==409;if(room==null){log("context",result.exceptionOrNull());handleReadFailure(context,result.exceptionOrNull());continue}
   rooms=rooms+(context.kind to room);unavailableRooms=unavailableRooms-room.id
   outgoing?.takeIf{it.roomId==room.id&&!valid(it)&&!busy}?.let{outgoing=null}
   if(frozen?.roomId==room.id&&frozen?.let{!valid(it)}==true&&!sending)cancelRecording()
   if(current?.roomId==room.id&&room.participants.none{it.id==current?.sender?.id})dismiss()
   if(room.id !in transports)transports[room.id]=coordinator.voiceRealtime(room.id){viewModelScope.launch{refresh()}}
   val feedResult=coordinator.voiceMessages(room.id,owner);if(revision!=generation)return@withLock
   val feed=feedResult.getOrNull();if(feed==null){log("fetch",feedResult.exceptionOrNull());handleReadFailure(context,feedResult.exceptionOrNull());continue}
   complete(feed.completed)
   var incoming=feed.messages.mapNotNull{m->runCatching{InlineVoiceItem(m.id,room.id,context.id,context.kind,m.sender,m.audience,Instant.parse(m.createdAt),Instant.parse(m.expiresAt),Base64.decode(m.audioBase64,Base64.DEFAULT),m.durationMs,false)}.onFailure{log("decode_payload",it)}.getOrNull()}
   if(context.kind=="group") {
    feed.completed.messageIds.forEach { coordinator.groupVoicePlayback.acknowledge(owner,GroupVoicePlaybackHistory.Receipt(room.id,it)) }
    val played=coordinator.groupVoicePlayback.playedIds(owner,room.id,Instant.now())
    incoming=incoming.filterNot { it.id in played }
   }
   if(context.kind=="cheer"&&room.isHost){val originalsResult=coordinator.voiceCheers(context.id,owner);if(revision!=generation)return@withLock;val originals=originalsResult.getOrNull()?.cheers;if(originals==null){log("fetch_cheers",originalsResult.exceptionOrNull());handleReadFailure(context,originalsResult.exceptionOrNull());continue};incoming=incoming+originals.mapNotNull{m->runCatching{val created=Instant.parse(m.createdAt);InlineVoiceItem(m.id,room.id,context.id,"cheer",VoicePerson(m.sender.id,m.sender.displayName,avatarUrl=m.sender.avatarUrl),"private",created,minOf(Instant.parse(room.expiresAt),created.plusSeconds(120)),Base64.decode(m.audioBase64,Base64.DEFAULT),m.durationMs,true)}.onFailure{log("decode_cheer",it)}.getOrNull()}}
   if(revision!=generation)return@withLock
   if(playingId!=null&&queue.any{it.roomId==room.id&&it.id==playingId}&&incoming.none{it.id==playingId})playback?.cancel()
   if(context.kind=="group" && coachPresentation && coachBaselinePending) {
    // The first successful feed is the missed-message baseline; client clock skew
    // cannot make preexisting messages autoplay when Coach opens.
    coachBaselineIds.addAll(incoming.map { it.id });coachBaselinePending=false
   }
   queue=queue.filter{it.roomId!=room.id}+incoming
  }
  retryReceipts()
  expire();pump()
 }
 private fun handleReadFailure(context:VoiceContext,error:Throwable?){
  val room=rooms[context.kind]?:return
  unavailableRooms=unavailableRooms+room.id;playback?.cancel()
  if(frozen?.roomId==room.id&&!sending)cancelRecording()
  if((error as? SafetyRequestException)?.status !in setOf(401,402,403,404,410))return
  rooms=rooms-context.kind;transports.remove(room.id)?.close();queue=queue.filterNot{it.roomId==room.id}
  if(current?.roomId==room.id)current=null;if(outgoing?.roomId==room.id)outgoing=null
 }
 private fun retryReceipts(){
  if(receiptJob?.isActive==true)return
  val revision=generation;val owner=accountId;val items=receiptRetries.values.toList()
  val groupReceipts=rooms["group"]?.takeIf { it.id !in unavailableRooms }?.let { coordinator.groupVoicePlayback.pending(owner,it.id,Instant.now()) }.orEmpty()
  receiptJob=viewModelScope.launch {
   for(item in items){if(item.expiresAt<=Instant.now())continue;val result=if(item.original)coordinator.voiceCheerPlayed(item.contextId,item.id,owner)else coordinator.voicePlayed(item.roomId,item.id,owner);if(revision!=generation)return@launch;if(result.isSuccess){receiptRetries.remove(item.id);heartReady=heartReady+item.id}else log("played_receipt",result.exceptionOrNull())}
   for(receipt in groupReceipts) {
    val result=coordinator.voicePlayed(receipt.roomId,receipt.messageId,owner)
    if(revision!=generation)return@launch
    if(result.isSuccess)coordinator.groupVoicePlayback.acknowledge(owner,receipt) else log("played_group_receipt",result.exceptionOrNull())
   }
  }
 }
 private fun pump(){
  if(busy||!voiceEnabled||(!foreground&&!backgroundPlayback)||playback?.isActive==true)return
  val item=queue.filter{it.expiresAt>Instant.now()&&it.id !in suppressed&&it.id !in completed&&it.roomId !in unavailableRooms&&(it.kind!="group"||!coachPresentation||it.id !in coachBaselineIds||it.id in manualPlaybackIds)}.minByOrNull{it.createdAt}?:return
  val revision=generation;playingId=item.id
  playback=viewModelScope.launch{
   try{
    val authorized=refreshLock.withLock {
     val room=coordinator.voiceContext(item.kind,item.contextId,accountId).getOrThrow()
     val exists=if(item.original)coordinator.voiceCheers(item.contextId,accountId).getOrThrow().cheers.any{it.id==item.id}else coordinator.voiceMessages(item.roomId,accountId).getOrThrow().messages.any{it.id==item.id}
     exists&&room.id==item.roomId&&room.participants.any{it.id==item.sender.id}
    }
    if(!authorized||revision!=generation||busy||!voiceEnabled||(!foreground&&!backgroundPlayback))return@launch
    val groupReceipt=if(item.kind=="group")GroupVoicePlaybackHistory.Receipt(item.roomId,item.id) else null
    if(groupReceipt!=null && item.id in coordinator.groupVoicePlayback.playedIds(accountId,item.roomId,Instant.now())) {
     suppressed[item.id]=item.expiresAt
     return@launch
    }
    val remaining=java.time.Duration.between(Instant.now(),item.expiresAt).toMillis();if(remaining<=0)return@launch
    val played=withTimeoutOrNull(remaining){audio.play(item.bytes){if(revision==generation&&!busy){current?.takeIf{it.id!=item.id}?.let{suppressed[it.id]=it.expiresAt};current=item;speaking=item;heartSelected=null}}}==true
    if(played&&revision==generation&&voiceEnabled) {
     suppressed[item.id]=item.expiresAt
     if(groupReceipt!=null)coordinator.groupVoicePlayback.record(accountId,groupReceipt,item.expiresAt) else receiptRetries[item.id]=item
     track("played",item.audience)
     if(item.original)analytics.record(AnalyticsEvent("live_voice_cheer_played",mapOf(AnalyticsProperty.CountBucket to "1")))
    }
   }catch(cancelled:CancellationException){throw cancelled}catch(error:Exception){log("play",error);if(revision==generation)handleReadFailure(VoiceContext(item.kind,item.contextId),error)}
   finally{if(revision==generation){playingId=null;speaking=null;viewModelScope.launch{delay(20);refresh()}}}
  }
 }
 fun replyTarget():InlineVoiceTarget?=current?.let{InlineVoiceTarget(it.roomId,it.contextId,it.kind,it.sender.id,it.sender.displayName,"private",rooms[it.kind]?.let{room->Instant.parse(room.expiresAt)}?:it.expiresAt)}
 fun choose(person:VoicePerson,room:VoiceRoom,broadcast:Boolean=false){if(busy)return;val latest=rooms[room.kind]?.takeIf{it.id==room.id}?:return;if(broadcast&&!latest.canBroadcast||!broadcast&&latest.participants.none{it.id==person.id})return;val context=contexts.firstOrNull{it.kind==room.kind}?:return;selectedParticipant=null;outgoing=InlineVoiceTarget(room.id,context.id,room.kind,if(broadcast)null else person.id,if(broadcast)"" else person.displayName,if(broadcast)"broadcast" else "private",Instant.parse(latest.expiresAt))}
 fun defaultTarget():InlineVoiceTarget?{
  val group=rooms["group"]
  group?.replyTargetId?.let { organizerId -> participantTarget(organizerId)?.let{return it} }
  val room=rooms["cheer"]?.takeIf{!it.isHost}?:return null;val peer=room.participants.firstOrNull()?:return null;val context=contexts.firstOrNull{it.kind=="cheer"}?:return null;return InlineVoiceTarget(room.id,context.id,"cheer",peer.id,peer.displayName,"private",Instant.parse(room.expiresAt))
 }
 fun participantTarget(userId:String):InlineVoiceTarget? {
  if(!voiceEnabled)return null
  val preferred=current?.takeIf{it.sender.id==userId}?.kind
  val room=rooms.values.sortedBy { if(it.kind==preferred)0 else if(it.kind=="group")1 else 2 }
   .firstOrNull{it.id !in unavailableRooms&&Instant.parse(it.expiresAt)>Instant.now()&&it.participants.any{person->person.id==userId}}?:return null
  val person=room.participants.first{it.id==userId}
  val context=contexts.firstOrNull{it.kind==room.kind}?:return null
  return InlineVoiceTarget(room.id,context.id,room.kind,person.id,person.displayName,"private",Instant.parse(room.expiresAt)).takeIf{valid(it)}
 }
 fun selectParticipant(person:VoicePerson){
  if(busy)return
  outgoing=null;selectedParticipant=person
  analytics.record(AnalyticsEvent("feature_exposed",mapOf(AnalyticsProperty.Feature to "group_participant_location_details",AnalyticsProperty.Result to "opened",AnalyticsProperty.SourceType to "participant_card")))
  if(person.id==accountId)return
  val available=participantTarget(person.id)!=null
  analytics.record(AnalyticsEvent("feature_exposed",mapOf(AnalyticsProperty.Feature to "group_participant_voice",AnalyticsProperty.Result to if(available)"available" else "unavailable",AnalyticsProperty.SourceType to "participant_card")))
  if(available)track("participant_selected","private")
 }
 fun closeParticipant(){selectedParticipant=null;cancelRecording();outgoing=null}
 fun trackSpeakingPromotion(){analytics.record(AnalyticsEvent("feature_exposed",mapOf(AnalyticsProperty.Feature to "group_participant_speaking",AnalyticsProperty.Result to "promoted",AnalyticsProperty.SourceType to "participant_strip")))}
 fun clearOutgoing(){if(!busy)outgoing=null}
 private fun valid(target:InlineVoiceTarget):Boolean{val room=rooms[target.kind]?:return false;return room.id !in unavailableRooms&&room.id==target.roomId&&target.expiresAt>Instant.now()&&Instant.parse(room.expiresAt)>Instant.now()&&if(target.audience=="broadcast")room.canBroadcast else room.participants.any{it.id==target.peerId}}
 fun pin(target:InlineVoiceTarget?):String?{
  if(target==null||busy||!foreground||!voiceEnabled||accountId!=coordinator.voiceAccountId||!valid(target))return null
  playback?.cancel();frozen=target;permissionPending=true
  permissionLease=LiveSpeechArbiter.beginSocial{Handler(Looper.getMainLooper()).post{cancelRecording()}}
  if(permissionLease==null){frozen=null;permissionPending=false;return null};permissionToken=UUID.randomUUID().toString();return permissionToken
 }
 fun permissionResult(granted:Boolean,token:String,fromPrompt:Boolean){if(token!=permissionToken)return;val target=frozen?:return;permissionLease?.let(LiveSpeechArbiter::endSocial);permissionLease=null
  if(!granted||!foreground||!voiceEnabled||!valid(target)||accountId!=coordinator.voiceAccountId){feedback=R.string.voice_microphone;cancelRecording();return}
  if(fromPrompt){feedback=R.string.voice_microphone_ready;cancelRecording();return}
  permissionPending=false;recording=capture.start(onLimit={finishRecording(true)},onCancel={recording=false;releaseCapture()});if(!recording){feedback=R.string.voice_record_failed;releaseCapture()}
 }
 fun finishRecording(send:Boolean){if(!recording){if(!sending)cancelRecording();return};recording=false;val target=frozen
  if(!send||target==null||!valid(target)){capture.cancel();releaseCapture();return};val clip=capture.finish()?:run{feedback=R.string.voice_record_failed;releaseCapture();return}
  sending=true;val revision=generation;val owner=accountId;val sendsCheer=target.kind=="cheer"&&rooms["cheer"]?.isHost==false
  viewModelScope.launch{
   try{
    val response=coordinator.sendVoice(target.roomId,VoiceUpload(UUID.randomUUID().toString(),target.audience,target.peerId,Base64.encodeToString(clip.bytes,Base64.NO_WRAP),clip.durationMs),owner).getOrThrow();if(revision==generation)complete(response.completed)
    if(revision==generation){feedback=R.string.voice_sent;track("sent",target.audience);if(sendsCheer)analytics.record(AnalyticsEvent("live_voice_cheer_sent",mapOf(AnalyticsProperty.Result to "success")))}
   }catch(cancelled:CancellationException){throw cancelled}catch(error:Exception){log("send",error);if(revision==generation){feedback=R.string.voice_send_failed;track("failed",target.audience);if(sendsCheer)analytics.record(AnalyticsEvent("live_voice_cheer_sent",mapOf(AnalyticsProperty.Result to "failure")))}}
   finally{if(revision==generation){sending=false;releaseCapture();refresh()}}
  }
 }
 fun cancelRecording(){if(sending||(frozen==null&&!recording&&!permissionPending))return;permissionToken=UUID.randomUUID().toString();capture.cancel();recording=false;permissionLease?.let(LiveSpeechArbiter::endSocial);permissionLease=null;releaseCapture()}
 private fun releaseCapture(){frozen=null;permissionPending=false;viewModelScope.launch{refresh()}}
 private fun complete(result:VoiceCompletion){val ids=(result.messageIds+result.cheerIds).toSet();ids.forEach{completed.putIfAbsent(it,queue.firstOrNull{item->item.id==it}?.expiresAt?:current?.takeIf{item->item.id==it}?.expiresAt?:Instant.now().plusSeconds(120))};queue.filter{it.id in ids}.forEach{suppressed[it.id]=it.expiresAt};queue=queue.filterNot{it.id in ids};current?.takeIf{it.id in ids}?.let{suppressed[it.id]=it.expiresAt;current=null}}
 fun dismiss(){current?.let{suppressed[it.id]=it.expiresAt};current=null}
 fun heart(){val item=current?.takeIf{it.original&&it.id in heartReady}?:return;val revision=generation;val owner=accountId;viewModelScope.launch{val result=coordinator.acknowledgeVoiceCheer(item.contextId,item.id,owner);if(revision!=generation)return@launch;analytics.record(AnalyticsEvent("live_voice_cheer_acknowledged",mapOf(AnalyticsProperty.Result to if(result.isSuccess)"success" else "failure")));if(result.isSuccess&&current?.id==item.id)heartSelected=item.id;else if(result.isFailure){log("heart",result.exceptionOrNull());feedback=R.string.voice_action_failed}}}
 fun leader(person:VoicePerson){val room=rooms["group"]?.takeIf{it.isHost&&!busy}?:return;val latest=room.participants.firstOrNull{it.id==person.id}?:return;val revision=generation;val owner=accountId;viewModelScope.launch{val result=coordinator.voiceLeader(room.id,latest.id,!latest.isLeader,owner);if(revision!=generation)return@launch;if(result.isSuccess){track("leader_changed","broadcast");refresh()}else{feedback=R.string.voice_action_failed;log("leader",result.exceptionOrNull())}}}
 fun stop(){groupWaitingForRunner=false;coachPresentation=false;coachBaselinePending=false;coachBaselineIds.clear();manualPlaybackIds.clear();selectedParticipant=null;speaking=null;generation++;permissionToken=UUID.randomUUID().toString();receiptJob?.cancel();contexts=emptyList();queue=emptyList();rooms=emptyMap();transports.values.forEach{it.close()};transports.clear();sending=false;playback?.cancel();capture.cancel();permissionLease?.let(LiveSpeechArbiter::endSocial);permissionLease=null;frozen=null;permissionPending=false;recording=false;contexts=emptyList();rooms=emptyMap();unavailableRooms=emptySet();queue=emptyList();current=null;outgoing=null;suppressed.clear();receiptRetries.clear();completed.clear();heartReady=emptySet();heartSelected=null}
 override fun onCleared(){stop()}
 private fun track(result:String,audience:String){analytics.record(AnalyticsEvent("live_voice_message",mapOf(AnalyticsProperty.Result to result,AnalyticsProperty.SelectionType to audience,AnalyticsProperty.SourceType to "inline")))}
 private fun log(operation:String,error:Throwable?){if(error !is CancellationException)android.util.Log.w("PlainstrideVoice","operation=$operation category=${(error as? SafetyRequestException)?.category?:error?.javaClass?.simpleName} status=${(error as? SafetyRequestException)?.status}")}
}

@Composable
fun LiveVoiceAccess(contexts:List<VoiceContext>,accountId:String?,voiceEnabled:Boolean=true,model:LiveVoiceViewModel=hiltViewModel(),backgroundPlayback:Boolean=false,renderContent:Boolean=true,coachMode:Boolean=false){
 SideEffect{model.setVoice(voiceEnabled)}
 LaunchedEffect(contexts,accountId,coachMode,backgroundPlayback){model.configure(contexts,accountId,backgroundPlayback,coachMode);var beat=0;while(isActive){model.expire();if(beat++%4==0)model.refresh();delay(1000)}}
 val lifecycle=LocalLifecycleOwner.current.lifecycle
 DisposableEffect(model,lifecycle){val observer=LifecycleEventObserver{_,event->if(event==Lifecycle.Event.ON_STOP)model.setForeground(false)else if(event==Lifecycle.Event.ON_START)model.setForeground(true)};lifecycle.addObserver(observer);onDispose{lifecycle.removeObserver(observer);model.stop()}}
 val context=LocalContext.current
 LaunchedEffect(model.feedback){model.feedback?.let{android.widget.Toast.makeText(context,it,android.widget.Toast.LENGTH_SHORT).show();model.feedback=null}}
 if(renderContent)LiveVoiceControls(model,voiceEnabled)
}

/** Rendering is separate from lifecycle/configuration so recording can place the card above its dashboard. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun GroupVoiceActions(model:LiveVoiceViewModel,voiceEnabled:Boolean=true,showRoster:Boolean=true,onParticipantChosen:(VoicePerson)->Unit={}) {
 FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp),verticalArrangement=Arrangement.spacedBy(4.dp)) {
  if(showRoster)LiveVoiceControls(model,voiceEnabled,showCard=false,useParticipantCards=true,onParticipantChosen=onParticipantChosen)
  model.rooms["group"]?.let { room ->
   if(room.canBroadcast)OutlinedButton({model.rooms["group"]?.takeIf{it.canBroadcast}?.let{model.choose(VoicePerson("",""),it,true)}},enabled=!model.busy&&voiceEnabled&&room.id !in model.unavailableRooms) {
    Icon(Icons.Outlined.Mic,null);Spacer(Modifier.width(8.dp));Text(stringResource(R.string.coach_voice_group))
   }
   room.replyTargetId?.let { organizerId ->
    room.participants.firstOrNull{it.id==organizerId}?.let { organizer ->
     TextButton({model.rooms["group"]?.participants?.firstOrNull{it.id==organizerId}?.let{model.selectParticipant(it);onParticipantChosen(it)}},enabled=!model.busy&&voiceEnabled&&model.participantTarget(organizerId)!=null) {
      Icon(Icons.AutoMirrored.Outlined.Reply,null);Spacer(Modifier.width(8.dp));Text(stringResource(R.string.coach_reply))
     }
    }
   }
  }
 }
}

@Composable
fun LiveVoiceControls(model:LiveVoiceViewModel,voiceEnabled:Boolean=true,showActions:Boolean=true,showCard:Boolean=true,useParticipantCards:Boolean=false,floatingActions:Boolean=false,onParticipantChosen:(VoicePerson)->Unit={},participantLocation:@Composable (VoicePerson)->Unit={}){
 if(showCard)DisposableEffect(model){onDispose{model.cancelRecording()}}
 var menu by remember{mutableStateOf(false)};var leaders by remember{mutableStateOf(false)}
 var menuRooms by remember{mutableStateOf(emptyList<VoiceRoom>())}
 Column(verticalArrangement=Arrangement.spacedBy(8.dp)){
  if(showCard)model.coachReplies.forEach { item ->
   TextButton({model.playCoachReply(item.id)},enabled=!model.busy&&voiceEnabled){Icon(Icons.Outlined.PlayArrow,null);Text(stringResource(R.string.coach_play_reply,item.sender.displayName))}
  }
  model.current?.takeIf{showCard && !useParticipantCards && model.outgoing==null}?.let{item->InlineVoiceCard(item,model.recording,model.permissionPending,model.sending,item.id in model.heartReady,model.heartSelected==item.id,model.outgoing==null,{model.pin(model.replyTarget())},model::permissionResult,{model.finishRecording(true)},model::cancelRecording,model::heart,model::dismiss,canRecord=voiceEnabled&&item.roomId !in model.unavailableRooms)}
  model.selectedParticipant?.takeIf{showCard&&useParticipantCards}?.let{person->
   ParticipantVoiceCard(person,model,voiceEnabled){participantLocation(person)}
  }
  Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
   if(showActions&&model.rooms.isNotEmpty())Box{
    Surface(shape=androidx.compose.foundation.shape.CircleShape,color=if(floatingActions)MaterialTheme.colorScheme.secondaryContainer else androidx.compose.ui.graphics.Color.Transparent,contentColor=if(floatingActions)MaterialTheme.colorScheme.onSecondaryContainer else MaterialTheme.colorScheme.onSurface){
     IconButton({menuRooms=model.rooms.values.toList();leaders=false;menu=true},enabled=!model.busy){Icon(Icons.Outlined.People,stringResource(R.string.voice_choose_runner))}
    }
    DropdownMenu(menu,{menu=false;leaders=false}){
     menuRooms.filter{!leaders||it.kind=="group"}.forEach{room->room.participants.forEach{person->DropdownMenuItem(text={Text(person.displayName+if(leaders&&person.isLeader)" ✓" else "")},onClick={val latest=model.rooms[room.kind]?.takeIf{it.id==room.id}?.participants?.firstOrNull{it.id==person.id};if(latest!=null){if(leaders)model.leader(latest)else if(useParticipantCards){model.selectParticipant(latest);onParticipantChosen(latest)}else model.choose(latest,room)};menu=false})}
      if(!leaders&&room.canBroadcast)DropdownMenuItem(text={Text(stringResource(R.string.voice_audience_all))},onClick={model.choose(VoicePerson("",""),room,true);menu=false})
      if(!leaders&&room.kind=="group"&&room.isHost)DropdownMenuItem(text={Text(stringResource(R.string.voice_leaders))},onClick={leaders=true})
     }
    }
   }
   val target=if(!showCard||(useParticipantCards&&model.selectedParticipant!=null))null else model.outgoing?:if(model.current==null)model.pinnedTarget?:model.defaultTarget()else null
   target?.let{Column(Modifier.weight(1f)){Text(if(it.audience=="broadcast")stringResource(R.string.voice_audience_all)else it.name,style=MaterialTheme.typography.bodyMedium);if(model.busy)Text(stringResource(if(model.sending)R.string.voice_sending else if(model.permissionPending)R.string.voice_permission_pending else R.string.voice_recording),Modifier.semantics{liveRegion=LiveRegionMode.Polite},style=MaterialTheme.typography.bodySmall)};InlineVoiceMic(model.recording,model.permissionPending,model.sending,{model.pin(it)},model::permissionResult,{model.finishRecording(true)},model::cancelRecording,enabled=voiceEnabled&&it.roomId !in model.unavailableRooms);if(model.outgoing!=null)IconButton(if(useParticipantCards)model::closeParticipant else model::clearOutgoing,enabled=useParticipantCards||!model.busy){Icon(Icons.Outlined.Close,stringResource(R.string.voice_cancel))}}
  }
 }
}

@Composable
fun ParticipantVoiceCard(person:VoicePerson,model:LiveVoiceViewModel,voiceEnabled:Boolean,location:@Composable ()->Unit){
 DisposableEffect(model){onDispose{model.cancelRecording()}}
 val target=model.pinnedTarget?:model.participantTarget(person.id)
 ParticipantVoiceCardContent(person,model.speaking?.sender?.id==person.id,model::closeParticipant,location) {
  if(person.id!=model.currentUserId)Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
   if(target!=null){
    Text(stringResource(if(model.sending)R.string.voice_sending else if(model.permissionPending)R.string.voice_permission_pending else if(model.recording)R.string.voice_recording else R.string.voice_hold),Modifier.weight(1f).semantics{liveRegion=LiveRegionMode.Polite},style=MaterialTheme.typography.bodySmall)
    InlineVoiceMic(model.recording,model.permissionPending,model.sending,{model.pin(target)},model::permissionResult,{model.finishRecording(true)},model::cancelRecording,enabled=voiceEnabled&&model.participantTarget(person.id)!=null)
   }else Text(stringResource(R.string.voice_unavailable),Modifier.weight(1f),style=MaterialTheme.typography.bodySmall)
   model.current?.takeIf{it.sender.id==person.id&&it.original}?.let{item->IconButton(model::heart,enabled=item.id in model.heartReady){Icon(if(model.heartSelected==item.id)Icons.Outlined.Favorite else Icons.Outlined.FavoriteBorder,stringResource(R.string.voice_heart))}}
  }
 }
}

/** Shared production card renderer; callbacks keep synthetic UI checks free of account/network state. */
@Composable
fun ParticipantVoiceCardContent(person:VoicePerson,speaking:Boolean,onClose:()->Unit,location:@Composable ()->Unit,voice:@Composable ()->Unit){
 Surface(shape=MaterialTheme.shapes.large,color=MaterialTheme.colorScheme.surfaceContainer){
  Column(Modifier.padding(12.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
   Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
    SocialAvatar(SocialPerson(person.id,person.displayName,avatarUrl=person.avatarUrl),28.dp,Modifier.clearAndSetSemantics{})
    Text(person.displayName,Modifier.weight(1f),style=MaterialTheme.typography.titleSmall)
    if (speaking) com.plainstride.outbound.core.designsystem.GroupSpeakingWaveform(
        stringResource(R.string.voice_speaking), Modifier.size(24.dp),
    )
    IconButton(onClose){Icon(Icons.Outlined.Close,stringResource(R.string.voice_cancel))}
   }
   location()
   voice()
  }
 }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun InlineVoiceCard(item:InlineVoiceItem,recording:Boolean,pending:Boolean,sending:Boolean,heartEnabled:Boolean,heartSelected:Boolean,replyEnabled:Boolean,pin:()->String?,permission:(Boolean,String,Boolean)->Unit,send:()->Unit,cancel:()->Unit,heart:()->Unit,dismiss:()->Unit,canRecord:Boolean=true){
 Surface(shape=MaterialTheme.shapes.large,color=MaterialTheme.colorScheme.surfaceContainer){Column{
  FlowRow(Modifier.fillMaxWidth().padding(12.dp),horizontalArrangement=Arrangement.spacedBy(8.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){
   Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){SocialAvatar(SocialPerson(item.sender.id,item.sender.displayName,avatarUrl=item.sender.avatarUrl),36.dp,Modifier.clearAndSetSemantics{});Text(item.sender.displayName,style=MaterialTheme.typography.titleSmall)}
   Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){Icon(Icons.Outlined.GraphicEq,stringResource(R.string.voice_title));if(replyEnabled)InlineVoiceMic(recording,pending,sending,pin,permission,send,cancel,enabled=canRecord);if(item.original)IconButton(heart,enabled=heartEnabled){Icon(if(heartSelected)Icons.Outlined.Favorite else Icons.Outlined.FavoriteBorder,stringResource(R.string.voice_heart))};IconButton(dismiss,enabled=!recording&&!pending&&!sending){Icon(Icons.Outlined.Close,stringResource(R.string.cheer_runner_dismiss))}}
  }
  if(recording||pending||sending)Text(stringResource(if(sending)R.string.voice_sending else if(pending)R.string.voice_permission_pending else R.string.voice_recording),Modifier.padding(horizontal=12.dp,vertical=4.dp).semantics{liveRegion=LiveRegionMode.Polite},style=MaterialTheme.typography.bodySmall)
 }}
}

@Composable
fun InlineVoiceMic(recording:Boolean,pending:Boolean,sending:Boolean,pin:()->String?,permission:(Boolean,String,Boolean)->Unit,send:()->Unit,cancel:()->Unit,enabled:Boolean=true){
 val context=LocalContext.current
 val currentPin by rememberUpdatedState(pin);val currentPermission by rememberUpdatedState(permission);val currentSend by rememberUpdatedState(send);val currentCancel by rememberUpdatedState(cancel)
 var launchedToken by remember { mutableStateOf<String?>(null) }
 val launcher=rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()){granted->launchedToken?.let{currentPermission(granted,it,true)};launchedToken=null}
 val start={currentPin()?.let{token->if(context.checkSelfPermission(Manifest.permission.RECORD_AUDIO)==PackageManager.PERMISSION_GRANTED)currentPermission(true,token,false)else{launchedToken=token;launcher.launch(Manifest.permission.RECORD_AUDIO)}};Unit}
 val currentStart by rememberUpdatedState(start)
 val label=stringResource(if(sending)R.string.voice_sending else if(pending)R.string.voice_permission_pending else if(recording)R.string.voice_release else R.string.voice_hold)
 val cancelLabel=stringResource(R.string.voice_cancel)
 Surface(shape=MaterialTheme.shapes.large,color=MaterialTheme.colorScheme.surfaceContainerHighest,modifier=Modifier.heightIn(min=48.dp).widthIn(min=48.dp).semantics(mergeDescendants=true){contentDescription=label;role=Role.Button;if(sending||!enabled)disabled();onClick{if(sending||!enabled)false else{if(recording)currentSend()else currentStart();true}};customActions=listOf(CustomAccessibilityAction(cancelLabel){currentCancel();true})}.pointerInput(sending,enabled){if(!sending&&enabled)awaitEachGesture{val down=awaitFirstDown();currentStart();var cancelled=false;while(true){val change=awaitPointerEvent().changes.firstOrNull{it.id==down.id};if(change==null){cancelled=true;break};if((change.position-down.position).getDistance()>70.dp.toPx()){cancelled=true;currentCancel();break};if(!change.pressed)break};if(cancelled)currentCancel()else currentSend()}}){Row(Modifier.padding(horizontal=12.dp),verticalAlignment=Alignment.CenterVertically){Icon(if(recording)Icons.Outlined.GraphicEq else Icons.Outlined.Mic,null)}}
}

/** GPS details are independent of canonical voice eligibility. */
@Composable
fun ParticipantLocationDetails(userId:String,run:GroupRun?){
 var now by remember(run?.id){mutableStateOf(Instant.now())}
 LaunchedEffect(run?.id){while(isActive){now=Instant.now();delay(1000)}}
 val person=run?.participants?.firstOrNull{it.userId==userId&&it.status!="left"}
 val age=person?.lastLocationAt?.let{runCatching{java.time.Duration.between(Instant.parse(it),now).seconds.coerceAtLeast(0)}.getOrNull()}
 val status=when{
  person==null||person.status !in setOf("active","stale")->stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_not_sharing)
  person.lastLocation==null->stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_waiting)
  person.status=="stale"||(age?:0)>15->stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_stale,voiceLocationAge(age?:0))
  else->stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_recent,voiceLocationAge(age?:0))
 }
 val accuracy=person?.lastLocation?.accuracyM?.takeIf{it.isFinite()&&it>=0}?.let{stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_accuracy,it.toInt())}
 Text(listOfNotNull(status,accuracy).joinToString(" · "),style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)
}

private fun voiceLocationAge(seconds:Long):String = if(seconds>=3600)"%d:%02d:%02d".format(seconds/3600,(seconds%3600)/60,seconds%60) else "%d:%02d".format(seconds/60,seconds%60)
