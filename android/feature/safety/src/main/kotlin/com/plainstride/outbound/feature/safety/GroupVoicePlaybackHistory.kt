package com.plainstride.outbound.feature.safety

import java.time.Instant

/** Keeps completed group playback across recording and Coach presentations without retaining audio. */
internal class GroupVoicePlaybackHistory {
    data class Receipt(val roomId: String, val messageId: String)

    private data class Playback(val expiresAt: Instant, val receiptPending: Boolean)

    private var accountId: String? = null
    private val played = mutableMapOf<Receipt, Playback>()

    @Synchronized
    fun bind(accountId: String?) {
        if (this.accountId == accountId) return
        this.accountId = accountId
        played.clear()
    }

    @Synchronized
    fun record(owner: String?, receipt: Receipt, expiresAt: Instant) {
        if (owner != null && owner == accountId) played.putIfAbsent(receipt, Playback(expiresAt, true))
    }

    @Synchronized
    fun acknowledge(owner: String?, receipt: Receipt) {
        if (owner != null && owner == accountId) played[receipt]?.let { played[receipt] = it.copy(receiptPending = false) }
    }

    @Synchronized
    fun playedIds(owner: String?, roomId: String, now: Instant): Set<String> {
        if (owner == null || owner != accountId) return emptySet()
        played.entries.removeAll { it.value.expiresAt <= now }
        return played.keys.filter { it.roomId == roomId }.mapTo(mutableSetOf(), Receipt::messageId)
    }

    @Synchronized
    fun pending(owner: String?, roomId: String, now: Instant): List<Receipt> {
        if (owner == null || owner != accountId) return emptyList()
        played.entries.removeAll { it.value.expiresAt <= now }
        return played.filter { (receipt, playback) -> receipt.roomId == roomId && playback.receiptPending }.keys.toList()
    }
}
