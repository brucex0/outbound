package com.plainstride.outbound.feature.today

import android.content.Context
import android.util.Log
import com.plainstride.outbound.core.data.AccountConfigurationStore
import com.plainstride.outbound.core.data.AccountLaunchPreference
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Applied manual choices on this device; cloud defaults continue to learn at live start. */
internal class TodayLaunchPreferences(context: Context, accountId: String?) {
    private val storage = context.getSharedPreferences("activity_launch_setup_v1_" + (accountId ?: "guest"), Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }
    val lastSport: TodayActivityChoice
        get() = TodayActivityChoice.entries.firstOrNull {
            it != TodayActivityChoice.PLANNED && it.name.equals(storage.getString("lastSport", null)
                ?: AccountConfigurationStore.record("launch/lastSport")?.value?.selection, ignoreCase = true)
        } ?: TodayActivityChoice.RUN

    fun preference(sport: TodayActivityChoice): AccountLaunchPreference {
        val saved = storage.getString(sport.name, null)
        if (saved != null) try { return json.decodeFromString<AccountLaunchPreference>(saved) }
        catch (error: Exception) { Log.w("TodayLaunch", "setup_read_failed type=${error.javaClass.simpleName}") }
        return AccountConfigurationStore.record("launch/${sport.name.lowercase()}")?.value?.launch ?: AccountLaunchPreference()
    }
    fun rememberSport(sport: TodayActivityChoice) {
        if (sport != TodayActivityChoice.PLANNED) storage.edit().putString("lastSport", sport.name).apply()
    }

    fun remember(sport: TodayActivityChoice, mode: TodayGoalChoice, distance: Double, seconds: Long, calories: Int) {
        if (sport == TodayActivityChoice.PLANNED || mode !in setOf(TodayGoalChoice.FREE, TodayGoalChoice.DISTANCE, TodayGoalChoice.TIME, TodayGoalChoice.CALORIES)) return
        val value = preference(sport).copy(preferredGoalModeRawValue = when (mode) {
            TodayGoalChoice.FREE -> "freestyle"
            else -> mode.name.lowercase()
        }, distanceMeters = distance, timeSeconds = seconds.toInt(), calories = calories)
        storage.edit().putString("lastSport", sport.name).putString(sport.name, json.encodeToString(value)).apply()
    }
}

internal fun AccountLaunchPreference.manualMode(sport: TodayActivityChoice): TodayGoalChoice = when (preferredGoalModeRawValue) {
    "distance" -> TodayGoalChoice.DISTANCE
    "time" -> TodayGoalChoice.TIME
    "calories" -> if (sport in setOf(TodayActivityChoice.RUN, TodayActivityChoice.WALK)) TodayGoalChoice.CALORIES else TodayGoalChoice.FREE
    else -> TodayGoalChoice.FREE
}
