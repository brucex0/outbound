package com.plainstride.outbound.feature.social

import kotlinx.serialization.Serializable
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import retrofit2.Response
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import retrofit2.http.*
import com.plainstride.outbound.core.network.PlainstrideJson

@Serializable data class ActiveLiveSession(val id: String, val status: String, val runner: SocialPerson)
@Serializable data class ActiveLiveSessionsResponse(val sessions: List<ActiveLiveSession> = emptyList())

@Serializable data class FeedResponse(val posts: List<SocialPost> = emptyList(), val nextCursor: String? = null)
@Serializable data class ConnectionDto(val id: String, val status: String, val direction: String, val person: SocialPerson, val isInActiveWorkout: Boolean = false)
@Serializable data class ConnectionsResponse(val connections: List<ConnectionDto> = emptyList(), val nextCursor: String? = null)
@Serializable data class PeopleResponse(val people: List<SocialPerson> = emptyList(), val matchMode: String = "unknown")
@Serializable data class ConnectionRequestResponse(val id: String, val status: String, val requesterId: String)
@Serializable data class ProfileResponse(val person: SocialPerson, val recognitions: List<RecognitionAward> = emptyList())
@Serializable data class GroupsResponse(val groups: List<GroupSummary> = emptyList(), val nextCursor: String? = null)
@Serializable data class AwardsResponse(val awards: List<RecognitionAward> = emptyList())
@Serializable data class IdBody(val userId: String)
@Serializable data class CaptionBody(val caption: String? = null, val visibility: String = "connections")
@Serializable data class ReportBody(val targetType: String, val targetId: String, val reason: String)
@Serializable data class CheerBody(val recipientUserId: String, val presetType: String = "encouragement")
@Serializable data class CommentsResponse(val comments:List<SocialComment> = emptyList())
@Serializable data class CommentBody(val body:String)
@Serializable data class AttendanceBody(val attendanceMode:String="in_person")
@Serializable data class EventArrivalBody(val arrived: Boolean)
@Serializable data class EventFinishBody(val finished: Boolean)
// The API accepts an omitted recipient for share links, but rejects explicit null.
@OptIn(ExperimentalSerializationApi::class)
@Serializable data class EventInviteBody(@EncodeDefault(EncodeDefault.Mode.NEVER) val recipientUserId:String?=null)
@OptIn(ExperimentalSerializationApi::class)
@Serializable data class CreateGroupBody(val template:String="motivation",val name:String?=null,val description:String?=null,val city:String?=null,val activityInterests:List<String> = emptyList(),val memberUserIds:List<String> = emptyList(),@EncodeDefault(EncodeDefault.Mode.NEVER) val timeZone:String?=null,@EncodeDefault(EncodeDefault.Mode.NEVER) val resetWeekday:Int?=null,@EncodeDefault(EncodeDefault.Mode.NEVER) val idempotencyKey:String?=null)
@Serializable data class SetupGroupBody(val template:String="activities",val name:String,val description:String?=null,val city:String?=null,val activityInterests:List<String>,val visibility:String,val joinPolicy:String,val timeZone:String,val idempotencyKey:String)
@Serializable data class GroupImageBody(val base64:String,val contentType:String="image/jpeg")
@Serializable data class CommunityNextEvent(val title:String,val activityType:String,val startsAt:String,val durationMinutes:Int?=null)
@Serializable data class CommunityPreview(val groupId:String,val name:String,val description:String?=null,val city:String?=null,val joinPolicy:String,val imageUrl:String?=null,val nextEvent:CommunityNextEvent?=null,val membershipStatus:String?=null)
@Serializable data class CommunityShareLink(val url:String,val preview:CommunityPreview)
@Serializable data class CommunityJoinResult(val status:String,val group:GroupSummary?=null)
@Serializable data class GroupInviteBody(val recipientUserIds:List<String>,val idempotencyKey:String?=null)
@Serializable data class GroupFocusBody(val themeKey: String, val customThemeTitle: String? = null, val customThemeNote: String? = null, val apply: String = "now", val mode: String = "theme")
@Serializable data class RenameGroupBody(val name:String? = null, val city:String? = null, val memberActivityCreation:Boolean? = null)
@Serializable data class GroupMembershipPolicyBody(val joinPolicy:String,val memberInviteApprovalRequired:Boolean,val memberInvitesAllowed:Boolean)
@Serializable data class GroupCalendarBody(val resetWeekday:Int,val timeZone:String,val apply:String)
@Serializable data class GroupRoleBody(val role:String)
@Serializable data class GroupTransferBody(val recipientUserId:String)
@Serializable data class GroupCommitmentBody(val targetCount:Int?=null,val skipped:Boolean=false,val clear:Boolean=false)
@Serializable data class GroupMuteBody(val muted:Boolean)
@Serializable data class GroupNoticeBody(val title:String?=null,val body:String,val activityEventId:String?=null,val pinned:Boolean=false)
@Serializable data class GroupMutationResponse(val group:GroupSummary)
@Serializable data class GroupInvitationGroup(val id:String,val name:String)
@Serializable data class GroupInvitationDto(val id:String,val sender:SocialPerson,val group:GroupInvitationGroup,val status:String="pending",val approvalRequired:Boolean=false)
@Serializable data class GroupInvitationsResponse(val invitations:List<GroupInvitationDto> = emptyList())
@Serializable data class BlocksResponse(val blocks: List<BlockedAccount> = emptyList())
@Serializable data class NotificationsResponse(val notifications: List<SocialNotification> = emptyList())
@Serializable data class PresenceBody(val clientSessionId: String)
@OptIn(ExperimentalSerializationApi::class)
@Serializable data class CreateEventBody(val title:String,val startsAt:String,val durationMinutes:Int=60,val locationName:String?=null,val latitude:Double?=null,val longitude:Double?=null,val note:String?=null,val groupId:String?=null,val activityType:String="running",val participationMode:String="hybrid",val recurrence:EventRecurrence?=null,val idempotencyKey:String?=null,val scope:String="this",val stopRepeating:Boolean=false,@EncodeDefault(EncodeDefault.Mode.NEVER) val route:kotlinx.serialization.json.JsonElement?=null)
@Serializable data class EventInviteBatchBody(val recipientUserIds:List<String>)
@Serializable data class LinkActivityBody(val activityId:String)

@Serializable data class AdhocEventBody(val title:String,val activityType:String="running")
@Serializable data class OpenRoomInvitationResponse(val room: OpenRoomInvitation? = null)
@Serializable data class OpenRoomInvitation(val activityEventId: String, val invitationURL: String? = null)
@Serializable data class EventInvitationReview(val eventId: String, val title: String, val startsAt: String, val expiresAt: String? = null, val groupName: String? = null)
@Serializable data class EventInvitationContext(val kind: String, val scope: String = "occurrence", val review: EventInvitationReview? = null)
@Serializable data class AcceptEventInvitationBody(val eventId: String? = null, val startsAt: String? = null)
@Serializable data class AcceptedEventInvitation(val activityEventId:String)
interface SocialApiService {
    @GET("v1/social/activity-events/open-room") suspend fun openRoom(@Header("Authorization") auth:String,@Query("activityEventId") eventId:String?=null):Response<OpenRoomInvitationResponse>
    @POST("v1/social/activity-events/adhoc") suspend fun ensureAdhocEvent(@Header("Authorization") auth:String,@Body body:AdhocEventBody):Response<SocialEvent>
    @POST("v1/social/invitations/token/{token}/accept") suspend fun acceptEventToken(@Header("Authorization") auth:String,@Path("token") token:String,@Body body:AcceptEventInvitationBody = AcceptEventInvitationBody()):Response<AcceptedEventInvitation>
    @GET("v1/social/invitations/token/{token}") suspend fun eventInvitationContext(@Header("Authorization") auth:String,@Path("token") token:String,@Query("review") review:Boolean=true):Response<EventInvitationContext>
    @POST("v1/social/activity-events/{id}/close") suspend fun closeEvent(@Header("Authorization") auth:String,@Path("id") id:String):Response<Unit>

    @GET("v1/safety/live-shares/invited") suspend fun invitedLiveSessions(@Header("Authorization") auth: String): Response<ActiveLiveSessionsResponse>
    @GET("v1/social/home") suspend fun home(@Header("Authorization") auth: String): Response<SocialHome>
    @GET("v1/social/home") suspend fun feed(@Header("Authorization") auth: String, @Query("feedCursor") cursor: String? = null): Response<SocialHome>
    @GET("v1/social/connections") suspend fun connections(@Header("Authorization") auth: String, @Query("cursor") cursor: String? = null): Response<ConnectionsResponse>
    @GET("v1/social/people/search") suspend fun search(@Header("Authorization") auth: String, @Query("q") query: String): Response<PeopleResponse>
    @GET("v1/social/users/{id}/profile") suspend fun profile(@Header("Authorization") auth: String, @Path("id") id: String): Response<ProfileResponse>
    @POST("v1/social/connections") suspend fun connect(@Header("Authorization") auth: String, @Body body: IdBody): Response<ConnectionRequestResponse>
    @POST("v1/social/connections/{id}/accept") suspend fun accept(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @DELETE("v1/social/connections/{id}") suspend fun removeConnection(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @PATCH("v1/social/groups/{id}") suspend fun groupMembershipPolicy(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupMembershipPolicyBody):Response<GroupSummary>
    @POST("v1/social/groups/{id}/join-requests/{requestId}/{decision}") suspend fun reviewGroupMembership(@Header("Authorization") auth:String,@Path("id") id:String,@Path("requestId") requestId:String,@Path("decision") decision:String):Response<GroupMutationResponse>
    @PATCH("v1/social/activity-events/{id}") suspend fun updateEvent(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:CreateEventBody):Response<SocialEvent>
    @POST("v1/social/activity-events/{id}/cancel") suspend fun cancelEvent(@Header("Authorization") auth:String,@Path("id") id:String,@Query("scope") scope:String):Response<SocialEvent>
    @POST("v1/social/groups/{id}/join-requests") suspend fun joinGroup(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @POST("v1/social/groups/{id}/leave") suspend fun leaveGroup(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @PUT("v1/social/posts/{id}/cheer") suspend fun cheer(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @DELETE("v1/social/posts/{id}/cheer") suspend fun removeCheer(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @GET("v1/social/posts/{id}/photos") suspend fun postPhotos(@Header("Authorization") auth: String, @Path("id") id: String): Response<SocialPostPhotosResponse>
    @PATCH("v1/social/posts/{id}/map-visibility")
    suspend fun setPostMapVisibility(
        @Header("Authorization") auth: String,
        @Path("id") id: String,
        @Body body: PostMapVisibilityBody,
    ): Response<SocialPost>

    @DELETE("v1/social/posts/{id}") suspend fun deletePost(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @POST("v1/social/reports") suspend fun reportPost(@Header("Authorization") auth: String, @Body body: ReportBody): Response<Unit>
    @POST("v1/social/users/{id}/block") suspend fun block(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @DELETE("v1/social/users/{id}/block") suspend fun unblock(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
    @GET("v1/social/blocks") suspend fun blocks(@Header("Authorization") auth: String): Response<BlocksResponse>
    @POST("v1/social/connection-links") suspend fun connectionLink(@Header("Authorization") auth: String): Response<ConnectionLink>
    @GET("v1/social/connection-links/{code}") suspend fun connectionLinkPreview(@Header("Authorization") auth: String, @Path("code") code: String): Response<ConnectionLinkPreview>
    @POST("v1/social/connection-links/{code}/request") suspend fun consumeConnectionLink(@Header("Authorization") auth: String, @Path("code") code: String): Response<ConnectionLinkResult>
    @POST("v1/social/referrals") suspend fun referralLink(@Header("Authorization") auth: String): Response<ConnectionLink>
    @PUT("v1/social/workout-presence") suspend fun setPresence(@Header("Authorization") auth: String, @Body body: PresenceBody): Response<Unit>
    @DELETE("v1/social/workout-presence/{id}") suspend fun clearPresence(@Header("Authorization") auth: String, @Path("id") clientSessionId: String): Response<Unit>
    @GET("v1/social/notifications") suspend fun notifications(@Header("Authorization") auth: String): Response<NotificationsResponse>
    @POST("v1/social/notifications/read-all") suspend fun readNotifications(@Header("Authorization") auth: String): Response<Unit>
    @GET("v1/social/posts/{id}/comments") suspend fun comments(@Header("Authorization") auth:String,@Path("id") id:String):Response<CommentsResponse>
    @POST("v1/social/posts/{id}/comments") suspend fun comment(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:CommentBody):Response<SocialComment>
    @DELETE("v1/social/comments/{id}") suspend fun deleteComment(@Header("Authorization") auth:String,@Path("id") id:String):Response<Unit>
    @POST("v1/social/activity-events/{id}/rsvp") suspend fun rsvp(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:AttendanceBody):Response<Unit>
    @POST("v1/social/activity-events/{id}/arrival")
    suspend fun setEventArrival(@Header("Authorization") auth: String, @Path("id") id: String, @Body body: EventArrivalBody): Response<Unit>
    @POST("v1/social/activity-events/{id}/finish")
    suspend fun setEventFinish(@Header("Authorization") auth: String, @Path("id") id: String, @Body body: EventFinishBody): Response<Unit>
    @DELETE("v1/social/activity-events/{id}/rsvp") suspend fun leaveEvent(@Header("Authorization") auth:String,@Path("id") id:String):Response<Unit>
    @POST("v1/social/activity-events/{id}/invitations") suspend fun inviteEvent(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:EventInviteBody):Response<EventInvitation>
    @POST("v1/social/activity-events/{id}/guest-link") suspend fun enableGuestLink(@Header("Authorization") auth:String,@Path("id") id:String):Response<WeeklyRunGuests>
    @DELETE("v1/social/activity-events/{id}/guest-link") suspend fun revokeGuestLink(@Header("Authorization") auth:String,@Path("id") id:String):Response<WeeklyRunGuests>
    @GET("v1/social/activity-events/{id}") suspend fun event(@Header("Authorization") auth:String,@Path("id") id:String):Response<SocialEvent>
    @POST("v1/social/activity-events") suspend fun createEvent(@Header("Authorization") auth:String,@Body body:CreateEventBody):Response<SocialEvent>
    @POST("v1/social/activity-events/{id}/invitations/batch") suspend fun inviteEventBatch(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:EventInviteBatchBody):Response<Unit>
    @DELETE("v1/social/activity-events/{eventId}/invitations/{invitationId}") suspend fun cancelEventInvitation(@Header("Authorization") auth:String,@Path("eventId") eventId:String,@Path("invitationId") invitationId:String):Response<Unit>
    @POST("v1/social/activity-events/{id}/link-activity") suspend fun linkActivity(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:LinkActivityBody):Response<Unit>
    @POST("v1/social/activity-events/{id}/no-recording") suspend fun noRecording(@Header("Authorization") auth:String,@Path("id") id:String):Response<Unit>
    @GET("v1/social/activity-events/{id}/results") suspend fun eventResults(@Header("Authorization") auth:String,@Path("id") id:String):Response<ActivityEventResult>
    @POST("v1/social/invitations/{id}/accept") suspend fun acceptEventInvitation(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:AttendanceBody=AttendanceBody()):Response<Unit>
    @POST("v1/social/invitations/{id}/decline") suspend fun declineEventInvitation(@Header("Authorization") auth:String,@Path("id") id:String):Response<Unit>
    @GET("v1/social/groups") suspend fun groups(@Header("Authorization") auth: String, @Query("scope") scope: String = "mine", @Query("query") query: String? = null, @Query("city") city: String? = null, @Query("cursor") cursor: String? = null): Response<GroupsResponse>
    @GET("v1/social/groups/{id}") suspend fun group(@Header("Authorization") auth: String, @Path("id") id: String, @Query("invitationId") invitationId: String? = null): Response<GroupSummary>
    @POST("v1/social/groups/{id}/notices") suspend fun createGroupNotice(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupNoticeBody):Response<GroupMutationResponse>
    @POST("v1/social/groups/{id}/notices/read") suspend fun markGroupNoticesRead(@Header("Authorization") auth:String,@Path("id") id:String):Response<GroupMutationResponse>
    @PATCH("v1/social/groups/{id}") suspend fun renameGroup(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:RenameGroupBody):Response<GroupSummary>
    @PUT("v1/social/groups/{id}/calendar") suspend fun updateGroupCalendar(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupCalendarBody):Response<GroupSummary>
    @PUT("v1/social/groups/{id}/commitment") suspend fun groupCommitment(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupCommitmentBody):Response<GroupSummary>
    @PUT("v1/social/groups/{id}/notifications") suspend fun muteGroup(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupMuteBody):Response<GroupSummary>
    @DELETE("v1/social/groups/{id}/members/{userId}") suspend fun removeGroupMember(@Header("Authorization") auth:String,@Path("id") id:String,@Path("userId") userId:String):Response<GroupSummary>
    @PATCH("v1/social/groups/{id}/members/{userId}/role") suspend fun updateGroupMemberRole(@Header("Authorization") auth:String,@Path("id") id:String,@Path("userId") userId:String,@Body body:GroupRoleBody):Response<GroupSummary>
    @POST("v1/social/groups/{id}/transfer") suspend fun transferGroupOwnership(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupTransferBody):Response<GroupSummary>
    @POST("v1/social/groups/{id}/invitations/{invitationId}/cancel") suspend fun cancelGroupInvitation(@Header("Authorization") auth:String,@Path("id") id:String,@Path("invitationId") invitationId:String):Response<GroupMutationResponse>
    @POST("v1/social/groups/{id}/cheers") suspend fun groupCheer(@Header("Authorization") auth: String, @Path("id") id: String, @Body body: CheerBody): Response<Unit>
    @PATCH("v1/social/groups/{id}/image") suspend fun uploadGroupImage(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupImageBody):Response<GroupSummary>
    @POST("v1/social/groups/setup") suspend fun setupGroup(@Header("Authorization") auth:String,@Body body:SetupGroupBody):Response<GroupSummary>
    @POST("v1/social/groups/{id}/share-links") suspend fun shareCommunity(@Header("Authorization") auth:String,@Path("id") id:String):Response<CommunityShareLink>
    @GET("invite/community/{token}/preview") suspend fun previewCommunity(@Header("Authorization") auth:String,@Path("token") token:String):Response<CommunityPreview>
    @POST("invite/community/{token}/join") suspend fun joinCommunity(@Header("Authorization") auth:String,@Path("token") token:String):Response<CommunityJoinResult>
    @POST("v1/social/groups") suspend fun createGroup(@Header("Authorization") auth:String,@Body body:CreateGroupBody):Response<GroupSummary>
    @POST("v1/social/groups/{id}/invitations") suspend fun inviteGroup(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupInviteBody):Response<GroupMutationResponse>
    @POST("v1/social/groups/{id}/focus") suspend fun focusGroup(@Header("Authorization") auth:String,@Path("id") id:String,@Body body:GroupFocusBody):Response<GroupSummary>
    @POST("v1/social/groups/{id}/archive") suspend fun archiveGroup(@Header("Authorization") auth:String,@Path("id") id:String):Response<GroupSummary>
    @POST("v1/social/groups/{id}/reactivate") suspend fun reactivateGroup(@Header("Authorization") auth:String,@Path("id") id:String):Response<GroupSummary>
    @POST("v1/social/groups/invitations/{id}/accept") suspend fun acceptGroupInvitation(@Header("Authorization") auth:String,@Path("id") id:String):Response<GroupSummary>
    @POST("v1/social/groups/invitations/{id}/decline") suspend fun declineGroupInvitation(@Header("Authorization") auth:String,@Path("id") id:String):Response<Unit>
    @GET("v1/social/groups/invitations/inbox") suspend fun groupInvitations(@Header("Authorization") auth:String):Response<GroupInvitationsResponse>
    @POST("invite/group/{token}/consume") suspend fun consumeGroupInvite(@Header("Authorization") auth:String,@Path("token") token:String):Response<GroupSummary>
    @GET("v1/recognition") suspend fun awards(@Header("Authorization") auth: String): Response<AwardsResponse>
}

fun createSocialApi(baseUrl: String, client: OkHttpClient): SocialApiService = Retrofit.Builder()
    .baseUrl(if (baseUrl.endsWith('/')) baseUrl else "$baseUrl/")
    .client(client)
    .addConverterFactory(PlainstrideJson.asConverterFactory("application/json".toMediaType()))
    .build().create(SocialApiService::class.java)

@kotlinx.serialization.Serializable
data class PostMapVisibilityBody(val hideRouteEndpoints: Boolean)
