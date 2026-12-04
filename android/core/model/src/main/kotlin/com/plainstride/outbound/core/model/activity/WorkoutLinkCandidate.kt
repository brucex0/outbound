package com.plainstride.outbound.core.model.activity

/** Account-owned recording summary. Identity is the server activity ID used by explicit linking. */
data class WorkoutLinkCandidate(
    val id: String,
    val title: String,
    val startedAt: String,
    val durationSecs: Int,
    val distanceM: Double,
)
