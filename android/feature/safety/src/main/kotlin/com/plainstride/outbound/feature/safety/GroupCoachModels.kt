package com.plainstride.outbound.feature.safety

import com.plainstride.outbound.feature.social.SocialEvent
import kotlinx.serialization.Serializable
import java.time.Instant

/** Entry affordance only. Every map read independently authorizes with the server. */
fun groupCoachEligible(event: SocialEvent?, accountId: String?, now: Instant = Instant.now()): Boolean {
    if (event == null || accountId == null || event.creator?.id != accountId ||
        event.closedAt != null || event.status in setOf("cancelled", "closed")) return false
    val expires = runCatching {
        if (event.kind == "adhoc") Instant.parse(event.endsAt ?: return false)
        else Instant.parse(event.startsAt).plusSeconds(8 * 3600)
    }.getOrNull() ?: return false
    return expires > now
}

@Serializable
data class GroupCoachSnapshot(
    val activityEventId: String,
    val title: String,
    val sport: String? = null,
    val status: String,
    val serverTime: String,
    val accessExpiresAt: String,
    val sessionId: String? = null,
    val participants: List<GroupCoachParticipant> = emptyList(),
)

@Serializable
data class GroupCoachParticipant(
    val id: String,
    val userId: String,
    val displayName: String,
    val sharingParticipationId: String? = null,
    val locationState: String,
    val voiceState: String,
    val lastLocationAt: String? = null,
    val lastLocation: GroupRunPoint? = null,
    val lastActivitySnapshot: GroupRunProgress? = null,
) {
    /** Consent, not mere coordinate availability, controls every pin and metric. */
    val visibleLocation: GroupRunPoint?
        get() = lastLocation?.takeIf {
            locationState == "sharing" && it.latitude.isFinite() && it.longitude.isFinite() &&
                it.latitude in -90.0..90.0 && it.longitude in -180.0..180.0
        }
    fun locationAge(now: Instant): Long? = lastLocationAt?.let {
        runCatching { java.time.Duration.between(Instant.parse(it), now).seconds.coerceAtLeast(0) }.getOrNull()
    }
}

/** Server-relative lifetime, fenced by Android monotonic time rather than the phone's wall clock. */
class GroupCoachSnapshotLease(snapshot: GroupCoachSnapshot, private val receivedAtMillis: Long) {
    private val serverTime = runCatching { Instant.parse(snapshot.serverTime) }.getOrNull()
    private val expiry = runCatching { Instant.parse(snapshot.accessExpiresAt) }.getOrNull()
    fun serverNow(elapsedMillis: Long): Instant? = serverTime?.plusMillis((elapsedMillis - receivedAtMillis).coerceAtLeast(0))
    fun expired(elapsedMillis: Long): Boolean = expiry?.let { serverNow(elapsedMillis)?.let { now -> now >= it } } ?: true
    fun preciseSnapshotStale(elapsedMillis: Long): Boolean = elapsedMillis - receivedAtMillis >= 30_000
}

fun GroupCoachSnapshot.withoutPreciseSnapshots() = copy(participants = participants.map {
    it.copy(lastLocation = null, lastLocationAt = null, lastActivitySnapshot = null)
})
