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
            val fresh = try { request(owner) { apiCall { api.find(it, request) } } } catch (error: RouteRequestException) {
                if (error.status != 404) throw error
                unifiedCoverage = false
                // The legacy endpoints only cover community routes.
                if (request.raceOnly) FindRoutesResponse() else {
                    val legacy = request(owner) { auth -> apiCall { when {
                        request.savedOnly -> api.mine(auth)
                        !request.q.isNullOrBlank() -> api.search(auth, request.q)
                        request.near != null -> api.nearby(auth, request.near.latitude, request.near.longitude, kotlin.math.ceil(request.near.radiusKm).toInt())
                        else -> api.search(auth, "")
                    } } }
                    val community = legacy.routes.map { it.findSummary().copy(isSaved = request.savedOnly || it.isBookmarked) }
                    val pinnedRaces = if (request.savedOnly) {
                        readSavedSnapshot(owner, request).filter { it.source == "race_course" }
                    } else emptyList()
                    FindRoutesResponse(community + pinnedRaces)
                }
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
        current(owner)
        return matchingRoutes(mergeFindRoutes(emptyList(), summaries + legacy, filter.q.orEmpty(), filter.savedOnly, filter.raceOnly), filter)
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
                    writeSaved(owner, summary.identity, PlainstrideJson.encodeToString(summary.copy(points = null)))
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
