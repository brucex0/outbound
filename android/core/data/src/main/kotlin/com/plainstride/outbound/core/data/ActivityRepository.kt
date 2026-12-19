package com.plainstride.outbound.core.data

import android.util.Base64
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.zip.GZIPOutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.encodeToStream
import com.plainstride.outbound.core.database.ActivityOriginalRouteEntity
import com.plainstride.outbound.core.model.activity.ActivityElevationMetadata
import com.plainstride.outbound.core.model.activity.TerrainElevationSampling
import androidx.room.withTransaction
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.database.ActivityDao
import com.plainstride.outbound.core.database.ActivityEntity
import com.plainstride.outbound.core.database.ActivityHistoryRow
import com.plainstride.outbound.core.database.ActivityPhotoEntity
import com.plainstride.outbound.core.database.ActivitySplitEntity
import com.plainstride.outbound.core.database.ActivityTrackPointEntity
import com.plainstride.outbound.core.database.ActivityWithDetails
import com.plainstride.outbound.core.database.PlainstrideDatabase
import com.plainstride.outbound.core.database.ActivitySyncFactsRow
import com.plainstride.outbound.core.database.SyncOutboxEntity
import com.plainstride.outbound.core.database.DueSyncOperation
import com.plainstride.outbound.core.database.readPayload
import com.plainstride.outbound.core.model.PerformedWorkoutReference
import com.plainstride.outbound.core.model.activity.ActivityCompanionType
import com.plainstride.outbound.core.model.activity.ActivityPage
import com.plainstride.outbound.core.model.activity.ActivityPhoto
import com.plainstride.outbound.core.model.activity.ActivityReflection
import com.plainstride.outbound.core.model.activity.ActivitySource
import com.plainstride.outbound.core.model.activity.ActivitySplit
import com.plainstride.outbound.core.model.activity.ActivityTrackPoint
import com.plainstride.outbound.core.model.activity.ActivityType
import com.plainstride.outbound.core.model.activity.SavedActivity
import com.plainstride.outbound.core.model.activity.WorkoutLinkCandidate
import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.ActivitiesApiService
import com.plainstride.outbound.core.network.ActivityPhotoUploadRequest
import com.plainstride.outbound.core.network.ActivityReflectionDto
import com.plainstride.outbound.core.network.ActivityRouteDto
import com.plainstride.outbound.core.network.ActivityRoutePointDto
import com.plainstride.outbound.core.network.ActivityUploadRequest
import com.plainstride.outbound.core.network.ApiResult
import com.plainstride.outbound.core.network.CachedActivityVersion
import com.plainstride.outbound.core.network.CachedActivityVersions
import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.core.network.RemoteActivityDto
import com.plainstride.outbound.core.network.apiCall

interface ActivityRepository {
    fun observeStatisticsPending(accountId: String): Flow<Boolean> = observePendingSyncCount(accountId).map { it > 0 }
    fun observeStatistics(accountId: String): Flow<JsonObject?>
    suspend fun refreshStatistics(accountId: String): Boolean
    suspend fun loadHistoryPage(accountId: String, targetCount: Int = 30): Boolean
    fun observeCompletedWorkoutIds(accountId: String): Flow<Set<String>> = kotlinx.coroutines.flow.flowOf(emptySet())
    fun observeAll(accountId: String): Flow<List<SavedActivity>>
    fun observeHistory(accountId: String, limit: Int = Int.MAX_VALUE): Flow<List<ActivityHistorySummary>> =
        observeAll(accountId).map { activities ->
            activities.asSequence().filter { it.deletedAt == null }.take(limit).map { activity ->
                ActivityHistorySummary(
                    activity.id, activity.serverActivityId, activity.type, Instant.parse(activity.startedAt),
                    activity.durationSecs, activity.distanceM, activity.averagePaceSecsPerKm, activity.elevationGainM,
                    activity.energyKilocalories, activity.goalJson, activity.performedWorkoutReference?.plannedWorkoutId,
                    activity.linkedPlannedWorkoutId,
                )
            }.toList()
        }
    fun observePage(accountId: String, offset: Int = 0, limit: Int = 30): Flow<ActivityPage>
    fun observePendingSyncCount(accountId: String): Flow<Int>
    suspend fun refreshActivity(accountId: String, activityId: String)
    suspend fun activity(accountId: String, activityId: String): SavedActivity?
    suspend fun save(activity: SavedActivity)
    suspend fun correctElevationIfNeeded(accountId: String, activityId: String): Boolean
    suspend fun edit(activity: SavedActivity)
    suspend fun delete(accountId: String, activityId: String, deletedAt: Instant = Instant.now())
    suspend fun retryRejected(accountId: String) {}
    suspend fun invalidateCompletionCandidate(accountId: String, activityId: String) {}
    suspend fun cachedCompletionCandidates(accountId: String, modality: com.plainstride.outbound.core.model.Modality): List<WorkoutLinkCandidate> = emptyList()
    suspend fun refreshCompletionAssociations(accountId: String) {}
    suspend fun completionCandidates(accountId: String, modality: com.plainstride.outbound.core.model.Modality): List<WorkoutLinkCandidate> = emptyList()
    suspend fun synchronize(accountId: String): ActivitySyncResult
}

/** Active activity history for recommendations and completed workout links. */
data class ActivityHistorySummary(
    val id: String,
    val serverActivityId: String?,
    val type: ActivityType,
    val startedAt: Instant,
    val durationSecs: Int,
    val distanceM: Double,
    val averagePaceSecsPerKm: Double?,
    val elevationGainM: Double?,
    val energyKilocalories: Int?,
    val goalJson: String?,
    val issuedWorkoutId: String?,
    val linkedPlannedWorkoutId: String?,
) {
    fun linksWorkout(workoutId: String): Boolean = issuedWorkoutId == workoutId || linkedPlannedWorkoutId == workoutId
}

fun interface ActivitySyncScheduler { fun schedule(accountId: String) }

data class ActivitySyncResult(
    val uploaded: Int,
    val downloaded: Int,
    val pending: Int,
    val failure: String? = null,
    val photosUploaded: Int = 0,
)

class OfflineFirstActivityRepository(
    private val database: PlainstrideDatabase,
    private val api: ActivitiesApiService,
    private val accessTokens: AccessTokenProvider,
    private val mediaStore: ActivityMediaStore,
    private val photos: ActivityPhotoRepository,
    private val analytics: ProductAnalytics,
    private val currentAccountId: () -> String?,
    private val now: () -> Instant = Instant::now,
) : ActivityRepository {
    private val reads = AccountReadRepository(database, accessTokens)
    private val syncMutex = kotlinx.coroutines.sync.Mutex()
    private val recoveredAccounts = mutableSetOf<String>()
    private fun context(accountId: String) = accessTokens.captureAccount(accountId)?.takeIf { currentAccountId() == accountId }
    private fun current(owner: com.plainstride.outbound.core.network.AccountRequestContext) = currentAccountId() == owner.accountId && accessTokens.isCurrent(owner)
    override suspend fun retryRejected(accountId: String) { context(accountId)?.let {
        reads.retryRejected(it)
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "performed_workout_retry")))
    } }
    private val historyDownloaded = mutableMapOf<String, Int>()
    private val historyCursors = mutableMapOf<String, String?>()
    private val historyHasMore = kotlinx.coroutines.flow.MutableStateFlow<Map<String, Boolean>>(emptyMap())
    private val historyMutex = kotlinx.coroutines.sync.Mutex()
    override fun observeStatisticsPending(accountId: String): Flow<Boolean> = reads.observe(accountId).map { it?.baseline?.statisticsDirty ?: true }
    override fun observeStatistics(accountId: String): Flow<JsonObject?> = reads.observeStatistics(accountId)
    override suspend fun refreshStatistics(accountId: String): Boolean {
        val owner = context(accountId) ?: return false
        val ticket = reads.statisticsTicket(owner) ?: return false
        val token = accessTokens.validAccessToken(owner) ?: return false
        val result = apiCall { api.statistics("Bearer $token", java.time.ZoneId.systemDefault().id, 2) }
        if (result !is ApiResult.Success) { Log.w("PlainstrideStatistics", "refresh_failed category=${(result as? ApiResult.Failure)?.error?.code?.name ?: "unavailable"}"); return false }
        val accepted = current(owner) && reads.acceptStatistics(owner, result.value, ticket)
        if (accepted) analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "server_statistics")))
        return accepted
    }
    override suspend fun loadHistoryPage(accountId: String, targetCount: Int): Boolean = historyMutex.withLock {
        val owner = context(accountId) ?: return@withLock false
        val token = accessTokens.validAccessToken(owner) ?: return@withLock false
        var downloaded = 0
        do {
            val page = apiCall { api.activities("Bearer $token", 30, 0, historyCursors[accountId]) }
            if (page !is ApiResult.Success) { Log.w("PlainstrideActivity", "history_page_failed category=${(page as? ApiResult.Failure)?.error?.code?.name ?: "unavailable"}"); return@withLock false }
            if (!current(owner)) return@withLock false
            for (remote in page.value.activities) if (mergeRemote(owner, remote, preserveRoute = true)) downloaded++
            historyCursors[accountId] = page.value.nextCursor
            historyHasMore.value = historyHasMore.value + (accountId to (page.value.hasMore && page.value.nextCursor != null))
        } while (dao.activeCount(accountId) < targetCount && historyHasMore.value[accountId] != false)
        historyDownloaded[accountId] = downloaded
        true
    }
    override suspend fun refreshActivity(accountId: String, activityId: String) {
        val owner = context(accountId) ?: return
        val local = dao.summaryByReference(accountId, activityId)
        // An uncached notification carries a server ID; a local unsynced activity needs no fetch.
        val serverId = if (local == null) activityId else local.serverActivityId ?: return
        val token = accessTokens.validAccessToken(owner)
        if (token != null) {
            val response = apiCall { api.activities("Bearer $token", 1, 0, ids = serverId, includeRoute = true) }
            if (response is ApiResult.Success && current(owner)) response.value.activities.forEach { mergeRemote(owner, it) }
            else Log.w("PlainstrideActivity", "detail_refresh_failed category=${(response as? ApiResult.Failure)?.error?.code?.name ?: "account_changed"}")
        }
        if (current(owner)) cacheActivityPhotos(owner, local?.activityId ?: activityId)
    }
    private suspend fun cacheActivityPhotos(owner: com.plainstride.outbound.core.network.AccountRequestContext, activityId: String) =
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            val accountId = owner.accountId
            if (!current(owner)) return@withContext
            val snapshot = activity(accountId, activityId) ?: return@withContext
            for (photo in snapshot.photos) {
                if (!current(owner)) return@withContext
                val remoteId = photo.remotePhotoId ?: continue
                try {
                    val cached = photo.localRelativePath?.let { path ->
                        // A missing cache file is expected and can be downloaded again.
                        try { mediaStore.read(path).isNotEmpty() } catch (_: java.io.FileNotFoundException) { false }
                    } ?: false
                    if (cached) continue
                    val bytes = photos.load(remoteId).getOrNull() ?: continue
                    if (!current(owner)) return@withContext
                    val path = mediaStore.write(accountId, snapshot.id, bytes)
                    val attached = database.withTransaction {
                        val latest = activity(accountId, snapshot.id)
                        val target = latest?.photos?.firstOrNull { it.id == photo.id && it.remotePhotoId == remoteId && it.remoteUpdatedAt == photo.remoteUpdatedAt }
                        if (!current(owner) || latest == null || latest.deletedAt != null || target == null
                            || target.localRelativePath != photo.localRelativePath) false
                        else {
                            dao.upsertPhotos(listOf(target.copy(localRelativePath = path).toEntity(latest, latest.photos.indexOfFirst { it.id == target.id })))
                            true
                        }
                    }
                    if (!attached) mediaStore.delete(path)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    Log.w("PlainstrideActivity", "photo_download_failed type=${error.javaClass.simpleName}")
                }
            }
        }

    private suspend fun refreshCachedMetadata(owner: com.plainstride.outbound.core.network.AccountRequestContext, authorization: String) {
        val accountId = owner.accountId
        if (!current(owner)) return
        val cached = dao.cachedVersions(accountId).asSequence().mapNotNull { row ->
            row.serverActivityId?.let { CachedActivityVersion(it, row.serverUpdatedAtEpochMs?.let(::instant)) }
        }
        for (batch in cached.chunked(200)) {
            val response = apiCall { api.cachedChanges(authorization, CachedActivityVersions(batch)) }
            if (response !is ApiResult.Success || !current(owner)) {
                Log.w("PlainstrideActivity", "cached_metadata_refresh_failed category=${(response as? ApiResult.Failure)?.error?.code?.name ?: "account_changed"}")
                return
            }
            response.value.activities.forEach { mergeRemote(owner, it, preserveRoute = true) }
        }
    }
    private val dao: ActivityDao get() = database.activityDao()
    private val elevationCorrector = TerrainElevationCorrector(api)
    private val elevationCorrections = ConcurrentHashMap.newKeySet<Pair<String, String>>()

    override fun observeCompletedWorkoutIds(accountId: String): Flow<Set<String>> =
        dao.observeConfirmedWorkoutIds(accountId).map { it.toSet() }.distinctUntilChanged()

    override fun observeHistory(accountId: String, limit: Int): Flow<List<ActivityHistorySummary>> {
        require(limit > 0)
        return dao.observeHistory(accountId, limit).distinctUntilChanged().map { rows -> rows.map { it.toSummary() } }
    }

    override fun observeAll(accountId: String): Flow<List<SavedActivity>> = combine(dao.observeAll(accountId), reads.observe(accountId)) { rows, projection ->
        val completions = projection?.completions.orEmpty().filter { it.canonicalCompletionJson != null }.associate { it.activityId to it.plannedWorkoutId }
        rows.map { row -> row.toDomain().let { it.copy(linkedPlannedWorkoutId = completions[it.id]) } }
    }

    override fun observePendingSyncCount(accountId: String): Flow<Int> =
        database.syncOutboxDao().observeCount(accountId)

    override fun observePage(accountId: String, offset: Int, limit: Int): Flow<ActivityPage> {
        require(offset >= 0 && limit in 1..200)
        return dao.observePage(accountId, limit, offset).combine(historyHasMore) { rows, remote ->
            ActivityPage(rows.map { it.toDomain() }, offset, limit, rows.size == limit || remote[accountId] != false)
        }
    }

    override suspend fun activity(accountId: String, activityId: String): SavedActivity? = dao.getByReference(accountId, activityId)?.toDomain()

    override suspend fun save(activity: SavedActivity) = persistAndEnqueue(activity.copy(deletedAt = null))

    override suspend fun edit(activity: SavedActivity) {
        val owner = context(activity.accountId) ?: throw IOException("Activity owner changed")
        database.withTransaction {
        if (!current(owner)) throw IOException("Activity owner changed")
        val latest = dao.get(activity.accountId, activity.id)?.toDomain()
        if (latest?.deletedAt != null) throw IOException("Activity was deleted")
        // Title/gear edits may originate from a detail snapshot opened before enrichment.
        // Keep the newer terrain result when the edit has not changed route geometry.
        val sameGeometry = latest != null && latest.track.size == activity.track.size && activity.track.indices.all { index ->
            val a = activity.track[index]
            val b = latest.track[index]
            a.timestamp == b.timestamp && a.latitude == b.latitude && a.longitude == b.longitude && a.startsNewSegment == b.startsNewSegment
        }
        val updated = if (latest?.elevationMetadata != null && sameGeometry) activity.copy(
            track = latest.track, elevationGainM = latest.elevationGainM, elevationMetadata = latest.elevationMetadata,
        ) else activity
        latest?.photos.orEmpty().filter { old -> updated.photos.none { it.id == old.id } }.forEach { removed ->
            removed.remotePhotoId?.let { remoteId ->
                enqueue(activity.accountId, activity.id, "delete_photo", UUID.randomUUID().toString(), remoteId)
            }
        }
        persistAndEnqueue(updated.copy(localUpdatedAt = now().toString()))
        }
    }

    override suspend fun correctElevationIfNeeded(accountId: String, activityId: String): Boolean {
        val owner = context(accountId) ?: return false
        val key = accountId to activityId
        if (!current(owner) || !elevationCorrections.add(key)) return false
        val started = System.nanoTime()
        var source = "existing_on_device"
        try {
            val original = activity(accountId, activityId) ?: return false
            if (!original.needsElevationCorrection()) return false
            source = when {
                original.elevationMetadata != null -> "mapzen_upgrade_v2"
                original.serverActivityId == null -> "mapzen_terrain_v2"
                else -> "mapzen_backfill"
            }
            val token = accessTokens.validAccessToken(owner) ?: return false
            if (!current(owner)) return false
            val corrected = elevationCorrector.correct(original, "Bearer $token")
            val applied = database.withTransaction {
                val latest = activity(accountId, activityId) ?: return@withTransaction false
                // Do not resurrect deleted routes, overwrite edits, or write after an account switch.
                if (!current(owner) || latest.deletedAt != null
                    || latest.localUpdatedAt != original.localUpdatedAt || latest.track != original.track
                    || latest.elevationMetadata != original.elevationMetadata || latest.source != original.source
                    || latest.indoorJson != original.indoorJson) return@withTransaction false
                preserveOriginalElevationRoute(original)
                val revision = maxOf(now().toEpochMilli(), parseEpoch(original.localUpdatedAt) + 1)
                persistAndEnqueue(latest.copy(
                    elevationGainM = corrected.elevationGainM, elevationMetadata = corrected.elevationMetadata,
                    track = corrected.track, localUpdatedAt = instant(revision),
                ))
                true
            }
            if (applied) trackElevation("success", source, started)
            return applied
        } catch (error: CancellationException) {
            throw error // Leaving detail / stopping a worker is normal control flow.
        } catch (error: Exception) {
            val category = when (error) {
                is TerrainElevationCorrectionException -> error.category
                is IOException -> "network_unavailable"
                is SerializationException -> "invalid_response"
                is IllegalArgumentException -> "invalid_route"
                else -> "storage_or_unknown"
            }
            val status = (error as? TerrainElevationCorrectionException)?.httpStatus
            Log.w("ActivityElevation", "Terrain correction failed category=$category http_status=${status ?: 0} type=${error.javaClass.simpleName}")
            trackElevation("fallback", source, started, category)
            return false // Existing totals/route/outbox remain usable offline.
        } finally {
            elevationCorrections.remove(key)
        }
    }

    private fun SavedActivity.needsElevationCorrection(): Boolean {
        if (deletedAt != null || source.kind != "outbound" || track.size < 2) return false
        val metadata = elevationMetadata
        if (metadata != null && metadata.algorithmVersion != "terrain-v1") return false
        val indoor = indoorJson?.let { PlainstrideJson.parseToJsonElement(it).jsonObject }
        return indoor?.bool("indoor") != true && indoor?.bool("isIndoor") != true
    }

    private suspend fun preserveOriginalElevationRoute(activity: SavedActivity) {
        if (activity.elevationMetadata != null || !activity.needsElevationCorrection()
            || dao.hasOriginalRoute(activity.accountId, activity.id)) return
        dao.preserveOriginalRoute(ActivityOriginalRouteEntity(
            activity.accountId, activity.id, encodeOriginalElevationRoute(activity.track),
        ))
    }

    private fun trackElevation(result: String, source: String, started: Long, errorCategory: String? = null) {
        val milliseconds = (System.nanoTime() - started) / 1_000_000
        val latency = when {
            milliseconds < 250 -> "under_250ms"
            milliseconds < 1_000 -> "250ms_1s"
            milliseconds < 3_000 -> "1s_3s"
            milliseconds < 8_000 -> "3s_8s"
            else -> "8s_plus"
        }
        val properties = mutableMapOf<AnalyticsProperty, Any>(
            AnalyticsProperty.Result to result, AnalyticsProperty.SourceType to source, AnalyticsProperty.LatencyBucket to latency,
        )
        errorCategory?.let { properties[AnalyticsProperty.ErrorCategory] = it }
        analytics.record(AnalyticsEvent("activity_elevation_correction_completed", properties))
    }

    override suspend fun delete(accountId: String, activityId: String, deletedAt: Instant) {
        val owner = context(accountId) ?: throw IOException("Activity owner changed")
        database.withTransaction {
            if (!current(owner)) throw IOException("Activity owner changed")
            if (dao.tombstone(accountId, activityId, deletedAt.toEpochMilli()) == 0) return@withTransaction
            dao.deleteOriginalRoute(accountId, activityId)
            reads.deleted(accountId, activityId)
            enqueue(accountId, activityId, DELETE, deletedAt.toString(), "{}")
        }
    }

    private data class CandidateCoverage(val refreshedAt: Instant, val invalidationVersion: Long)
    private data class CandidateRefresh(val invalidationVersion: Long, val result: CompletableDeferred<Unit>)
    private val candidateCoverageLock = Any()
    private val candidateCoverage = mutableMapOf<com.plainstride.outbound.core.network.AccountRequestContext, CandidateCoverage>()
    private val candidateRefreshes = mutableMapOf<com.plainstride.outbound.core.network.AccountRequestContext, CandidateRefresh>()
    private val candidateRefreshVersions = mutableMapOf<String, Long>()

    private val invalidatedCandidates = ConcurrentHashMap<String, Map<String, Long>>()
    private val candidateInvalidationVersion = java.util.concurrent.atomic.AtomicLong()
    override suspend fun invalidateCompletionCandidate(accountId: String, activityId: String) {
        synchronized(candidateCoverageLock) {
            val version = candidateInvalidationVersion.incrementAndGet()
            invalidatedCandidates.compute(accountId) { _, ids -> ids.orEmpty() + (activityId to version) }
            candidateRefreshVersions[accountId] = version
            candidateCoverage.keys.removeAll { it.accountId == accountId }
        }
        try { database.accountCacheDao().delete(accountId, "workout-link-summary-v1", activityId, "und") }
        catch (error: Exception) {
            if (error is CancellationException) throw error
            // The accepted command and in-memory exclusion already succeeded.
            Log.w("PlainstrideActivity", "completion_candidate_invalidation_failed category=${error.javaClass.simpleName}")
        }
    }

    private suspend fun cacheCompletionCandidate(owner: com.plainstride.outbound.core.network.AccountRequestContext, remote: RemoteActivityDto) {
        if (!current(owner)) throw CancellationException()
        val cache = database.accountCacheDao()
        if (remote.clientData.obj("source")?.string("kind") == "garmin") return
        val expiresAt = parseEpoch(remote.startedAt) + 30L * 86400 * 1000
        if (expiresAt <= now().toEpochMilli()) return // History reads can include years of ineligible rows.
        val old = cache.get(owner.accountId, "workout-link-summary-v1", remote.id, "und")
        if (old != null && old.updatedAtEpochMs > parseEpoch(remote.updatedAt)) return
        // Only summary/policy metadata is needed. Never copy route, photos or private client extras.
        val summary = remote.copy(clientData = buildJsonObject {
            remote.clientData["performedWorkoutReference"]?.let { put("performedWorkoutReference", it) }
        }, route = null, photos = emptyList(), reflection = null)
        cache.upsert(com.plainstride.outbound.core.database.AccountCacheEntity(owner.accountId, "workout-link-summary-v1", remote.id, "und",
            PlainstrideJson.encodeToString(summary), null, parseEpoch(remote.updatedAt), expiresAt))
    }

    override suspend fun cachedCompletionCandidates(accountId: String, modality: com.plainstride.outbound.core.model.Modality): List<WorkoutLinkCandidate> {
        val owner = context(accountId) ?: throw CancellationException()
        val cutoff = now().minusSeconds(30 * 86400)
        val associated = database.accountProjectionDao().snapshot(accountId)?.completions.orEmpty()
            .filter { it.canonicalCompletionJson != null }.mapTo(mutableSetOf()) { it.activityId }
        val excluded = associated + invalidatedCandidates[accountId].orEmpty().keys
        val result = mutableMapOf<String, WorkoutLinkCandidate>()
        fun includes(type: String, startedAt: String): Boolean {
            val matches = when (modality) {
                com.plainstride.outbound.core.model.Modality.run -> type == "running"
                com.plainstride.outbound.core.model.Modality.bike -> type == "cycling"
                com.plainstride.outbound.core.model.Modality.walk -> type in setOf("walking", "hiking")
                else -> type.equals(modality.name, true)
            }
            return matches && Instant.parse(startedAt) in cutoff..now()
        }
        val locals = dao.recentCompletionSummaries(accountId, cutoff.toEpochMilli())
        val localsById = locals.associateBy { it.activityId }
        val localsByServerId = locals.mapNotNull { local -> local.serverActivityId?.let { it to local } }.toMap()
        val pendingIds = database.syncOutboxDao().activityMutationIds(accountId).toSet()
        fun localExcluded(local: ActivityEntity): Boolean = PlainstrideJson.decodeFromString<ActivitySource>(local.sourceJson).kind == "garmin" || local.deletedAtEpochMs != null || local.performedWorkoutReferenceJson != null
            || local.activityId in associated || local.serverActivityId in excluded || local.activityId in pendingIds
        // Existing synced history is authoritative even before the summary namespace has been seeded.
        // Summary-only rows avoid hydrating routes/photos or issuing per-candidate Room queries on tap.
        for (local in locals) {
            val serverId = local.serverActivityId ?: continue
            val startedAt = instant(local.startedAtEpochMs)
            if (local.serverUpdatedAtEpochMs == null || localExcluded(local) || !includes(local.type, startedAt)) continue
            result[serverId] = WorkoutLinkCandidate(serverId, local.title, startedAt, local.durationSecs, local.distanceM)
        }
        database.accountCacheDao().deleteExpiredNamespace(accountId, "workout-link-summary-v1", now().toEpochMilli())
        for (cache in database.accountCacheDao().entries(accountId, "workout-link-summary-v1")) {
            val remote = PlainstrideJson.decodeFromString<RemoteActivityDto>(cache.payloadJson)
            val local = localsByServerId[remote.id] ?: remote.clientActivityId?.let(localsById::get)
            if (local != null && localExcluded(local)) { result.remove(remote.id); continue }
            // An older read overlay cannot erase newer hydrated history/association metadata.
            if (local?.serverUpdatedAtEpochMs?.let { it > parseEpoch(remote.updatedAt) } == true) continue
            result.remove(remote.id)
            if (remote.id in excluded || remote.clientActivityId in associated || remote.clientActivityId in pendingIds || remote.deletedAt != null || remote.completionPolicyVersion != "manual-completion-v1" || remote.completion != null
                || remote.clientData["performedWorkoutReference"].let { it != null && it != JsonNull }
                || !includes(remote.activityType, remote.startedAt)) continue
            result[remote.id] = WorkoutLinkCandidate(remote.id, remote.title, remote.startedAt, remote.durationSecs, remote.distanceM)
        }
        if (!current(owner)) throw CancellationException()
        return result.values.sortedWith(compareByDescending<WorkoutLinkCandidate> { it.startedAt }.thenBy { it.id })
    }

    override suspend fun refreshCompletionAssociations(accountId: String) {
        // Bounded reads only; accepting a manual command must never upload pending work.
        val owner = context(accountId) ?: return
        val token = accessTokens.validAccessToken(owner) ?: return
        refreshCachedMetadata(owner, "Bearer $token")
    }

    override suspend fun completionCandidates(accountId: String, modality: com.plainstride.outbound.core.model.Modality): List<WorkoutLinkCandidate> {
        val owner = context(accountId) ?: throw IOException("authentication_required")
        ensureCompletionCandidateCoverage(owner)
        currentCoroutineContext().ensureActive()
        if (!current(owner)) throw CancellationException()
        return cachedCompletionCandidates(accountId, modality)
    }

    /** The shared owner decides freshness; opening a different picker/sport does not create a new read policy. */
    private suspend fun ensureCompletionCandidateCoverage(owner: com.plainstride.outbound.core.network.AccountRequestContext) {
        val accountId = owner.accountId
        var leader = false
        var version = 0L
        val flight = synchronized(candidateCoverageLock) {
            candidateCoverage.keys.removeAll { !current(it) }
            version = candidateRefreshVersions[accountId] ?: 0L
            val coverage = candidateCoverage[owner]
            val ageMs = coverage?.let { java.time.Duration.between(it.refreshedAt, now()).toMillis() }
            if (coverage?.invalidationVersion == version && ageMs != null && ageMs in 0L until 60_000L) null
            else candidateRefreshes[owner] ?: CandidateRefresh(version, CompletableDeferred()).also {
                candidateRefreshes[owner] = it
                leader = true
            }
        } ?: return
        if (!leader) {
            // Cancelling one waiting screen must not cancel another screen's active read.
            if (flight.invalidationVersion == version) flight.result.await()
            else {
                // A post-link caller waits for the old read to leave, then ensures the new version.
                try { flight.result.await() }
                catch (error: Exception) {
                    currentCoroutineContext().ensureActive()
                    if (!current(owner)) throw error
                    // Failure of obsolete coverage does not replace this new intent's refresh.
                }
                ensureCompletionCandidateCoverage(owner)
            }
            return
        }
        try {
            refreshCompletionCandidateCoverage(owner)
            currentCoroutineContext().ensureActive()
            if (!current(owner)) throw CancellationException()
            synchronized(candidateCoverageLock) {
                // A link accepted during this read must still force new coverage next time.
                if ((candidateRefreshVersions[accountId] ?: 0L) == version) candidateCoverage[owner] = CandidateCoverage(now(), version)
            }
            synchronized(candidateCoverageLock) { if (candidateRefreshes[owner] === flight) candidateRefreshes.remove(owner) }
            flight.result.complete(Unit)
        } catch (error: Throwable) {
            synchronized(candidateCoverageLock) { if (candidateRefreshes[owner] === flight) candidateRefreshes.remove(owner) }
            flight.result.completeExceptionally(error)
            throw error
        } finally {
            synchronized(candidateCoverageLock) { if (candidateRefreshes[owner] === flight) candidateRefreshes.remove(owner) }
        }
    }

    private suspend fun refreshCompletionCandidateCoverage(owner: com.plainstride.outbound.core.network.AccountRequestContext) {
        val accountId = owner.accountId
        val token = accessTokens.validAccessToken(owner) ?: throw IOException("authentication_required")
        val cutoff = now().minusSeconds(30 * 86400)
        val invalidatedAtStart = invalidatedCandidates[accountId].orEmpty()
        val rows = mutableListOf<RemoteActivityDto>()
        var cursor: String? = null
        do {
            val result = apiCall { api.activities("Bearer $token", 200, 0, cursor = cursor) }
            if (!current(owner)) throw CancellationException()
            if (result !is ApiResult.Success) throw IOException("activity_candidates_unavailable")
            rows += result.value.activities
            if (!result.value.hasMore || result.value.activities.lastOrNull()?.let { Instant.parse(it.startedAt) <= cutoff } == true) break
            val next = result.value.nextCursor
            if (next == null || next == cursor) throw IOException("activity_cursor_unavailable")
            cursor = next
        } while (true)
        database.withTransaction {
            if (!current(owner)) throw CancellationException()
            val ids = rows.mapTo(mutableSetOf()) { it.id }
            database.accountCacheDao().entries(accountId, "workout-link-summary-v1").filter { it.cacheKey !in ids }.forEach {
                database.accountCacheDao().delete(accountId, it.namespace, it.cacheKey, it.localeTag)
            }
            rows.forEach { cacheCompletionCandidate(owner, it) }
        }
        if (!current(owner)) throw CancellationException()
        // A later authoritative unlink can make a previously linked recording eligible again.
        // Preserve invalidations issued while this older read was running.
        val eligibleIds = rows.filter { it.deletedAt == null && it.completionPolicyVersion == "manual-completion-v1" && it.completion == null }
            .mapTo(mutableSetOf()) { it.id }
        invalidatedCandidates.computeIfPresent(accountId) { _, current ->
            current.filterNot { (id, version) -> id in eligibleIds && invalidatedAtStart[id] == version }
        }
    }

    override suspend fun synchronize(accountId: String): ActivitySyncResult = syncMutex.withLock {
        val owner = context(accountId) ?: return@withLock ActivitySyncResult(0, 0, pendingCount(accountId), "authentication_required")
        val token = accessTokens.validAccessToken(owner) ?: return@withLock ActivitySyncResult(0, 0, pendingCount(accountId), "authentication_required")
        val authorization = "Bearer $token"
        val outbox = database.syncOutboxDao()
        if (recoveredAccounts.add(accountId)) outbox.recoverInterrupted(accountId)
        withTimeoutOrNull(15_000) {
            outbox.dueOperations(accountId, now().toEpochMilli(), SYNC_OPERATION_LIMIT)
                .filter { it.operationType == UPSERT }.map { it.aggregateId }.distinct()
                .forEach { if (current(owner)) correctElevationIfNeeded(accountId, it) }
        }
        var uploaded = 0
        var photosUploaded = 0
        var failure: String? = null
        val dueAt = now().toEpochMilli()
        for (operation in outbox.dueOperations(accountId, dueAt, SYNC_OPERATION_LIMIT)) {
            if (!current(owner)) break
            try {
                // Claim only the due snapshot we selected. Its body stays immutable until retry or acknowledgement.
                if (outbox.claim(accountId, operation.operationId, operation.attemptCount,
                        operation.nextAttemptAtEpochMs, operation.mutationGeneration) == 0) continue
                if (!current(owner)) {
                    outbox.retry(accountId, operation.operationId, now().toEpochMilli())
                    break
                }
                val result = when (operation.operationType) {
                    UPSERT -> {
                        val payload = outbox.readPayload(accountId, operation.operationId, SyncOutboxEntity.STATE_IN_FLIGHT)
                            ?: throw IOException("Missing activity upload payload")
                        if (!current(owner)) {
                            outbox.retry(accountId, operation.operationId, now().toEpochMilli())
                            break
                        }
                        apiCall { api.upload(authorization, PlainstrideJson.decodeFromString<ActivityUploadRequest>(payload)) }
                    }
                    DELETE -> apiCall { api.delete(authorization, operation.aggregateId) }
                    "delete_photo" -> {
                        val photoId = outbox.readPayload(accountId, operation.operationId, SyncOutboxEntity.STATE_IN_FLIGHT)
                            ?: throw IOException("Missing activity photo deletion payload")
                        if (!current(owner)) {
                            outbox.retry(accountId, operation.operationId, now().toEpochMilli())
                            break
                        }
                        apiCall { api.deleteActivityPhoto(authorization, photoId) }
                    }
                    else -> null
                }
                if (!current(owner)) {
                    outbox.retry(accountId, operation.operationId, now().toEpochMilli())
                    break
                }
                if (result is ApiResult.Success) {
                    if (operation.operationType == UPSERT) {
                        val response = result.value as? com.plainstride.outbound.core.network.ActivityUploadResponse ?: throw IOException("Invalid upload acknowledgement")
                        acceptUpload(owner, operation, response, authorization)
                    } else database.withTransaction {
                        if (!current(owner)) throw IOException("Account changed")
                        reads.invalidate(owner)
                        database.syncOutboxDao().acknowledge(accountId, operation.operationId)
                    }
                    uploaded++
                } else {
                    val error = (result as? ApiResult.Failure)?.error
                    val conflict = operation.operationType == UPSERT && error?.httpStatus == 409 && error.wireCode == "performed_workout_conflict"
                    database.withTransaction {
                        if (conflict) {
                            val latestGeneration = dao.summary(accountId, operation.aggregateId)?.mutationGeneration
                            if (latestGeneration == operation.mutationGeneration) {
                                reads.rejected(accountId, operation.aggregateId, operation.mutationGeneration)
                                database.syncOutboxDao().reject(accountId, operation.operationId)
                            } else {
                                // A later edit already owns a fresh operation; an obsolete rejected
                                // generation must not leave an invisible terminal row behind.
                                database.syncOutboxDao().acknowledge(accountId, operation.operationId)
                            }
                        } else {
                            val delayMs = (30_000L * (1L shl minOf(operation.attemptCount + 1, 7))).coerceAtMost(3_600_000L)
                            outbox.retry(accountId, operation.operationId, now().toEpochMilli() + delayMs)
                        }
                    }
                    failure = if (conflict) "performed_workout_conflict" else error?.code?.name ?: "invalid_outbox_operation"
                    Log.w("PlainstrideActivity", "sync_failed category=$failure http_status=${error?.httpStatus ?: 0}")
                    dao.syncFacts(accountId, operation.aggregateId)?.let { trackActivitySync("activity_sync_failed", it, failure) }
                }
            } catch (error: CancellationException) {
                kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { outbox.retry(accountId, operation.operationId, now().toEpochMilli()) }
                throw error
            } catch (error: Exception) {
                val retryAt = now().toEpochMilli() + 30_000
                if (outbox.retry(accountId, operation.operationId, retryAt) == 0 && current(owner)) {
                    // A failed claim can leave the original pending row unchanged. Do not defer edited or rescheduled work.
                    outbox.retryFailedClaim(accountId, operation.operationId, operation.attemptCount,
                        operation.nextAttemptAtEpochMs, operation.mutationGeneration, retryAt)
                }
                failure = "local_reconciliation"
                Log.e("PlainstrideActivity", "sync_reconciliation_failed type=${error.javaClass.simpleName}")
            }
        }
        if (current(owner)) {
            for (activity in dao.photoUploadActivities(accountId)) {
                if (!current(owner)) break
                val serverId = activity.serverActivityId ?: continue
                val result = syncPhotos(owner, activity.activityId, serverId, authorization)
                photosUploaded += result.uploaded
                if (result.failed) failure = failure ?: "activity_photo_upload_failed"
            }
            refreshCachedMetadata(owner, authorization)
            historyCursors.remove(accountId)
            historyHasMore.value = historyHasMore.value + (accountId to true)
        }
        val pageLoaded = current(owner) && loadHistoryPage(accountId, 0)
        val downloaded = if (pageLoaded) historyDownloaded[accountId] ?: 0 else 0
        if (!pageLoaded) failure = failure ?: "history_page_failed"
        if (current(owner)) refreshStatistics(accountId)
        ActivitySyncResult(uploaded, downloaded, pendingCount(accountId), failure, photosUploaded)
    }

    private suspend fun acceptUpload(owner: com.plainstride.outbound.core.network.AccountRequestContext, operation: DueSyncOperation,
        response: com.plainstride.outbound.core.network.ActivityUploadResponse, authorization: String) {
        val reconciliation = response.reconciliation ?: throw IOException("Missing reconciliation receipt")
        val accountId = owner.accountId
        val source = dao.summary(accountId, operation.aggregateId) ?: throw IOException("Missing upload source")
        val syncFacts = dao.syncFacts(accountId, operation.aggregateId)
        val canonicalId = response.clientActivityId ?: source.activityId
        val adopting = canonicalId != source.activityId && source.mutationGeneration == operation.mutationGeneration
        val sourceActivity = if (adopting) dao.get(accountId, operation.aggregateId)?.toDomain()
            ?: throw IOException("Missing canonical adoption source") else null
        val target = if (adopting) dao.get(accountId, canonicalId) else null
        val remote = if (adopting) {
            val fetched = apiCall { api.activities(authorization, 1, 0, ids = response.id, includeRoute = true) }
            (fetched as? ApiResult.Success)?.value?.activities?.singleOrNull()?.takeIf { it.clientActivityId == canonicalId && it.id == response.id }
                ?: throw IOException("Canonical activity refresh failed")
        } else null
        if (!current(owner)) throw IOException("Account changed")
        val prepared = mutableListOf<String>()
        var adopted = false
        var switched = false
        try {
            val copiedPhotos = sourceActivity?.photos.orEmpty().map { photo ->
                photo.copy(localRelativePath = photo.localRelativePath?.let { path -> mediaStore.write(accountId, canonicalId, mediaStore.read(path)).also(prepared::add) })
            }
            database.withTransaction {
                if (!current(owner)) throw IOException("Account changed")
                val latest = dao.summary(accountId, operation.aggregateId) ?: throw IOException("Missing upload source")
                if (adopting && latest.mutationGeneration == operation.mutationGeneration) {
                    val latestTarget = dao.get(accountId, canonicalId)
                    if (latestTarget != target || database.syncOutboxDao().hasActivityMutation(accountId, canonicalId)) throw IOException("Canonical generation changed")
                    val decoded = remote!!.clientData.toDomain(accountId, remote) ?: throw IOException("Invalid canonical activity")
                    val targetActivity = target?.toDomain()
                    val retained = (targetActivity?.photos.orEmpty() + copiedPhotos).distinctBy { it.id }
                    val merged = retained.map { localPhoto ->
                        decoded.photos.firstOrNull { it.id == localPhoto.id }?.copy(localRelativePath = localPhoto.localRelativePath) ?: localPhoto
                    } + decoded.photos.filter { remotePhoto -> retained.none { it.id == remotePhoto.id } }
                    val routeOwner = when {
                        decoded.track.isNotEmpty() -> decoded
                        targetActivity?.track?.isNotEmpty() == true -> targetActivity
                        else -> checkNotNull(sourceActivity)
                    }
                    persist(decoded.copy(photos = merged, track = routeOwner.track, elevationMetadata = routeOwner.elevationMetadata,
                        elevationGainM = if (decoded.track.isNotEmpty()) decoded.elevationGainM else routeOwner.elevationGainM), target?.activity?.mutationGeneration ?: 0)
                    dao.originalRoute(accountId, operation.aggregateId)?.let { dao.preserveOriginalRoute(it.copy(activityId = canonicalId)) }
                    dao.tombstone(accountId, operation.aggregateId, now().toEpochMilli())
                    dao.deleteOriginalRoute(accountId, operation.aggregateId)
                    switched = true
                } else if (canonicalId == latest.activityId) {
                    // Metadata applies to the latest row without touching its local edits or media.
                    dao.acknowledgeServerVersion(accountId, latest.activityId, response.id,
                        (response.serverUpdatedAt ?: response.uploadedAt)?.let(::parseEpoch))
                }
                reads.accepted(accountId, operation.aggregateId, operation.mutationGeneration, reconciliation)
                database.syncOutboxDao().acknowledge(accountId, operation.operationId)
            }
            adopted = switched
            if (adopted && current(owner)) mediaStore.deleteActivity(accountId, operation.aggregateId)
            syncFacts?.let { trackActivitySync("activity_sync_completed", it) }
        } finally {
            if (!adopted) prepared.forEach { mediaStore.delete(it) }
        }
    }

    private data class PhotoSyncResult(val uploaded: Int, val failed: Boolean)

    private fun trackActivitySync(name: String, activity: ActivitySyncFactsRow, errorCategory: String? = null) {
        val source = PlainstrideJson.decodeFromString<ActivitySource>(activity.sourceJson).kind
        val boundedSource = when (source) {
            "outbound", "manual", "health_connect" -> source
            else -> "other"
        }
        val properties = mutableMapOf<AnalyticsProperty, Any>(
            AnalyticsProperty.SourceType to boundedSource,
            AnalyticsProperty.RouteSelected to activity.hasRoute,
        )
        errorCategory?.let { properties[AnalyticsProperty.ErrorCategory] = it }
        analytics.record(AnalyticsEvent(name, properties))
    }

    private suspend fun syncPhotos(
        owner: com.plainstride.outbound.core.network.AccountRequestContext,
        activityId: String,
        serverActivityId: String,
        authorization: String,
    ): PhotoSyncResult {
        val accountId = owner.accountId
        val uploaded = mutableListOf<ActivityPhotoEntity>()
        var failed = false
        for (photo in dao.photosToUpload(accountId, activityId, serverActivityId)) {
            if (!current(owner)) return PhotoSyncResult(uploaded.size, true)
            val localPath = photo.localRelativePath
            val bytes = localPath?.let { path ->
                try {
                    mediaStore.read(path)
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    Log.w("PlainstrideActivity", "photo_upload_read_failed type=${error.javaClass.simpleName}")
                    null
                }
            }
            if (bytes == null) {
                if (localPath == null) Log.w("PlainstrideActivity", "photo_upload_read_failed category=missing_local_path")
                failed = true
                continue
            }
            val result = apiCall {
                api.uploadActivityPhoto(
                    authorization,
                    ActivityPhotoUploadRequest(
                        activityId = serverActivityId,
                        clientPhotoId = photo.photoId,
                        base64 = Base64.encodeToString(bytes, Base64.NO_WRAP),
                        takenAt = instant(photo.takenAtEpochMs),
                        paceAtShot = photo.paceAtShot,
                        hrAtShot = photo.heartRateAtShot,
                        distAtShot = photo.distanceAtShotM,
                        latitude = photo.latitude,
                        longitude = photo.longitude,
                        captureContext = photo.captureContext,
                    ),
                )
            }
            val remote = (result as? ApiResult.Success)?.value
            if (remote == null) {
                val error = (result as? ApiResult.Failure)?.error
                Log.w("PlainstrideActivity", "photo_upload_failed category=${error?.code?.name ?: "unavailable"} http_status=${error?.httpStatus ?: 0}")
                failed = true
                continue
            }
            uploaded += photo.copy(
                remotePhotoId = remote.id,
                remoteUpdatedAtEpochMs = remote.updatedAt?.let(::parseEpoch),
                byteSize = remote.byteSize ?: photo.byteSize,
                sha256 = remote.sha256 ?: photo.sha256,
            )
        }
        if (uploaded.isNotEmpty()) database.withTransaction {
            if (!current(owner)) return@withTransaction
            // Only attach the acknowledgement to the same local file on the current active activity.
            // The SQL guard preserves a newer edit, photo order and pending deletions.
            for (photo in uploaded) dao.attachUploadedPhoto(
                accountId, activityId, photo.photoId, checkNotNull(photo.localRelativePath), serverActivityId,
                checkNotNull(photo.remotePhotoId), photo.remoteUpdatedAtEpochMs, photo.byteSize, photo.sha256,
            )
        }
        return PhotoSyncResult(uploaded.size, failed)
    }

    private suspend fun persistAndEnqueue(activity: SavedActivity) {
        val owner = context(activity.accountId) ?: throw IOException("Activity owner is no longer active")
        database.withTransaction {
            if (!current(owner)) throw IOException("Activity owner changed")
            val old = dao.summary(activity.accountId, activity.id)
            val generation = (old?.mutationGeneration ?: 0) + 1
            val updated = activity.copy(localUpdatedAt = instant(maxOf(now().toEpochMilli(), (old?.localUpdatedAtEpochMs ?: 0) + 1)))
            preserveOriginalElevationRoute(updated)
            persist(updated, generation)
            reads.saved(updated, generation)
            database.syncOutboxDao().supersedeUnsent(activity.accountId, activity.id)
            enqueue(activity.accountId, activity.id, UPSERT, generation.toString(), PlainstrideJson.encodeToString(updated.toUploadRequest()), generation)
        }
    }

    // Call within the enclosing mutation/reconciliation transaction.
    private suspend fun persist(
        activity: SavedActivity,
        generation: Long,
        preserveRoute: Boolean = false,
        retainedElevationMetadataJson: String? = null,
    ) {
        require(activity.id.isNotBlank() && activity.accountId.isNotBlank())
        val existingOwner = dao.owner(activity.id)
        require(existingOwner == null || existingOwner == activity.accountId) { "Activity identity belongs to another account" }
        val entity = activity.toEntity().copy(mutationGeneration = generation)
        dao.upsertActivity(if (preserveRoute) entity.copy(elevationMetadataJson = retainedElevationMetadataJson) else entity)
        if (!preserveRoute) {
            dao.deleteTrack(activity.accountId, activity.id)
            activity.track.asSequence().mapIndexed { index, point -> point.toEntity(activity, index) }
                .chunked(TRACK_WRITE_BATCH_SIZE).forEach { dao.upsertTrack(it) }
        }
        dao.deleteSplits(activity.accountId, activity.id)
        dao.deletePhotos(activity.accountId, activity.id)
        if (activity.splits.isNotEmpty()) dao.upsertSplits(activity.splits.map { it.toEntity(activity) })
        if (activity.photos.isNotEmpty()) dao.upsertPhotos(activity.photos.mapIndexed { index, photo -> photo.toEntity(activity, index) })
    }

    private suspend fun mergeRemote(owner: com.plainstride.outbound.core.network.AccountRequestContext, remote: RemoteActivityDto, preserveRoute: Boolean = false): Boolean = database.withTransaction {
        val accountId = owner.accountId
        if (!current(owner)) return@withTransaction false
        cacheCompletionCandidate(owner, remote)
        val clientId = remote.clientActivityId ?: dao.summaryByReference(accountId, remote.id)?.activityId ?: remote.id
        if (database.syncOutboxDao().hasActivityMutation(accountId, clientId)) return@withTransaction false
        val local = dao.summary(accountId, clientId)
        val remoteUpdated = parseEpoch(remote.clientUpdatedAt ?: remote.updatedAt)
        if (local != null && local.localUpdatedAtEpochMs > remoteUpdated) return@withTransaction false
        val remoteDeletedAt = remote.deletedAt
        if (remoteDeletedAt != null) {
            database.withTransaction {
                dao.tombstone(accountId, clientId, parseEpoch(remoteDeletedAt))
                dao.deleteOriginalRoute(accountId, clientId)
            }
            return@withTransaction true
        }
        val priorServerUpdate = local?.serverUpdatedAtEpochMs
        if (priorServerUpdate != null && priorServerUpdate > parseEpoch(remote.updatedAt)) return@withTransaction false
        val snapshot = remote.clientData
        val decoded = snapshot.toDomain(accountId, remote.copy(clientActivityId = clientId)) ?: return@withTransaction false
        // Keep private local files attached when a server refresh supplies metadata only.
        val localPhotos = dao.photos(accountId, clientId).map { it.toDomain() }
        val remotePhotoIds = decoded.photos.mapTo(mutableSetOf()) { it.id }
        val deletedPhotoIds = database.syncOutboxDao().pendingPhotoDeletions(accountId, clientId).toSet()
        val mergedById = decoded.photos.filterNot { it.remotePhotoId in deletedPhotoIds }.map { remotePhoto ->
            remotePhoto.copy(localRelativePath = localPhotos.firstOrNull { it.id == remotePhoto.id }?.localRelativePath)
        } + localPhotos.filterNot { it.id in remotePhotoIds }
        val mergedPhotos = localPhotos.mapNotNull { old -> mergedById.firstOrNull { it.id == old.id } } +
            mergedById.filter { remote -> localPhotos.none { it.id == remote.id } }
        persist(decoded.copy(photos = mergedPhotos), local?.mutationGeneration ?: 0,
            preserveRoute = preserveRoute, retainedElevationMetadataJson = local?.elevationMetadataJson)
        if (remote.completionPolicyVersion == "manual-completion-v1") {
            val projectionDao = database.accountProjectionDao()
            val previous = projectionDao.completion(accountId, clientId)
            remote.completion?.let { completion ->
                projectionDao.upsertCompletion(com.plainstride.outbound.core.database.ActivityCompletionEntity(accountId, clientId,
                    previous?.generation ?: 0, completion.plannedWorkoutId, previous?.receiptJson, "confirmed", PlainstrideJson.encodeToString(completion),
                    acceptedPlanningRevision = previous?.acceptedPlanningRevision))
            } ?: projectionDao.removeCompletion(accountId, clientId)
        }
        return@withTransaction true
    }

    private suspend fun enqueue(accountId: String, activityId: String, operation: String, revision: String, payload: String, generation: Long = 0) {
        val created = now().toEpochMilli()
        database.syncOutboxDao().enqueue(SyncOutboxEntity(
            operationId = UUID.randomUUID().toString(), accountId = accountId, aggregateType = "activity",
            aggregateId = activityId, operationType = operation,
            idempotencyKey = "activity:$activityId:$operation:$revision", payloadJson = payload,
            createdAtEpochMs = created, nextAttemptAtEpochMs = created, mutationGeneration = generation,
        ))
    }

    private suspend fun pendingCount(accountId: String): Int = database.syncOutboxDao().retryableCount(accountId)

    private companion object {
        const val UPSERT = "upsert"
        const val DELETE = "delete"
        const val SYNC_OPERATION_LIMIT = 100
        const val TRACK_WRITE_BATCH_SIZE = 512
    }
}

@OptIn(ExperimentalSerializationApi::class)
internal fun encodeOriginalElevationRoute(track: List<ActivityTrackPoint>): ByteArray {
    val buffer = ByteArrayOutputStream()
    GZIPOutputStream(buffer).use { PlainstrideJson.encodeToStream(ListSerializer(ActivityTrackPoint.serializer()), track, it) }
    return buffer.toByteArray()
}

private fun ActivityHistoryRow.toSummary() = ActivityHistorySummary(
    activityId, serverActivityId, ActivityType.valueOf(type), Instant.ofEpochMilli(startedAtEpochMs),
    durationSecs, distanceM, averagePaceSecsPerKm, elevationGainM, energyKilocalories, goalJson,
    performedWorkoutReferenceJson?.let { PlainstrideJson.decodeFromString<PerformedWorkoutReference>(it).plannedWorkoutId },
    linkedPlannedWorkoutId,
)

private fun SavedActivity.toUploadRequest(): ActivityUploadRequest {
    val clientData = buildJsonObject {
        put("guideNudge", JsonPrimitive(guideNudge))
        sessionEffortRating?.let { put("sessionEffortRating", JsonPrimitive(it)) }
        performedWorkoutReference?.let { put("performedWorkoutReference", PlainstrideJson.encodeToJsonElement(com.plainstride.outbound.core.model.PerformedWorkoutReference.serializer(), it)) }
        plannedWorkoutCompletionQuality?.let { put("plannedWorkoutCompletionQuality", JsonPrimitive(it)) }
        walkingStepCount?.let { put("walkingStepCount", JsonPrimitive(it)) }
        if (averageHeartRateBpm != null || maximumHeartRateBpm != null || heartRateSampleCount != null) {
            put("healthMetrics", buildJsonObject {
                averageHeartRateBpm?.let { put("averageHeartRateBPM", JsonPrimitive(it)) }
                maximumHeartRateBpm?.let { put("maxHeartRateBPM", JsonPrimitive(it)) }
                heartRateSampleCount?.let { put("heartRateSampleCount", JsonPrimitive(it)) }
            })
        }
        energyKilocalories?.let { put("energyKilocalories", JsonPrimitive(it)) }
        goalJson?.let { put("goal", PlainstrideJson.parseToJsonElement(it)) }
        put("source", PlainstrideJson.parseToJsonElement(PlainstrideJson.encodeToString(source)))
        gearJson?.let { put("gear", PlainstrideJson.parseToJsonElement(it)) }
        indoorJson?.let { put("indoor", PlainstrideJson.parseToJsonElement(it)) }
        cadenceJson?.let { put("cadence", PlainstrideJson.parseToJsonElement(it)) }
        heartRateZonesJson?.let { put("heartRateZones", PlainstrideJson.parseToJsonElement(it)) }
        activityEventId?.let { put("activityEventID", JsonPrimitive(it)) }
        followedRouteId?.let { put("followedRouteId", JsonPrimitive(it)) }
        put("followedRouteCompleted", JsonPrimitive(followedRouteCompleted))
        put("recognitionBadgeIDs", PlainstrideJson.parseToJsonElement(PlainstrideJson.encodeToString(recognitionBadgeIds)))
    }
    return ActivityUploadRequest(
        clientActivityId = id, type = type.name, title = title, startedAt = startedAt, endedAt = endedAt,
        durationSecs = durationSecs, distanceM = distanceM, elevationM = elevationGainM,
        avgPace = averagePaceSecsPerKm, avgHeartRate = averageHeartRateBpm,
        energyKilocalories = energyKilocalories, activityEventId = activityEventId,
        followedRouteId = followedRouteId, followedRouteCompleted = followedRouteCompleted,
        route = track.takeIf { it.size > 1 }?.let { points -> ActivityRouteDto(points.map { ActivityRoutePointDto(it.timestamp, it.latitude, it.longitude, it.altitude, it.verticalAccuracy, it.startsNewSegment) }, elevationMetadata = elevationMetadata) },
        splits = PlainstrideJson.encodeToJsonElement(ListSerializer(ActivitySplit.serializer()), splits),
        reflection = reflection?.let { ActivityReflectionDto(it.title, it.body, it.highlight, it.progressNote) },
        companionType = companionType?.name,
        clientData = clientData, clientUpdatedAt = localUpdatedAt,
    )
}

private fun SavedActivity.toEntity() = ActivityEntity(
    id, accountId, serverActivityId, type.name, title, guideNudge, reflection?.let { PlainstrideJson.encodeToString(it) },
    parseEpoch(createdAt), parseEpoch(startedAt), parseEpoch(endedAt), durationSecs, distanceM, averagePaceSecsPerKm,
    elevationGainM, walkingStepCount, averageHeartRateBpm, maximumHeartRateBpm, heartRateSampleCount, energyKilocalories,
    PlainstrideJson.encodeToString(source), gearJson, goalJson, indoorJson, cadenceJson, heartRateZonesJson, activityEventId,
    followedRouteId, followedRouteCompleted, PlainstrideJson.encodeToString(recognitionBadgeIds), parseEpoch(localUpdatedAt),
    serverUpdatedAt?.let(::parseEpoch), deletedAt?.let(::parseEpoch), companionType?.name,
    elevationMetadata?.let { PlainstrideJson.encodeToString(it) },
    sessionEffortRating,
    performedWorkoutReference?.let { PlainstrideJson.encodeToString(it) },
    plannedWorkoutCompletionQuality,
)

private fun ActivityTrackPoint.toEntity(activity: SavedActivity, index: Int) = ActivityTrackPointEntity(activity.accountId, activity.id, index, parseEpoch(timestamp), latitude, longitude, altitude, verticalAccuracy, startsNewSegment)
private fun ActivitySplit.toEntity(activity: SavedActivity) = ActivitySplitEntity(activity.accountId, activity.id, index, distanceM, durationSecs, paceSecsPerKm, elevationGainM, averageHeartRateBpm)
private fun ActivityPhoto.toEntity(activity: SavedActivity, index: Int) = ActivityPhotoEntity(activity.accountId, activity.id, id, parseEpoch(takenAt), paceAtShot, heartRateAtShot, distanceAtShotM, latitude, longitude, captureContext, localRelativePath, remotePhotoId, remoteUpdatedAt?.let(::parseEpoch), byteSize, sha256, index)

private fun ActivityPhotoEntity.toDomain() = ActivityPhoto(
    photoId, instant(takenAtEpochMs), paceAtShot, heartRateAtShot, distanceAtShotM, latitude, longitude, captureContext,
    localRelativePath, remotePhotoId, remoteUpdatedAtEpochMs?.let(::instant), byteSize, sha256,
)

private fun ActivityWithDetails.toDomain(): SavedActivity = with(activity) {
    SavedActivity(
        activityId, accountId, serverActivityId, ActivityType.valueOf(type), title, guideNudge,
        reflectionJson?.let(PlainstrideJson::decodeFromString), instant(createdAtEpochMs), instant(startedAtEpochMs), instant(endedAtEpochMs),
        durationSecs, distanceM, averagePaceSecsPerKm, elevationGainM, walkingStepCount, averageHeartRateBpm,
        maximumHeartRateBpm, heartRateSampleCount, energyKilocalories, PlainstrideJson.decodeFromString(sourceJson), gearJson,
        goalJson, indoorJson, cadenceJson, heartRateZonesJson, activityEventId, followedRouteId, followedRouteCompleted,
        PlainstrideJson.decodeFromString(recognitionBadgeIdsJson), track.sortedBy { it.pointIndex }.map { ActivityTrackPoint(instant(it.timestampEpochMs), it.latitude, it.longitude, it.altitude, it.verticalAccuracy, it.startsNewSegment) },
        splits.sortedBy { it.splitIndex }.map { ActivitySplit(it.splitIndex, it.distanceM, it.durationSecs, it.paceSecsPerKm, it.elevationGainM, it.averageHeartRateBpm) },
        photos.sortedBy { it.sortIndex }.map { it.toDomain() },
        instant(localUpdatedAtEpochMs), serverUpdatedAtEpochMs?.let(::instant), deletedAtEpochMs?.let(::instant),
        companionType?.let { value -> runCatching { ActivityCompanionType.valueOf(value) }.getOrNull() },
        elevationMetadata = elevationMetadataJson?.let { PlainstrideJson.decodeFromString<ActivityElevationMetadata>(it) },
        sessionEffortRating = sessionEffortRating,
        performedWorkoutReference = performedWorkoutReferenceJson?.let { PlainstrideJson.decodeFromString<com.plainstride.outbound.core.model.PerformedWorkoutReference>(it) },
        plannedWorkoutCompletionQuality = plannedWorkoutCompletionQuality,
    )
}

private fun JsonObject.toDomain(accountId: String, remote: RemoteActivityDto): SavedActivity? = runCatching {
    fun stringValue(key: String) = string(key)
    fun intValue(key: String) = int(key)
    fun boolValue(key: String) = bool(key)
    fun objectValue(key: String) = obj(key)
    fun rawValue(key: String) = raw(key)
    val routePoints = remote.route?.get("points")?.jsonArray?.mapNotNull(::trackPoint).orEmpty()
    val health = objectValue("healthMetrics")
    SavedActivity(
        id = remote.clientActivityId ?: remote.id, accountId = accountId, serverActivityId = remote.id,
        type = ActivityType.valueOf(remote.activityType),
        title = remote.title, guideNudge = stringValue("guideNudge") ?: "",
        reflection = remote.reflection?.let { ActivityReflection(it.title, it.body, it.highlight, it.progressNote) },
        createdAt = remote.createdAt, startedAt = remote.startedAt,
        endedAt = remote.endedAt,
        durationSecs = remote.durationSecs, distanceM = remote.distanceM,
        averagePaceSecsPerKm = remote.avgPace,
        elevationGainM = remote.elevationGainM, walkingStepCount = intValue("walkingStepCount"),
        averageHeartRateBpm = health?.int("averageHeartRateBPM"),
        maximumHeartRateBpm = health?.int("maxHeartRateBPM"),
        heartRateSampleCount = health?.int("heartRateSampleCount"),
        energyKilocalories = intValue("energyKilocalories"),
        sessionEffortRating = intValue("sessionEffortRating")?.takeIf { it in 1..10 },
        performedWorkoutReference = objectValue("performedWorkoutReference")?.let { PlainstrideJson.decodeFromJsonElement(com.plainstride.outbound.core.model.PerformedWorkoutReference.serializer(), it) },
        plannedWorkoutCompletionQuality = stringValue("plannedWorkoutCompletionQuality"),
        source = objectValue("source")?.let { ActivitySource(it.string("kind") ?: "outbound", it.string("displayName") ?: "Plainstride", it.string("deviceName"), it.string("externalID"), it.string("importedAt")) } ?: ActivitySource(),
        gearJson = rawValue("gear"), goalJson = rawValue("goal"), indoorJson = rawValue("indoor"), cadenceJson = rawValue("cadence"), heartRateZonesJson = rawValue("heartRateZones"),
        activityEventId = stringValue("activityEventID"), followedRouteId = stringValue("followedRouteId"),
        followedRouteCompleted = boolValue("followedRouteCompleted") ?: false,
        recognitionBadgeIds = array("recognitionBadgeIDs")?.mapNotNull { it.jsonPrimitive.contentOrNull }.orEmpty(),
        elevationMetadata = remote.route?.get("elevationMetadata")?.takeUnless { it is JsonNull }
            ?.let { PlainstrideJson.decodeFromJsonElement(ActivityElevationMetadata.serializer(), it) },
        track = routePoints,
        photos = remote.photos.map { ActivityPhoto(it.clientPhotoId ?: it.id, it.takenAt, it.paceAtShot, it.hrAtShot, it.distAtShot, it.latitude, it.longitude, it.captureContext, null, it.id, it.updatedAt, it.byteSize, it.sha256) },
        companionType = remote.companionType?.let { value -> runCatching { ActivityCompanionType.valueOf(value.lowercase()) }.getOrNull() },
        localUpdatedAt = remote.clientUpdatedAt ?: remote.updatedAt, serverUpdatedAt = remote.updatedAt,
    )
}.getOrElse { error ->
    Log.w("ActivitySync", "Activity restore decoding failed type=${error.javaClass.simpleName}")
    null
}

private fun trackPoint(element: JsonElement): ActivityTrackPoint? = runCatching { element.jsonObject }.getOrNull()?.let { p ->
    val timestamp = p.string("timestamp") ?: return null
    val latitude = p.double("latitude") ?: return null
    val longitude = p.double("longitude") ?: return null
    ActivityTrackPoint(timestamp, latitude, longitude, p.double("altitude"), p.double("verticalAccuracy"), p.bool("startsNewSegment") ?: false)
}

private fun JsonObject.string(key: String) = this[key]?.takeUnless { it is JsonNull }?.jsonPrimitive?.contentOrNull
private fun JsonObject.double(key: String) = this[key]?.jsonPrimitive?.doubleOrNull
private fun JsonObject.int(key: String) = this[key]?.jsonPrimitive?.intOrNull
private fun JsonObject.bool(key: String) = this[key]?.jsonPrimitive?.booleanOrNull
private fun JsonObject.obj(key: String) = this[key]?.takeUnless { it is JsonNull }?.let { runCatching { it.jsonObject }.getOrNull() }
private fun JsonObject.array(key: String) = this[key]?.takeUnless { it is JsonNull }?.let { runCatching { it.jsonArray }.getOrNull() }
private fun JsonObject.raw(key: String) = this[key]?.takeUnless { it is JsonNull }?.toString()
private fun parseEpoch(value: String): Long = Instant.parse(value).toEpochMilli()
private fun instant(value: Long): String = Instant.ofEpochMilli(value).toString()
