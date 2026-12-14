package com.plainstride.outbound.feature.safety

/** Roster identity can survive consent revocation; coordinates and workout metrics cannot. */
internal fun GroupRun.withoutGroupLocations(): GroupRun = copy(participants = participants.map {
    it.copy(lastLocationAt = null, lastLocation = null, lastActivitySnapshot = null)
})

internal fun GroupRun.withAuthorizedGroupLocations(): GroupRun {
    if (locationAuthorizationVersion != 1) return withoutGroupLocations().copy(participants = participants.map {
        it.copy(status = if (it.userId == currentUserId) "left" else it.status,
            lastLocationAt = null, lastLocation = null, lastActivitySnapshot = null)
    })
    val viewerConsented = hasAuthorizedMapConsent()
    if (!viewerConsented) return withoutGroupLocations()
    return copy(participants = participants.map {
        if (it.status in setOf("active", "stale")) it
        else it.copy(lastLocationAt = null, lastLocation = null, lastActivitySnapshot = null)
    })
}

internal fun GroupRun.hasAuthorizedMapConsent(): Boolean = locationAuthorizationVersion == 1 &&
    status == "active" && eventClosedAt == null && capabilities.mapJoin &&
    participants.any { it.userId == currentUserId && it.status in setOf("active", "stale") }
