package com.plainstride.outbound.core.data

import android.content.Context

/** Per-account, device-local choices and discovery budget for the Today toolbar. */
class TodayActionRailPreferences(context: Context, accountId: String) {
    private val storage = context.getSharedPreferences("today_action_rail_v1_$accountId", Context.MODE_PRIVATE)

    val isExpanded: Boolean
        get() = storage.getBoolean("expanded", true)

    val showsDiscoveryHints: Boolean
        get() = completedStarts.size < DISCOVERY_START_LIMIT

    fun setExpanded(expanded: Boolean) {
        storage.edit().putBoolean("expanded", expanded).apply()
    }

    /** Called only for a fresh running start once the recording journal has accepted it. */
    fun recordRunningStart(sessionId: String) {
        val starts = completedStarts
        if (starts.size < DISCOVERY_START_LIMIT && sessionId !in starts) {
            storage.edit().putStringSet("running_starts", starts + sessionId).apply()
        }
    }

    private val completedStarts: Set<String>
        get() = storage.getStringSet("running_starts", emptySet()).orEmpty()

    private companion object {
        const val DISCOVERY_START_LIMIT = 3
    }
}
