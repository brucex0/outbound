package com.plainstride.outbound.feature.community

import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import java.net.URI
import java.net.URLDecoder

internal enum class MapsLinkProvider(val analyticsSource: String) {
    GOOGLE_MAPS("google_maps_paste"), APPLE_MAPS("apple_maps_paste"),
}

enum class MapsLinkProblem(val eventValue: String, val retryable: Boolean = false) {
    INVALID("invalid"), REDIRECT("redirect_failed", true), TRANSIT("transit_unsupported"),
    MODE("mode_unsupported"), TOO_MANY_STOPS("too_many_stops"), PLACE("place_unresolved", true),
    START("start_unresolved"), NO_ROUTE("no_route"), UNAVAILABLE("temporarily_unavailable", true),
    RATE_LIMITED("rate_limited", true),
}

internal class MapsLinkException(val problem: MapsLinkProblem, val diagnostic: String? = null) : Exception(problem.name)

internal enum class MapsTravelMode(val wireName: String) {
    WALKING("walking"), CYCLING("cycling"), DRIVING("walking"),
}

internal data class MapsStop(val name: String, val coordinate: PlannerCoordinate? = null, val lookup: String = name)
internal data class MapsRoutePlan(
    val stops: List<MapsStop>,
    val mode: MapsTravelMode,
    val needsStart: Boolean,
    val reference: PlannerCoordinate? = null,
) {
    init {
        if (stops.size + (if (needsStart) 1 else 0) > 12) fail(MapsLinkProblem.TOO_MANY_STOPS)
        if (stops.size < (if (needsStart) 1 else 2)) fail()
    }
}

internal data class MapsRouteLink(val uri: URI, val provider: MapsLinkProvider, val isShort: Boolean) {
    fun parse(): MapsRoutePlan {
        if (isShort) fail()
        val query = MapsQuery(uri.rawQuery)
        return when (provider) {
            MapsLinkProvider.GOOGLE_MAPS -> parseGoogle(uri, query)
            MapsLinkProvider.APPLE_MAPS -> parseApple(uri, query)
        }
    }

    companion object {
        private const val maxUrlBytes = 16_384
        private val urlPattern = Regex("""(?i)https?://[^\s<>"“”]+""")
        private val shortPath = Regex("/[A-Za-z0-9_-]+/?")
        private val appleShortPath = Regex("/[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*/?")
        private val googleHosts = listOf("com", "ca", "co.uk", "com.au", "de", "fr", "co.jp", "co.in", "com.br", "com.mx", "es", "it")
            .flatMap { listOf("google.$it", "www.google.$it", "maps.google.$it") }.toSet()

        fun extract(text: CharSequence): MapsRouteLink? {
            if (text.length > maxUrlBytes * 2 || text.toString().toByteArray().size > maxUrlBytes * 2) return null
            return urlPattern.findAll(text).firstNotNullOfOrNull { match ->
                val link = identify(trimUrl(match.value)) ?: return@firstNotNullOfOrNull null
                // A share can include the provider home page as well as a route URL.
                if (link.isShort) return@firstNotNullOfOrNull link
                try {
                    link.parse()
                    link
                } catch (error: MapsLinkException) {
                    link.takeUnless { error.problem == MapsLinkProblem.INVALID }
                }
            }
        }

        fun identify(value: String): MapsRouteLink? {
            if (value.length > maxUrlBytes) return null
            val normalized = value.replace("|", "%7C")
            if (normalized.toByteArray().size > maxUrlBytes) return null
            val uri = try { URI(normalized) } catch (_: java.net.URISyntaxException) { return null }
            if (!uri.scheme.equals("https", ignoreCase = true) || uri.rawUserInfo != null || uri.port !in setOf(-1, 443)) return null
            val host = uri.host?.lowercase() ?: return null
            val path = uri.rawPath.orEmpty()
            return when {
                host == "maps.app.goo.gl" && shortPath.matches(path) -> MapsRouteLink(uri, MapsLinkProvider.GOOGLE_MAPS, true)
                host == "goo.gl" && path.startsWith("/maps/") && shortPath.matches(path.removePrefix("/maps")) ->
                    MapsRouteLink(uri, MapsLinkProvider.GOOGLE_MAPS, true)
                host in googleHosts && (path == "/maps" || path.startsWith("/maps/") ||
                    host.startsWith("maps.google.") && path in setOf("", "/")) ->
                    MapsRouteLink(uri, MapsLinkProvider.GOOGLE_MAPS, false)
                host == "maps.apple" && appleShortPath.matches(path) -> MapsRouteLink(uri, MapsLinkProvider.APPLE_MAPS, true)
                host == "maps.apple.com" && path.trimEnd('/') in setOf("", "/maps", "/directions", "/place") ->
                    MapsRouteLink(uri, MapsLinkProvider.APPLE_MAPS, false)
                else -> null
            }
        }

        private fun trimUrl(value: String): String {
            var end = value.length
            val brackets = mapOf(')' to '(', ']' to '[', '}' to '{')
            val counts = brackets.mapValues { (close, open) -> value.count { it == close } - value.count { it == open } }.toMutableMap()
            while (end > 0) {
                val char = value[end - 1]
                val excess = counts[char] ?: 0
                if (char !in ".,;’'" && excess <= 0) break
                if (excess > 0) counts[char] = excess - 1
                end--
            }
            return value.substring(0, end)
        }
    }
}

private fun parseGoogle(uri: URI, query: MapsQuery): MapsRoutePlan {
    val path = uri.rawPath.orEmpty().removePrefix("/maps").removePrefix("/").split('/')
    val kind = path.first()
    val data = path.firstOrNull { it.startsWith("data=") }?.removePrefix("data=")?.let(::decode) ?: query.one("data")
    val viewport = path.firstOrNull { it.startsWith('@') }?.removePrefix("@")?.split(',')?.take(2)
        ?.joinToString(",")?.let(::mapCoordinate)
    val mode = googleMode(query, data.takeIf { kind == "dir" })
    val legacyDestination = query.raw("daddr")
    val coordinatePin = if (kind in setOf("place", "search")) {
        data?.let { Regex("""!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)(?=!|$)""").findAll(it).singleOrNull() }?.let {
            mapCoordinate("${it.groupValues[1]},${it.groupValues[2]}")
        }
    } else null
    val (stops, needsStart) = when {
        legacyDestination != null -> {
            val start = query.raw("saddr").explicitGoogleOrigin()
            listOfNotNull(start) + legacyDestination.split(Regex("""(?i)(?:\+|%20)to(?::|%3A)""")) to (start == null)
        }
        kind == "dir" && query.one("api") == "1" -> {
            val start = query.raw("origin").explicitGoogleOrigin()
            val waypoints = query.raw("waypoints")?.split(Regex("(?i)\\||%7c")).orEmpty()
            listOfNotNull(start) + waypoints + (query.raw("destination") ?: fail()) to (start == null)
        }
        kind == "dir" -> {
            val raw = path.drop(1).takeWhile { !it.startsWith("@") && !it.startsWith("data=") }.dropLastWhile(String::isEmpty)
            val missing = raw.firstOrNull().explicitGoogleOrigin() == null
            (if (missing) raw.drop(1) else raw) to missing
        }
        kind in setOf("place", "search") && path.getOrNull(1)?.let { it.isNotEmpty() && !it.startsWith("@") && !it.startsWith("data=") } == true ->
            listOf(path[1]) to true
        kind in setOf("", "search") -> listOf(query.raw("query") ?: query.raw("q") ?: fail()) to true
        else -> fail()
    }
    val parsed = stops.map { mapsStop(decodeGoogleStop(it), coordinate = coordinatePin) }
    return MapsRoutePlan(parsed, mode, needsStart, viewport ?: parsed.firstNotNullOfOrNull(MapsStop::coordinate))
}

private fun parseApple(uri: URI, query: MapsQuery): MapsRoutePlan {
    val path = uri.rawPath.trim('/')
    val legacyDirections = path != "directions" && path != "place" && (query.raw("saddr") != null || query.raw("daddr") != null)
    if (path == "directions" || legacyDirections) {
        val start = query.one(if (legacyDirections) "saddr" else "source")?.takeUnless(::isCurrentLocation)
            ?.takeUnless { !legacyDirections && query.one("source-place-id") == "my-location" }
        val end = query.one(if (legacyDirections) "daddr" else "destination") ?: fail()
        val vias = if (legacyDirections) emptyList() else query.all("waypoint")
        val stops = (listOfNotNull(start) + vias + end).map { mapsStop(it) }
        val mode = when (query.one(if (legacyDirections) "dirflg" else "mode")?.lowercase()) {
            null, "walking", "w" -> MapsTravelMode.WALKING
            "cycling", "b" -> MapsTravelMode.CYCLING
            "driving", "d" -> MapsTravelMode.DRIVING
            "transit", "r" -> fail(MapsLinkProblem.TRANSIT)
            else -> fail(MapsLinkProblem.MODE)
        }
        return MapsRoutePlan(stops, mode, start == null, stops.firstNotNullOfOrNull(MapsStop::coordinate))
    }
    val name = query.one("name") ?: query.one("q").takeUnless { path == "place" }
    val address = query.one("address")
    val rawCoordinate = query.one("coordinate") ?: query.one("ll").takeIf { path != "place" && (name != null || address != null) }
    val coordinate = rawCoordinate?.let { mapCoordinate(it) ?: fail() }
    val destination = address ?: name ?: rawCoordinate ?: fail()
    return MapsRoutePlan(listOf(mapsStop(name ?: destination, coordinate, destination)), MapsTravelMode.WALKING, true, coordinate)
}

private val coordinatePattern = Regex("""[+-]?\d+(?:\.\d+)?\s*,\s*[+-]?\d+(?:\.\d+)?""")

internal fun mapsStop(value: String, coordinate: PlannerCoordinate? = null, lookup: String = value): MapsStop {
    val name = value.trim()
    val query = lookup.trim()
    if (name.isEmpty() || query.isEmpty() || name.length > 280 || query.length > 280 ||
        name.any(Char::isISOControl) || query.any(Char::isISOControl)) fail()
    val parsed = mapCoordinate(query)
    if (coordinate == null && parsed == null && coordinatePattern.matches(query)) fail()
    return MapsStop(name, coordinate ?: parsed ?: MapsPlusCode.from(query)?.coordinate(), query)
}

internal fun mapCoordinate(value: String): PlannerCoordinate? {
    val parts = value.split(',')
    if (parts.size != 2) return null
    val latitude = parts[0].trim().toDoubleOrNull() ?: return null
    val longitude = parts[1].trim().toDoubleOrNull() ?: return null
    return PlannerCoordinate(latitude, longitude).takeIf(PlannerCoordinate::valid)
}

private fun googleMode(query: MapsQuery, data: String?): MapsTravelMode {
    query.one("travelmode")?.takeIf(String::isNotBlank)?.let {
        return when (it.lowercase()) {
            "walking" -> MapsTravelMode.WALKING
            "bicycling" -> MapsTravelMode.CYCLING
            "driving" -> MapsTravelMode.DRIVING
            "transit" -> fail(MapsLinkProblem.TRANSIT)
            else -> fail(MapsLinkProblem.MODE)
        }
    }
    query.one("dirflg")?.takeIf(String::isNotBlank)?.let {
        return when (it.lowercase()) {
            "w" -> MapsTravelMode.WALKING
            "b" -> MapsTravelMode.CYCLING
            "d" -> MapsTravelMode.DRIVING
            "r", "t" -> fail(MapsLinkProblem.TRANSIT)
            else -> fail(MapsLinkProblem.MODE)
        }
    }
    return when (data?.let(::googleDataMode)) {
        null, "2" -> MapsTravelMode.WALKING
        "0" -> MapsTravelMode.DRIVING
        "1" -> MapsTravelMode.CYCLING
        "3" -> fail(MapsLinkProblem.TRANSIT)
        else -> fail(MapsLinkProblem.MODE)
    }
}

private fun googleDataMode(data: String): String? {
    val tokens = data.split('!').filter(String::isNotEmpty)
    val routeEnds = ArrayDeque<Int>()
    var index = 0
    while (index < tokens.size) {
        while (routeEnds.lastOrNull()?.let { index >= it } == true) routeEnds.removeLast()
        val token = tokens[index]
        val suffix = token.dropWhile(Char::isDigit)
        val count = suffix.takeIf { it.startsWith('m') }?.drop(1)?.toIntOrNull()
        if (count != null && count in 0 until ((routeEnds.lastOrNull() ?: tokens.size) - index)) {
            val end = index + 1 + count
            if (token.startsWith("4m")) {
                routeEnds.addLast(end)
                index++
            } else index = end
        } else {
            if (routeEnds.isNotEmpty() && token.startsWith("3e")) return token.drop(2)
            index++
        }
    }
    return null
}

private fun String?.explicitGoogleOrigin(): String? = this?.takeUnless { isCurrentLocation(decode(it)) }

private fun isCurrentLocation(value: String): Boolean = value.trim().lowercase() in
    setOf("", "my-location", "my location", "your location", "current location")

private fun decodeGoogleStop(raw: String): String {
    val pieces = raw.split('+', limit = 2)
    if (pieces.size == 2) {
        val suffix = pieces[1].takeWhile { it !in "+%," }
        val code = "${pieces[0]}+$suffix"
        if (MapsPlusCode.from(code) != null) return code + decode(pieces[1].drop(suffix.length))
    }
    return decode(raw)
}

private class MapsQuery(raw: String?) {
    private val entries = raw.orEmpty().split('&').mapNotNull {
        val separator = it.indexOf('=')
        if (separator < 0) null else decode(it.substring(0, separator)).lowercase() to it.substring(separator + 1)
    }

    fun raw(key: String): String? {
        val matches = entries.filter { it.first == key }
        if (matches.size > 1) fail()
        return matches.firstOrNull()?.second
    }

    fun one(key: String): String? = raw(key)?.let(::decode)
    fun all(key: String): List<String> = entries.filter { it.first == key }.map { decode(it.second) }
}

private fun decode(value: String): String = try {
    URLDecoder.decode(value, Charsets.UTF_8.name())
} catch (_: IllegalArgumentException) { fail() }

private fun fail(problem: MapsLinkProblem = MapsLinkProblem.INVALID): Nothing = throw MapsLinkException(problem)
