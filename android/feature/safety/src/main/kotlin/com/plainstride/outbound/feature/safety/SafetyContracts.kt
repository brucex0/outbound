package com.plainstride.outbound.feature.safety

import kotlinx.serialization.Serializable
import retrofit2.Response
import retrofit2.http.*
import okhttp3.OkHttpClient
import okhttp3.MediaType.Companion.toMediaType
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import com.plainstride.outbound.core.network.PlainstrideJson

@Serializable data class TrustedContact(val id:String,val displayName:String,val isDefault:Boolean=false)
@Serializable data class DeliveryTarget(val channel:String,val label:String?=null,val address:String?=null)
@Serializable data class SyncedTrustedContacts(val contractVersion:Int=1,val contactUserIds:List<String> = emptyList(),val defaultContactUserId:String?=null,val updatedAt:String?=null)
@Serializable data class PutTrustedContactsRequest(val contactUserIds:List<String>,val defaultContactUserId:String?=null)
@Serializable data class PutTrustedContactsResponse(val contractVersion:Int=1,val contactUserIds:List<String>,val defaultContactUserId:String?=null,val updatedAt:String?=null)
// Omit absent optional strings: the server accepts omission, not JSON null.
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
@Serializable data class CreateLiveShareRequest(@kotlinx.serialization.EncodeDefault(kotlinx.serialization.EncodeDefault.Mode.NEVER) val activityId:String?=null,val recipientUserIds:List<String> = emptyList(),@kotlinx.serialization.EncodeDefault(kotlinx.serialization.EncodeDefault.Mode.NEVER) val sport:String?=null,@kotlinx.serialization.EncodeDefault(kotlinx.serialization.EncodeDefault.Mode.NEVER) val title:String?=null,val expiresInSeconds:Int=14400)
@Serializable data class LiveShare(val id:String,val shareURL:String?=null,val status:String,val startedAt:String,val expiresAt:String,val stale:Boolean=false)
@Serializable data class LiveLocation(val recordedAt:String,val latitude:Double,val longitude:Double,val altitudeM:Double?=null,val accuracyM:Double?=null,val elapsedSeconds:Int,val distanceM:Double,val currentPaceSecsPerKm:Double?=null,val heartRate:Int?=null)
@Serializable data class LiveRunner(val id:String,val displayName:String,val username:String?=null,val avatarUrl:String?=null)
@Serializable data class LiveRoutePoint(val recordedAt:String?=null,val latitude:Double,val longitude:Double)
@Serializable data class VoiceCheerReceipt(val id:String,val createdAt:String,val deliveredAt:String?=null,val playedAt:String?=null,val acknowledgedAt:String?=null)
@Serializable data class InvitedLiveShare(val id:String,val status:String,val runner:LiveRunner,val sport:String="run",val title:String="Live run",val voiceCheerEnabled:Boolean=false,val startedAt:String,val expiresAt:String,val endedAt:String?=null,val lastLocationAt:String?=null,val lastLocation:LiveRoutePoint?=null,val routePreview:List<LiveRoutePoint> = emptyList(),val elapsedSeconds:Int=0,val distanceM:Double=0.0,val currentPaceSecsPerKm:Double?=null,val heartRate:Int?=null,val latestCheer:VoiceCheerReceipt?=null)
@Serializable data class InvitedLiveShares(val sessions:List<InvitedLiveShare> = emptyList())
@Serializable data class VoiceCheerRequest(val audioBase64:String,val contentType:String="audio/mp4",val durationMs:Int)
@Serializable data class VoiceCheerResponse(val id:String,val createdAt:String)
@Serializable data class VoiceCheerSender(val id:String,val displayName:String,val avatarUrl:String?=null)
@Serializable data class VoiceCheer(val id:String,val audioBase64:String,val contentType:String,val durationMs:Int,val createdAt:String,val deliveredAt:String,val sender:VoiceCheerSender)
@Serializable data class VoiceCheersResponse(val cheers:List<VoiceCheer> = emptyList())
@Serializable data class PushDeviceRequest(val token:String,val platform:String="android",val appBundle:String,val locale:String?=null)
@Serializable data class InboxActor(val id:String,val displayName:String,val avatarUrl:String?=null)
@Serializable data class InboxNotification(val id:String,val type:String,val objectId:String?=null,val message:String,val readAt:String?=null,val createdAt:String="",val actor:InboxActor?=null)
@Serializable data class InboxResponse(val notifications:List<InboxNotification> = emptyList())
@Serializable data class GroupRunParticipant(val id:String,val userId:String,val displayName:String,val status:String,val lastLocationAt:String?=null,val lastLocation:GroupRunPoint?=null,val lastActivitySnapshot:GroupRunProgress?=null,val joinedAt:String?=null)
@Serializable data class GroupRunPoint(val latitude:Double,val longitude:Double,val altitudeM:Double?=null,val accuracyM:Double?=null)
@Serializable data class GroupRunProgress(val elapsedSeconds:Int=0,val distanceM:Double=0.0,val paceSecondsPerKM:Double?=null)
@Serializable data class GroupRun(val id:String,val status:String,val title:String?=null,val sport:String?=null,val creatorUserId:String,val currentUserId:String,val startedAt:String,val expiresAt:String,val inviteURL:String?=null,val participants:List<GroupRunParticipant> = emptyList(),val activityEventId:String,val endedAt:String?=null,val activityEventKind:String,val locationAuthorizationVersion:Int?=null,val eventClosedAt:String?=null,val capabilities:com.plainstride.outbound.feature.social.EventCapabilities)
@Serializable data class GroupMapConsent(val explicitLocationConsent:Boolean)
@Serializable data class GroupLocationUpdate(val recordedAt:String,val latitude:Double,val longitude:Double,val altitudeM:Double?=null,val accuracyM:Double?=null,val elapsedSeconds:Int,val distanceM:Double,val paceSecondsPerKM:Double?=null,val sharingStartedAt:String?=null)
@Serializable data class RealtimeTokenRequest(val kind:String,val sessionId:String)
@Serializable data class RealtimeToken(val token:String,val expiresAt:Long,val channel:String,val clientId:String)

@Serializable data class VoicePerson(val id:String,val displayName:String,val isLeader:Boolean=false,val avatarUrl:String?=null,val role:String?=null)
@Serializable data class VoiceRoom(val id:String,val kind:String,val expiresAt:String,val isHost:Boolean,val canBroadcast:Boolean,val participants:List<VoicePerson>,val coachId:String?=null,val role:String?=null,val replyTargetId:String?=null,val state:String?=null)
@Serializable data class VoiceMessage(val id:String,val sender:VoicePerson,val audience:String,val audioBase64:String,val durationMs:Int,val createdAt:String,val expiresAt:String)
@Serializable data class VoiceReceipt(val deliveredAt:String?=null,val playedAt:String?=null)
@Serializable data class VoiceSent(val id:String,val audience:String,val recipients:List<VoiceReceipt>)
@Serializable data class VoiceCompletion(val messageIds:List<String> = emptyList(),val cheerIds:List<String> = emptyList())
@Serializable data class VoiceFeed(val completed:VoiceCompletion = VoiceCompletion(),val messages:List<VoiceMessage>,val sent:List<VoiceSent>)
@Serializable data class VoiceUpload(val clientId:String,val audience:String,val recipientId:String?=null,val audioBase64:String,val durationMs:Int)
@Serializable data class VoiceId(val id:String,val completed:VoiceCompletion = VoiceCompletion(),val peerId:String?=null)
@Serializable data class VoiceOK(val ok:Boolean)
@Serializable data class VoiceLeader(val enabled:Boolean)
interface SafetyApi {
 @GET("v1/live/group-runs/activity-events/{id}/coach-view") suspend fun groupCoach(@Header("Authorization") auth:String,@Path("id") id:String):Response<GroupCoachSnapshot>
 @GET("v1/voice/contexts/{kind}/{id}") suspend fun voiceContext(@Header("Authorization") auth:String,@Path("kind") kind:String,@Path("id") id:String):Response<VoiceRoom>
 @GET("v1/voice/{id}/messages") suspend fun voiceMessages(@Header("Authorization") auth:String,@Path("id") id:String):Response<VoiceFeed>
 @POST("v1/voice/{id}/messages") suspend fun sendVoice(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:VoiceUpload):Response<VoiceId>
 @POST("v1/voice/{id}/messages/{messageId}/played") suspend fun voicePlayed(@Header("Authorization") auth:String,@Path("id") id:String,@Path("messageId") messageId:String):Response<VoiceOK>
 @PUT("v1/voice/{id}/leaders/{userId}") suspend fun voiceLeader(@Header("Authorization") auth:String,@Path("id") id:String,@Path("userId") userId:String,@Body body:VoiceLeader):Response<VoiceOK>
 @POST("v1/voice/contexts/group/{id}/end") suspend fun endVoice(@Header("Authorization") auth:String,@Path("id") id:String):Response<VoiceOK>
 @POST("v1/realtime/token") suspend fun realtimeToken(@Header("Authorization") auth:String,@Body body:RealtimeTokenRequest):Response<RealtimeToken>
 @GET("v1/safety/trusted-contacts") suspend fun trustedContacts(@Header("Authorization") auth:String):Response<SyncedTrustedContacts>
 @PUT("v1/safety/trusted-contacts") suspend fun putTrustedContacts(@Header("Authorization") auth:String,@Body body:PutTrustedContactsRequest):Response<PutTrustedContactsResponse>
 @POST("v1/safety/live-shares") suspend fun create(@Header("Authorization") auth:String,@Body body:CreateLiveShareRequest):Response<LiveShare>
 @GET("v1/safety/live-shares/{id}") suspend fun liveShare(@Header("Authorization") auth:String,@Path("id") id:String):Response<LiveShare>
 @PATCH("v1/safety/live-shares/{id}/location") suspend fun update(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:LiveLocation):Response<LiveShare>
 @POST("v1/safety/live-shares/{id}/end") suspend fun end(@Header("Authorization") auth:String,@Path("id") id:String):Response<LiveShare>
 @GET("v1/safety/live-shares/invited") suspend fun invitedShares(@Header("Authorization") auth:String):Response<InvitedLiveShares>
 @GET("v1/safety/live-shares/invited/{id}") suspend fun invitedShare(@Header("Authorization") auth:String,@Path("id") id:String):Response<InvitedLiveShare>
 @POST("v1/safety/live-shares/invited/{id}/cheers") suspend fun sendVoiceCheer(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:VoiceCheerRequest):Response<VoiceCheerResponse>
 @GET("v1/safety/live-shares/{id}/cheers") suspend fun voiceCheers(@Header("Authorization") auth:String,@Path("id") id:String):Response<VoiceCheersResponse>
 @POST("v1/safety/live-shares/{id}/cheers/{cheerId}/played") suspend fun markVoiceCheerPlayed(@Header("Authorization") auth:String,@Path("id") id:String,@Path("cheerId") cheerId:String):Response<VoiceCheerReceipt>
 @POST("v1/safety/live-shares/{id}/cheers/{cheerId}/acknowledge") suspend fun acknowledgeVoiceCheer(@Header("Authorization") auth:String,@Path("id") id:String,@Path("cheerId") cheerId:String):Response<VoiceCheerReceipt>
 @PUT("v1/notifications/devices") suspend fun register(@Header("Authorization") auth:String,@Body body:PushDeviceRequest):Response<Unit>
 @DELETE("v1/notifications/devices/{token}") suspend fun unregister(@Header("Authorization") auth:String,@Path("token") token:String):Response<Unit>
 @GET("v1/social/notifications") suspend fun inbox(@Header("Authorization") auth:String):Response<InboxResponse>
 @POST("v1/social/notifications/read-all") suspend fun readAll(@Header("Authorization") auth:String):Response<Unit>
 @POST("v1/live/group-runs/activity-events/{activityEventId}") suspend fun joinActivityGroupRun(@Header("Authorization") auth:String,@Path("activityEventId") activityEventId:String,@Body consent:GroupMapConsent):Response<GroupRun>
 @GET("v1/live/group-runs/{id}") suspend fun groupRun(@Header("Authorization") auth:String,@Path("id") id:String):Response<GroupRun>
 @PATCH("v1/live/group-runs/{id}/participants/me/location") suspend fun updateGroupLocation(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupLocationUpdate):Response<GroupRun>
 @POST("v1/live/group-runs/{id}/participants/me/leave") suspend fun leaveGroupRun(@Header("Authorization") auth:String,@Path("id") id:String):Response<GroupRun>
 @POST("v1/live/group-runs/{id}/participants/me/finish") suspend fun finishGroupRun(@Header("Authorization") auth:String,@Path("id") id:String):Response<GroupRun>
}
fun createSafetyApi(baseUrl:String,client:OkHttpClient):SafetyApi=Retrofit.Builder().baseUrl(if(baseUrl.endsWith('/'))baseUrl else "$baseUrl/").client(client).addConverterFactory(PlainstrideJson.asConverterFactory("application/json".toMediaType())).build().create(SafetyApi::class.java)

sealed interface NotificationDestination { data object Connections:NotificationDestination; data object Inbox:NotificationDestination; data class Activity(val id:String):NotificationDestination; data class Post(val id:String):NotificationDestination; data class Event(val id:String):NotificationDestination; data class Invitation(val id:String):NotificationDestination; data class Group(val id:String):NotificationDestination; data class GroupRun(val id:String):NotificationDestination; data class Live(val id:String):NotificationDestination }
