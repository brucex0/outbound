package com.plainstride.outbound.core.database

import androidx.room.Dao
import androidx.room.Embedded
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Relation
import androidx.room.Transaction
import kotlinx.coroutines.flow.Flow

@Entity(
    tableName = "activities",
    indices = [
        Index(value = ["accountId", "startedAtEpochMs"]),
        Index(value = ["accountId", "serverActivityId"], unique = true),
        Index(value = ["accountId", "deletedAtEpochMs"]),
    ],
)
data class ActivityEntity(
    @PrimaryKey val activityId: String,
    val accountId: String,
    val serverActivityId: String?,
    val type: String,
    val title: String,
    val guideNudge: String,
    val reflectionJson: String?,
    val createdAtEpochMs: Long,
    val startedAtEpochMs: Long,
    val endedAtEpochMs: Long,
    val durationSecs: Int,
    val distanceM: Double,
    val averagePaceSecsPerKm: Double?,
    val elevationGainM: Double?,
    val walkingStepCount: Int?,
    val averageHeartRateBpm: Int?,
    val maximumHeartRateBpm: Int?,
    val heartRateSampleCount: Int?,
    val energyKilocalories: Int?,
    val sourceJson: String,
    val gearJson: String?,
    val goalJson: String?,
    val indoorJson: String?,
    val cadenceJson: String?,
    val heartRateZonesJson: String?,
    val activityEventId: String?,
    val followedRouteId: String?,
    val followedRouteCompleted: Boolean,
    val recognitionBadgeIdsJson: String,
    val localUpdatedAtEpochMs: Long,
    val serverUpdatedAtEpochMs: Long?,
    val deletedAtEpochMs: Long?,
    val companionType: String?,
    val elevationMetadataJson: String? = null,
    val sessionEffortRating: Int? = null,
    val performedWorkoutReferenceJson: String? = null,
    val plannedWorkoutCompletionQuality: String? = null,
    val mutationGeneration: Long = 0,
)

/** Local-only, first available pre-correction samples; never included in activity relations/uploads. */
@Entity(tableName = "activity_original_routes", primaryKeys = ["accountId", "activityId"])
data class ActivityOriginalRouteEntity(val accountId: String, val activityId: String, val encodedPoints: ByteArray)

@Entity(
    tableName = "activity_track_points",
    primaryKeys = ["activityId", "pointIndex"],
    indices = [Index("accountId"), Index("activityId")],
)
data class ActivityTrackPointEntity(
    val accountId: String,
    val activityId: String,
    val pointIndex: Int,
    val timestampEpochMs: Long,
    val latitude: Double,
    val longitude: Double,
    val altitude: Double?,
    val verticalAccuracy: Double?,
    val startsNewSegment: Boolean,
)

@Entity(
    tableName = "activity_splits",
    primaryKeys = ["activityId", "splitIndex"],
    indices = [Index("accountId"), Index("activityId")],
)
data class ActivitySplitEntity(
    val accountId: String,
    val activityId: String,
    val splitIndex: Int,
    val distanceM: Double,
    val durationSecs: Int,
    val paceSecsPerKm: Double?,
    val elevationGainM: Double?,
    val averageHeartRateBpm: Int?,
)

@Entity(
    tableName = "activity_photos",
    primaryKeys = ["activityId", "photoId"],
    indices = [Index("accountId"), Index("activityId"), Index("remotePhotoId")],
)
data class ActivityPhotoEntity(
    val accountId: String,
    val activityId: String,
    val photoId: String,
    val takenAtEpochMs: Long,
    val paceAtShot: Double?,
    val heartRateAtShot: Int?,
    val distanceAtShotM: Double?,
    val latitude: Double?,
    val longitude: Double?,
    val captureContext: String?,
    val localRelativePath: String?,
    val remotePhotoId: String?,
    val remoteUpdatedAtEpochMs: Long?,
    val byteSize: Long?,
    val sha256: String?,
    val sortIndex: Int = 0,
)

data class ActivityWithDetails(
    @Embedded val activity: ActivityEntity,
    @Relation(parentColumn = "activityId", entityColumn = "activityId")
    val track: List<ActivityTrackPointEntity>,
    @Relation(parentColumn = "activityId", entityColumn = "activityId")
    val splits: List<ActivitySplitEntity>,
    @Relation(parentColumn = "activityId", entityColumn = "activityId")
    val photos: List<ActivityPhotoEntity>,
)

@Dao
interface ActivityDao {
    /** Summary-only bounded lookup; retain tombstones to exclude stale remote candidates. */
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND startedAtEpochMs >= :cutoffEpochMs")
    suspend fun recentCompletionSummaries(accountId: String, cutoffEpochMs: Long): List<ActivityEntity>

    @Transaction
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND deletedAtEpochMs IS NULL ORDER BY startedAtEpochMs DESC")
    fun observeAll(accountId: String): Flow<List<ActivityWithDetails>>

    @Query("SELECT * FROM activities WHERE accountId = :accountId AND deletedAtEpochMs IS NULL ORDER BY startedAtEpochMs DESC LIMIT :limit OFFSET :offset")
    fun observePage(accountId: String, limit: Int, offset: Int): Flow<List<ActivityEntity>>

    @Transaction
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND activityId = :activityId LIMIT 1")
    suspend fun get(accountId: String, activityId: String): ActivityWithDetails?

    @Transaction
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND (activityId = :reference OR serverActivityId = :reference) ORDER BY CASE WHEN activityId = :reference THEN 0 ELSE 1 END LIMIT 1")
    suspend fun getByReference(accountId: String, reference: String): ActivityWithDetails?

    @Transaction
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND activityId IN (:activityIds)")
    suspend fun getMany(accountId: String, activityIds: List<String>): List<ActivityWithDetails>

    @Query("SELECT COUNT(*) FROM activities WHERE accountId = :accountId AND deletedAtEpochMs IS NULL")
    suspend fun activeCount(accountId: String): Int

    @Query("SELECT accountId FROM activities WHERE activityId = :activityId")
    suspend fun owner(activityId: String): String?

    @Query("SELECT * FROM activity_original_routes WHERE accountId = :accountId AND activityId = :activityId")
    suspend fun originalRoute(accountId: String, activityId: String): ActivityOriginalRouteEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertActivity(entity: ActivityEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertTrack(points: List<ActivityTrackPointEntity>)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertSplits(splits: List<ActivitySplitEntity>)

    @Query("SELECT p.* FROM activity_photos p INNER JOIN activities a ON a.activityId = p.activityId AND a.accountId = p.accountId WHERE p.accountId = :accountId AND p.remotePhotoId = :photoId AND p.localRelativePath IS NOT NULL AND a.deletedAtEpochMs IS NULL LIMIT 1")
    suspend fun photoByRemoteId(accountId: String, photoId: String): ActivityPhotoEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsertPhotos(photos: List<ActivityPhotoEntity>)

    @Query("DELETE FROM activity_track_points WHERE accountId = :accountId AND activityId = :activityId")
    suspend fun deleteTrack(accountId: String, activityId: String)

    @Query("DELETE FROM activity_splits WHERE accountId = :accountId AND activityId = :activityId")
    suspend fun deleteSplits(accountId: String, activityId: String)

    @Query("DELETE FROM activity_photos WHERE accountId = :accountId AND activityId = :activityId")
    suspend fun deletePhotos(accountId: String, activityId: String)

    @Query("UPDATE activities SET deletedAtEpochMs = :deletedAtEpochMs, localUpdatedAtEpochMs = :deletedAtEpochMs, mutationGeneration = mutationGeneration + 1 WHERE accountId = :accountId AND activityId = :activityId")
    suspend fun tombstone(accountId: String, activityId: String, deletedAtEpochMs: Long): Int

    @Query("SELECT EXISTS(SELECT 1 FROM activity_original_routes WHERE accountId = :accountId AND activityId = :activityId)")
    suspend fun hasOriginalRoute(accountId: String, activityId: String): Boolean

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun preserveOriginalRoute(route: ActivityOriginalRouteEntity)

    @Query("DELETE FROM activity_original_routes WHERE accountId = :accountId AND activityId = :activityId")
    suspend fun deleteOriginalRoute(accountId: String, activityId: String)

    @Query("DELETE FROM activity_original_routes WHERE accountId = :accountId")
    suspend fun deleteAllOriginalRoutes(accountId: String)

    @Query("DELETE FROM activity_track_points WHERE accountId = :accountId")
    suspend fun deleteAllTrack(accountId: String)
    @Query("DELETE FROM activity_splits WHERE accountId = :accountId")
    suspend fun deleteAllSplits(accountId: String)
    @Query("DELETE FROM activity_photos WHERE accountId = :accountId")
    suspend fun deleteAllPhotos(accountId: String)
    @Query("DELETE FROM activities WHERE accountId = :accountId")
    suspend fun deleteForAccount(accountId: String)
}
