package com.plainstride.outbound.feature.safety

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import android.util.Log
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import com.plainstride.outbound.feature.social.SocialPerson
import com.plainstride.outbound.feature.social.isRoomOpen
import com.google.gson.JsonElement
import org.json.JSONObject
import java.time.Instant

@HiltViewModel class SafetySettingsViewModel @Inject constructor(
 private val contacts:TrustedContactStore,
 private val liveShare:LiveShareCoordinator,
 private val analytics:com.plainstride.outbound.core.analytics.ProductAnalytics,
):ViewModel(){
 private val mutableContacts=MutableStateFlow<List<TrustedContact>>(emptyList());val trustedContacts=mutableContacts.asStateFlow()
 private val mutableDefaultSharing=MutableStateFlow(false);val sharesWithTrustedContactsByDefault=mutableDefaultSharing.asStateFlow()
 val activeShare=liveShare.active
 private val mutableRoomErrors=kotlinx.coroutines.flow.MutableSharedFlow<Unit>(extraBufferCapacity=1);val roomErrors=mutableRoomErrors.asSharedFlow()
 private val mutableGroupDetail=MutableStateFlow<GroupRun?>(null);val groupDetail=mutableGroupDetail.asStateFlow()
 private val mutableGroupDetailLoading=MutableStateFlow(false);val groupDetailLoading=mutableGroupDetailLoading.asStateFlow()
 val eventRoom=liveShare.eventRoom
 val eventInvitation=liveShare.eventInvitation
 val groupRun=liveShare.group
 init {
  viewModelScope.launch {
   liveShare.groupLocationsExpired.collect { id ->
    mutableGroupDetail.value?.takeIf { it.id==id }?.let { mutableGroupDetail.value=it.withoutGroupLocations() }
   }
  }
 }
 val groupJoining=liveShare.groupJoining
 val selectedRecipientIds=liveShare.selectedRecipientIds
 private val mutableFollower=MutableStateFlow<InvitedLiveShare?>(null);val follower=mutableFollower.asStateFlow()
 private val mutableFollowerTrack=MutableStateFlow<List<LiveRoutePoint>>(emptyList());val followerTrack=mutableFollowerTrack.asStateFlow()
 private val mutableFollowerLoading=MutableStateFlow(false);val followerLoading=mutableFollowerLoading.asStateFlow()
 private val mutableFollowerMessage=MutableStateFlow<String?>(null);val followerMessage=mutableFollowerMessage.asStateFlow()
 private var connectionNames:Map<String,String> = emptyMap()
 private var activeAccountId:String?=null
 private var followerRefreshJob:Job?=null
 private var followerTrackShareId:String?=null


 /** Server pulls (screen open / account change) flow through here so the list survives reinstall. */
 fun onAccountActivated(accountId:String?){
  if(activeAccountId!=null && activeAccountId!=accountId)stopWatchingLiveShare()
  activeAccountId=accountId
  connectionNames=emptyMap()
  mutableFollower.value=null;mutableFollowerTrack.value=emptyList();mutableGroupDetail.value=null
  mutableContacts.value=emptyList()
  mutableDefaultSharing.value=false
  if(accountId==null)return
  viewModelScope.launch {
   val defaultSharing=contacts.sharesWithTrustedContactsByDefault(accountId)
   contacts.pull(accountId)
   if(activeAccountId!=accountId)return@launch
   mutableDefaultSharing.value=defaultSharing
   reload()
  }
 }

 /** Fresh connection roster so cached rows can be re-labelled after a reinstall. */
 fun onConnectionsUpdated(people:List<SocialPerson>){connectionNames=people.associate{it.id to it.displayName};reload()}

 fun add(contact:TrustedContact)=viewModelScope.launch{
  val account=activeAccountId?:return@launch
  val makeDefault=mutableContacts.value.isEmpty()
  contacts.save(account,if(makeDefault)contact.copy(isDefault=true)else contact)
  contacts.push(account)
  reload()
 }
 fun remove(contact:TrustedContact)=viewModelScope.launch{val account=activeAccountId?:return@launch;contacts.remove(account,contact.id);contacts.push(account);reload()}
 fun setTrusted(person:SocialPerson,isTrusted:Boolean)=viewModelScope.launch{
  val account=activeAccountId?:return@launch
  if(isTrusted)contacts.save(account,TrustedContact(person.id,person.displayName,false)) else contacts.remove(account,person.id)
  contacts.push(account)
  reload()
  analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("preference_changed",mapOf(
   com.plainstride.outbound.core.analytics.AnalyticsProperty.ChangeType to "trusted_contact",
   com.plainstride.outbound.core.analytics.AnalyticsProperty.SelectionType to if(isTrusted)"added" else "removed",
  )))
 }
 fun setSharesWithTrustedContactsByDefault(enabled:Boolean)=viewModelScope.launch{
  val accountId=activeAccountId?:return@launch
  if(enabled&&mutableContacts.value.isEmpty())return@launch
  contacts.setSharesWithTrustedContactsByDefault(accountId,enabled)
  if(activeAccountId!=accountId)return@launch
  mutableDefaultSharing.value=enabled
  analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("preference_changed",mapOf(
   com.plainstride.outbound.core.analytics.AnalyticsProperty.ChangeType to "trusted_contacts_default_share",
   com.plainstride.outbound.core.analytics.AnalyticsProperty.SelectionType to if(enabled)"on" else "off",
  )))
 }
 fun arm(){val account=activeAccountId?:return;val ids=mutableContacts.value.map{it.id};if(ids.isNotEmpty())liveShare.arm(account,CreateLiveShareRequest(recipientUserIds=ids))}
 fun applyTrustedContactDefault(accountId:String?){
  if(accountId==null || activeAccountId!=accountId)return
  liveShare.applyDefaultRecipients(accountId,if(mutableDefaultSharing.value)mutableContacts.value.map{it.id}else emptyList())
 }
 suspend fun configureCheerRecipients(ids:Set<String>):Boolean {
  val account=activeAccountId?:return false
  val result = liveShare.configureLiveRecipients(account,ids.toList())
  result.onFailure { Log.w(REALTIME_TAG,"live_share_reconfigure failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}") }
  return result.isSuccess
 }
 fun trackGroupInviteShared() { analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("group_run_invite_shared",mapOf(com.plainstride.outbound.core.analytics.AnalyticsProperty.ParticipantCountBucket to when(liveShare.group.value?.participants?.size?:0){0->"0";1->"1";in 2..3->"2_3";in 4..7->"4_7";else->"8_plus"}))) }
 // This ViewModel belongs to the navigation entry, so recomposition and account
 // metadata hydration cannot repeat the explicit hosting action in one opening.
 private val mutableDirectInvite=MutableStateFlow(DirectInvitePhase.Preparing)
 val directInvite=mutableDirectInvite.asStateFlow()
 private var directInviteOpened=false
 private var directInviteJob:Job?=null
 fun openDirectInvite(title:String,preferredEventId:String?=null) {
  if(directInviteOpened)return
  directInviteOpened=true
  analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("feature_exposed",mapOf(
   com.plainstride.outbound.core.analytics.AnalyticsProperty.Feature to "run_together_direct_invite",
   com.plainstride.outbound.core.analytics.AnalyticsProperty.Result to "opened",
  )))
  prepareDirectInvite(title,preferredEventId,allowCreate=false)
 }
 private var directInviteSharesLocation=false
 private var directInviteCreationAuthorized=false
 fun startDirectInvite(title:String,sharesLocation:Boolean) {
  directInviteCreationAuthorized=true
  directInviteSharesLocation=sharesLocation
  trackDirectInviteLocation(sharesLocation)
  prepareDirectInvite(title,allowCreate=true)
 }
 fun retryDirectInvite(title:String,preferredEventId:String?) {
  val existingEventId=liveShare.eventRoom.value?.takeIf { it.isRoomOpen && it.capabilities.canInvite }?.id
  prepareDirectInvite(title,existingEventId ?: preferredEventId,allowCreate=directInviteCreationAuthorized || existingEventId!=null)
 }
 fun trackDirectInvitePlanLater() { analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("group_run_setup_choice_selected",mapOf(com.plainstride.outbound.core.analytics.AnalyticsProperty.EntrySource to "run_together_setup",com.plainstride.outbound.core.analytics.AnalyticsProperty.SelectionType to "plan_for_later"))) }
 fun trackDirectInviteLocation(enabled:Boolean) {
  analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("group_run_setup_choice_selected",mapOf(
   com.plainstride.outbound.core.analytics.AnalyticsProperty.EntrySource to "run_together_setup",
   com.plainstride.outbound.core.analytics.AnalyticsProperty.SelectionType to if(enabled)"share_location_on" else "share_location_off",
  )))
 }
 fun setDirectInviteSharing(eventId:String,enabled:Boolean) {
  if(directInviteJob?.isActive==true || liveShare.groupJoining.value || mutableDirectInvite.value!=DirectInvitePhase.Ready)return
  val event=liveShare.eventRoom.value
  val run=liveShare.group.value?.takeIf { event==null || it.activityEventId==event.id }
  if((event?.id?:run?.activityEventId)!=eventId || (event?.capabilities?:run?.capabilities)?.directInvite!=true)return
  trackDirectInviteLocation(enabled)
  if(enabled)shareDirectInviteMap(eventId) else stopGroupSharing()
 }
 private fun prepareDirectInvite(title:String,preferredEventId:String?=null,allowCreate:Boolean) {
  if(directInviteJob?.isActive==true || mutableDirectInvite.value==DirectInvitePhase.Closed)return
  mutableDirectInvite.value=DirectInvitePhase.Preparing
  directInviteJob=viewModelScope.launch {
   // Another explicit opt-in owns any in-flight join; reuse its settled state.
   liveShare.groupJoining.first { !it }
   val result=liveShare.prepareDirectInvite(title,preferredEventId,directInviteSharesLocation,allowCreate)
   result.onFailure {
    Log.w(REALTIME_TAG,"direct_invite_prepare failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}")
    // A no-room failure already has a persistent explanation and Retry. Toast
    // only when an existing invitation makes the preparation failure invisible.
    val room=liveShare.eventRoom.value
    if(room?.isRoomOpen==true && (liveShare.eventInvitation.value!=null || liveShare.group.value?.takeIf { it.activityEventId==room.id }?.inviteURL!=null))mutableRoomErrors.tryEmit(Unit)
   }
   mutableDirectInvite.value=if(result.isSuccess)DirectInvitePhase.Ready
    else if(!allowCreate && result.exceptionOrNull()?.message=="room_unavailable")DirectInvitePhase.Idle
    else DirectInvitePhase.Failed
  }
 }
 fun leaveDirectInvite(expectedEventId:String) {
  if(directInviteJob?.isActive==true || liveShare.groupJoining.value || mutableDirectInvite.value in setOf(DirectInvitePhase.Preparing,DirectInvitePhase.Stopping,DirectInvitePhase.Closed))return
  val event=liveShare.eventRoom.value
  val run=liveShare.group.value?.takeIf { event==null || it.activityEventId==event.id }
  if((event?.id?:run?.activityEventId)!=expectedEventId)return
  val capabilities=event?.capabilities?:run?.capabilities?:return
  val direct=capabilities.directInvite
  mutableDirectInvite.value=DirectInvitePhase.Stopping
  directInviteJob=viewModelScope.launch {
   val result=if(capabilities.canClose&&direct)liveShare.closeEventRoom()
    else if(direct)liveShare.leaveEventRoom()
    else liveShare.leaveGroupRun(false)
   result.onFailure {
    Log.w(REALTIME_TAG,"direct_invite_leave_close failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}")
    mutableRoomErrors.tryEmit(Unit)
   }
   mutableDirectInvite.value=if(result.isSuccess&&direct)DirectInvitePhase.Closed else DirectInvitePhase.Ready
  }
 }
 fun shareDirectInviteMap(expectedEventId:String) {
  if(directInviteJob?.isActive==true || liveShare.groupJoining.value || mutableDirectInvite.value in setOf(DirectInvitePhase.Preparing,DirectInvitePhase.Stopping,DirectInvitePhase.Closed))return
  val event=liveShare.eventRoom.value
  val run=liveShare.group.value?.takeIf { event==null || it.activityEventId==event.id }
  if((event?.id?:run?.activityEventId)!=expectedEventId || event?.isRoomOpen==false || (event?.capabilities?:run?.capabilities)?.mapJoin!=true)return
  joinActivityGroupRun(expectedEventId)
 }
 fun createGroup(title:String)=viewModelScope.launch{liveShare.createAdhocEvent(title).onFailure{Log.w(REALTIME_TAG,"adhoc_event_create failed type=${it.javaClass.simpleName}");mutableRoomErrors.tryEmit(Unit)}}
 fun joinGroup(invite:String)=viewModelScope.launch{liveShare.acceptEventInvite(invite).onFailure{Log.w(REALTIME_TAG,"event_invite_accept failed type=${it.javaClass.simpleName}");mutableRoomErrors.tryEmit(Unit)}}
 fun openGroup(id:String)=viewModelScope.launch{
  mutableGroupDetail.value=liveShare.cachedGroupRun(id)
  mutableGroupDetailLoading.value=true
  liveShare.groupRunDetail(id).onSuccess{mutableGroupDetail.value=it}.onFailure{
   if((it as? SafetyRequestException)?.status in setOf(403,404))mutableGroupDetail.value=null
   Log.w(REALTIME_TAG,"group_detail_load failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}")
  }
  analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("group_run_detail_loaded",mapOf(
   com.plainstride.outbound.core.analytics.AnalyticsProperty.Result to if(mutableGroupDetail.value!=null)"success" else "failure",
  )))
  mutableGroupDetailLoading.value=false
 }
 fun leaveGroupDetail(id:String,onComplete:(Boolean)->Unit)=viewModelScope.launch{
  val result=liveShare.leaveGroupRun(id,false)
  result.onFailure{Log.w(REALTIME_TAG,"group_detail_leave failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}")}
  analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("group_run_leave_result",mapOf(com.plainstride.outbound.core.analytics.AnalyticsProperty.Result to if(result.isSuccess)"success" else "failure")))
  onComplete(result.isSuccess)
 }
 fun refreshGroup(id:String)=viewModelScope.launch{liveShare.groupRun(id)}
 fun joinActivityGroupRun(activityEventId:String)=viewModelScope.launch{liveShare.requestActivityMapSharing(activityEventId).onFailure{mutableRoomErrors.tryEmit(Unit)}}
 fun isSharingEvent(activityEventId:String)=liveShare.isSharingEvent(activityEventId)
 fun hasDifferentActiveGroup(activityEventId:String)=liveShare.hasDifferentActiveGroup(activityEventId)
 fun stopGroupSharing()=viewModelScope.launch{liveShare.leaveGroupRun(false)}
 fun openLiveShare(id:String,entrySource:String="notification") {
  if(BuildConfig.DEBUG) Log.d(REALTIME_TAG,"follower_open_requested")
  if(followerTrackShareId!=id){followerTrackShareId=id;mutableFollowerTrack.value=emptyList()}
  if(mutableFollower.value?.id!=id) {
   mutableFollower.value=liveShare.cachedInvitedShare(id)
   mutableFollower.value?.let(::seedFollowerTrack)
  }
  followerRefreshJob?.cancel()
  followerRefreshJob=null
  viewModelScope.launch {
   mutableFollowerMessage.value=null
   mutableFollowerLoading.value=mutableFollower.value?.id!=id
   liveShare.invitedShare(id).onSuccess { initial ->
    analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("live_cheer_follower_opened",mapOf(com.plainstride.outbound.core.analytics.AnalyticsProperty.EntrySource to entrySource,com.plainstride.outbound.core.analytics.AnalyticsProperty.SelectionType to if(initial.status=="active")"current_pace" else "average_pace")))
    mutableFollower.value=initial
    seedFollowerTrack(initial)
    if(BuildConfig.DEBUG) Log.d(REALTIME_TAG,"follower_snapshot_loaded active=${initial.status=="active"} has_location=${initial.lastLocation!=null}")
    if(initial.status=="active") {
     liveShare.watchFollower(
      id=id,
      onEvent={name,data ->
       when(name) {
        "location" -> applyFollowerLocation(data)
        "cheer.available" -> viewModelScope.launch { refreshFollowerSnapshot(id) }
       }
      },
      onChannelAttached={viewModelScope.launch { refreshFollowerSnapshot(id) }},
     )
     followerRefreshJob=viewModelScope.launch {
      while(mutableFollower.value?.id==id&&mutableFollower.value?.status=="active") {
       delay(FOLLOWER_REFRESH_INTERVAL_MS)
       if(mutableFollower.value?.id!=id||mutableFollower.value?.status!="active") break
       refreshFollowerSnapshot(id)
      }
     }
    } else {
     liveShare.stopWatchingFollower()
    }
   }.onFailure {
    if((it as? SafetyRequestException)?.status in setOf(403,404)) mutableFollower.value=null
    Log.w(REALTIME_TAG,"follower_snapshot_load_failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}")
    if(mutableFollower.value?.id!=id) mutableFollowerMessage.value="load_failed"
   }
   mutableFollowerLoading.value=false
  }
 }

 fun stopWatchingLiveShare() {
  followerRefreshJob?.cancel()
  followerRefreshJob=null
  liveShare.stopWatchingFollower()
 }

 private suspend fun refreshFollowerSnapshot(id:String) {
  liveShare.invitedShare(id).onSuccess { refreshed ->
   val current=mutableFollower.value
   if(current?.id!=id) return@onSuccess
   val newerOrEqual=isAtLeastAsRecent(refreshed.lastLocationAt,current.lastLocationAt)
   if(BuildConfig.DEBUG) Log.d(REALTIME_TAG,"follower_snapshot_received active=${refreshed.status=="active"} has_location=${refreshed.lastLocation!=null} location_is_at_least_as_recent=$newerOrEqual")
   if(refreshed.status!="active"||current.status!="active"||
    newerOrEqual) {
    mutableFollower.value=refreshed
    refreshed.lastLocation?.let(::appendFollowerTrack)
    if(refreshed.status!="active") liveShare.stopWatchingFollower()
   }
  }.onFailure { if(BuildConfig.DEBUG) Log.e(REALTIME_TAG,"follower_snapshot_refresh_failed error=${it.javaClass.simpleName}") }
 }

 private fun applyFollowerLocation(value:Any?) {
  val payload=when(value) {
   is Map<*,*> -> value
   is JSONObject -> value
   is String -> runCatching { JSONObject(value) }.getOrNull()
   is JsonElement -> value.takeIf { it.isJsonObject }?.let { runCatching { JSONObject(it.toString()) }.getOrNull() }
   else -> null
  } ?: run { if(BuildConfig.DEBUG) Log.w(REALTIME_TAG,"follower_location_rejected reason=unsupported_payload type=${value?.javaClass?.simpleName ?: "null"}");return }
  fun field(name:String):Any?=when(payload) {
   is Map<*,*> -> payload[name]
   is JSONObject -> payload.opt(name)
   else -> null
  }
  fun number(name:String):Double?=when(val field=field(name)) {
   is Number -> field.toDouble()
   is String -> field.toDoubleOrNull()
   else -> null
  }
  val old=mutableFollower.value?:return
  val latitude=number("latitude")?:run { if(BuildConfig.DEBUG) Log.w(REALTIME_TAG,"follower_location_rejected reason=missing_latitude");return }
  val longitude=number("longitude")?:run { if(BuildConfig.DEBUG) Log.w(REALTIME_TAG,"follower_location_rejected reason=missing_longitude");return }
  val recordedAt=field("recordedAt") as? String?:run { if(BuildConfig.DEBUG) Log.w(REALTIME_TAG,"follower_location_rejected reason=missing_recorded_at");return }
  if(!isAtLeastAsRecent(recordedAt,old.lastLocationAt)) {
   if(BuildConfig.DEBUG) Log.d(REALTIME_TAG,"follower_location_ignored reason=older_than_current")
   return
  }
  mutableFollower.value=old.copy(
   lastLocation=LiveRoutePoint(recordedAt,latitude,longitude),
   lastLocationAt=recordedAt,
   elapsedSeconds=number("elapsedSeconds")?.toInt()?:old.elapsedSeconds,
   distanceM=number("distanceM")?:old.distanceM,
   currentPaceSecsPerKm=number("currentPaceSecsPerKm"),
   heartRate=number("heartRate")?.toInt(),
  )
  appendFollowerTrack(LiveRoutePoint(recordedAt,latitude,longitude))
  if(BuildConfig.DEBUG) Log.d(REALTIME_TAG,"follower_location_applied route_points=${mutableFollowerTrack.value.size}")
 }

 private fun seedFollowerTrack(share:InvitedLiveShare) {
  val current=mutableFollowerTrack.value
  if(current.isEmpty()) mutableFollowerTrack.value=share.routePreview.takeLast(MAX_FOLLOWER_ROUTE_POINTS)
  share.lastLocation?.let(::appendFollowerTrack)
 }

 private fun appendFollowerTrack(point:LiveRoutePoint) {
  val current=mutableFollowerTrack.value
  val last=current.lastOrNull()
  if(last!=null&&last.recordedAt==point.recordedAt&&last.latitude==point.latitude&&last.longitude==point.longitude)return
  mutableFollowerTrack.value=(current+point).takeLast(MAX_FOLLOWER_ROUTE_POINTS)
 }

 private fun isAtLeastAsRecent(candidate:String?,current:String?):Boolean {
  if(candidate==null) return false
  if(current==null) return true
  val candidateInstant=runCatching { Instant.parse(candidate) }.getOrNull()?:return candidate>=current
  val currentInstant=runCatching { Instant.parse(current) }.getOrNull()?:return candidate>=current
  return !candidateInstant.isBefore(currentInstant)
 }
 fun sendVoiceCheer(audioBase64:String,durationMs:Int)=viewModelScope.launch{val id=mutableFollower.value?.id?:return@launch;mutableFollowerMessage.value=null;liveShare.sendVoiceCheer(id,audioBase64,durationMs).onSuccess{mutableFollowerMessage.value="sent"}.onFailure{mutableFollowerMessage.value="send_failed"}}
 fun trackEndGroupConfirmationOpened() {
  analytics.record(com.plainstride.outbound.core.analytics.AnalyticsEvent("feature_exposed",mapOf(
   com.plainstride.outbound.core.analytics.AnalyticsProperty.Feature to "run_together_end_confirmation",
   com.plainstride.outbound.core.analytics.AnalyticsProperty.Result to "opened",
  )))
 }
 fun leaveGroup()=viewModelScope.launch {
  val event=liveShare.eventRoom.value;val run=liveShare.group.value
  val result=if(event?.capabilities?.canClose==true&&event.capabilities.directInvite||run?.capabilities?.canClose==true&&run.capabilities.directInvite)liveShare.closeEventRoom()
   else if(event?.capabilities?.directInvite==true||run?.capabilities?.directInvite==true)liveShare.leaveEventRoom()
   else run?.let{liveShare.leaveGroupRun(it.id,false).map{Unit}}?:Result.success(Unit)
  result.onFailure{Log.w(REALTIME_TAG,"event_room_leave_close failed type=${it.javaClass.simpleName}");mutableRoomErrors.tryEmit(Unit)}
 }
 private fun reload(){
  val account=activeAccountId?:return
  viewModelScope.launch {
   val loaded=contacts.contacts(account)
   if(activeAccountId==account)mutableContacts.value=loaded.map{contact->connectionNames[contact.id]?.takeIf(String::isNotBlank)?.let{contact.copy(displayName=it)}?:contact}
  }
 }

 private companion object { const val FOLLOWER_REFRESH_INTERVAL_MS=5_000L;const val MAX_FOLLOWER_ROUTE_POINTS=3_000;const val REALTIME_TAG="PlainstrideRealtime" }
}

/** Per-opening presentation only; room data remains owned by LiveShareCoordinator. */
enum class DirectInvitePhase { Idle, Preparing, Ready, Failed, Stopping, Closed }
