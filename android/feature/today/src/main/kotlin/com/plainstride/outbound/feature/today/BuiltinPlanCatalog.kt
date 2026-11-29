package com.plainstride.outbound.feature.today

import android.content.Context
import com.plainstride.outbound.core.model.PlanningState
import com.plainstride.outbound.core.model.activity.SavedActivity
import com.plainstride.outbound.core.network.PlanRecommendation
import com.plainstride.outbound.core.network.PlanRecommendationSelectionSource
import dagger.hilt.android.qualifiers.ApplicationContext
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters
import java.time.DayOfWeek
import javax.inject.Inject
import javax.inject.Singleton
import kotlin.math.ceil
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*

/** iOS's public browsing list, deliberately separate from server recommendations.
 * The generated bundle is the authoritative, always-available offline catalog.
 */
@Singleton
class BuiltinPlanCatalog @Inject constructor(@ApplicationContext private val context: Context) {
    private val catalog by lazy {
        Json.parseToJsonElement(context.assets.open("plan_catalog.json").bufferedReader().use { it.readText() }).jsonObject
    }

    suspend fun options(activities: List<SavedActivity>, planning: PlanningState?, locale: String, now: Instant = Instant.now()): List<PlanRecommendation> = withContext(Dispatchers.Default) {
        val zone = planning?.calendar?.zone() ?: ZoneId.of("UTC")
        val today = now.atZone(zone).toLocalDate()
        val latest = activities.maxOfOrNull { Instant.parse(it.startedAt) }
        val weekStart = today.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
        val momentum = latest != null && latest.atZone(zone).toLocalDate() != today &&
            Duration.between(latest, now) < Duration.ofDays(7) && activities.count {
                val day = Instant.parse(it.startedAt).atZone(zone).toLocalDate()
                day >= weekStart && day < weekStart.plusWeeks(1)
            } >= 3
        val recent = activities.filter { Instant.parse(it.startedAt) >= now.atZone(zone).minusDays(28).toInstant() }
        val baselineSessions = (recent.size / 4.0).roundToInt().coerceAtLeast(1)
        val baselineMinutes = (recent.sumOf { it.durationSecs }.toDouble() / 60 / 4).roundToInt().coerceAtLeast(20)
        val longest = recent.maxOfOrNull { ceil(it.durationSecs / 60.0).toInt() } ?: 0
        val language = when { locale.startsWith("zh") -> "zh-Hans"; locale.startsWith("es") -> "es"; else -> "en" }
        val vocabulary = catalog.getValue("vocabulary").jsonObject.getValue(language).jsonObject
        fun text(value: JsonElement?): JsonElement = value?.jsonPrimitive?.contentOrNull?.let { vocabulary[it] ?: JsonPrimitive(it) } ?: JsonPrimitive("")
        catalog.getValue("templates").jsonArray.map { it.jsonObject }
            .filter { planning?.plan == null || it.string("id") != planning.goal?.constraints?.templateID }
            .map { raw ->
                val focus = raw.string("focus")
                val sessions = (if (focus == "comeback" && baselineSessions <= 1) 2 else baselineSessions + if (focus == "consistency" && momentum) 1 else 0)
                    .coerceIn(raw.int("minSessionsPerWeek"), raw.int("maxSessionsPerWeek"))
                val lift = when (focus) { "comeback" -> 10; "consistency" -> if (momentum) 25 else 15; "fiveK" -> 20; "tenK" -> 30; "tenMile" -> 40; "halfMarathon" -> 50; else -> 70 }
                val longLift = when (focus) { "comeback" -> 0; "consistency" -> 5; "fiveK" -> 8; "tenK" -> 10; "tenMile" -> 12; "halfMarathon" -> 15; else -> 20 }
                val minutes = maxOf(raw.int("baseWeeklyMinutes"), baselineMinutes + lift)
                val longMinutes = minOf(maxOf(raw.int("baseLongSessionMinutes"), longest + longLift), maxOf(15, minutes - 10))
                fun prose(kind: String, variant: Int = 0): String = catalog.getValue("prose").jsonObject.getValue(kind).jsonObject
                    .getValue(focus).jsonArray[variant].jsonPrimitive.content.replace("{sessions}", sessions.toString())
                val rationale = prose("rationale", if ((focus == "fiveK" && recent.size >= 6) || (focus == "halfMarathon" && !momentum)) 1 else 0)
                val tradeoff = prose("tradeoff")
                fun effortLabel(workout: JsonObject): JsonElement? {
                    val steps = workout.getValue("steps").jsonArray.map { it.jsonObject }
                    fun range(kind: String): String? {
                        val efforts = steps.filter { it.string("kind") == kind && it["rpeMin"] != null && it["rpeMax"] != null }
                        if (efforts.isEmpty()) return null
                        return String.format(java.util.Locale.forLanguageTag(language), vocabulary.getValue("plan.details.rpe_range").jsonPrimitive.content,
                            efforts.minOf { it.int("rpeMin") }, efforts.maxOf { it.int("rpeMax") })
                    }
                    val work = range("interval") ?: range("tempo") ?: return null
                    val recovery = range("recovery") ?: return null
                    val format = vocabulary.getValue("plan.details.work_recovery_effort").jsonPrimitive.content
                        .replace("%@", "%s").replace("$@", "$" + "s")
                    return JsonPrimitive(String.format(java.util.Locale.forLanguageTag(language), format, work, recovery))
                }
                // Match iOS localization boundaries: raw template prose, localized
                // title and exact authored workout/focus vocabulary in previews.
                val template = JsonObject(raw + mapOf(
                    "displayTitle" to text(raw["titleKey"]),
                    "weeks" to JsonArray(raw.getValue("weeks").jsonArray.map { element ->
                        val week = element.jsonObject
                        JsonObject(week + mapOf("focus" to text(week["focus"]), "workouts" to JsonArray(week.getValue("workouts").jsonArray.map { item ->
                            val workout = item.jsonObject
                            val seconds = workout.int("durationSeconds")
                            val durationFormat = vocabulary.getValue(if (seconds % 60 == 0) "%lld min" else "%lldm %llds").jsonPrimitive.content.replace("lld", "d")
                            val duration = String.format(java.util.Locale.forLanguageTag(language), durationFormat, seconds / 60, seconds % 60)
                            JsonObject(workout + mapOf("durationLabel" to JsonPrimitive(duration)) + listOf("title", "effortLabel").associateWith { text(workout[it]) } +
                                (effortLabel(workout)?.let { mapOf("intervalEffortLabel" to it) } ?: emptyMap()))
                        })))
                    }),
                ))
                PlanRecommendation("${raw.string("id")}-$sessions-$minutes", template, raw.int("defaultWeeks"), sessions, minutes, longMinutes, rationale, tradeoff, selectionSource = PlanRecommendationSelectionSource.PublicCatalog)
            }
    }
}

private fun JsonObject.string(key: String) = getValue(key).jsonPrimitive.content
private fun JsonObject.int(key: String) = getValue(key).jsonPrimitive.int
