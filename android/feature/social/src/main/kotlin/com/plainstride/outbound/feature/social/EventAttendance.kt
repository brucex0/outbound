package com.plainstride.outbound.feature.social

import java.time.Instant

internal const val EVENT_CHECK_IN_LEAD_SECONDS = 30 * 60L

internal enum class EventAttendanceAction {
    CHECK_IN, FINISH,
}

internal enum class EventAttendanceFeedback {
    UPDATE_FAILED, REFRESH_FAILED, RSVP_JOINED, RSVP_LEFT, RSVP_FAILED,
}

internal const val EVENT_ROSTER_PREVIEW_LIMIT = 3

internal sealed interface EventRosterEntry {
    data class Participant(val person: SocialPerson, val attendance: SocialEventParticipant?) : EventRosterEntry
    data class WeeklyGuest(val guest: WeeklyRunGuest) : EventRosterEntry
}

internal fun SocialEvent.rosterEntries(): List<EventRosterEntry> = buildList {
    // Each authorized projection arrives in signup order and has no common signup timestamp.
    if (participants.isEmpty()) {
        attendeePreview.forEach { add(EventRosterEntry.Participant(it, null)) }
    } else {
        participants.forEach { add(EventRosterEntry.Participant(it.person, it)) }
    }
    weeklyGuests?.guests.orEmpty().forEach { add(EventRosterEntry.WeeklyGuest(it)) }
}

internal fun List<EventRosterEntry>.rosterPreview(viewerId: String): List<EventRosterEntry> {
    val viewerIndex = indexOfFirst { it is EventRosterEntry.Participant && !it.person.isGuest && it.person.id == viewerId }
    return if (viewerIndex >= EVENT_ROSTER_PREVIEW_LIMIT) {
        take(EVENT_ROSTER_PREVIEW_LIMIT - 1) + this[viewerIndex]
    } else {
        take(EVENT_ROSTER_PREVIEW_LIMIT)
    }
}

internal fun SocialEvent.attendanceAction(now: Instant): EventAttendanceAction? {
    if (kind != "scheduled" || !joined || currentUserAttendanceMode != "in_person" ||
        currentUserFinishedAt != null || closedAt != null || (status != "scheduled" && status != "active")
    ) return null
    val opensAt = runCatching { Instant.parse(startsAt).minusSeconds(EVENT_CHECK_IN_LEAD_SECONDS) }.getOrNull() ?: return null
    val endsAt = endsAt?.let { runCatching { Instant.parse(it) }.getOrNull() } ?: return null
    if (now < opensAt || now >= endsAt) return null

    return if (currentUserArrivedAt != null) EventAttendanceAction.FINISH else EventAttendanceAction.CHECK_IN
}
