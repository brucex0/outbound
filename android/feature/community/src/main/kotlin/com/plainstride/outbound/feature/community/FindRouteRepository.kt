package com.plainstride.outbound.feature.community

import android.util.Log
import com.plainstride.outbound.core.database.*
import com.plainstride.outbound.core.network.*
import com.plainstride.outbound.feature.community.planning.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.encodeToString
import javax.inject.Inject
import javax.inject.Singleton

/** Account-scoped summary coverage is separate from canonical route/detail snapshots. */
@Singleton class FindRouteRepository @Inject constructor(private val api: CommunityRoutesApi, private val tokens: AccessTokenProvider,
    private val cache: AccountCacheDao, private val routes: CommunityRouteRepository) {
    private val reads = Mutex()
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
    suspend fun find(accountId: String, request: FindRoutesRequest): FindRoutesResponse = reads.withLock {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        if(pageOwner!=owner){pages.clear();pageOwner=owner}
        val cached=pages[request]
        val local = routes.observeImports(accountId).first().map { it.findSummary() } + cache.entries(accountId,"routes").filter { it.cacheKey == RouteScope.MINE.name && it.expiresAtEpochMs?.let { expiry->expiry>System.currentTimeMillis() } == true }.flatMap {
            PlainstrideJson.decodeFromString<RoutesResponse>(it.payloadJson).routes.map { route -> route.findSummary().copy(isSaved = true) }
        } + cache.entries(accountId,"routes.race.saved.v1").map { PlainstrideJson.decodeFromString<FindRouteSummary>(it.payloadJson) }
        val old = cached?.response
        val response = if (cached?.expiresAt?.let { it > System.currentTimeMillis() } == true) old!! else try {
            val fresh = try { request(owner) { apiCall { api.find(it, request) } } } catch (error: RouteRequestException) {
                if (error.status != 404) throw error
                // Current backend interoperability while /find is rolling out; no race coercion.
                if (request.raceOnly) FindRoutesResponse() else {
                    val legacy = request(owner) { auth -> apiCall { when {
                        request.savedOnly -> api.mine(auth)
                        !request.q.isNullOrBlank() -> api.search(auth, request.q)
                        request.near != null -> api.nearby(auth, request.near.latitude, request.near.longitude, kotlin.math.ceil(request.near.radiusKm).toInt())
                        else -> api.search(auth, "")
                    } } }
                    FindRoutesResponse(legacy.routes.map { it.findSummary().copy(isSaved = request.savedOnly || it.isBookmarked) })
                }
            }
            current(owner)
            val now = System.currentTimeMillis()
            pages[request]=Page(fresh,now+300_000)
            while(pages.size>24)pages.remove(pages.keys.first())
            current(owner)
            fresh
        } catch (error: CancellationException) { throw error } catch (error: Exception) {
            Log.w("PlainstrideRoutes","find_routes failed type=${error.javaClass.simpleName} status=${(error as? RouteRequestException)?.status}")
            old?.copy(refreshFailed=true) ?: if (local.isNotEmpty()) FindRoutesResponse(refreshFailed=true) else throw error
        }
        current(owner)
        response.copy(routes = mergeFindRoutes(response.routes,local,request.q.orEmpty(),request.savedOnly,request.raceOnly).filter {
            // Public trail geometry still belongs to the original Nearby adapter.
            it.source != "public_trail" && (request.activityType == null || plannerActivity(it.activityType) == plannerActivity(request.activityType))
        })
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
                detail.asPlannerCandidate()?.copy(isSaved = summary.isSaved)
            }
            else -> null // Public trails retain their established Nearby detail adapter.
        }
        current(owner)
        return ResolvedFindRoute(resolved,candidate)
    }
    suspend fun bookmark(accountId: String, summary: FindRouteSummary, saved: Boolean) {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        when (summary.source) {
            "race_course" -> {
                val revision = summary.race?.revisionId ?: error("missing_revision")
                request(owner) { auth -> apiCall { if (saved) api.saveRace(auth,summary.id,RaceBookmarkRequest(revision)) else api.unsaveRace(auth,summary.id) } }
                if (saved) cache.upsert(AccountCacheEntity(accountId,"routes.race.saved.v1",summary.id,"und",PlainstrideJson.encodeToString(summary.copy(isSaved=true)),null,System.currentTimeMillis(),null))
                else cache.delete(accountId,"routes.race.saved.v1",summary.id,"und")
            }
            "community" -> request(owner) { auth -> apiCall { if(saved)api.bookmark(auth,summary.id) else api.unbookmark(auth,summary.id) } }
            else -> error("unsupported_bookmark")
        }
        current(owner)
        reads.withLock { pages.clear() }
        routes.invalidateSaved(owner)
    }
}
