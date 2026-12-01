package com.plainstride.outbound.core.model.activity

/** One process-wide lane for the OS speech route. Guide cues preempt social playback/recording. */
object LiveSpeechArbiter {
    private var next = 0L
    private var guide: Long? = null
    private var social: Pair<Long, () -> Unit>? = null
    @Synchronized fun beginGuide(): Long {
        val token = ++next
        guide = token
        val interrupt = social?.second
        social = null
        interrupt?.invoke()
        return token
    }
    @Synchronized fun endGuide(token: Long) { if (guide == token) guide = null }
    @Synchronized fun beginSocial(onInterrupt: () -> Unit): Long? {
        if (guide != null || social != null) return null
        return (++next).also { social = it to onInterrupt }
    }
    @Synchronized fun endSocial(token: Long) { if (social?.first == token) social = null }
}
