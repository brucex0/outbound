package com.plainstride.outbound.core.model.activity

import kotlinx.serialization.Serializable

object WearSessionPolicy {
    fun command(state: SessionStateEnvelope?, command: SessionProtocolCommand, commandId: String, newSessionId: String, now: Long): SessionCommandEnvelope {
        val active = state?.takeIf { it.phase == SessionPhase.ACTIVE || it.phase == SessionPhase.PAUSED }
        return SessionCommandEnvelope(commandId, active?.sessionId ?: newSessionId, active?.owner ?: SessionOwner.WATCH, command, (active?.revision ?: 0) + 1, now)
    }
    fun canJoinPhoneOwner(phone: SessionStateEnvelope, watch: SessionStateEnvelope): Boolean =
        phone.owner == SessionOwner.PHONE && watch.owner == SessionOwner.WATCH &&
            phone.phase in setOf(SessionPhase.ACTIVE, SessionPhase.PAUSED) &&
            watch.phase in setOf(SessionPhase.ACTIVE, SessionPhase.PAUSED) &&
            phone.activityType == watch.activityType && phone.isIndoor == watch.isIndoor &&
            kotlin.math.abs(phone.startedAtEpochMs - watch.startedAtEpochMs) <= 30_000
}

@Serializable
data class WearHeartRateStatistics(val sum: Double = 0.0, val count: Int = 0, val maximum: Double? = null, val lastSampleTime: Long = -1) {
    val average: Double? get() = if (count > 0) sum / count else null
    /** Health Services replays overlapping batches. Count each chronological sensor reading once. */
    fun adding(samples: List<Pair<Long, Double>>): WearHeartRateStatistics {
        val fresh = samples.filter { it.first > lastSampleTime && it.second.isFinite() && it.second in 30.0..240.0 }.distinctBy { it.first }
        if (fresh.isEmpty()) return this
        return WearHeartRateStatistics(sum + fresh.sumOf { it.second }, count + fresh.size,
            maxOf(maximum ?: 0.0, fresh.maxOf { it.second }), fresh.maxOf { it.first })
    }
}
