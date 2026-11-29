package com.plainstride.outbound.core.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.EncodeDefault
import java.util.Locale
import kotlin.math.roundToInt

/** Private intake context, never evidence of readiness or a prescribed workout dose. */
@Serializable data class EnduranceContext(
    val mode: String = "road", val terrain: String? = "unknown",
    @EncodeDefault(EncodeDefault.Mode.NEVER) val totalAscentMeters: Double? = null, @EncodeDefault(EncodeDefault.Mode.NEVER) val longestAscentMeters: Double? = null,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val highAltitude: Boolean? = null, @EncodeDefault(EncodeDefault.Mode.NEVER) val extremeHeat: Boolean? = null,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val cutoffSeconds: Int? = null, @EncodeDefault(EncodeDefault.Mode.NEVER) val longestRecentOutingMinutes: Int? = null,
    val similarExperience: String? = "unknown",
)
@Serializable data class EnduranceContextDraft(
    val mode: String = "road", val terrain: String = "unknown", val totalAscent: String = "", val longestAscent: String = "",
    val altitude: Boolean = false, val heat: Boolean = false, val cutoff: String = "", val longestOuting: String = "", val experience: String = "unknown",
) {
    val valid: Boolean get() = optionalNumber(totalAscent, 100000.0) && optionalNumber(longestAscent, 10000.0) && (cutoff.isEmpty() || eventSeconds(cutoff) != null) && (longestOuting.isEmpty() || eventSeconds(longestOuting, 604800) != null)
    fun value() = EnduranceContext(mode, terrain, eventNumber(totalAscent), eventNumber(longestAscent), altitude.takeIf { it }, heat.takeIf { it }, eventSeconds(cutoff), eventSeconds(longestOuting)?.let { (it / 60).coerceAtLeast(1) }, experience)
    companion object { fun from(value: EnduranceContext?) = value?.let { EnduranceContextDraft(it.mode, it.terrain ?: "unknown", it.totalAscentMeters?.toString().orEmpty(), it.longestAscentMeters?.toString().orEmpty(), it.highAltitude == true, it.extremeHeat == true, it.cutoffSeconds?.let(::eventClock).orEmpty(), it.longestRecentOutingMinutes?.let { time -> eventClock(time * 60) }.orEmpty(), it.similarExperience ?: "unknown") } ?: EnduranceContextDraft() }
}
fun eventNumber(text: String): Double? = text.replace(',', '.').toDoubleOrNull()?.takeIf { it.isFinite() }
private fun optionalNumber(text: String, maximum: Double) = text.isEmpty() || eventNumber(text)?.let { it in 0.0..maximum } == true
fun eventClock(seconds: Int) = String.format(Locale.ROOT, "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
fun eventSeconds(text: String, maximum: Int = 2592000): Int? {
    val raw = text.split(':'); if (raw.size !in 2..3 || raw.any { it.isEmpty() || it.any { digit -> !digit.isDigit() } }) return null
    val hours = raw[0].toIntOrNull()?.takeIf { it in 0..maximum / 3600 } ?: return null
    val minutes = raw[1].toIntOrNull()?.takeIf { it in 0..59 } ?: return null
    val seconds = if (raw.size == 3) raw[2].toIntOrNull()?.takeIf { it in 0..59 } ?: return null else 0
    return (hours * 3600 + minutes * 60 + seconds).takeIf { it in 1..maximum }
}
fun eventPaceSeconds(text: String, meters: Double, miles: Boolean): Int? {
    val parts = text.split(':'); if (parts.size != 2) return null
    val minutes = parts[0].toIntOrNull()?.takeIf { it in 0..119 } ?: return null
    val seconds = parts[1].toIntOrNull()?.takeIf { it in 0..59 } ?: return null
    val total = (minutes * 60 + seconds) * meters / (if (miles) 1609.344 else 1000.0)
    return total.takeIf { it.isFinite() && it >= 1 && it <= 2592000 }?.roundToInt()
}
