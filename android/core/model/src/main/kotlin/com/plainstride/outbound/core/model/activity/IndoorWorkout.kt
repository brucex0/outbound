package com.plainstride.outbound.core.model.activity

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlin.math.*

@Serializable
data class IndoorWorkoutLocation(val latitude: Double, val longitude: Double, val horizontalAccuracy: Double, val capturedAt: String)

/** Public fixed cells match the backend; never expose a precise workout point. */
@Serializable
data class IndoorWorkoutArea(val south: Double, val north: Double, val west: Double, val east: Double) {
    val isValid: Boolean get() = listOf(south, north, west, east).all(Double::isFinite) &&
        south >= -90 && north <= 90 && south < north && west >= -180 && east <= 180 && west < east

    companion object {
        fun coarsened(location: IndoorWorkoutLocation): IndoorWorkoutArea? {
            val lat = location.latitude; val lon = location.longitude
            if (!lat.isFinite() || !lon.isFinite() || lat !in -90.0..90.0 || lon !in -180.0..180.0) return null
            val step = 180.0 / 9000
            val band = min(8999, floor((lat + 90) / step).toInt())
            val south = -90 + band * step
            val north = if (band == 8999) 90.0 else south + step
            val edge = max(abs(south), abs(north))
            val columns = if (edge >= 89.98) 1 else max(1, floor(360 * 111000 * cos(edge * PI / 180) / 2200).toInt())
            val width = 360.0 / columns
            val column = min(columns - 1, floor((lon + 180) / width).toInt())
            return IndoorWorkoutArea(south, north, if (column == 0) -180.0 else -180 + column * width,
                if (column == columns - 1) 180.0 else -180 + (column + 1) * width)
        }
    }
}

@Serializable
data class IndoorWorkoutMetadata(val isIndoor: Boolean, val workoutLocation: IndoorWorkoutLocation? = null)

private val indoorMetadataCodec = Json { ignoreUnknownKeys = true }
/** Both current client spellings are part of backend/iOS interoperability. */
fun SavedActivity.indoorMetadata(): IndoorWorkoutMetadata? {
    val raw = indoorJson ?: return null
    return try {
        val obj = indoorMetadataCodec.parseToJsonElement(raw).jsonObject
        val enabled = obj["isIndoor"]?.jsonPrimitive?.booleanOrNull ?: obj["indoor"]?.jsonPrimitive?.booleanOrNull ?: false
        val location = obj["workoutLocation"]?.let {
            indoorMetadataCodec.decodeFromJsonElement(IndoorWorkoutLocation.serializer(), it)
        }
        IndoorWorkoutMetadata(enabled, location)
    } catch (_: IllegalArgumentException) {
        // Optional external metadata can be malformed; preserve indoor identity independently.
        val enabled = runCatching {
            val obj = indoorMetadataCodec.parseToJsonElement(raw).jsonObject
            obj["isIndoor"]?.jsonPrimitive?.booleanOrNull ?: obj["indoor"]?.jsonPrimitive?.booleanOrNull ?: false
        }.getOrDefault(false)
        IndoorWorkoutMetadata(enabled)
    }
}
