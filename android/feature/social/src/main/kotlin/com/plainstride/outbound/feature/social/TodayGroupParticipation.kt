package com.plainstride.outbound.feature.social

import android.util.Log
import java.time.Instant
import java.time.ZoneId

/** Recording attribution is independent of which eligible event owns the visible card. */
fun SocialEvent.isEligibleForTodayRecording(
    completedEventIds: Set<String>,
    now: Instant = Instant.now(),
    zone: ZoneId = ZoneId.systemDefault(),
): Boolean {
    if (id in completedEventIds || closedAt != null || currentUserOutcome != null ||
        status !in setOf("scheduled", "active") || !(joined || canParticipate == true)) return false
    if (kind == "adhoc" && (!joined || !capabilities.mapJoin ||
            endsAt?.let { parseTodayEventInstant(it, "end") }?.isAfter(now) != true)) return false
    return status == "active" || parseTodayEventInstant(startsAt, "start")?.atZone(zone)?.toLocalDate() == now.atZone(zone).toLocalDate()
}

private fun parseTodayEventInstant(value: String, field: String): Instant? = try {
    Instant.parse(value)
} catch (error: java.time.format.DateTimeParseException) {
    Log.w("PlainstrideGroups", "today_event_date_parse field=$field type=${error.javaClass.simpleName}")
    null
}
