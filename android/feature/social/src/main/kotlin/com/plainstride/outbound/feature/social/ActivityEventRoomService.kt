package com.plainstride.outbound.feature.social

import android.util.Log
import com.plainstride.outbound.core.network.*
import javax.inject.Inject

/** Event ownership/membership is independent from explicit live-map consent. */
class ActivityEventRoomService @Inject constructor(
    private val api: SocialApiService,
    private val tokens: AccessTokenProvider,
) {
    suspend fun ensure(title: String, activityType: String) = authenticated { apiCall { api.ensureAdhocEvent(it, AdhocEventBody("Run together", activityType)) } }
    suspend fun invitation(eventId: String) = authenticated { apiCall { api.inviteEvent(it, eventId, EventInviteBody()) } }.mapCatching {
        "https://plainstride.ai/invite/activity/${requireNotNull(it.token)}"
    }
    suspend fun context(invite: String): Result<EventInvitationContext> {
        val token = activityEventInvitationToken(invite) ?: return Result.failure(IllegalArgumentException("invalid_event_invite"))
        return authenticated { apiCall { api.eventInvitationContext(it, token) } }
    }
    suspend fun accept(invite: String, review: EventInvitationReview? = null): Result<SocialEvent> {
        val token=activityEventInvitationToken(invite) ?: return Result.failure(IllegalArgumentException("invalid_event_invite"))
        val accepted = authenticated { apiCall { api.acceptEventToken(it, token, AcceptEventInvitationBody(review?.eventId, review?.startsAt)) } }.getOrElse { return Result.failure(it) }
        return authenticated { apiCall { api.event(it, accepted.activityEventId) } }
    }
    suspend fun openRoom(eventId: String? = null) = authenticated { apiCall { api.openRoom(it, eventId) } }.map { it.room }
    suspend fun detail(eventId: String) = authenticated { apiCall { api.event(it,eventId) } }
    suspend fun forMapOptIn(eventId: String):Result<SocialEvent> {
        var event=detail(eventId).getOrElse { return Result.failure(it) }
        if(event.kind=="adhoc"&&!event.joined) {
            authenticated { apiCall { api.rsvp(it,eventId,AttendanceBody(event.currentUserAttendanceMode?:"in_person")) } }.getOrElse { return Result.failure(it) }
            event=detail(eventId).getOrElse { return Result.failure(it) }
        }
        return Result.success(event)
    }
    suspend fun leave(eventId: String) = authenticated { apiCall { api.leaveEvent(it,eventId) } }
    suspend fun close(eventId: String) = authenticated { apiCall { api.closeEvent(it, eventId) } }

    private suspend fun <T : Any> authenticated(call: suspend (String) -> ApiResult<T>): Result<T> {
        val context = tokens.currentContext() ?: return Result.failure(IllegalStateException("signed_out"))
        val token = tokens.validAccessToken(context) ?: return Result.failure(IllegalStateException("signed_out"))
        val result = call("Bearer $token")
        if (!tokens.isCurrent(context)) throw kotlinx.coroutines.CancellationException("event_account_changed")
        return when (result) {
            is ApiResult.Success -> Result.success(result.value)
            is ApiResult.Failure -> {
                Log.w("PlainstrideGroups", "event_room_operation failed status=${result.error.httpStatus} category=${result.error.code}")
                Result.failure(ActivityEventRoomException(result.error.httpStatus, result.error.code.name))
            }
        }
    }
}

class ActivityEventRoomException(val status: Int?, val category: String) : Exception(category)

/** Shared boundary for manual tokens, links and QR payloads. */
fun activityEventInvitationToken(payload: String, allowBareToken: Boolean = true): String? {
    val value=payload.trim()
    val uri=android.net.Uri.parse(value)
    val token=if(uri.scheme!=null) {
        if(uri.scheme!="https" || uri.host!="plainstride.ai" || (uri.pathSegments.size!=3 && !(uri.pathSegments.size==4 && uri.pathSegments.last()=="review")) || uri.pathSegments.take(2)!=listOf("invite","activity"))return null
        uri.pathSegments[2]
    } else if(allowBareToken)value else return null
    return token.takeIf { it.matches(Regex("[A-Za-z0-9_-]{8,128}")) }
}
