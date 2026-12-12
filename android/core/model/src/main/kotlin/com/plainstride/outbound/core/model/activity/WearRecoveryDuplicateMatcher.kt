package com.plainstride.outbound.core.model.activity

import kotlin.math.abs

object WearRecoveryDuplicateMatcher {
        fun likelyDuplicate(a: SavedActivity, b: SavedActivity): Boolean {
            if (a.id == b.id || a.type != b.type) return false
            val aStart = runCatching { java.time.Instant.parse(a.startedAt).epochSecond }.getOrNull() ?: return false
            val bStart = runCatching { java.time.Instant.parse(b.startedAt).epochSecond }.getOrNull() ?: return false
            val aEnd = runCatching { java.time.Instant.parse(a.endedAt).epochSecond }.getOrNull() ?: return false
            val bEnd = runCatching { java.time.Instant.parse(b.endedAt).epochSecond }.getOrNull() ?: return false
            val maxElapsed = maxOf(aEnd - aStart, bEnd - bStart)
            if (maxElapsed <= 0 || aEnd <= aStart || bEnd <= bStart || abs(aStart - bStart) > 120 || minOf(a.durationSecs, b.durationSecs) <= 0) return false
            val overlap = (minOf(aEnd, bEnd) - maxOf(aStart, bStart)).coerceAtLeast(0)
            if (overlap.toDouble() / maxElapsed < .8) return false
            val durationRatio = minOf(a.durationSecs, b.durationSecs).toDouble() / maxOf(a.durationSecs, b.durationSecs)
            if (durationRatio < .85) return false
            if (a.distanceM <= 0 || b.distanceM <= 0) return abs(aStart - bStart) <= 30 && durationRatio >= .95
            return minOf(a.distanceM, b.distanceM) / maxOf(a.distanceM, b.distanceM) >= .85
        }
    }
