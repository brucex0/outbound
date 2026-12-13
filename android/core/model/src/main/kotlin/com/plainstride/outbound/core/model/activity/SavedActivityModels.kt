package com.plainstride.outbound.core.model.activity

import kotlinx.serialization.Serializable
import kotlinx.serialization.SerialName

@Serializable data class ActivitySource(val kind: String = "outbound", val displayName: String = "Plainstride", val deviceName: String? = null, @SerialName("externalID") val externalId: String? = null, val importedAt: String? = null)
/** Garmin Activity API device attribution; never substitute an untrusted source label. */
val ActivitySource.garminAttribution: String?
    get() {
        if (kind != "garmin") return null
        val name = deviceName?.trim()?.takeIf { it.isNotEmpty() && it.length <= 200 && it.none(Char::isISOControl) && it.lowercase() !in setOf("unknown", "n/a", "garmin") } ?: return "Garmin"
        return if (name.startsWith("garmin ", ignoreCase = true)) "Garmin" + name.drop(6) else "Garmin $name"
    }

@Serializable data class ActivityReflection(val title: String, val body: String, val highlight: String, val progressNote: String? = null)
@Serializable data class ActivityTrackPoint(val timestamp: String, val latitude: Double, val longitude: Double, val altitude: Double? = null, val verticalAccuracy: Double? = null, val startsNewSegment: Boolean = false)

@Serializable
data class ActivityElevationMetadata(
    val algorithmVersion: String,
    val provider: String,
    val attributionText: String,
    val attributionURL: String,
    val modified: Boolean,
)

data class SharedLiveParticipant(
    val id: String,
    val userId: String,
    val displayName: String,
    val status: String,
    val latitude: Double? = null,
    val longitude: Double? = null,
    val lastLocationAt: String? = null,
    val accuracyMeters: Double? = null,
    val elapsedSeconds: Int = 0,
    val distanceMeters: Double = 0.0,
    val paceSecondsPerKilometer: Double? = null,
)

data class SharedLiveRun(
    val id: String,
    val activityEventId: String? = null,
    val status: String,
    val currentUserId: String,
    val participants: List<SharedLiveParticipant> = emptyList(),
)
@Serializable data class ActivitySplit(val index: Int, val distanceM: Double, val durationSecs: Int, val paceSecsPerKm: Double? = null, val elevationGainM: Double? = null, val averageHeartRateBpm: Int? = null)
@Serializable data class ActivityPhoto(
    val id: String, val takenAt: String, val paceAtShot: Double? = null, val heartRateAtShot: Int? = null,
    val distanceAtShotM: Double? = null, val latitude: Double? = null, val longitude: Double? = null,
    val captureContext: String? = null, val localRelativePath: String? = null, val remotePhotoId: String? = null,
    val remoteUpdatedAt: String? = null, val byteSize: Long? = null, val sha256: String? = null,
)

@Serializable
data class SavedActivity(
    val id: String,
    val accountId: String,
    val serverActivityId: String? = null,
    val type: ActivityType,
    val title: String,
    val guideNudge: String = "",
    val reflection: ActivityReflection? = null,
    val createdAt: String,
    val startedAt: String,
    val endedAt: String,
    val durationSecs: Int,
    val distanceM: Double,
    val averagePaceSecsPerKm: Double? = null,
    val elevationGainM: Double? = null,
    val walkingStepCount: Int? = null,
    val averageHeartRateBpm: Int? = null,
    val maximumHeartRateBpm: Int? = null,
    val heartRateSampleCount: Int? = null,
    val energyKilocalories: Int? = null,
    val source: ActivitySource = ActivitySource(),
    val gearJson: String? = null,
    val goalJson: String? = null,
    val indoorJson: String? = null,
    val cadenceJson: String? = null,
    val heartRateZonesJson: String? = null,
    val activityEventId: String? = null,
    val followedRouteId: String? = null,
    val followedRouteCompleted: Boolean = false,
    val recognitionBadgeIds: List<String> = emptyList(),
    val track: List<ActivityTrackPoint> = emptyList(),
    val splits: List<ActivitySplit> = emptyList(),
    val photos: List<ActivityPhoto> = emptyList(),
    val localUpdatedAt: String,
    val serverUpdatedAt: String? = null,
    val deletedAt: String? = null,
    val companionType: ActivityCompanionType? = null,
    val elevationMetadata: ActivityElevationMetadata? = null,
    val sessionEffortRating: Int? = null,
    val performedWorkoutReference: com.plainstride.outbound.core.model.PerformedWorkoutReference? = null,
    val plannedWorkoutCompletionQuality: String? = null,
    @kotlinx.serialization.Transient val linkedPlannedWorkoutId: String? = null,
    @kotlinx.serialization.Transient val socialIndoorArea: IndoorWorkoutArea? = null,
) {
    val completedWorkoutDisplayContext: com.plainstride.outbound.core.model.CompletedWorkoutDisplayContext?
        get() = if (followedRouteId == null) performedWorkoutReference?.displayContext else null
    val completedWorkoutDisplayTitle: String get() = completedWorkoutDisplayContext?.workoutTitle ?: title

    val elapsedDurationSecs: Int get() = maxOf(durationSecs,
        java.time.Duration.between(java.time.Instant.parse(startedAt), java.time.Instant.parse(endedAt))
            .seconds.coerceIn(0, Int.MAX_VALUE.toLong()).toInt())
}

data class ActivityPage(val activities: List<SavedActivity>, val offset: Int, val limit: Int, val hasMore: Boolean)
