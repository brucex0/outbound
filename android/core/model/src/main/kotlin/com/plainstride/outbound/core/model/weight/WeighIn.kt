package com.plainstride.outbound.core.model.weight

import java.math.BigDecimal
import java.math.RoundingMode
import java.text.DecimalFormatSymbols
import java.text.NumberFormat
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.temporal.TemporalAdjusters
import java.util.Locale
import java.util.UUID

data class WeighIn(
    val id: UUID,
    val day: LocalDate,
    val grams: Int,
    val revision: Int,
    val hasPhoto: Boolean,
) {
    init {
        require(grams in WeighInUnit.GramRange && revision > 0)
    }
}

data class WeighInPage(val entries: List<WeighIn>, val nextBefore: LocalDate?)

enum class WeighInUnit(private val gramsPerUnit: BigDecimal) {
    KILOGRAMS(BigDecimal("1000")),
    POUNDS(BigDecimal("453.59237"));

    fun grams(value: BigDecimal): Int? {
        val grams = value.multiply(gramsPerUnit).setScale(0, RoundingMode.HALF_UP)
        return grams.takeIf { it >= BigDecimal.ONE && it <= BigDecimal(GramRange.last) }?.toInt()
    }

    fun parse(text: String, locale: Locale): Int? {
        val separator = DecimalFormatSymbols.getInstance(locale).decimalSeparator
        val normalized = StringBuilder()
        for (char in text.trim().takeIf { it.length <= 24 } ?: return null) {
            when {
                char == separator && '.' !in normalized -> normalized.append('.')
                Character.isDigit(char) -> normalized.append(Character.digit(char, 10))
                else -> return null
            }
        }
        return normalized.toString().toBigDecimalOrNull()?.let(::grams)
    }

    fun value(grams: Double): Double = grams / gramsPerUnit.toDouble()

    fun number(grams: Int, locale: Locale): String = NumberFormat.getNumberInstance(locale).apply {
        isGroupingUsed = false
        maximumFractionDigits = if (this@WeighInUnit == KILOGRAMS) 3 else 5
    }.format(value(grams.toDouble()))

    companion object {
        val GramRange = 1..1_000_000
    }
}

data class WeeklyWeighInAverage(val monday: LocalDate, val grams: Double)

fun weeklyWeighInAverages(entries: List<WeighIn>): List<WeeklyWeighInAverage> =
    entries.groupBy { it.day.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY)) }
        .mapNotNull { (monday, values) ->
            if (values.size < 2) null else WeeklyWeighInAverage(monday, values.map(WeighIn::grams).average())
        }
