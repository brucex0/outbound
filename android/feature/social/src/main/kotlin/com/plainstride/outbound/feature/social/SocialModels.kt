package com.plainstride.outbound.feature.social

import kotlinx.serialization.Serializable
import kotlinx.serialization.SerialName
import kotlinx.serialization.json.JsonElement

@Serializable data class SocialPerson(
    val id: String,
    val displayName: String,
    val username: String? = null,
    val avatarUrl: String? = null,
    @SerialName("relationship") val relationshipDetails: SocialRelationship? = null,
    @kotlinx.serialization.Transient val relationship: String = relationshipDetails?.status ?: "none",
    val isActive: Boolean = false,
    val isGuest: Boolean = false,
    val recognitions: List<RecognitionAward> = emptyList(),
    @kotlinx.serialization.Transient val connectionId: String? = relationshipDetails?.id,
    @kotlinx.serialization.Transient val connectionDirection: String? = relationshipDetails?.direction,
)
@Serializable data class SocialRelationship(val id: String, val status: String, val direction: String)
@Serializable data class RecognitionAward(
    val badgeId: String,
    @SerialName("earnedAt") val awardedAt: String,
    @SerialName("shareEligible") val shareable: Boolean = false,
)
@Serializable data class RoutePoint(val latitude: Double, val longitude: Double)
@Serializable data class FeedActivity(
    val id: String,
    val title: String = "Activity",
    val type: String = "running",
    val startedAt: String,
    val endedAt: String? = null,
    val distanceM: Double? = null,
    val durationSecs: Int? = null,
    val elevationM: Double? = null,
    val energyKilocalories: Int? = null,
    @SerialName("avgPace") val averagePaceSecsPerKm: Double? = null,
    val route: JsonElement? = null,
    val isIndoor: Boolean = false,
    val indoorArea: com.plainstride.outbound.core.model.activity.IndoorWorkoutArea? = null,
    val photos: List<ActivityPhoto> = emptyList(),
    val photoCount: Int? = null,
    val eventAttribution: com.plainstride.outbound.core.model.activity.GroupActivityAttribution? = null,
    val recognitions: List<ActivityRecognition> = emptyList(),
) {
    val totalPhotoCount: Int get() = photoCount ?: photos.size
}
@Serializable data class ActivityRecognition(val badgeId: String, val earnedAt: String? = null)
@Serializable data class ActivityPhoto(
    val id: String,
    val clientPhotoId: String = id,
    val url: String? = null,
    val thumbnailUrl: String? = null,
    val takenAt: String = "",
    val paceAtShot: Double? = null,
    val hrAtShot: Int? = null,
    val distAtShot: Double? = null,
    val latitude: Double? = null,
    val longitude: Double? = null,
    val captureContext: String? = null,
)
@Serializable data class SocialPostPhotosResponse(val photos: List<ActivityPhoto> = emptyList())
@Serializable data class SocialPost(
    val id: String,
    @SerialName("user")
    val author: SocialPerson,
    val activity: FeedActivity? = null,
    val caption: String? = null,
    @SerialName("reactionCount")
    val cheerCount: Int = 0,
    val commentCount: Int = 0,
    @SerialName("currentUserCheered")
    val viewerHasCheered: Boolean = false,
    val cheers: List<SocialPerson> = emptyList(),
    val isCurrentUser: Boolean = false,
    val createdAt: String? = null,
    val hideRouteEndpoints: Boolean? = null,
) {
    val activityTimestamp: String?
        get() {
            val currentActivity = activity ?: return createdAt
            return currentActivity.endedAt ?: runCatching {
                java.time.OffsetDateTime.parse(currentActivity.startedAt)
                    .plusSeconds((currentActivity.durationSecs ?: 0).toLong())
                    .toString()
            }.getOrDefault(currentActivity.startedAt)
        }
}
@Serializable data class SocialGroup(
    val id: String,
    val name: String,
    val description: String? = null,
    val city: String? = null,
    val memberCount: Int = 0,
    val joined: Boolean = false,
    val groupType: String? = null,
    val trustPolicy: String? = null,
    val canJoin: Boolean? = null,
    val contextLabel: String? = null,
)
@Serializable data class EventCapabilities(val canInvite:Boolean=false,val canClose:Boolean=false,val mapJoin:Boolean=false,val directInvite:Boolean=false)
@Serializable data class WeeklyRunGuest(val id: String, val name: String)
@Serializable data class WeeklyRunGuests(
    val invitationURL: String? = null,
    val guestCount: Int = 0,
    val guests: List<WeeklyRunGuest> = emptyList(),
    val seriesEligible: Boolean = true,
)

@Serializable data class SocialEvent(
    val weeklyGuests: WeeklyRunGuests? = null,
    val createdForAdhocRequest: Boolean? = null,
    val kind: String = "scheduled",
    val closedAt: String? = null,
    val capabilities: EventCapabilities = EventCapabilities(),
    val id: String,
    val seriesId: String? = null,
    val recurrence: EventRecurrence? = null,
    @SerialName("title") val name: String,
    val startsAt: String,
    val endsAt: String? = null,
    val locationName: String? = null,
    val participationMode: String = "hybrid",
    @SerialName("currentUserGoing") val joined: Boolean = false,
    val status: String = "scheduled",
    val note: String? = null,
    val canParticipate: Boolean? = null,
    val startedCount: Int = 0,
    val attendeeCount: Int = 0,
    val arrivedCount: Int = 0,
    val finishedCount: Int = 0,
    val currentUserRole: String = "viewer",
    val currentUserCanCancel: Boolean = false,
    val currentUserOutcome: String? = null,
    val currentUserAttendanceMode: String? = null,
    val currentUserArrivedAt: String? = null,
    val currentUserFinishedAt: String? = null,
    val source: SocialEventSource? = null,
    val paceNote: String? = null,
    val latitude: Double? = null,
    val longitude: Double? = null,
    val creator: SocialPerson? = null,
    val group: SocialGroup? = null,
    val activityType: String? = null,
    val attendeePreview: List<SocialPerson> = emptyList(),
    val participants: List<SocialEventParticipant> = emptyList(),
    val options: List<SocialEventOption> = emptyList(),
    val compatibility: SocialEventCompatibility? = null,
    // Geometry is supplied only by authorized event detail, never discovery/list summaries.
    val route: ActivityEventRoute? = null,
)
// A scheduled event's clock is not its live-map lifetime. Adhoc room leases
// additionally honor the server capability and their own absolute deadline.
val SocialEvent.isRoomOpen: Boolean
    get() {
        if (closedAt != null || status == "cancelled") return false
        if (kind != "adhoc") return true
        if (!capabilities.mapJoin) return false
        val deadline = endsAt?.let { value -> runCatching { java.time.Instant.parse(value) }.getOrNull() }
            ?: return false
        return deadline.isAfter(java.time.Instant.now())
    }

@Serializable data class SocialEventSource(val kind: String)
@Serializable data class SocialEventParticipant(
    val person: SocialPerson,
    val attendanceMode: String? = null,
    val status: String = "going",
    val outcome: String? = null,
    val startedAt: String? = null,
    val isRecording: Boolean = false,
    val arrivedAt: String? = null,
    val finishedAt: String? = null,
)
@Serializable data class SocialEventOption(val id: String, val label: String, val distanceMeters: Double? = null)
@Serializable data class SocialEventCompatibility(val groupId: String, val explanation: String)
@Serializable data class SocialInvitation(val id: String, val kind: String, val title: String, val sender: SocialPerson, val objectId: String? = null, val status: String = "pending")
@Serializable data class GroupCommitment(val targetCount: Int? = null, val skipped: Boolean = false)
@Serializable data class GroupMember(
    val id: String = "",
    @SerialName("user") val person: SocialPerson,
    val role: String = "member",
    val isCurrentUser: Boolean = false,
    @SerialName("contributedCount") val completed: Int = 0,
    val commitment: GroupCommitment? = null,
    val recentActivity: GroupRecentActivity? = null,
) {
    val target: Int? get() = commitment?.targetCount
    val skipped: Boolean get() = commitment?.skipped == true
}
@Serializable data class GroupRecentActivity(val type:String="running",val title:String?=null,val startedAt:String,val durationSecs:Int?=null,val distanceM:Double?=null,val elevationM:Double?=null,val avgPace:Double?=null,val avgHeartRate:Int?=null,val energyKilocalories:Int?=null)
@Serializable data class GroupFocus(val mode: String = "none", val focusConfigured: Boolean = false, val sharedTarget: Int? = null, val themeKey: String? = null, val themeTitle: String? = null, val themeNote: String? = null)
@Serializable data class GroupWeek(val id: String = "none", val focusMode: String = "none", val focusConfigured: Boolean = false, val contributedCount: Int = 0, val targetCount: Int? = null, val themeKey: String? = null, val themeTitle: String? = null, val themeNote: String? = null, val state: String = "open")
@Serializable data class GroupNotice(val id:String,val title:String?=null,val body:String,val pinned:Boolean=false,val publishedAt:String?=null,val editedAt:String?=null)
@Serializable data class GroupInvitationSnapshot(val id:String,val recipient:SocialPerson?=null,val status:String="pending")
@Serializable data class GroupJoinRequest(val id:String,val requester:SocialPerson,val inviter:SocialPerson?=null,val createdAt:String)
@Serializable data class EventRecurrence(val timeZone:String,val intervalWeeks:Int=1,val weekdays:List<Int>,val untilDate:String?=null)
@Serializable data class GroupCapability(val weeklyTheme:Boolean=false,val workoutContributions:Boolean=false,val presetCheers:Boolean=false,val notices:Boolean=false,val scheduledActivities:Boolean=true)
@Serializable data class GroupActivitySummary(val id:String,val title:String,val startsAt:String,val endsAt:String?=null,val locationName:String?=null,val paceNote:String?=null,val status:String="scheduled",val attendeeCount:Int=0,val currentUserGoing:Boolean=false)
@Serializable data class GroupCheer(val id:String,val senderUserId:String,val recipientUserId:String,val presetType:String,val createdAt:String)
@Serializable data class GroupMoment(val id:String,val type:String,val createdAt:String,val title:String?=null)
@Serializable data class GroupWeekHistory(val id:String,val startsAt:String,val themeKey:String?=null,val themeTitle:String?=null,val state:String="recorded")
@Serializable data class GroupPendingRequest(val status:String="pending")
@Serializable data class GroupSummary(
    val id: String,
    val name: String,
    val lifecycle: String,
    val role: String? = null,
    val membershipRole: String? = null,
    val imageUrl: String? = null,
    val trustPolicy: String? = null,
    val visibility: String? = null,
    val joinPolicy: String? = null,
    val description: String? = null,
    val city: String? = null,
    val resetWeekday: Int = 1,
    val timeZone: String = "",
    val memberLimit: Int = 500,
    val memberCount: Int = 0,
    val owner: SocialPerson? = null,
    val completionPresentationPending: Boolean = false,
    val currentUserMuted: Boolean = false,
    val eligibleForToday: Boolean = false,
    val upcomingFocus: GroupFocus = GroupFocus(),
    val week: GroupWeek = GroupWeek(),
    val members: List<GroupMember> = emptyList(),
    val invitations: List<GroupInvitationSnapshot> = emptyList(),
    val upcomingActivities: List<GroupActivitySummary> = emptyList(),
    val cheers: List<GroupCheer> = emptyList(),
    val recentMoments: List<GroupMoment> = emptyList(),
    val history: List<GroupWeekHistory>? = null,
    val capabilities: GroupCapability = GroupCapability(),
    val notices: List<GroupNotice> = emptyList(),
    val unreadNoticeCount: Int = 0,
    val pendingRequest: GroupPendingRequest? = null,
    val memberInviteApprovalRequired: Boolean = true,
    val memberInvitesAllowed: Boolean = true,
    val memberActivityCreation: Boolean = true,
    val canInvite: Boolean = false,
    val pendingRequestCount: Int = 0,
    val joinRequests: List<GroupJoinRequest> = emptyList(),
    val invitationPreview: Boolean = false,
    val pendingInvitation: GroupInvitationDto? = null,
    val featured: Boolean = false,
    val organizationVerificationState: String = "unverified",
) {
    val currentUserRole: String? get() = role ?: membershipRole
    val focusMode: String get() = week.focusMode
    val completed: Int get() = week.contributedCount
    val target: Int? get() = week.targetCount
}
@Serializable data class SocialHome(
    val connections: List<SocialPerson> = emptyList(),
    val connectionNextCursor: String? = null,
    val posts: List<SocialPost> = emptyList(),
    val upcomingRuns: List<SocialEvent> = emptyList(),
    val pastEvents: List<SocialEvent> = emptyList(),
    val invitations: List<SocialInvitation> = emptyList(),
    val groups: List<GroupSummary> = emptyList(),
    val recognitions: List<RecognitionAward> = emptyList(),
    @SerialName("nextFeedCursor") val nextCursor: String? = null,
)
@Serializable data class SocialPage<T>(val items: List<T>, val nextCursor: String? = null)
@Serializable data class SocialComment(val id:String,val body:String,val author:SocialPerson,val createdAt:String,val canDelete:Boolean=false)
@Serializable data class EventInvitation(val id:String,val token:String?=null,val status:String="pending")

enum class ReportReason(val wireValue:String){ HARASSMENT("harassment"),HATE("hate"),SPAM("spam"),SEXUAL("sexual"),VIOLENCE("violence"),PRIVACY("privacy"),OTHER("other") }

enum class SocialError { SIGNED_OUT, OFFLINE, FORBIDDEN, NOT_FOUND, CONFLICT, RATE_LIMITED, SERVER, INVALID_RESPONSE, UNEXPECTED }
class SocialException(val reason: SocialError, val httpStatus: Int? = null) : Exception(reason.name)

@Serializable data class BlockedAccount(val person: SocialPerson, val blockedAt: String? = null)
@Serializable data class ConnectionLink(val code: String, val url: String)
@Serializable data class ConnectionLinkPreview(val person: SocialPerson, val isSelf: Boolean = false)
@Serializable data class ConnectionLinkResult(val result: String, val person: SocialPerson, val relationship: SocialRelationship? = null)
@Serializable data class SocialNotification(val id: String, val type: String, val objectId: String, val message: String, val readAt: String? = null)
@Serializable data class EventParticipant(val person: SocialPerson, val status: String, val outcome: String? = null, val attendanceMode: String? = null, val recordedActivity: FeedActivity? = null)
@Serializable data class ActivityEventResultActivity(val id: String, val distanceM: Double? = null, val durationSecs: Int? = null, val photos: List<ActivityPhoto> = emptyList())
@Serializable data class ActivityEventResultParticipant(val person: SocialPerson, val outcome: String? = null, val result: ActivityEventResultActivity? = null)
@Serializable data class ActivityEventResult(val activityEventId: String, val status: String, val participants: List<ActivityEventResultParticipant> = emptyList())

/** Event-owned snapshot. Points retain canonical order; direction is applied only for display/following. */
@Serializable data class EventRoutePoint(val latitude: Double, val longitude: Double, val altitude: Double? = null)
@Serializable data class ActivityEventRoute(
    val id: String, val name: String, val points: List<EventRoutePoint>, val source: String,
    val direction: String = "forward", val activityType: String? = null, val routeShape: String? = null,
    val attribution: String? = null, val preservesWorkoutContext: Boolean = true,
    val plannerTargetDistanceM: Double? = null, val elevationGainM: Double? = null, val elevationLossM: Double? = null,
) {
    val usable: Boolean get() = points.size >= 2 && points.all {
        it.latitude.isFinite() && it.longitude.isFinite() && it.latitude in -90.0..90.0 && it.longitude in -180.0..180.0 && (it.altitude == null || it.altitude.isFinite())
    } && direction in setOf("forward", "reverse")
    val directedPoints: List<EventRoutePoint> get() = if (direction == "reverse") points.reversed() else points
}

val ActivityEventRoute.distanceMeters: Double get() = points.zipWithNext().sumOf { (a, b) ->
    val lat = Math.toRadians(b.latitude - a.latitude)
    val lon = Math.toRadians(b.longitude - a.longitude)
    val x = kotlin.math.sin(lat / 2) * kotlin.math.sin(lat / 2) + kotlin.math.cos(Math.toRadians(a.latitude)) * kotlin.math.cos(Math.toRadians(b.latitude)) * kotlin.math.sin(lon / 2) * kotlin.math.sin(lon / 2)
    6371000.0 * 2 * kotlin.math.atan2(kotlin.math.sqrt(x.coerceIn(0.0, 1.0)), kotlin.math.sqrt((1 - x).coerceIn(0.0, 1.0)))
}
