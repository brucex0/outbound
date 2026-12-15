package com.plainstride.outbound.feature.safety

import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import android.os.SystemClock
import android.content.Context
import android.util.Log
import java.time.Duration
import java.time.Instant
import dagger.hilt.android.qualifiers.ApplicationContext
import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.core.network.*
import com.plainstride.outbound.core.analytics.*
import com.plainstride.outbound.feature.social.isRoomOpen

/** A complete accepted-connection roster fetched successfully for this signed-in account. */
data class CheerRecipientRoster(val accountId: String, val eligibleRecipientIds: Set<String>)

@Singleton
class LiveShareCoordinator @Inject constructor(
    private val api: SafetyApi,
    private val tokens: AccessTokenProvider,
    private val events: com.plainstride.outbound.feature.social.ActivityEventRoomService,
    private val analytics: ProductAnalytics,
    @ApplicationContext context: Context,
) {
    // Follower location snapshots stay in memory and are cleared with the account.
    private val followerSnapshots = java.util.concurrent.ConcurrentHashMap<String, InvitedLiveShare>()
    private val applicationContext = context.applicationContext
    private val groupSnapshots = java.util.concurrent.ConcurrentHashMap<String, GroupRun>()
    private val groupLocationExpiryJobs = java.util.concurrent.ConcurrentHashMap<String, Job>()
    private val mutableGroupLocationsExpired = MutableSharedFlow<String>(extraBufferCapacity = 32)
    internal val groupLocationsExpired = mutableGroupLocationsExpired.asSharedFlow()
    fun cachedGroupRun(id: String) = mutableGroup.value?.takeIf { it.id == id } ?: groupSnapshots[id]
    suspend fun groupRunDetail(id: String): Result<GroupRun> = groupSnapshotLock.withLock {
        val revision = groupConsentRevision.get()
        authenticated { auth -> apiCall { api.groupRun(auth, id) } }.mapCatching {
            check(groupConsentRevision.get() == revision) { "group_detail_superseded" }
            it.withAuthorizedGroupLocations()
        }.onSuccess {
            if (groupSnapshots.size >= 32) groupSnapshots.clear()
            groupSnapshots[id] = it
            renewGroupLocationLease(id)
            // Viewing another session must not replace active participation.
            if (mutableGroup.value?.id == id) saveGroup(it)
        }.onFailure {
            if ((it as? SafetyRequestException)?.status in setOf(403, 404, 410)) revokeGroupAccess(id)
        }
    }
    fun cachedInvitedShare(id: String) = followerSnapshots[id]
    private val preferences = context.getSharedPreferences("live_share_state", Context.MODE_PRIVATE)
    private val consentPreferences = context.getSharedPreferences("map_consent_preferences", Context.MODE_PRIVATE)
    private val realtimeScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Mutex()
    @Volatile private var activeAccountId: String? = null
    private var accountActivated = false
    internal val voiceAccountId get() = activeAccountId
    internal val groupVoicePlayback = GroupVoicePlaybackHistory()
    private val mutableActive = MutableStateFlow<LiveShare?>(null)
    val active = mutableActive.asStateFlow()
    private val mutableGroup = MutableStateFlow<GroupRun?>(null)
    val group = mutableGroup.asStateFlow()
    private val mutableEventRoom = MutableStateFlow<com.plainstride.outbound.feature.social.SocialEvent?>(null)
    val eventRoom = mutableEventRoom.asStateFlow()
    private val mutableEventInvitation=MutableStateFlow<String?>(null)
    val eventInvitation=mutableEventInvitation.asStateFlow()
    private val eventActionLock = Mutex()
    private val roomRestoreLock = Mutex()
    private var roomRestoreJob: Job? = null
    private val mutableArmed = MutableStateFlow<CreateLiveShareRequest?>(null)
    private val mutableSelectedRecipients = MutableStateFlow<List<String>>(emptyList())
    val selectedRecipientIds = mutableSelectedRecipients.asStateFlow()
    private var armed: CreateLiveShareRequest? = null
    private var lastSentAt = 0L
    private var lastSentRecordedAt: Instant? = null
    private var lastPoint: LiveLocation? = null
    private var lastShareCheckpointAt = 0L
    private var shareRealtime: AblySessionTransport? = null
    private var shareRealtimeId: String? = null
    private var followerRealtime: AblySessionTransport? = null
    private val mutableCheerSignals = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    val cheerSignals = mutableCheerSignals
    private var lastGroupSentAt = 0L
    private var lastGroupPoint: LiveLocation? = null
    private var groupRosterTask: Job? = null
    private var groupRosterSessionId:String?=null
    private var roomHydrationEventId:String?=null
    private var roomMetadataTask:Job?=null
    private var roomMetadataEventId:String?=null
    private val groupRosterLock = Mutex()
    private val groupSnapshotLock = Mutex()
    private var lastGroupCheckpointAt = 0L
    private var groupCheckpointJob: Job? = null
    private var groupCheckpointFailure = false
    private val groupConsentRevision = java.util.concurrent.atomic.AtomicLong()
    private val mutableGroupJoining = MutableStateFlow(false)
    val groupJoining = mutableGroupJoining.asStateFlow()
    private val mutableMapConsent = MutableStateFlow<MapSharingConsent?>(null)
    val mapConsent = mutableMapConsent.asStateFlow()
    fun dismissMapConsent() { mutableMapConsent.value = null }

    /** A remembered notice never substitutes for a new, explicit switch-on action. */
    suspend fun requestActivityMapSharing(eventId: String): Result<Unit> {
        val account = activeAccountId ?: return Result.failure(IllegalStateException("signed_out"))
        if (mutableGroupJoining.value || hasDifferentActiveGroup(eventId)) return Result.failure(IllegalStateException("group_unavailable"))
        if (consentPreferences.getBoolean("map_notice_acknowledged_$account", false)) {
            return joinActivityGroupRun(eventId).map { Unit }
        }
        mutableMapConsent.value = MapSharingConsent(eventId, account, groupConsentRevision.get())
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "run_together_consent", AnalyticsProperty.Result to "opened")))
        return Result.success(Unit)
    }

    suspend fun confirmMapSharing(notice: MapSharingConsent, rememberNotice: Boolean): Result<Unit> {
        if (mutableMapConsent.value !== notice) return Result.success(Unit)
        mutableMapConsent.value = null
        if (activeAccountId != notice.accountId || groupConsentRevision.get() != notice.revision) return Result.success(Unit)
        // Acknowledges only the notice; a failed request still requires another explicit on tap.
        if (rememberNotice) consentPreferences.edit().putBoolean("map_notice_acknowledged_${notice.accountId}", true).apply()
        return joinActivityGroupRun(notice.eventId).map { Unit }
    }
    /** No saved consent or realtime connection is exposed before its owner signs in. */
    @Synchronized fun activateAccount(accountId: String?) {
        if (accountActivated && activeAccountId == accountId) return
        val restore = !accountActivated && accountId != null && preferences.getString(OWNER, null) == accountId
        val savedActive = if (restore) preferences.getString(ACTIVE, null) else null
        val savedGroup = if (restore) preferences.getString(GROUP, null) else null
        val savedRoomId = if (restore) preferences.getString(ROOM, null) else null
        roomRestoreJob?.cancel()
        val savedArmed = if (restore) preferences.getString(ARMED, null) else null
        val explicit = restore && preferences.getBoolean(EXPLICIT_RECIPIENTS, false)
        activeAccountId = accountId
        groupVoicePlayback.bind(accountId)
        accountActivated = true
        groupConsentRevision.incrementAndGet()
        dismissMapConsent()
        clear()
        clearGroup()
        preferences.edit().remove(ROOM).apply()
        mutableGroupJoining.value = false
        lastGroupCheckpointAt = 0L
        if (accountId == null) return
        preferences.edit().putString(OWNER, accountId).putBoolean(EXPLICIT_RECIPIENTS, explicit).apply()
        savedArmed?.let { raw -> decodeSaved<CreateLiveShareRequest>(raw)?.let(::saveArmed) }
        mutableSelectedRecipients.value = armed?.recipientUserIds.orEmpty()
        // Persisted membership is only a lookup hint, never consent or map content.
        savedGroup?.let { raw -> decodeSaved<GroupRun>(raw)?.id?.let { id ->
            val revision = groupConsentRevision.get()
            realtimeScope.launch {
                authenticated { auth -> apiCall { api.groupRun(auth, id) } }.onSuccess {
                    if (groupConsentRevision.get() == revision) { saveGroup(it, allowConsent = true);renewGroupLocationLease(it.id) }
                }.onFailure { Log.w(REALTIME_TAG, "group_restore failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}") }
            }
        } }
        savedRoomId?.let { preferences.edit().putString(ROOM, it).apply() }
        roomRestoreJob = realtimeScope.launch { restoreOpenRoom(savedRoomId) }
        savedActive?.let { raw -> decodeSaved<LiveShare>(raw)?.takeIf { it.status == "active" }?.let(::saveActive) }
    }
    private inline fun <reified T> decodeSaved(raw: String): T? = try {
        PlainstrideJson.decodeFromString<T>(raw)
    } catch (error: Exception) {
        Log.w(REALTIME_TAG, "sharing_state_decode failed type=${error.javaClass.simpleName}")
        null
    }

 private fun saveArmed(request:CreateLiveShareRequest){armed=request;mutableArmed.value=request;preferences.edit().putString(ARMED,PlainstrideJson.encodeToString(request)).apply()}
 fun arm(accountId:String,request:CreateLiveShareRequest){if(activeAccountId!=accountId)return;preferences.edit().putBoolean(EXPLICIT_RECIPIENTS,true).apply();mutableSelectedRecipients.value=request.recipientUserIds.distinct();saveArmed(request);analytics.record(AnalyticsEvent("live_share_armed"))}
 private var recordingSessionId: String? = null
 private val recipientChangeLock = kotlinx.coroutines.sync.Mutex()
 suspend fun configureLiveRecipients(accountId: String, ids: List<String>): Result<Unit> = recipientChangeLock.withLock {
  if(activeAccountId!=accountId)return@withLock Result.failure(IllegalStateException("account_changed"))
  if (ids.toSet() == mutableSelectedRecipients.value.toSet() && mutableActive.value != null) return@withLock Result.success(Unit)
  val sessionId = recordingSessionId
  if (sessionId != null && mutableActive.value != null) {
   val ended = end(preserveGroup = true)
   if (ended.isFailure) return@withLock ended
  }
  if (sessionId != recordingSessionId) return@withLock Result.failure(IllegalStateException("recording_ended"))
  configureRecipients(ids)
  // A live picker confirmation is explicit consent for its displayed accepted recipients.
  if (sessionId != null && ids.isNotEmpty()) startArmedRecording(sessionId, ids.toSet()).map { Unit } else Result.success(Unit)
 }
 private fun configureRecipients(ids:List<String>){
  preferences.edit().putBoolean(EXPLICIT_RECIPIENTS,true).apply()
  val recipients=ids.distinct()
  mutableSelectedRecipients.value=recipients
  if(recipients.isEmpty()){
   armed=null;mutableArmed.value=null;preferences.edit().remove(ARMED).apply()
  }else {val request=CreateLiveShareRequest(recipientUserIds=recipients);armed=request;mutableArmed.value=request;preferences.edit().putString(ARMED,PlainstrideJson.encodeToString(request)).apply()}
  analytics.record(AnalyticsEvent("live_cheer_invitation_configured",mapOf(AnalyticsProperty.ParticipantCountBucket to when(recipients.size){0->"0";1->"1";in 2..3->"2_3";in 4..7->"4_7";else->"8_plus"})))
 }
 /** Applies the user's default trusted contacts for a new activity without recording a picker change. */
 fun applyDefaultRecipients(accountId:String,ids:List<String>){
  if(activeAccountId!=accountId)return
  // Done, including an empty choice, overrides the default for this activity.
  if(preferences.getBoolean(EXPLICIT_RECIPIENTS,false) || recordingSessionId!=null || mutableActive.value!=null)return
  val recipients=ids.distinct()
  mutableSelectedRecipients.value=recipients
  if(recipients.isEmpty()){
   armed=null;mutableArmed.value=null;preferences.edit().remove(ARMED).apply()
  }else saveArmed(CreateLiveShareRequest(recipientUserIds=recipients))
 }
 suspend fun recordingStarted(activityId:String?, accountId:String?, roster:CheerRecipientRoster?):Result<LiveShare?> = recipientChangeLock.withLock {
  if(accountId==null || activeAccountId!=accountId)return@withLock Result.success(null)
  recordingSessionId=activityId
  if(mutableActive.value!=null)return@withLock Result.success(mutableActive.value)
  if(armed==null)return@withLock Result.success(null)
  if(roster==null || roster.accountId!=accountId){
   // Loading/offline failure is not an empty roster. Preserve consent and retry
   // when the recording effect receives this account's first authoritative roster.
   analytics.record(AnalyticsEvent("live_cheer_start_eligibility",mapOf(AnalyticsProperty.Result to "deferred")))
   return@withLock Result.success(null)
  }
  startArmedRecording(activityId,roster.eligibleRecipientIds)
 }
 private suspend fun startArmedRecording(activityId:String?, eligibleRecipientIds:Set<String>):Result<LiveShare?> {
  val request=armed?:return Result.success(null)
  val recipients=request.recipientUserIds.distinct().filter { it in eligibleRecipientIds }
  mutableSelectedRecipients.value=recipients
  analytics.record(AnalyticsEvent("live_cheer_start_eligibility",mapOf(AnalyticsProperty.Result to if(recipients.isEmpty())"empty" else "eligible")))
  if(recipients.isEmpty()){
   armed=null;mutableArmed.value=null;preferences.edit().remove(ARMED).apply()
   return Result.success(null)
  }
  val eligibleRequest=request.copy(recipientUserIds=recipients)
  saveArmed(eligibleRequest)
  return start(eligibleRequest.copy(activityId=activityId)).onSuccess {
   armed=null;mutableArmed.value=null;preferences.edit().remove(ARMED).apply()
  }.onFailure {
   Log.w(REALTIME_TAG,"live_share_start failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status} category=${(it as? SafetyRequestException)?.category}")
  }.map{it}
 }
 suspend fun start(request:CreateLiveShareRequest):Result<LiveShare> = authenticated{apiCall{api.create(it,request)}}.onSuccess{lastShareCheckpointAt=0;lastPoint=null;lastSentAt=0;lastSentRecordedAt=null;saveActive(it)}.also{result->analytics.record(AnalyticsEvent("live_share_started",mapOf(AnalyticsProperty.Result to if(result.isSuccess)"success" else "failure")))}
 suspend fun update(point:LiveLocation):Result<LiveShare?> = lock.withLock {
  val share=mutableActive.value?:return Result.success(null)
  if(!isFreshMeasurement(point))return Result.success(share)
  val now=SystemClock.elapsedRealtime()
  val recordedAt=runCatching{Instant.parse(point.recordedAt)}.getOrNull()
  val priorRecordedAt=lastSentRecordedAt
  val recordedAtDeltaMs=if(recordedAt!=null&&priorRecordedAt!=null)runCatching{Duration.between(priorRecordedAt,recordedAt).toMillis()}.getOrNull()else null
  val tooSoon=recordedAtDeltaMs?.let{it<1_000L}?: (lastSentAt!=0L&&now-lastSentAt<1_000L)
  if(point.recordedAt==lastPoint?.recordedAt||tooSoon)return Result.success(share)
  shareRealtime?.publishLocation(mapOf("recordedAt" to point.recordedAt,"latitude" to point.latitude,"longitude" to point.longitude,"altitudeM" to point.altitudeM,"accuracyM" to point.accuracyM,"elapsedSeconds" to point.elapsedSeconds,"distanceM" to point.distanceM,"currentPaceSecsPerKm" to point.currentPaceSecsPerKm,"heartRate" to point.heartRate))
  lastPoint=point
  lastSentAt=now
  if(recordedAt!=null)lastSentRecordedAt=recordedAt
  if(lastShareCheckpointAt==0L||now-lastShareCheckpointAt>=60_000){
   lastShareCheckpointAt=now
   // Recovery writes must not delay group publication or be cancelled by the next GPS effect.
   realtimeScope.launch {
    authenticated{apiCall{api.update(it,share.id,point)}}.onSuccess{response->
     if(mutableActive.value?.id==share.id)mutableActive.value=response
    }.onFailure{
     if(mutableActive.value?.id==share.id)lastShareCheckpointAt=0L
     Log.w(REALTIME_TAG,"live_share_checkpoint failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}")
    }
   }
  }
  Result.success(share)
 }
 suspend fun recordingEnded(accountId:String?):Result<Unit>{
  if(accountId==null || activeAccountId!=accountId)return Result.success(Unit)
  recordingSessionId=null
  return end().onSuccess {
   // The next activity may use its default; no pending invitation survives Finish.
   armed=null;mutableArmed.value=null;mutableSelectedRecipients.value=emptyList()
   preferences.edit().remove(ARMED).remove(EXPLICIT_RECIPIENTS).apply()
  }
 }
 suspend fun end(preserveGroup: Boolean = false):Result<Unit>{val share=mutableActive.value?:return Result.success(Unit);return authenticated{apiCall{api.end(it,share.id)}}.map{val currentRecording=recordingSessionId;if (preserveGroup) clearCurrentShare() else clear();recordingSessionId=currentRecording;Unit}.also{result->analytics.record(AnalyticsEvent("live_share_ended",mapOf(AnalyticsProperty.Result to if(result.isSuccess)"success" else "failure")))}}
 private fun clearCurrentShare() {
  shareRealtime?.close(); shareRealtime=null; shareRealtimeId=null
  armed=null; mutableArmed.value=null; mutableActive.value=null
  lastPoint=null; lastShareCheckpointAt=0; lastSentAt=0; lastSentRecordedAt=null
  preferences.edit().remove(ACTIVE).remove(ARMED).apply()
 }
 fun clear(){recordingSessionId=null;mutableSelectedRecipients.value=emptyList();groupSnapshots.clear();groupLocationExpiryJobs.values.forEach { it.cancel() };groupLocationExpiryJobs.clear();followerSnapshots.clear();shareRealtime?.close();shareRealtime=null;shareRealtimeId=null;followerRealtime?.close();followerRealtime=null;armed=null;mutableArmed.value=null;mutableActive.value=null;lastPoint=null;lastShareCheckpointAt=0;lastSentAt=0;lastSentRecordedAt=null;preferences.edit().clear().putString(OWNER,activeAccountId).apply()}
 suspend fun registerToken(token:String,bundle:String,locale:String)=authenticated{apiCall{api.register(it,PushDeviceRequest(token,appBundle=bundle,locale=locale))}}.map{Unit}
 suspend fun unregisterToken(token:String)=authenticated{apiCall{api.unregister(it,token)}}.map{Unit}
 suspend fun inbox()=authenticated{apiCall{api.inbox(it)}}
 suspend fun markInboxRead()=authenticated{apiCall{api.readAll(it)}}.map{Unit}
 /** Reopen canonical room context before making the explicit Today hosting request.
  * Saved participation is restored synchronously by activateAccount; metadata may
  * still be hydrating. Never replace that scheduled/ad-hoc room with a new one.
  */
 /** Restore membership/QR by read only. This never joins a live map or issues a link. */
 suspend fun restoreOpenRoom(preferredEventId: String? = null): Result<Unit> = roomRestoreLock.withLock {
  val account = activeAccountId ?: return@withLock Result.success(Unit)
  val revision = groupConsentRevision.get()
  fun isCurrent() = activeAccountId == account && groupConsentRevision.get() == revision
  fun eligible(event: com.plainstride.outbound.feature.social.SocialEvent) = event.isRoomOpen && event.currentUserOutcome==null &&
   (event.kind!="adhoc" || event.joined && !applicationContext.getSharedPreferences("group_recording_${account}",Context.MODE_PRIVATE).getStringSet("completed_events",emptySet()).orEmpty().contains(event.id))
  fun rejectKnown(id:String) {
   if(!isCurrent())return
   invalidateEventSelection(id)
   if(preferences.getString(ROOM,null)==id)preferences.edit().remove(ROOM).apply()
   if(mutableGroup.value?.activityEventId==id)clearGroup()
   else if(mutableEventRoom.value?.id==id) { mutableEventRoom.value=null;mutableEventInvitation.value=null;roomMetadataTask?.cancel() }
  }
  val existing = mutableEventRoom.value
  if (existing != null && existing.kind != "adhoc") return@withLock Result.success(Unit)
  val savedId = preferredEventId ?: existing?.id ?: mutableGroup.value?.activityEventId ?: preferences.getString(ROOM, null)
  var discovered: com.plainstride.outbound.feature.social.OpenRoomInvitation? = null
  var event = savedId?.let { id ->
   events.detail(id).getOrElse { error ->
    if(!isCurrent()) return@withLock Result.success(Unit)
    Log.w(REALTIME_TAG, "open_group_detail_restore failed status=${(error as? com.plainstride.outbound.feature.social.ActivityEventRoomException)?.status} type=${error.javaClass.simpleName}")
    if((error as? com.plainstride.outbound.feature.social.ActivityEventRoomException)?.status !in setOf(403,404,410))return@withLock Result.failure(error)
    rejectKnown(id)
    null
   }
  }
  if(!isCurrent()) return@withLock Result.success(Unit)
  if(event!=null && !eligible(event)) { applyEventMetadata(event);rejectKnown(event.id);event=null }
  if(event==null) {
   discovered=events.openRoom().getOrElse { error ->
    if(!isCurrent())return@withLock Result.success(Unit)
    Log.w(REALTIME_TAG,"open_group_discovery failed type=${error.javaClass.simpleName}")
    return@withLock Result.failure(error)
   }
   if(!isCurrent())return@withLock Result.success(Unit)
   val id=discovered?.activityEventId
   if(id==null) { preferences.edit().remove(ROOM).apply();return@withLock Result.success(Unit) }
   event=events.detail(id).getOrElse { return@withLock Result.failure(it) }
  }
  currentCoroutineContext().ensureActive()
  if(!isCurrent())return@withLock Result.success(Unit)
  val restored=requireNotNull(event)
  if(!eligible(restored))return@withLock Result.success(Unit)
  if(mutableGroup.value?.let { it.activityEventId!=restored.id && isGroupSharingActive(it) }==true)return@withLock Result.success(Unit)
  if(mutableEventRoom.value?.id!=restored.id)mutableEventInvitation.value=null
  mutableEventRoom.value=restored
  if(restored.kind=="adhoc")preferences.edit().putString(ROOM,restored.id).apply()
  rememberEventSelection(restored)
  ensureRoomMetadataPolling(restored.id)
  if(restored.kind=="adhoc" && restored.capabilities.canInvite) {
   val lookup=if(discovered?.activityEventId==restored.id)Result.success(discovered) else events.openRoom(restored.id)
   currentCoroutineContext().ensureActive()
   if(!isCurrent() || mutableEventRoom.value?.id!=restored.id)return@withLock Result.success(Unit)
   lookup.onSuccess { mutableEventInvitation.value=it?.invitationURL }.onFailure { Log.w(REALTIME_TAG,"group_invitation_restore failed type=${it.javaClass.simpleName}") }
   if(lookup.isFailure)return@withLock Result.failure(requireNotNull(lookup.exceptionOrNull()))
  }
  analytics.record(AnalyticsEvent("group_run_room_operation",mapOf(AnalyticsProperty.SelectionType to "restore",AnalyticsProperty.Result to "success")))
  Result.success(Unit)
 }
 suspend fun prepareDirectInvite(title:String,preferredEventId:String?=null,enableLocationSharing:Boolean=false,allowCreate:Boolean=true):Result<com.plainstride.outbound.feature.social.SocialEvent> {
  if (!allowCreate) restoreOpenRoom(preferredEventId).getOrElse { return Result.failure(it) }
  val room=mutableEventRoom.value?.takeIf { it.isRoomOpen }
  val run=mutableGroup.value?.takeIf { it.eventClosedAt==null && it.capabilities.mapJoin && it.status=="active" }
  if(room==null && run==null && preferredEventId==null) {
   if(!allowCreate)return Result.failure(IllegalStateException("room_unavailable"))
   val result=createAdhocEvent(title,enableLocationSharing=false)
   val event=result.getOrElse { return result }
   if(enableLocationSharing) joinActivityGroupRun(event.id).getOrElse { return Result.failure(it) }
   return result
  }
  if(room!=null && (!room.capabilities.canInvite || mutableEventInvitation.value!=null || run?.inviteURL!=null))return Result.success(room)
  val eventId=room?.id?:run?.activityEventId?:requireNotNull(preferredEventId)
  val revision=groupConsentRevision.get()
  val event=room?:events.detail(eventId).getOrElse { return Result.failure(it) }
  currentCoroutineContext().ensureActive()
  if(groupConsentRevision.get()!=revision)return Result.failure(IllegalStateException("room_superseded"))
  if(room==null && run==null)mutableEventRoom.value=event
  applyEventMetadata(event)
  ensureRoomMetadataPolling(event.id)
  if(!event.isRoomOpen)return Result.success(event)
  if(event.capabilities.canInvite && (allowCreate || event.kind=="adhoc")) {
   val url=if(allowCreate) events.invitation(event.id).getOrElse { return Result.failure(it) } else events.openRoom(event.id).getOrElse { return Result.failure(it) }?.invitationURL
   currentCoroutineContext().ensureActive()
   if(groupConsentRevision.get()!=revision || mutableEventRoom.value?.id!=event.id || mutableEventRoom.value?.isRoomOpen!=true)
    return Result.failure(IllegalStateException("room_superseded"))
   mutableEventInvitation.value=url
  }
  return Result.success(event)
 }
 suspend fun createAdhocEvent(title:String,activityType:String="running",enableLocationSharing:Boolean=false):Result<com.plainstride.outbound.feature.social.SocialEvent> = eventActionLock.withLock {
  if(mutableGroup.value?.let(::isGroupSharingActive)==true) return@withLock Result.failure(IllegalStateException("another_group_active"))
  val account=activeAccountId
  val revision=groupConsentRevision.get()
  analytics.record(AnalyticsEvent("group_run_create_attempted"))
  val event=events.ensure(title,activityType).getOrElse { return@withLock Result.failure(it) }
  currentCoroutineContext().ensureActive()
  if(account!=activeAccountId || groupConsentRevision.get()!=revision)return@withLock Result.failure(IllegalStateException("room_superseded"))
  val url=events.invitation(event.id).getOrElse { return@withLock Result.failure(it) }
  currentCoroutineContext().ensureActive()
  if(account!=activeAccountId || groupConsentRevision.get()!=revision)return@withLock Result.failure(IllegalStateException("room_superseded"))
  if(mutableGroup.value?.activityEventId!=event.id)clearGroup()
  mutableEventRoom.value=event
  preferences.edit().putString(ROOM,event.id).apply()
  mutableEventInvitation.value=url
  ensureRoomMetadataPolling(event.id)
  mutableGroup.value?.takeIf { it.activityEventId==event.id }?.let { saveGroup(it.copy(inviteURL=url)) }
  if(event.createdForAdhocRequest==true) {
   // Keep a valid invitation visible even if transport opt-in fails. Membership
   // and invitation availability do not imply successful location consent.
   if(enableLocationSharing) joinActivityGroupRun(event.id).getOrElse { return@withLock Result.failure(it) }
   mutableGroup.value?.takeIf { it.activityEventId==event.id }?.let { saveGroup(it.copy(inviteURL=url)) }
   analytics.record(AnalyticsEvent("group_run_created",mapOf(AnalyticsProperty.ParticipantCountBucket to "1")))
  }
  if(event.joined&&event.currentUserOutcome==null)rememberEventSelection(event)
  Result.success(event)
 }
 suspend fun invitationContext(invite:String) = events.context(invite)
 suspend fun acceptEventInvite(invite:String, review:com.plainstride.outbound.feature.social.EventInvitationReview?=null, rsvpOnly:Boolean=false):Result<Unit> = eventActionLock.withLock {
  if(mutableGroup.value?.let(::isGroupSharingActive)==true) return@withLock Result.failure(IllegalStateException("another_group_active"))
  val event=events.accept(invite, review).getOrElse { return@withLock Result.failure(it) }
  if (rsvpOnly) {
   // Weekly-series Join is attendance only; location sharing has its own later action.
   mutableEventRoom.value=event
   rememberEventSelection(event)
   Result.success(Unit)
  } else {
   val result=joinActivityGroupRun(event.id)
   result.onSuccess { mutableEventRoom.value=event;rememberEventSelection(event) }
   result.map { Unit }
  }
 }
 private fun rememberEventSelection(event:com.plainstride.outbound.feature.social.SocialEvent) {
  val account=activeAccountId?:return
  if(event.kind!="adhoc" || event.currentUserOutcome!=null || applicationContext.getSharedPreferences("group_recording_${account}",Context.MODE_PRIVATE).getStringSet("completed_events",emptySet()).orEmpty().contains(event.id))return
  if(event.joined && event.isRoomOpen) preferences.edit().putString(ROOM,event.id).apply()
  applicationContext.getSharedPreferences("group_recording_${account}",Context.MODE_PRIVATE).edit()
   .putString("selected_event",event.id).putBoolean("join_choice_${event.id}",true)
   .putBoolean("share_default_applied_${event.id}",true).apply()
 }
 suspend fun closeEventRoom():Result<Unit> {
  val run=mutableGroup.value
  val event=mutableEventRoom.value
  val eventId=event?.id?:run?.activityEventId?:return Result.success(Unit)
  if(!(event?.capabilities?.canClose==true&&event.capabilities.directInvite) && !(run?.capabilities?.canClose==true&&run.capabilities.directInvite))return Result.failure(IllegalStateException("not_organizer"))
  val revision=groupConsentRevision.incrementAndGet()
  invalidateEventSelection(eventId)
  val result=events.close(eventId)
  result.onSuccess {
   if(groupConsentRevision.get()!=revision || (mutableEventRoom.value?.id?:mutableGroup.value?.activityEventId)!=eventId)return@onSuccess
   run?.takeIf { it.activityEventId==eventId }?.let {
    saveGroup(it.copy(status="ended",endedAt=Instant.now().toString(),eventClosedAt=Instant.now().toString(),inviteURL=null,
     participants=it.participants.map { p -> p.copy(status="left",lastLocationAt=null,lastLocation=null,lastActivitySnapshot=null) }))
   }
   mutableEventRoom.value=event?.copy(closedAt=Instant.now().toString())
   mutableEventInvitation.value=null
   preferences.edit().remove(ROOM).apply()
  }
  analytics.record(AnalyticsEvent("feature_exposed",mapOf(AnalyticsProperty.Feature to "run_together_close",AnalyticsProperty.Result to if(result.isSuccess)"success" else "failure")))
  return result
 }
 private fun applyEventMetadata(event:com.plainstride.outbound.feature.social.SocialEvent) {
  if(mutableMapConsent.value?.eventId==event.id && (!event.isRoomOpen || !event.joined || !event.capabilities.mapJoin)) dismissMapConsent()
  if(mutableEventRoom.value?.id!=event.id&&mutableGroup.value?.activityEventId!=event.id)return
  mutableEventRoom.value=event
  if(event.kind=="adhoc" && event.joined && event.isRoomOpen && event.currentUserOutcome==null) preferences.edit().putString(ROOM,event.id).apply()
  else if(preferences.getString(ROOM,null)==event.id) preferences.edit().remove(ROOM).apply()
  if(!event.isRoomOpen) {
   mutableEventInvitation.value=null
   invalidateEventSelection(event.id)
   mutableGroup.value?.takeIf{it.activityEventId==event.id}?.let { run ->
    saveGroup(run.copy(status=if(event.closedAt!=null)"ended" else "expired",eventClosedAt=event.closedAt,inviteURL=null,participants=run.participants.map{it.copy(status="left",lastLocationAt=null,lastLocation=null,lastActivitySnapshot=null)}))
   }
  } else if(event.kind=="adhoc"&&(!event.joined||event.currentUserOutcome!=null))invalidateEventSelection(event.id)
 }
 private suspend fun refreshEventRoom(eventId:String) {
  val revision=groupConsentRevision.get()
  events.detail(eventId).onSuccess { event ->
   if(groupConsentRevision.get()==revision)applyEventMetadata(event)
  }
 }
 private fun ensureRoomMetadataPolling(eventId:String) {
  if(roomMetadataEventId==eventId&&roomMetadataTask?.isActive==true)return
  roomMetadataTask?.cancel();roomMetadataEventId=eventId
  roomMetadataTask=realtimeScope.launch {
   while(mutableEventRoom.value?.id==eventId) {
    // Existing transport polling owns this same canonical detail refresh when present.
    if(mutableGroup.value?.activityEventId==eventId)return@launch
    refreshEventRoom(eventId)
    val current=mutableEventRoom.value?.takeIf{it.id==eventId}?:return@launch
    if(!current.isRoomOpen){applyEventMetadata(current);return@launch}
    delay(15_000)
   }
  }
 }
 private fun invalidateEventSelection(eventId:String) {
  val account=activeAccountId?:return
  val prefs=applicationContext.getSharedPreferences("group_recording_${account}",Context.MODE_PRIVATE)
  val edit=prefs.edit().putBoolean("join_choice_${eventId}",false)
  if(prefs.getString("selected_event",null)==eventId)edit.remove("selected_event")
  edit.apply()
 }
 suspend fun leaveEventRoom():Result<Unit> {
  groupConsentRevision.incrementAndGet()
  val run=mutableGroup.value
  val eventId=mutableEventRoom.value?.id?:run?.activityEventId?:return Result.success(Unit)
  invalidateEventSelection(eventId)
  preferences.edit().remove(ROOM).apply()
  mutableEventRoom.value=mutableEventRoom.value?.copy(joined=false)
  // Personal sharing is revoked immediately even if the membership mutation fails.
  run?.takeIf{it.activityEventId==eventId}?.let{leaveGroupRun(it.id,false)}
  return events.leave(eventId)
 }
 suspend fun groupRun(id:String):Result<GroupRun> = groupSnapshotLock.withLock {
  val revision=groupConsentRevision.get()
  authenticated{apiCall{api.groupRun(it,id)}}.onSuccess{if(groupConsentRevision.get()==revision){saveGroup(it);renewGroupLocationLease(id)}}
 }
 suspend fun refreshGroup(id:String)=groupRun(id)
 suspend fun joinActivityGroupRun(activityEventId:String):Result<GroupRun>{
  val revision=groupConsentRevision.incrementAndGet()
  if(hasDifferentActiveGroup(activityEventId))return Result.failure(IllegalStateException("another_group_active"))
  mutableGroupJoining.value=true
  analytics.record(AnalyticsEvent("group_activity_location_sharing_changed",mapOf(AnalyticsProperty.SelectionType to "on",AnalyticsProperty.Result to "requested")))
  analytics.record(AnalyticsEvent("group_run_join_attempted"))
  var joined = false
  try {
   val event=events.forMapOptIn(activityEventId).getOrElse { return Result.failure(it) }
   if(groupConsentRevision.get()!=revision) return Result.failure(IllegalStateException("join_superseded"))
   val result=authenticated { auth ->
    val response = apiCall { api.joinActivityGroupRun(auth, activityEventId, GroupMapConsent(explicitLocationConsent=true)) }
    currentCoroutineContext().ensureActive()
    if (response is ApiResult.Failure) Log.w(REALTIME_TAG, "event_live_map_join status=${response.error.httpStatus} category=${response.error.code}")
    response
   }
   val run=result.getOrElse { return result }
   if(groupConsentRevision.get()!=revision) {
    authenticated{auth->apiCall{api.leaveGroupRun(auth,run.id)}}.onFailure{Log.w(REALTIME_TAG,"cancelled_event_join_leave failed type=${it.javaClass.simpleName}")}
    return Result.failure(IllegalStateException("join_superseded"))
   }
   if (run.activityEventId != activityEventId || run.currentUserId != activeAccountId || !run.hasAuthorizedMapConsent()) {
    Log.w(REALTIME_TAG, "event_live_map_join rejected reason=unauthorized_response version=${run.locationAuthorizationVersion}")
    return Result.failure(IllegalStateException("map_consent_not_confirmed"))
   }
   lastGroupCheckpointAt=0L;lastGroupPoint=null;lastGroupSentAt=0L
   saveGroup(run,allowConsent=true)
   renewGroupLocationLease(run.id)
   mutableEventRoom.value=event
   rememberEventSelection(event)
   val count = when(run.participants.size) { 0 -> "0"; 1 -> "1"; in 2..3 -> "2_3"; in 4..7 -> "4_7"; else -> "8_plus" }
   analytics.record(AnalyticsEvent("group_run_joined", mapOf(AnalyticsProperty.ParticipantCountBucket to count)))
   joined = true
   return result
  } finally {
   mutableGroupJoining.value=false
   analytics.record(AnalyticsEvent("group_activity_location_sharing_changed", mapOf(AnalyticsProperty.SelectionType to "on", AnalyticsProperty.Result to if(joined) "success" else "failure")))
  }
 }
 private fun isGroupSharingActive(run:GroupRun):Boolean=run.hasAuthorizedMapConsent()
  && (mutableEventRoom.value?.takeIf{it.id==run.activityEventId}?.isRoomOpen != false)
 fun isSharingEvent(activityEventId:String):Boolean=mutableGroup.value?.let{it.activityEventId==activityEventId&&isGroupSharingActive(it)}==true
 fun hasDifferentActiveGroup(activityEventId:String):Boolean=mutableGroup.value?.let{it.activityEventId!=activityEventId&&isGroupSharingActive(it)}==true
 suspend fun finishRecordingGroupRun(accountId:String?){
  if(accountId==null || activeAccountId!=accountId)return
  groupConsentRevision.incrementAndGet()
  val run=mutableGroup.value?:return
  run.activityEventId?.let { event ->
   val prefs=applicationContext.getSharedPreferences("group_recording_${accountId}",Context.MODE_PRIVATE)
   prefs.edit().putStringSet("completed_events",prefs.getStringSet("completed_events",emptySet()).orEmpty()+event).remove("selected_event").apply()
  }
  if(run.participants.none{it.userId==run.currentUserId&&it.status in setOf("active","stale")})return
  leaveGroupRun(run.id,true)
 }
 suspend fun liveShare(id:String)=authenticated{apiCall{api.liveShare(it,id)}}.onSuccess(::saveActive)
 suspend fun invitedShares()=authenticated{apiCall{api.invitedShares(it)}}.map{it.sessions}
 suspend fun invitedShare(id:String)=authenticated{apiCall{api.invitedShare(it,id)}}.onSuccess {
  if(followerSnapshots.size>=32) followerSnapshots.clear()
  followerSnapshots[id]=it
 }.onFailure { if((it as? SafetyRequestException)?.status in setOf(403,404)) followerSnapshots.remove(id) }
 internal fun voiceRealtime(roomId:String,onWakeup:()->Unit):AblySessionTransport = AblySessionTransport.connect(channelName="plainstride:voice_room:$roomId",tokenProvider={issueRealtimeToken("voice_room",roomId)},onMessage={name,_,_->if(name=="voice.available")onWakeup()},onPublishResult={})
 suspend fun voiceContext(kind:String,id:String,expectedAccountId:String?=activeAccountId)=authenticated(expectedAccountId){auth->apiCall{api.voiceContext(auth,kind,id)}}
 suspend fun voiceMessages(id:String,expectedAccountId:String?=activeAccountId)=authenticated(expectedAccountId){auth->apiCall{api.voiceMessages(auth,id)}}
 suspend fun sendVoice(id:String,body:VoiceUpload,expectedAccountId:String?=activeAccountId)=authenticated(expectedAccountId){auth->apiCall{api.sendVoice(auth,id,body)}}
 suspend fun voicePlayed(id:String,messageId:String,expectedAccountId:String?=activeAccountId)=authenticated(expectedAccountId){auth->apiCall{api.voicePlayed(auth,id,messageId)}}
 suspend fun voiceLeader(id:String,userId:String,enabled:Boolean,expectedAccountId:String?=activeAccountId)=authenticated(expectedAccountId){auth->apiCall{api.voiceLeader(auth,id,userId,VoiceLeader(enabled))}}
 suspend fun endVoice(eventId:String)=authenticated{auth->apiCall{api.endVoice(auth,eventId)}}
 suspend fun sendVoiceCheer(id:String,audioBase64:String,durationMs:Int)=authenticated{apiCall{api.sendVoiceCheer(it,id,VoiceCheerRequest(audioBase64=audioBase64,durationMs=durationMs.coerceIn(250,15_000)))}}.also{result->analytics.record(AnalyticsEvent("live_voice_cheer_sent",mapOf(AnalyticsProperty.Result to if(result.isSuccess)"success" else "failure")))}
 suspend fun voiceCheers(shareId:String,expectedAccountId:String?)=authenticated(expectedAccountId){auth->apiCall{api.voiceCheers(auth,shareId)}}
 suspend fun voiceCheerPlayed(shareId:String,cheerId:String,expectedAccountId:String?)=authenticated(expectedAccountId){auth->apiCall{api.markVoiceCheerPlayed(auth,shareId,cheerId)}}
 suspend fun pendingVoiceCheer():Result<VoiceCheer?> {
  val share=mutableActive.value?:return Result.success(null)
  return authenticated { apiCall { api.voiceCheers(it,share.id) } }.map { it.cheers.firstOrNull() }
 }
 suspend fun markVoiceCheerPlayed(cheer:VoiceCheer):Result<VoiceCheerReceipt> {
  val share=mutableActive.value?:return Result.failure(IllegalStateException("share_ended"))
  return authenticated { apiCall { api.markVoiceCheerPlayed(it,share.id,cheer.id) } }
 }
 suspend fun acknowledgeVoiceCheer(shareId:String,cheerId:String,expectedAccountId:String?=activeAccountId)=authenticated(expectedAccountId) { apiCall { api.acknowledgeVoiceCheer(it,shareId,cheerId) } }
 suspend fun updateGroupRun(id:String,point:GroupLocationUpdate):Result<GroupRun> = groupSnapshotLock.withLock {
  val current=mutableGroup.value?.takeIf { it.id==id && isGroupSharingActive(it) }
   ?:return@withLock Result.failure(IllegalStateException("group_consent_revoked"))
  if(point.sharingStartedAt!=null && current.participants.firstOrNull { it.userId==current.currentUserId }?.joinedAt!=point.sharingStartedAt)
   return@withLock Result.failure(IllegalStateException("group_consent_superseded"))
  val revision=groupConsentRevision.get()
  authenticated{apiCall{api.updateGroupLocation(it,id,point)}}.onSuccess{response->
  if(groupConsentRevision.get()==revision && mutableGroup.value?.let{run->run.id==id&&run.participants.any{it.userId==run.currentUserId&&it.status in setOf("active","stale") && (point.sharingStartedAt==null || it.joinedAt==point.sharingStartedAt)}}==true){saveGroup(response);renewGroupLocationLease(id)}
  }
 }
 suspend fun leaveGroupRun(finished:Boolean):Result<Unit>{
  val run=mutableGroup.value?:return Result.success(Unit)
  return leaveGroupRun(run.id,finished).map{Unit}
 }
 suspend fun leaveGroupRun(id:String,finished:Boolean):Result<GroupRun> {
  groupConsentRevision.incrementAndGet()
  groupCheckpointJob?.cancel();groupCheckpointJob=null
  groupSnapshots.remove(id)
  mutableGroupLocationsExpired.tryEmit(id)
  mutableGroupJoining.value=true
  try {
  val run=mutableGroup.value?.takeIf{it.id==id}
  if(run!=null) {
   run.activityEventId?.let { eventId ->
    applicationContext.getSharedPreferences("group_recording_${run.currentUserId}", Context.MODE_PRIVATE)
     .edit().putBoolean("share_default_applied_${eventId}", true).apply()
   }
   saveGroup(run.copy(participants=run.participants.map{it.copy(status=if(it.userId==run.currentUserId) { if(finished)"finished" else "left" } else it.status,lastLocationAt=null,lastLocation=null,lastActivitySnapshot=null)}))
  }
  val result=authenticated{auth->apiCall{if(finished)api.finishGroupRun(auth,id)else api.leaveGroupRun(auth,id)}}
  result.onSuccess { response ->
   if(mutableGroup.value?.id==id)saveGroup(response)
  }.onFailure{Log.w(REALTIME_TAG,"event_sharing_leave failed type=${it.javaClass.simpleName}")}
  analytics.record(AnalyticsEvent("group_activity_location_sharing_changed",mapOf(AnalyticsProperty.SelectionType to "off",AnalyticsProperty.Result to if(result.isSuccess)"success" else "failure")))
  return result
  } finally { mutableGroupJoining.value=false }
 }
 suspend fun updateRecording(point:LiveLocation,paceSecondsPerKilometer:Double?,activityEventId:String?=null,isSimulated:Boolean=false){
  update(point.copy(currentPaceSecsPerKm=paceSecondsPerKilometer))
  // One snapshot owns the workout fence and the consent generation for this fix.
  val current=mutableGroup.value?:return
  if(current.activityEventId!=activityEventId || !isGroupSharingActive(current))return
  val now=SystemClock.elapsedRealtime()
  if(current.participants.none{it.userId==current.currentUserId&&it.status in setOf("active","stale")})return
  if(!isFreshMeasurement(point))return
  val prior=lastGroupPoint
  val measuredAt=Instant.parse(point.recordedAt)
  if(prior!=null && (!measuredAt.isAfter(Instant.parse(prior.recordedAt)) || now-lastGroupSentAt<5_000))return
  if(prior==null)analytics.record(AnalyticsEvent("live_location_stream_started",mapOf(AnalyticsProperty.SourceType to "group_run",AnalyticsProperty.SelectionType to if(isSimulated)"five_second_simulated" else "five_second_gps")))

  lastGroupSentAt=now;lastGroupPoint=point
  if(lastGroupCheckpointAt==0L||now-lastGroupCheckpointAt>=5_000){
   lastGroupCheckpointAt=now
   val revision=groupConsentRevision.get()
   val sharingStartedAt=current.participants.firstOrNull { it.userId==current.currentUserId }?.joinedAt
   if(groupCheckpointJob?.isActive==true)return
   groupCheckpointJob=realtimeScope.launch {
    if(groupConsentRevision.get()!=revision || mutableGroup.value?.id!=current.id || !isSharingEvent(current.activityEventId))return@launch
    updateGroupRun(current.id,GroupLocationUpdate(point.recordedAt,point.latitude,point.longitude,point.altitudeM,point.accuracyM,point.elapsedSeconds,point.distanceM,paceSecondsPerKilometer,sharingStartedAt)).onSuccess { groupCheckpointFailure=false }.onFailure{
     if(it is kotlinx.coroutines.CancellationException || groupConsentRevision.get()!=revision || mutableGroup.value?.id!=current.id)return@onFailure
     if(!groupCheckpointFailure)Log.w(REALTIME_TAG,"group_location_checkpoint failed type=${it.javaClass.simpleName} status=${(it as? SafetyRequestException)?.status}")
     groupCheckpointFailure=true
     if((it as? SafetyRequestException)?.status in setOf(403,404,410))revokeGroupAccess(current.id)
    }
   }
  }
 }
 private fun saveGroup(response:GroupRun,allowConsent:Boolean=false){
  if(mutableEventRoom.value?.id!=response.activityEventId) {
   mutableEventRoom.value=null
   mutableEventInvitation.value=null
   roomHydrationEventId=null
  }
  val previous=mutableGroup.value?.takeIf{it.id==response.id}?.participants?.firstOrNull{it.userId==response.currentUserId}
  val currentRun=mutableGroup.value?.takeIf{it.id==response.id}
  // Authenticated snapshots are authoritative, including a server privacy scrub.
  // Never restore coordinates from an older local participant snapshot.
  val merged=response.copy(inviteURL=if(response.eventClosedAt!=null)null else response.inviteURL?:currentRun?.inviteURL)
  val candidate=if(!allowConsent&&previous!=null&&previous.status !in setOf("active","stale"))merged.copy(participants=merged.participants.map{if(it.userId==response.currentUserId)previous else it})else merged
  val roomOpen=candidate.eventClosedAt==null && candidate.capabilities.mapJoin
   && (mutableEventRoom.value?.takeIf{it.id==candidate.activityEventId}?.isRoomOpen != false)
  val value=if(roomOpen)candidate.withAuthorizedGroupLocations() else candidate.copy(status=if(candidate.eventClosedAt!=null)"ended" else "expired",inviteURL=null,
   participants=candidate.participants.map{it.copy(status="left",lastLocationAt=null,lastLocation=null,lastActivitySnapshot=null)})
  mutableGroup.value=value
  preferences.edit().putString(GROUP,PlainstrideJson.encodeToString(value.withoutGroupLocations().copy(inviteURL=null))).apply()
  if(!roomOpen) {
   if(value.eventClosedAt!=null)mutableEventRoom.value=mutableEventRoom.value?.copy(closedAt=value.eventClosedAt)
   mutableEventInvitation.value=null
   groupRosterTask?.cancel();groupRosterTask=null;groupRosterSessionId=null
   roomMetadataTask?.cancel();roomMetadataTask=null;roomMetadataEventId=null
  } else { ensureGroupRosterPolling(value.id) }
  if(mutableEventRoom.value==null && roomHydrationEventId!=value.activityEventId) {
    roomHydrationEventId=value.activityEventId
    val revision=groupConsentRevision.get()
    realtimeScope.launch {
     events.detail(value.activityEventId).onSuccess { event ->
      if(groupConsentRevision.get()!=revision || mutableGroup.value?.activityEventId!=event.id)return@onSuccess
      applyEventMetadata(event)
      if(event.capabilities.canInvite)events.openRoom(event.id).onSuccess { room ->
       if(groupConsentRevision.get()==revision && mutableEventRoom.value?.id==event.id && mutableEventRoom.value?.isRoomOpen==true)mutableEventInvitation.value=room?.invitationURL
      }.onFailure { Log.w(REALTIME_TAG,"group_invitation_restore failed type=${it.javaClass.simpleName}") }
     }
    }
   }
  if(!isGroupSharingActive(value)) {
   lastGroupPoint=null;lastGroupSentAt=0;lastGroupCheckpointAt=0
  }
 }
 private fun ensureGroupRosterPolling(id:String) {
  if(groupRosterSessionId==id&&groupRosterTask?.isActive==true)return
  groupRosterTask?.cancel();groupRosterSessionId=id
  groupRosterTask=realtimeScope.launch { while(groupRosterSessionId==id) {
   // Successful location PATCH responses already carry the current roster.
   val checkpointRecent=lastGroupCheckpointAt!=0L && SystemClock.elapsedRealtime()-lastGroupCheckpointAt<5_000
   if(groupCheckpointJob?.isActive!=true && (!checkpointRecent || groupCheckpointFailure))refreshGroupRoster(id)
   delay(5_000)
  } }
 }

 private fun saveActive(value:LiveShare){mutableActive.value=value;preferences.edit().putString(ACTIVE,PlainstrideJson.encodeToString(value)).apply();connectShareRealtime(value.id)}
 private fun connectShareRealtime(id:String){if(shareRealtimeId==id)return;shareRealtime?.close();shareRealtimeId=id;shareRealtime=AblySessionTransport.connect(channelName="plainstride:live_share:$id",tokenProvider={issueRealtimeToken("live_share",id)},onMessage={name,_,_->if(name=="cheer.available")mutableCheerSignals.tryEmit(Unit)},onPublishResult={trackLocationPublishResult("live_share",it)})}
 private fun trackLocationPublishResult(source:String,succeeded:Boolean){
  analytics.record(AnalyticsEvent("live_location_publish_result",mapOf(AnalyticsProperty.SourceType to source,AnalyticsProperty.Result to if(succeeded)"success" else "failure")))
 }
 fun watchFollower(id:String,onEvent:(String,Any?)->Unit,onChannelAttached:()->Unit={}) {
  if(BuildConfig.DEBUG) Log.d(REALTIME_TAG,"follower_socket_start_requested")
  followerRealtime?.close()
  followerRealtime=runCatching {
   AblySessionTransport.connect(
    channelName="plainstride:live_share:$id",
    tokenProvider={issueRealtimeToken("live_share",id)},
    onMessage={name,_,data->onEvent(name,data)},
    onChannelAttached=onChannelAttached,
   )
  }.onFailure { if(BuildConfig.DEBUG) Log.e(REALTIME_TAG,"follower_socket_start_failed error=${it.javaClass.simpleName}") }.getOrNull()
  if(BuildConfig.DEBUG) Log.d(REALTIME_TAG,"follower_socket_transport_created=${followerRealtime!=null}")
 }
 fun stopWatchingFollower(){followerRealtime?.close();followerRealtime=null}
 private fun clearGroup(){roomMetadataTask?.cancel();roomMetadataTask=null;roomMetadataEventId=null;mutableEventRoom.value=null;mutableEventInvitation.value=null;roomHydrationEventId=null;groupRosterSessionId=null;groupRosterTask?.cancel();groupRosterTask=null;groupCheckpointJob?.cancel();groupCheckpointJob=null;mutableGroup.value=null;lastGroupPoint=null;lastGroupSentAt=0;preferences.edit().remove(GROUP).apply()}
 private fun renewGroupLocationLease(id:String) {
  groupLocationExpiryJobs.remove(id)?.cancel()
  val account=activeAccountId
  groupLocationExpiryJobs[id]=realtimeScope.launch {
   delay(30_000)
   if(activeAccountId!=account)return@launch
   groupSnapshots.computeIfPresent(id) { _,run -> run.withoutGroupLocations() }
   mutableGroup.value?.takeIf { it.id==id }?.let { saveGroup(it.withoutGroupLocations()) }
   mutableGroupLocationsExpired.emit(id)
  }
 }
 private fun revokeGroupAccess(id:String) {
  groupConsentRevision.incrementAndGet()
  groupSnapshots.remove(id)
  groupLocationExpiryJobs.remove(id)?.cancel()
  mutableGroupLocationsExpired.tryEmit(id)
  groupCheckpointJob?.cancel();groupCheckpointJob=null
  mutableGroup.value?.takeIf { it.id==id }?.let { run ->
   saveGroup(run.withoutGroupLocations().copy(status="expired",capabilities=run.capabilities.copy(mapJoin=false)))
  }
 }
 private suspend fun refreshGroupRoster(id:String) {
  if(!groupRosterLock.tryLock())return
  try {
   if(groupRosterSessionId!=id)return
   val revision=groupConsentRevision.get()
   groupRun(id).onSuccess { run ->
    if(groupRosterSessionId==id&&groupConsentRevision.get()==revision)refreshEventRoom(run.activityEventId)
   }.onFailure { error ->
    if(groupRosterSessionId!=id || groupConsentRevision.get()!=revision)return@onFailure
    val status=(error as? SafetyRequestException)?.status
    Log.w(REALTIME_TAG,"group_roster_refresh failed type=${error.javaClass.simpleName} status=$status")
    if(status in setOf(403,404,410))revokeGroupAccess(id)
   }
  } finally { groupRosterLock.unlock() }
 }
 private suspend fun issueRealtimeToken(kind:String,id:String):RealtimeToken = authenticated{auth->apiCall{api.realtimeToken(auth,RealtimeTokenRequest(kind,id))}}.getOrThrow()
 private suspend fun<T:Any>authenticated(expectedAccountId:String?=activeAccountId,call:suspend(String)->ApiResult<T>):Result<T>{
  val account=activeAccountId?:return Result.failure(IllegalStateException("signed_out"))
  if(account!=expectedAccountId)throw kotlinx.coroutines.CancellationException("safety_account_changed")
  val requestContext=tokens.captureAccount(account)?:return Result.failure(IllegalStateException("signed_out"))
  val token=tokens.validAccessToken(requestContext)?:return Result.failure(IllegalStateException("signed_out"))
  if(activeAccountId!=account || !tokens.isCurrent(requestContext))throw kotlinx.coroutines.CancellationException("safety_account_changed")
  val value=call("Bearer $token")
  if(activeAccountId!=account || !tokens.isCurrent(requestContext))throw kotlinx.coroutines.CancellationException("safety_account_changed")
  return when(value){is ApiResult.Success->Result.success(value.value);is ApiResult.Failure->Result.failure(SafetyRequestException(value.error.code.name,value.error.httpStatus))}
 }
 private fun isFreshMeasurement(point:LiveLocation):Boolean {
  val measuredAt=runCatching{Instant.parse(point.recordedAt)}.getOrNull()?:return false
  val age=Duration.between(measuredAt,Instant.now()).toMillis()
  return age in -5_000L..15_000L
 }

 private companion object{const val OWNER="owner_account";const val EXPLICIT_RECIPIENTS="explicit_recipients";const val ACTIVE="active";const val ARMED="armed";const val GROUP="group";const val ROOM="room_id";const val REALTIME_TAG="PlainstrideRealtime"}
}

class SafetyRequestException(val category: String, val status: Int?) : Exception(category)

/** Account and consent generation captured when the explicit on action opens its notice. */
data class MapSharingConsent(val eventId: String, internal val accountId: String, internal val revision: Long)
