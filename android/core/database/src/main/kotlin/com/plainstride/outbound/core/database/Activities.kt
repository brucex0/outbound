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

data class ActivityHistoryRow(
    val activityId: String,
    val serverActivityId: String?,
    val type: String,
    val startedAtEpochMs: Long,
    val durationSecs: Int,
    val distanceM: Double,
    val averagePaceSecsPerKm: Double?,
    val elevationGainM: Double?,
    val energyKilocalories: Int?,
    val goalJson: String?,
    val performedWorkoutReferenceJson: String?,
    val linkedPlannedWorkoutId: String?,
)

data class CachedActivityVersionRow(val serverActivityId: String?, val serverUpdatedAtEpochMs: Long?)

data class PhotoUploadActivityRow(val activityId: String, val serverActivityId: String?)

data class ActivitySyncFactsRow(val sourceJson: String, val hasRoute: Boolean)

@Dao
interface ActivityDao {
    /** Summary-only bounded lookup; retain tombstones to exclude stale remote candidates. */
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND startedAtEpochMs >= :cutoffEpochMs")
    suspend fun recentCompletionSummaries(accountId: String, cutoffEpochMs: Long): List<ActivityEntity>

    @Transaction
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND deletedAtEpochMs IS NULL ORDER BY startedAtEpochMs DESC")
    fun observeAll(accountId: String): Flow<List<ActivityWithDetails>>

    @Transaction
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND deletedAtEpochMs IS NULL ORDER BY startedAtEpochMs DESC LIMIT :limit OFFSET :offset")
    fun observePage(accountId: String, limit: Int, offset: Int): Flow<List<ActivityWithDetails>>

    @Query(
        """SELECT a.activityId, a.serverActivityId, a.type, a.startedAtEpochMs, a.durationSecs,
                  a.distanceM, a.averagePaceSecsPerKm, a.elevationGainM, a.energyKilocalories,
                  a.goalJson, a.performedWorkoutReferenceJson, c.plannedWorkoutId AS linkedPlannedWorkoutId
           FROM activities a
           LEFT JOIN activity_completions c ON c.accountId = a.accountId AND c.activityId = a.activityId
               AND c.canonicalCompletionJson IS NOT NULL
               AND EXISTS (SELECT 1 FROM account_projections WHERE accountId = a.accountId)
           WHERE a.accountId = :accountId AND a.deletedAtEpochMs IS NULL
           ORDER BY a.startedAtEpochMs DESC LIMIT :limit""",
    )
    fun observeHistory(accountId: String, limit: Int): Flow<List<ActivityHistoryRow>>

    @Query(
        """SELECT c.plannedWorkoutId FROM activity_completions c
           INNER JOIN account_projections p ON p.accountId = c.accountId
           WHERE c.accountId = :accountId AND c.canonicalCompletionJson IS NOT NULL""",
    )
    fun observeConfirmedWorkoutIds(accountId: String): Flow<List<String>>

    @Query("SELECT * FROM activities WHERE accountId = :accountId AND activityId = :activityId LIMIT 1")
    suspend fun summary(accountId: String, activityId: String): ActivityEntity?

    @Query("SELECT * FROM activities WHERE accountId = :accountId AND (activityId = :reference OR serverActivityId = :reference) ORDER BY CASE WHEN activityId = :reference THEN 0 ELSE 1 END LIMIT 1")
    suspend fun summaryByReference(accountId: String, reference: String): ActivityEntity?

    @Query(
        """SELECT serverActivityId, serverUpdatedAtEpochMs FROM activities
           WHERE accountId = :accountId AND deletedAtEpochMs IS NULL AND serverActivityId IS NOT NULL
           ORDER BY startedAtEpochMs DESC""",
    )
    suspend fun cachedVersions(accountId: String): List<CachedActivityVersionRow>

    @Query(
        """SELECT a.activityId, a.serverActivityId FROM activities a
           WHERE a.accountId = :accountId AND a.deletedAtEpochMs IS NULL AND a.serverActivityId IS NOT NULL
           AND EXISTS (SELECT 1 FROM activity_photos p
                       WHERE p.accountId = a.accountId AND p.activityId = a.activityId AND p.remotePhotoId IS NULL)
           ORDER BY a.startedAtEpochMs DESC""",
    )
    suspend fun photoUploadActivities(accountId: String): List<PhotoUploadActivityRow>

    @Query("SELECT * FROM activity_photos WHERE accountId = :accountId AND activityId = :activityId ORDER BY sortIndex")
    suspend fun photos(accountId: String, activityId: String): List<ActivityPhotoEntity>

    @Query(
        """SELECT p.* FROM activity_photos p
           INNER JOIN activities a ON a.accountId = p.accountId AND a.activityId = p.activityId
           WHERE p.accountId = :accountId AND p.activityId = :activityId AND p.remotePhotoId IS NULL
           AND a.serverActivityId = :serverActivityId AND a.deletedAtEpochMs IS NULL
           ORDER BY p.sortIndex""",
    )
    suspend fun photosToUpload(accountId: String, activityId: String, serverActivityId: String): List<ActivityPhotoEntity>

    @Query(
        """UPDATE activity_photos SET remotePhotoId = :remotePhotoId,
                  remoteUpdatedAtEpochMs = :remoteUpdatedAtEpochMs, byteSize = :byteSize, sha256 = :sha256
           WHERE accountId = :accountId AND activityId = :activityId AND photoId = :photoId
           AND remotePhotoId IS NULL AND localRelativePath = :localRelativePath
           AND EXISTS (SELECT 1 FROM activities a WHERE a.accountId = :accountId AND a.activityId = :activityId
                       AND a.serverActivityId = :serverActivityId AND a.deletedAtEpochMs IS NULL)""",
    )
    suspend fun attachUploadedPhoto(
        accountId: String, activityId: String, photoId: String, localRelativePath: String,
        serverActivityId: String, remotePhotoId: String, remoteUpdatedAtEpochMs: Long?, byteSize: Long?, sha256: String?,
    ): Int

    @Query(
        """SELECT a.sourceJson, EXISTS (
               SELECT 1 FROM activity_track_points p
               WHERE p.accountId = a.accountId AND p.activityId = a.activityId LIMIT 1 OFFSET 1
           ) AS hasRoute FROM activities a WHERE a.accountId = :accountId AND a.activityId = :activityId""",
    )
    suspend fun syncFacts(accountId: String, activityId: String): ActivitySyncFactsRow?

    @Query(
        """UPDATE OR REPLACE activities SET serverActivityId = :serverActivityId, serverUpdatedAtEpochMs = :serverUpdatedAtEpochMs
           WHERE accountId = :accountId AND activityId = :activityId""",
    )
    suspend fun acknowledgeServerVersion(accountId: String, activityId: String, serverActivityId: String, serverUpdatedAtEpochMs: Long?)

    @Transaction
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND activityId = :activityId LIMIT 1")
    suspend fun get(accountId: String, activityId: String): ActivityWithDetails?

    @Transaction
    @Query("SELECT * FROM activities WHERE accountId = :accountId AND (activityId = :reference OR serverActivityId = :reference) ORDER BY CASE WHEN activityId = :reference THEN 0 ELSE 1 END LIMIT 1")
    suspend fun getByReference(accountId: String, reference: String): ActivityWithDetails?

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
