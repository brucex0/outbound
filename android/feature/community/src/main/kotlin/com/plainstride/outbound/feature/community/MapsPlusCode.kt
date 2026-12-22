package com.plainstride.outbound.feature.community

import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import kotlin.math.pow

/** Open Location Code pairs have base-20 digits, followed by 5-by-4 grid digits. */
internal class MapsPlusCode private constructor(private val code: String, val locality: String?) {
    fun coordinate(near: PlannerCoordinate? = null): PlannerCoordinate? {
        val missing = 8 - code.indexOf('+')
        if (missing == 0) return center(code)
        if (near == null || !near.valid) return null
        val center = center(prefix(near, missing) + code)
        val resolution = 20.0.pow(2 - missing / 2)
        var latitude = center.latitude
        var longitude = center.longitude
        if (latitude - near.latitude > resolution / 2 && latitude - resolution >= -90) latitude -= resolution
        if (near.latitude - latitude > resolution / 2 && latitude + resolution <= 90) latitude += resolution
        val delta = normalizeLongitude(longitude - near.longitude)
        if (delta > resolution / 2) longitude -= resolution
        if (delta < -resolution / 2) longitude += resolution
        return PlannerCoordinate(latitude, normalizeLongitude(longitude))
    }

    private fun center(code: String): PlannerCoordinate {
        val digits = code.map(alphabet::indexOf).filter { it >= 0 }
        val pairCount = minOf(digits.size, 10)
        var latitude = -90.0
        var longitude = -180.0
        var latitudeResolution = 20.0
        var longitudeResolution = 20.0
        for (index in 0 until pairCount step 2) {
            latitude += digits[index] * latitudeResolution
            longitude += digits[index + 1] * longitudeResolution
            if (index + 2 < pairCount) {
                latitudeResolution /= 20.0
                longitudeResolution /= 20.0
            }
        }
        for (digit in digits.drop(pairCount)) {
            latitudeResolution /= 5.0
            longitudeResolution /= 4.0
            latitude += (digit / 4) * latitudeResolution
            longitude += (digit % 4) * longitudeResolution
        }
        return PlannerCoordinate((latitude + latitudeResolution / 2).coerceAtMost(90.0), longitude + longitudeResolution / 2)
    }

    private fun prefix(point: PlannerCoordinate, length: Int): String = buildString {
        var latitude = (point.latitude + 90).coerceIn(0.0, Math.nextDown(180.0))
        var longitude = normalizeLongitude(point.longitude) + 180
        var resolution = 20.0
        repeat(length / 2) {
            val latDigit = (latitude / resolution).toInt().coerceAtMost(19)
            val lonDigit = (longitude / resolution).toInt().coerceAtMost(19)
            append(alphabet[latDigit])
            append(alphabet[lonDigit])
            latitude -= latDigit * resolution
            longitude -= lonDigit * resolution
            resolution /= 20.0
        }
    }

    private fun normalizeLongitude(value: Double) = ((value + 180) % 360 + 360) % 360 - 180

    companion object {
        private const val alphabet = "23456789CFGHJMPQRVWX"
        private val identity = Regex("""^([23456789CFGHJMPQRVWX0]{0,8})\+([23456789CFGHJMPQRVWX]{0,7})$""")

        fun from(text: String): MapsPlusCode? {
            val words = text.split(Regex("[,\\s]+"), limit = 2)
            val code = words[0].uppercase()
            val match = identity.matchEntire(code) ?: return null
            val (prefix, suffix) = match.destructured
            if (prefix.length % 2 != 0 || suffix.length == 1) return null
            val padding = prefix.indexOf('0')
            if (padding >= 0) {
                if (prefix.length != 8 || suffix.isNotEmpty() || padding < 2 || padding % 2 != 0 ||
                    !prefix.drop(padding).all { it == '0' }) return null
            } else if (suffix.length < 2) return null
            if (prefix.length == 8 && (alphabet.indexOf(prefix[0]) !in 0..8 || alphabet.indexOf(prefix[1]) !in 0..17)) return null
            return MapsPlusCode(code, words.getOrNull(1)?.trim()?.takeIf(String::isNotEmpty))
        }
    }
}
