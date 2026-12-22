package com.plainstride.outbound.feature.community

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Xml
import com.plainstride.outbound.feature.community.planning.PlannerActivity
import com.plainstride.outbound.feature.community.planning.PlannerCandidate
import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import com.plainstride.outbound.feature.community.planning.PlannerSource
import com.plainstride.outbound.feature.community.planning.asCommunityRoute
import com.plainstride.outbound.feature.community.planning.canonicalDistance
import java.io.ByteArrayOutputStream
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import org.xmlpull.v1.XmlPullParser

private const val maximumBytes = 12 * 1024 * 1024
private const val maximumPoints = 50_000
internal val routeDocumentTypes = arrayOf(
    "application/gpx+xml", "application/geo+json", "application/json", "application/xml", "text/xml", "text/plain",
)

enum class SharedRouteFileType(internal val extension: String, val source: ShareRouteSource) {
    GPX("gpx", ShareRouteSource.GPX),
    GEOJSON("geojson", ShareRouteSource.GEOJSON);

    companion object {
        fun fromMimeType(mime: String?): SharedRouteFileType? = when (mime) {
            "application/gpx+xml", "application/x-gpx+xml" -> GPX
            "application/geo+json", "application/vnd.geo+json", "application/json" -> GEOJSON
            else -> null
        }
    }
}

/** Share providers can supply opaque names. The declared format's parser validates the payload. */
suspend fun readSharedRouteFile(
    resolver: ContentResolver,
    uri: Uri,
    fallbackName: String,
    type: SharedRouteFileType,
): CommunityRoute = readRouteFile(resolver, uri, PlannerActivity.RUNNING, fallbackName, type)

internal suspend fun readRouteFile(
    resolver: ContentResolver,
    uri: Uri,
    activity: PlannerActivity,
    fallbackName: String,
    sharedType: SharedRouteFileType? = null,
): CommunityRoute = withContext(Dispatchers.IO) {
    val filename = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
        if (it.moveToFirst()) it.getString(0) else null
    } ?: uri.lastPathSegment.orEmpty()
    val bytes = requireNotNull(resolver.openInputStream(uri)).use { input ->
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            require(output.size() + count <= maximumBytes)
            output.write(buffer, 0, count)
        }
        output.toByteArray()
    }
    val extension = sharedType?.extension ?: filename.substringAfterLast('.', "").lowercase()
    val points = when (extension) {
        "gpx" -> gpxPoints(bytes)
        "geojson", "json" -> geoJsonRoutePoints(bytes.decodeToString())
        else -> error("unsupported_route_file")
    }
    require(points.size in 2..maximumPoints)
    val distance = canonicalDistance(points)
    require(distance.isFinite() && distance > 0)
    val routeName = filename.substringAfterLast('/').substringBeforeLast('.').trim().takeIf(String::isNotEmpty) ?: fallbackName
    PlannerCandidate(
        id = "import:${UUID.randomUUID()}", source = PlannerSource.IMPORTED, name = routeName,
        activity = activity, points = points, distanceM = distance, elevationGainM = null,
        attribution = null, requestedStart = points.first(), snappedStart = points.first(), shape = "full", isSaved = true,
    ).asCommunityRoute()
}

internal fun geoJsonRoutePoints(text: String): List<PlannerCoordinate> {
    val root = Json.parseToJsonElement(text) as? JsonObject ?: error("invalid_route_geometry")
    val geometry = if ((root["type"] as? JsonPrimitive)?.content == "Feature") root["geometry"] as? JsonObject else root
    val coordinates = geometry?.get("coordinates") as? JsonArray ?: error("invalid_route_coordinates")
    val lines = when ((geometry["type"] as? JsonPrimitive)?.content) {
        "LineString" -> listOf(coordinates)
        "MultiLineString" -> coordinates.map { it as? JsonArray ?: error("invalid_route_line") }
        else -> error("unsupported_route_geometry")
    }
    require(lines.all { it.size >= 2 } && lines.sumOf { it.size } in 2..maximumPoints)
    return lines.flatMap { line ->
        line.map { value ->
            val tuple = value as? JsonArray ?: error("invalid_route_coordinate")
            val longitude = tuple.coordinateAt(0)
            val latitude = tuple.coordinateAt(1)
            val altitude = if (tuple.size >= 3) tuple.coordinateAt(2) else null
            PlannerCoordinate(latitude, longitude, altitude).also { require(it.valid) }
        }
    }
}

private fun JsonArray.coordinateAt(index: Int): Double =
    requireNotNull((getOrNull(index) as? JsonPrimitive)?.takeUnless { it.isString }?.doubleOrNull).also { require(it.isFinite()) }

private fun gpxPoints(bytes: ByteArray): List<PlannerCoordinate> {
    val parser = Xml.newPullParser().apply { setInput(bytes.inputStream(), null) }
    val points = mutableListOf<PlannerCoordinate>()
    var point: PlannerCoordinate? = null
    var pointDepth = 0
    while (parser.next() != XmlPullParser.END_DOCUMENT) {
        when (parser.eventType) {
            XmlPullParser.START_TAG -> when {
                parser.depth == 1 -> require(parser.name == "gpx")
                parser.name == "trkpt" || parser.name == "rtept" -> {
                    require(point == null && points.size < maximumPoints)
                    point = PlannerCoordinate(
                        requireNotNull(parser.getAttributeValue(null, "lat")?.toDoubleOrNull()),
                        requireNotNull(parser.getAttributeValue(null, "lon")?.toDoubleOrNull()),
                    ).also { require(it.valid) }
                    pointDepth = parser.depth
                }
                parser.name == "ele" && parser.depth == pointDepth + 1 -> {
                    point?.let { coordinate ->
                        val altitude = requireNotNull(parser.nextText().trim().toDoubleOrNull()).also { require(it.isFinite()) }
                        point = coordinate.copy(altitude = altitude)
                    }
                }
            }
            XmlPullParser.END_TAG -> if (point != null && parser.depth == pointDepth) {
                points.add(requireNotNull(point))
                point = null
            }
        }
    }
    return points
}
