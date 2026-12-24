package com.plainstride.outbound.feature.community

import android.util.Log
import com.plainstride.outbound.core.database.*
import com.plainstride.outbound.core.network.*
import com.plainstride.outbound.feature.community.planning.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import javax.inject.Inject
import javax.inject.Singleton

/** Account-scoped summary coverage is separate from canonical route/detail snapshots. */
@Singleton class FindRouteRepository @Inject constructor(private val api: CommunityRoutesApi, private val tokens: AccessTokenProvider,
    private val cache: AccountCacheDao, private val routes: CommunityRouteRepository) {
    private val reads = Mutex()
    private val savedNamespace = "routes.find.saved.v1"
    private data class Page(val response: FindRoutesResponse, val expiresAt: Long)
    private val pages=linkedMapOf<FindRoutesRequest,Page>()
    private var pageOwner: AccountRequestContext? = null
    private fun current(owner: AccountRequestContext) { if (!tokens.isCurrent(owner)) throw CancellationException("account_changed") }
    private suspend fun <T : Any> request(owner: AccountRequestContext, call: suspend (String) -> ApiResult<T>): T {
        current(owner)
        val token = tokens.validAccessToken(owner) ?: error("signed_out")
        val result = call("Bearer $token"); current(owner)
        return when (result) { is ApiResult.Success -> result.value; is ApiResult.Failure -> throw RouteRequestException(result.error.code.name, result.error.httpStatus) }
    }
    fun observePrivate(accountId: String) = routes.observeImports(accountId).map { rows -> rows.map { it.findSummary() } }

    suspend fun saveImport(accountId: String, route: CommunityRoute) {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        routes.saveImport(owner, route)
        current(owner)
    }

    suspend fun removePrivate(accountId: String, id: String) {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        routes.deleteImport(owner, id)
        current(owner)
    }

    suspend fun renamePrivate(accountId: String, id: String, name: String) {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        routes.renameImport(owner, id, name)
        current(owner)
    }

    suspend fun find(accountId: String, request: FindRoutesRequest): FindRoutesResponse = reads.withLock {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        if(pageOwner!=owner){pages.clear();pageOwner=owner}
        val cached=pages[request]
        val old = cached?.response
        val response = if (cached?.expiresAt?.let { it > System.currentTimeMillis() } == true) old!! else try {
            var unifiedCoverage = true
            val fresh = try {
                val remote = request(owner) { apiCall { api.find(it, request) } }
                val near = request.near
                if (near == null) remote else remote.copy(routes = remote.routes.map { it.withNearRank(near) })
            } catch (error: RouteRequestException) {
                if (error.status != 404) throw error
                unifiedCoverage = false
                findLegacy(owner, request)
            }
            current(owner)
            try {
                updateSavedSnapshot(owner, request, fresh, unifiedCoverage)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                Log.w("PlainstrideRoutes", "find_saved_cache_write failed type=${error.javaClass.simpleName}")
            }
            val now = System.currentTimeMillis()
            pages[request]=Page(fresh,now+300_000)
            while(pages.size>24)pages.remove(pages.keys.first())
            current(owner)
            fresh
        } catch (error: CancellationException) { throw error } catch (error: Exception) {
            Log.w("PlainstrideRoutes","find_routes failed type=${error.javaClass.simpleName} status=${(error as? RouteRequestException)?.status}")
            old?.copy(refreshFailed=true) ?: FindRoutesResponse(refreshFailed=true)
        }
        val local = if (response.refreshFailed && request.cursor == null) readSavedSnapshot(owner, request) else emptyList()
        current(owner)
        response.copy(routes = matchingRoutes(mergeFindRoutes(response.routes, local, request.q.orEmpty(), request.savedOnly, request.raceOnly), request))
    }

    private suspend fun findLegacy(owner: AccountRequestContext, filter: FindRoutesRequest): FindRoutesResponse {
        if (filter.raceOnly) return FindRoutesResponse()
        val near = filter.near
        val legacy = request(owner) { auth -> apiCall {
            when {
                near != null -> api.nearby(auth, near.latitude, near.longitude, kotlin.math.ceil(near.radiusKm).toInt())
                filter.savedOnly -> api.mine(auth)
                else -> api.search(auth, filter.q.orEmpty())
            }
        } }
        val query = filter.q.orEmpty()
        val rows = legacy.routes.mapNotNull { route ->
            if (near != null && query.isNotEmpty() && !route.name.contains(query, ignoreCase = true) &&
                route.description?.contains(query, ignoreCase = true) != true) return@mapNotNull null
            val summary = route.findSummary()
            if (near == null) summary.copy(isSaved = filter.savedOnly || route.isBookmarked)
            else {
                val owned = route.isOwner || route.owner.id == owner.accountId
                summary.copy(isSaved = owned || route.isBookmarked, isOwner = owned,
                    distanceFromSearchM = route.distanceFromSearchM).withinNear(near, providerScoped = true)
            }
        }
        val saved = if (filter.savedOnly) readSavedSnapshot(owner, filter).filter {
            if (near == null) it.source == "race_course" else true
        } else emptyList()
        return FindRoutesResponse(rows + saved)
    }

    suspend fun cachedSaved(accountId: String, filter: FindRoutesRequest): List<FindRouteSummary> = reads.withLock {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        readSavedSnapshot(owner, filter)
    }

    private suspend fun readSavedSnapshot(owner: AccountRequestContext, filter: FindRoutesRequest): List<FindRouteSummary> {
        val accountId = owner.accountId
        val entries = cache.entries(accountId, savedNamespace)
        val completeSports = entries.filter { it.cacheKey.startsWith("coverage:") }.map { it.cacheKey.removePrefix("coverage:") }.toSet()
        val summaries = entries.filterNot { it.cacheKey.startsWith("coverage:") }.mapNotNull {
            decodeCache<FindRouteSummary>(it.payloadJson)
        }
        val legacy = cache.entries(accountId, "routes").filter { it.cacheKey == RouteScope.MINE.name }.flatMap { row ->
            decodeCache<RoutesResponse>(row.payloadJson)?.routes.orEmpty().map { it.findSummary().copy(isSaved = true) }
        }.filterNot { "*" in completeSports || plannerActivity(it.activityType)?.name?.lowercase() in completeSports }
        val rows = matchingRoutes(mergeFindRoutes(emptyList(), summaries + legacy, filter.q.orEmpty(), filter.savedOnly, filter.raceOnly), filter)
        val near = filter.near
        val scoped = if (near == null) rows else rows.mapNotNull { row ->
            val withStart = if (row.start == null && row.points.isNullOrEmpty() && row.source == "community") {
                row.copy(start = routes.cachedDetail(accountId, row.id)?.findStart())
            } else row
            withStart.withinNear(near)
        }
        current(owner)
        return scoped
    }

    private suspend fun updateSavedSnapshot(
        owner: AccountRequestContext,
        filter: FindRoutesRequest,
        response: FindRoutesResponse,
        unifiedCoverage: Boolean,
    ) {
        val accountId = owner.accountId
        val rows = matchingRoutes(response.routes, filter)
        val covered = filter.savedOnly && filter.q.isNullOrBlank() && filter.near == null &&
            filter.cursor == null && response.nextCursor == null && !filter.raceOnly
        val identities = rows.map { it.identity }.toSet()
        if (covered) {
            cache.entries(accountId, savedNamespace).filterNot { it.cacheKey.startsWith("coverage:") }.forEach { row ->
                val saved = decodeCache<FindRouteSummary>(row.payloadJson)
                if (row.cacheKey !in identities && saved != null &&
                    (unifiedCoverage || saved.source != "race_course") && matchingRoutes(listOf(saved), filter).isNotEmpty()
                ) {
                    current(owner)
                    cache.delete(accountId, savedNamespace, row.cacheKey, "und")
                }
            }
            writeSaved(owner, "coverage:${filter.activityType ?: "*"}", "{}")
        }
        val unbookmarkedCommunity = mutableSetOf<String>()
        rows.filter { it.source == "community" || it.source == "race_course" }.forEach { summary ->
            if (summary.isSaved) {
                // All and Race courses describe the current edition, even when an older edition is pinned.
                if (summary.source != "race_course" || (unifiedCoverage && filter.savedOnly)) {
                    val start = summary.findStart()?.let { RoutePlanningRequestCoordinate(it.latitude, it.longitude) }
                        ?: if (!unifiedCoverage && filter.near != null) {
                            // Legacy Nearby returns a distance for this query, without the route's start.
                            cache.get(accountId, savedNamespace, summary.identity, "und")
                                ?.let { decodeCache<FindRouteSummary>(it.payloadJson)?.start }
                        } else null
                    val snapshot = summary.copy(start = start, points = null, distanceFromSearchM = null)
                    writeSaved(owner, summary.identity, PlainstrideJson.encodeToString(snapshot))
                }
            } else {
                current(owner)
                cache.delete(accountId, savedNamespace, summary.identity, "und")
                if (summary.source == "community") unbookmarkedCommunity.add(summary.id)
            }
        }
        if (unbookmarkedCommunity.isNotEmpty()) routes.invalidateSaved(owner, unbookmarkedCommunity)
    }

    private suspend fun writeSaved(owner: AccountRequestContext, key: String, payload: String) = withContext(NonCancellable) {
        current(owner)
        val etag = "find-saved:${owner.generation}"
        cache.upsert(AccountCacheEntity(owner.accountId, savedNamespace, key, "und", payload, etag, System.currentTimeMillis(), null))
        if (!tokens.isCurrent(owner)) {
            cache.deleteOwned(owner.accountId, savedNamespace, key, "und", etag)
            throw CancellationException("account_changed")
        }
    }

    private inline fun <reified T> decodeCache(payload: String): T? = try {
        PlainstrideJson.decodeFromString<T>(payload)
    } catch (error: kotlinx.serialization.SerializationException) {
        Log.w("PlainstrideRoutes", "find_saved_cache_decode failed type=${error.javaClass.simpleName}")
        null
    }

    private fun matchingRoutes(rows: List<FindRouteSummary>, request: FindRoutesRequest) = rows.filter {
        // Public trail geometry still belongs to the original Nearby adapter.
        it.source != "public_trail" && (!request.raceOnly || it.source == "race_course") &&
            (request.activityType == null || plannerActivity(it.activityType) == plannerActivity(request.activityType))
    }

    suspend fun resolve(accountId: String, summary: FindRouteSummary): ResolvedFindRoute {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        var resolved = summary
        val candidate = when (summary.source) {
            "race_course" -> {
                val revision = summary.race?.revisionId ?: return ResolvedFindRoute(summary,null)
                val detail = summary.takeIf { it.previewCoordinates().isNotEmpty() }
                    ?: request(owner) { apiCall { api.raceCourse(it,summary.id,revision) } }
                if (detail.id != summary.id || detail.source != "race_course" || detail.race?.revisionId != revision) return ResolvedFindRoute(summary,null)
                resolved=detail.copy(isSaved=summary.isSaved)
                resolved.raceCandidate()
            }
            "imported", "generated" -> routes.cachedDetail(accountId,summary.id)?.asPlannerCandidate()?.copy(isSaved=true)
            "community" -> {
                val detail = routes.cachedDetail(accountId,summary.id)?.takeIf { it.geometry != null || it.plannerSnapshot != null }
                    ?: routes.detail(owner,summary.id).getOrThrow().also { routes.cacheDetail(accountId,it) }
                resolved = detail.findSummary().copy(isSaved = summary.isSaved)
                detail.asPlannerCandidate()?.copy(isSaved = summary.isSaved)
            }
            else -> null // Public trails retain their established Nearby detail adapter.
        }
        current(owner)
        return ResolvedFindRoute(resolved,candidate)
    }
    suspend fun removePublication(accountId: String, summary: FindRouteSummary) = reads.withLock {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        require(summary.source == "community" && summary.isOwner)
        request(owner) { auth -> apiCall { api.remove(auth, summary.id) } }
        removeSaved(owner, summary)
        routes.deleteCachedDetail(accountId, summary.id)
    }

    suspend fun removeBookmark(accountId: String, summary: FindRouteSummary) = reads.withLock {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        request(owner) { auth -> apiCall {
            when (summary.source) {
                "race_course" -> api.unsaveRace(auth, summary.id)
                "community" -> api.unbookmark(auth, summary.id)
                else -> error("unsupported_bookmark")
            }
        } }
        removeSaved(owner, summary)
    }

    private suspend fun removeSaved(owner: AccountRequestContext, summary: FindRouteSummary) {
        current(owner)
        pages.clear()
        cache.delete(owner.accountId, savedNamespace, summary.identity, "und")
        if (summary.source == "community") routes.invalidateSaved(owner, setOf(summary.id))
        current(owner)
    }
}
