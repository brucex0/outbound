package com.plainstride.outbound.feature.community.planning

import android.annotation.SuppressLint
import android.content.Context
import android.location.Geocoder
import android.util.Log
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import com.plainstride.outbound.core.analytics.*
import com.plainstride.outbound.core.database.*
import com.plainstride.outbound.core.network.*
import com.plainstride.outbound.feature.community.*
import com.plainstride.outbound.feature.community.R
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.tasks.await
import kotlinx.serialization.encodeToString
import java.util.Locale

/** Provider DTOs, Android location, geocoding and durable snapshots stop at this adapter. */
class AndroidPlannerServices @Inject constructor(
    private val api: CommunityRoutesApi, private val tokens: AccessTokenProvider,
    private val cache: AccountCacheDao, private val routeRepository: CommunityRouteRepository, private val analytics: ProductAnalytics,
    @ApplicationContext private val context: Context,
) : PlannerServices {
    override suspend fun cachedSuggestions(accountId: String, request: PlannerRequest): List<PlannerCandidate> {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        val now = System.currentTimeMillis()
        var expired = false
        val candidates = cache.entries(accountId, SUGGESTIONS).mapNotNull { entry ->
            val value = try { PlainstrideJson.decodeFromString<PlannerSuggestion>(entry.payloadJson) }
            catch (error: Exception) { Log.w("PlainstridePlanner", "suggestion_cache operation=read category=invalid_payload"); null }
            if (value == null || value.policy != "hybrid-repetition-utility-v5" || now - value.createdAt !in 0 until SEVEN_DAYS) {
                expired = true
                if (tokens.isCurrent(owner)) cache.delete(accountId, SUGGESTIONS, entry.cacheKey, "und")
                null
            } else value.takeIf {
                it.candidate.activity == request.activity && it.lessClimbing == request.lessClimbing && it.shape == request.shape &&
                    it.enrichmentEnabled == request.enrichmentEnabled &&
                    it.waypoints == request.waypoints &&
                    matchesPlannerIntent(it.candidate, request)
            }?.candidate
        }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        event(if (candidates.isNotEmpty()) "cache_hit" else if (expired) "cache_expired" else "cache_miss", request.activity)
        return rankPlannerCandidates(candidates, request)
    }
    override suspend fun restoredSuggestions(
        accountId: String, selected: PlannerCandidate, targetDistanceM: Double,
        hybridEnabled: Boolean, enrichmentEnabled: Boolean,
    ): RestoredPlannerSuggestions? = withContext(Dispatchers.Default) {
        if (selected.source != PlannerSource.GENERATED) return@withContext null
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        // Adoption prefixes generated IDs; the suggestion retains the provider's original ID.
        val entry = cache.entries(accountId, SUGGESTIONS).firstOrNull {
            it.cacheKey.removePrefix("generated:") == selected.id.removePrefix("generated:")
        } ?: return@withContext null
        val value = try { PlainstrideJson.decodeFromString<PlannerSuggestion>(entry.payloadJson) }
        catch (error: Exception) { Log.w("PlainstridePlanner", "suggestion_cache operation=restore category=invalid_payload"); return@withContext null }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        if (value.policy != "hybrid-repetition-utility-v5" || System.currentTimeMillis() - value.createdAt !in 0 until SEVEN_DAYS ||
            value.candidate.source != PlannerSource.GENERATED || value.candidate.activity != selected.activity ||
            value.candidate.id.removePrefix("generated:") != selected.id.removePrefix("generated:") ||
            value.candidate.points != selected.points || !value.candidate.requestedStart.valid ||
            value.enrichmentEnabled != enrichmentEnabled || value.shape !in setOf("loop", "outback_allowed") ||
            (!hybridEnabled && value.shape != "loop")) return@withContext null
        val request = PlannerRequest(value.candidate.requestedStart, value.waypoints, targetDistanceM,
            selected.activity, value.lessClimbing, 0, value.shape, enrichmentEnabled = enrichmentEnabled)
        if (!matchesPlannerIntent(value.candidate, request)) return@withContext null
        val candidates = cachedSuggestions(accountId, request)
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        RestoredPlannerSuggestions(request, candidates)
    }
    override suspend fun saveSuggestions(accountId: String, request: PlannerRequest, candidates: List<PlannerCandidate>) {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        val now = System.currentTimeMillis()
        candidates.filter { it.source == PlannerSource.GENERATED && matchesPlannerIntent(it, request) }.forEach { candidate ->
            if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
            val createdAt = now
            ownedUpsert(owner, AccountCacheEntity(accountId, SUGGESTIONS, candidate.id, "und", PlainstrideJson.encodeToString(PlannerSuggestion(candidate, request.waypoints, request.lessClimbing, request.shape, request.enrichmentEnabled, createdAt)), null, createdAt, createdAt + SEVEN_DAYS))
        }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        cache.entries(accountId, SUGGESTIONS).sortedByDescending { it.updatedAtEpochMs }.forEachIndexed { index, entry ->
            if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
            if (index >= 30 || entry.expiresAtEpochMs?.let { it <= now } == true) cache.delete(accountId, SUGGESTIONS, entry.cacheKey, "und")
        }
    }
    override suspend fun nearbyPlaces(start: PlannerCoordinate): List<PlannerPlace> = withContext(Dispatchers.IO) {
        // Android's platform Geocoder has no POI category API. Bias a localized park/path
        // search to the selected start and keep map access-point confirmation explicit.
        if (!Geocoder.isPresent()) return@withContext emptyList()
        try {
            @Suppress("DEPRECATION")
            Geocoder(context, Locale.getDefault()).getFromLocationName(context.getString(R.string.planner_nearby_query), 5,
                (start.latitude - .03).coerceAtLeast(-90.0), (start.longitude - .05).coerceAtLeast(-180.0),
                (start.latitude + .03).coerceAtMost(90.0), (start.longitude + .05).coerceAtMost(180.0)).orEmpty()
                .map { PlannerPlace(PlannerCoordinate(it.latitude, it.longitude), it.featureName ?: it.getAddressLine(0)) }
                .filter { it.coordinate.valid && distanceBetween(start, it.coordinate) < 5000 }
        } catch (error: CancellationException) { throw error }
        catch (error: Exception) { Log.w("PlainstridePlanner", "nearby_places failed type=${error.javaClass.simpleName}"); throw error }
    }
    /** A departing account cannot repopulate caches after its logout cleanup. A conditional
     * delete cannot erase a newer sign-in's replacement of the same canonical route. */
    private suspend fun ownedUpsert(owner: AccountRequestContext, row: AccountCacheEntity) = withContext(NonCancellable) {
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        val etag = "planner:${owner.generation}"
        cache.upsert(row.copy(etag = etag))
        if (!tokens.isCurrent(owner)) {
            cache.deleteOwned(row.accountId, row.namespace, row.cacheKey, row.localeTag, etag)
            throw CancellationException("account_changed")
        }
    }
    private companion object {
        const val SUGGESTIONS = "route_planner.suggestions.v2"
        const val SEVEN_DAYS = 7L * 24 * 60 * 60 * 1000
    }
    override suspend fun hybridEnabled(accountId:String):Boolean {
        val owner=tokens.captureAccount(accountId) ?: return false
        val token=tokens.validAccessToken(owner) ?: return false
        return when(val response=apiCall{api.capabilities("Bearer $token")}) {
            is ApiResult.Success -> tokens.isCurrent(owner) && response.value.hybridEnabled
            is ApiResult.Failure -> { Log.i("PlainstridePlanner","hybrid_capabilities unavailable status=${response.error.httpStatus}");false }
        }
    }
    override suspend fun enrichmentEnabled(accountId:String):Boolean {
        val owner=tokens.captureAccount(accountId) ?: return false
        val token=tokens.validAccessToken(owner) ?: return false
        return when(val response=apiCall{api.capabilities("Bearer $token")}) {
            is ApiResult.Success -> tokens.isCurrent(owner) && response.value.enrichmentEnabled
            is ApiResult.Failure -> { Log.i("PlainstridePlanner","enrichment_capabilities unavailable status=${response.error.httpStatus}");false }
        }
    }
    override suspend fun nearbyTrails(accountId:String,start:PlannerCoordinate,activity:PlannerActivity):List<PlannerTrail>{
        val owner=tokens.captureAccount(accountId) ?: error("account_changed")
        val token=tokens.validAccessToken(owner) ?: error("signed_out")
        val response=apiCall{api.nearbyTrails("Bearer $token",NearbyTrailRequest(start.dto(),activity.name.lowercase()))}
        if(!tokens.isCurrent(owner))throw CancellationException("account_changed")
        return when(response){
            is ApiResult.Success -> response.value.trails.map{t->PlannerTrail(PlannerCandidate(t.id,PlannerSource.GENERATED,t.name,activity,t.points.map{PlannerCoordinate(it.latitude,it.longitude,it.altitude)},t.distanceM,t.elevationGainM,t.attribution,start,t.start.let{PlannerCoordinate(it.latitude,it.longitude)},t.shape,t.quality,t.provenance),t.accessOffsetM,t.section==true)}
            is ApiResult.Failure -> {Log.w("PlainstridePlanner","nearby_trails failed status=${response.error.httpStatus}");error("trails_unavailable")}
        }
    }
    override suspend fun savedRoutes(accountId: String, activity: PlannerActivity): List<PlannerCandidate> = withContext(Dispatchers.IO) {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        val routes = routeRepository.savedRoutes(owner, Locale.getDefault().toLanguageTag())
        val candidates = routes.filter { plannerActivity(it.activityType) == activity }.mapNotNull { summary ->
            val cached = routeRepository.cachedDetail(accountId, summary.id)
            val detail = if (summary.geometry != null || summary.plannerSnapshot != null) summary
                else cached?.takeIf { it.geometry != null || it.plannerSnapshot != null }
                    ?: routeRepository.detail(owner, summary.id).getOrElse { error ->
                        if (error is CancellationException) throw error
                        Log.w("PlainstridePlanner", "saved_detail failed type=${error.javaClass.simpleName}")
                        null
                    }?.also { detail -> ownedUpsert(owner, AccountCacheEntity(accountId,"routes.detail",detail.id,"und",PlainstrideJson.encodeToString(detail),null,System.currentTimeMillis(),null)) }
            if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
            detail?.asPlannerCandidate()
        }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        candidates
    }
    override suspend fun mapFirstEnabled(accountId: String): Boolean {
        val owner = tokens.captureAccount(accountId) ?: return false
        val token = tokens.validAccessToken(owner) ?: return false
        return when (val response = apiCall { api.capabilities("Bearer $token") }) {
            is ApiResult.Success -> tokens.isCurrent(owner) && response.value.mapFirstRouteFinderEnabled
            is ApiResult.Failure -> { Log.i("PlainstridePlanner", "map_first_capabilities unavailable status=${response.error.httpStatus}"); false }
        }
    }
    override suspend fun nearbyRoutes(accountId: String, start: PlannerCoordinate, activity: PlannerActivity, distanceM: Double, radiusM: Double): List<PlannerCandidate> = withContext(Dispatchers.Default) {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        val local = cache.entries(accountId, "routes.detail").mapNotNull { decodePlannerSnapshot<CommunityRoute>(it.payloadJson)?.asPlannerCandidate() } +
            cache.get(accountId, "routes.imported.v2", "library", "und")?.let { decodePlannerSnapshot<RoutesResponse>(it.payloadJson)?.routes?.mapNotNull { route -> route.asPlannerCandidate() } }.orEmpty() +
            cache.entries(accountId, "route_planner.accepted.v2").mapNotNull { decodePlannerSnapshot<AcceptedPlannerRoute>(it.payloadJson)?.takeIf { route -> route.accountId == accountId }?.candidate }
        val routes = local.toMutableList()
        var unavailable = false
        val token = try { tokens.validAccessToken(owner) } catch (error: CancellationException) { throw error } catch (error: Exception) { Log.w("PlainstridePlanner", "nearby_auth failed type=${error.javaClass.simpleName}"); null }
        if (token != null) {
            val auth = "Bearer $token"
            val mine = when (val response = apiCall { api.mine(auth) }) {
                is ApiResult.Success -> response.value.routes
                is ApiResult.Failure -> { Log.w("PlainstridePlanner", "map_first_saved failed status=${response.error.httpStatus}"); unavailable = true; emptyList() }
            }
            val summaries = mine + when (val response = apiCall { api.nearby(auth, start.latitude, start.longitude, kotlin.math.ceil(radiusM / 1000).toInt()) }) {
                is ApiResult.Success -> response.value.routes
                is ApiResult.Failure -> { Log.w("PlainstridePlanner", "map_first_nearby failed status=${response.error.httpStatus}"); unavailable = true; emptyList() }
            }
            summaries.distinctBy { it.id }.filter { plannerActivity(it.activityType) == activity && it.distanceM in distanceM * .7..distanceM * 1.3 }.sortedBy { kotlin.math.abs(it.distanceM-distanceM) }.forEach { summary ->
                val detail = if (summary.geometry != null || summary.plannerSnapshot != null) summary else when (val response = apiCall { api.detail(auth, summary.id) }) {
                    is ApiResult.Success -> { ownedUpsert(owner, AccountCacheEntity(accountId,"routes.detail",summary.id,"und",PlainstrideJson.encodeToString(response.value),null,System.currentTimeMillis(),null)); response.value }
                    is ApiResult.Failure -> { Log.w("PlainstridePlanner", "map_first_detail failed status=${response.error.httpStatus}"); null }
                }
                detail?.asPlannerCandidate()?.let(routes::add)
            }
            // The public catalog keeps its own independent fail-closed server capability.
            if (publicRoutesEnabled(accountId)) {
                try { routes += publicRoutes(accountId, start, activity).trails.filter { it.section != true }.mapNotNull { it.publicTrail(activity)?.candidate } }
                catch (error: CancellationException) { throw error }
                catch (error: Exception) { Log.w("PlainstridePlanner", "map_first_public failed type=${error.javaClass.simpleName}"); unavailable = true }
            }
        }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        val ranked = rankNearbyPlannerRoutes(routes, start, activity, distanceM, radiusM)
        if (ranked.isEmpty() && (token == null || unavailable)) throw RouteRequestException("nearby_routes_unavailable", null)
        ranked
    }
    suspend fun publicRoutesEnabled(accountId: String): Boolean {
        val owner = tokens.captureAccount(accountId) ?: return false
        val token = tokens.validAccessToken(owner) ?: return false
        return when (val response = apiCall { api.capabilities("Bearer $token") }) {
            is ApiResult.Success -> tokens.isCurrent(owner) && response.value.publicRoutesEnabled
            is ApiResult.Failure -> { Log.i("PlainstridePlanner", "public_routes_capabilities unavailable status=${response.error.httpStatus}"); false }
        }
    }
    suspend fun publicRoutes(accountId: String, start: PlannerCoordinate, activity: PlannerActivity): PublicRoutesResponse {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        val token = tokens.validAccessToken(owner) ?: throw CancellationException("signed_out")
        val response = apiCall { api.publicRoutes("Bearer $token", NearbyTrailRequest(start.dto(), activity.name.lowercase())) }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        return when (response) {
            is ApiResult.Success -> response.value
            is ApiResult.Failure -> {
                Log.w("PlainstridePlanner", "public_routes failed status=${response.error.httpStatus} category=${response.error.code}")
                throw RouteRequestException("public_routes_unavailable", response.error.httpStatus)
            }
        }
    }
    override fun accountGuard(accountId: String): () -> Boolean { val owner=tokens.captureAccount(accountId);return { owner!=null && tokens.isCurrent(owner) } }
    override suspend fun search(query: String): List<PlannerPlace> = withContext(Dispatchers.IO) {
        if(!Geocoder.isPresent() || query.isBlank()) return@withContext emptyList()
        try {
            @Suppress("DEPRECATION")
            Geocoder(context, Locale.getDefault()).getFromLocationName(query.trim(),5).orEmpty().map {
                PlannerPlace(PlannerCoordinate(it.latitude,it.longitude),it.getAddressLine(0))
            }.filter{it.coordinate.valid}
        } catch(e: CancellationException){throw e} catch(e: Exception){Log.w("PlainstridePlanner","place_search failed type=${e.javaClass.simpleName}");throw e}
    }
    internal suspend fun searchForImport(query: String, near: PlannerCoordinate?): PlannerCoordinate? = withContext(Dispatchers.IO) {
        if (!Geocoder.isPresent()) return@withContext null
        @Suppress("DEPRECATION")
        val result = if (near == null) {
            Geocoder(context, Locale.getDefault()).getFromLocationName(query, 1)
        } else {
            // A nearby stop is a search bias. A long-distance route can still use the global match.
            val searcher = Geocoder(context, Locale.getDefault())
            searcher.getFromLocationName(query, 1,
                (near.latitude - .08).coerceAtLeast(-90.0), (near.longitude - .12).coerceAtLeast(-180.0),
                (near.latitude + .08).coerceAtMost(90.0), (near.longitude + .12).coerceAtMost(180.0),
            ).takeUnless { it.isNullOrEmpty() } ?: searcher.getFromLocationName(query, 1)
        }
        result?.firstOrNull()?.let { PlannerCoordinate(it.latitude, it.longitude).takeIf(PlannerCoordinate::valid) }
    }

    @SuppressLint("MissingPermission")
    override suspend fun currentLocation(): PlannerPlace? = try {
        val cancellation=CancellationTokenSource()
        val location=withTimeoutOrNull(12000) {
            LocationServices.getFusedLocationProviderClient(context).getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY,cancellation.token).await(cancellation)
        }
        val coordinate=location?.let { PlannerCoordinate(it.latitude,it.longitude) }
        val ageMs=location?.let { (android.os.SystemClock.elapsedRealtimeNanos()-it.elapsedRealtimeNanos)/1000000 }
        if(location==null)Log.w("PlainstridePlanner","current_location unavailable or timed_out")
        else if(coordinate?.valid!=true || ageMs==null || ageMs !in 0..60000 || !location.hasAccuracy() || !location.accuracy.isFinite() || location.accuracy !in 0f..100f) {
            Log.w("PlainstridePlanner","current_location rejected invalid_or_stale_or_imprecise")
        }
        if(location!=null && coordinate?.valid==true && ageMs!=null && ageMs in 0..60000 && location.hasAccuracy() && location.accuracy.isFinite() && location.accuracy in 0f..100f)PlannerPlace(coordinate) else null
    } catch(e: CancellationException){throw e} catch(e: Exception){Log.w("PlainstridePlanner","current_location failed type=${e.javaClass.simpleName}");null}
    private inline fun <reified T> decodePlannerSnapshot(payload: String): T? = try { PlainstrideJson.decodeFromString<T>(payload) }
    catch (error: Exception) { Log.w("PlainstridePlanner", "planner_personal_decode failed type=${error.javaClass.simpleName}"); null }

    private fun matchingSummary(route: CommunityRoute, request: PlannerRequest): Boolean =
        plannerActivity(route.activityType) == request.activity &&
            (route.routeShape.lowercase() in setOf("loop", "round_trip", "roundtrip") || request.shape == "outback_allowed" && route.routeShape.lowercase() in setOf("out_and_back", "outback")) &&
            route.distanceM.isFinite() && route.distanceM in request.targetDistanceM * .9..request.targetDistanceM * 1.1

    private fun matchingPersonalCandidate(candidate: PlannerCandidate, request: PlannerRequest): Boolean =
        candidate.activity == request.activity &&
            (candidate.shape == null || candidate.shape.lowercase() in setOf("loop", "round_trip", "roundtrip") || request.shape == "outback_allowed" && candidate.shape.lowercase() in setOf("out_and_back", "outback")) &&
            matchesPlannerIntent(candidate, request)

    /** Private canonical routes outlive expiring suggestions and remain available without token refresh. */
    private suspend fun localPersonalCandidates(accountId: String, request: PlannerRequest): List<PlannerCandidate> {
        val accepted = cache.entries(accountId, "route_planner.accepted.v2").mapNotNull { row ->
            decodePlannerSnapshot<AcceptedPlannerRoute>(row.payloadJson)?.takeIf { it.accountId == accountId && it.candidate.source == PlannerSource.GENERATED }?.let { route ->
                if (route.reverse) route.candidate.copy(points = route.candidate.points.reversed(), elevationGainM = route.candidate.elevationLossM, elevationLossM = route.candidate.elevationGainM)
                else route.candidate
            }
        }
        val imported = cache.get(accountId, "routes.imported.v2", "library", "und")?.let { decodePlannerSnapshot<RoutesResponse>(it.payloadJson)?.routes }.orEmpty()
        val details = cache.entries(accountId, "routes.detail").mapNotNull { decodePlannerSnapshot<CommunityRoute>(it.payloadJson) }
        val detailById = details.associateBy { it.id }
        val mine = cache.entries(accountId, "routes").filter { it.cacheKey == RouteScope.MINE.name }.maxByOrNull { it.updatedAtEpochMs }
            ?.let { decodePlannerSnapshot<RoutesResponse>(it.payloadJson)?.routes }.orEmpty()
        val library = (imported + mine + details.filter { it.isOwner || it.isBookmarked }).distinctBy { it.id }
            .filter { plannerActivity(it.activityType) == request.activity }
            .mapNotNull { route -> (detailById[route.id]?.takeIf { it.geometry != null || it.plannerSnapshot != null } ?: route).asPlannerCandidate() }
        return (accepted + library).distinctBy { it.id }.filter { matchingPersonalCandidate(it, request) }.map { it.copy(personalMatch = true, requestedStart = request.start) }
    }
    override suspend fun candidates(accountId: String, request: PlannerRequest, onExisting: (List<PlannerCandidate>) -> Unit): PlannerResults = try { withContext(Dispatchers.Default) {
        val owner=tokens.captureAccount(accountId) ?: error("account_changed")
        val personal = if (request.generatedOnly) emptyList() else localPersonalCandidates(accountId, request)
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        withContext(Dispatchers.Main.immediate) { if (tokens.isCurrent(owner)) onExisting(rankPlannerCandidates(personal, request)) }
        val token = try { tokens.validAccessToken(owner) }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { Log.w("PlainstridePlanner", "planner_auth_refresh failed type=${error.javaClass.simpleName}"); null }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        if (token == null) {
            Log.w("PlainstridePlanner", "planner_auth_refresh unavailable")
            return@withContext PlannerResults(rankPlannerCandidates(personal, request), generationUnavailable = true, providerAttempted = false, generatedCandidates = emptyList())
        }
        val auth = "Bearer $token"
        val community = async {
            if (request.generatedOnly) return@async emptyList<PlannerCandidate>()
            val mine = when (val response = apiCall { api.mine(auth) }) {
                is ApiResult.Success -> {
                    ownedUpsert(owner, AccountCacheEntity(accountId, "routes", RouteScope.MINE.name, Locale.getDefault().toLanguageTag(), PlainstrideJson.encodeToString(response.value), null, System.currentTimeMillis(), null))
                    response.value.routes
                }
                is ApiResult.Failure -> { Log.w("PlainstridePlanner", "planner_personal_routes failed status=${response.error.httpStatus} code=${response.error.code}"); emptyList() }
            }
            if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
            val nearby = when (val response = apiCall { api.nearby(auth, request.start.latitude, request.start.longitude) }) {
                is ApiResult.Success -> {
                    ownedUpsert(owner, AccountCacheEntity(accountId, "route_planner.nearby", "latest", "und", PlainstrideJson.encodeToString(response.value), null, System.currentTimeMillis(), null))
                    response.value.routes
                }
                is ApiResult.Failure -> {
                    Log.w("PlainstridePlanner", "nearby_routes failed status=${response.error.httpStatus} code=${response.error.code}")
                    cache.get(accountId, "route_planner.nearby", "latest", "und")?.let { decodePlannerSnapshot<RoutesResponse>(it.payloadJson)?.routes }.orEmpty()
                }
            }
            if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
            val summaries = (mine.filter { matchingSummary(it, request) }.take(12) + nearby.filter { matchingSummary(it, request) }.take(6)).distinctBy { it.id }
            summaries.mapNotNull { summary ->
                val detail = if (summary.geometry != null || summary.plannerSnapshot != null) summary else {
                    cache.get(accountId, "routes.detail", summary.id, "und")?.let { decodePlannerSnapshot<CommunityRoute>(it.payloadJson) }?.takeIf { it.geometry != null || it.plannerSnapshot != null }
                        ?: when (val response = apiCall { api.detail(auth, summary.id) }) {
                            is ApiResult.Success -> {
                                ownedUpsert(owner, AccountCacheEntity(accountId, "routes.detail", summary.id, "und", PlainstrideJson.encodeToString(response.value), null, System.currentTimeMillis(), null))
                                response.value
                            }
                            is ApiResult.Failure -> { Log.w("PlainstridePlanner", "route_detail failed status=${response.error.httpStatus}"); null }
                        }
                }
                if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
                detail?.asPlannerCandidate()?.takeIf { matchingPersonalCandidate(it, request) }?.copy(
                    personalMatch = summary.isOwner || summary.isBookmarked || mine.any { it.id == summary.id }, requestedStart = request.start)
            }
        }
        var rateLimited = false
        val generated=async(start = CoroutineStart.LAZY) {
            val response=apiCall { api.generate(auth,GenerateRouteRequest(request.start.dto(),request.waypoints.map { it.dto() },request.targetDistanceM,request.activity.name.lowercase(),if(request.lessClimbing) "less_climbing" else "balanced",request.variationSeed,request.shape.takeIf{it!="loop"},request.pageToken)) }
            when(response) {
                is ApiResult.Success -> response.value.candidates.map { candidate -> PlannerCandidate(candidate.id,PlannerSource.GENERATED,candidate.name,request.activity,candidate.points.map{PlannerCoordinate(it.latitude,it.longitude,it.altitude)},candidate.distanceM,candidate.elevationGainM,candidate.attribution,request.start,PlannerCoordinate(candidate.snappedStart.latitude,candidate.snappedStart.longitude),candidate.shape,candidate.quality,candidate.provenance,candidate.elevationLossM) } to Triple(false,response.value.nextPageToken,false)
                is ApiResult.Failure -> { rateLimited = response.error.httpStatus == 429; Log.w("PlainstridePlanner","generate_routes failed status=${response.error.httpStatus} code=${response.error.code}"); emptyList<PlannerCandidate>() to Triple(true,null,response.error.httpStatus==409) }
            }
        }
        var existing = (personal + community.await()).distinctBy { it.id }
        if(request.enrichmentEnabled && existing.isNotEmpty()){
            when(val assessed=apiCall{api.assess(auth,AssessRoutesRequest(existing.take(6).map{AssessRouteGeometry(it.points.map{p->p.dto()})}))}){
                is ApiResult.Success -> { if(!tokens.isCurrent(owner))throw CancellationException("account_changed");existing=existing.mapIndexed{i,c->c.copy(quality=assessed.value.assessments.getOrNull(i)?.quality?.let{c.quality?.mergingAssessment(it) ?: it} ?: c.quality)} }
                is ApiResult.Failure -> Log.w("PlainstridePlanner","assess_routes failed status=${assessed.error.httpStatus}")
            }
        }
        withContext(Dispatchers.Main.immediate){if(tokens.isCurrent(owner))onExisting(rankPlannerCandidates(existing,request))}
        val available = rankPlannerCandidates(existing + request.cachedCandidates, request)
        if (request.reuseExisting && available.size >= 3) {
            generated.cancel()
            return@withContext PlannerResults(available, providerAttempted = false, generatedCandidates = emptyList())
        }
        val (created,status)=generated.await()
        if(!tokens.isCurrent(owner))throw CancellationException("account_changed")
        PlannerResults(rankPlannerCandidates(existing+created,request),status.first,status.second,status.third, generatedCandidates = created, rateLimited = rateLimited)
    }
    } catch(e:CancellationException){throw e} catch(e:Exception){Log.w("PlainstridePlanner","plan_routes failed type=${e.javaClass.simpleName}");throw e}
    override suspend fun saveRoute(accountId: String, candidate: PlannerCandidate): AcceptedPlannerRoute {
        require(candidate.source == PlannerSource.GENERATED)
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        val accepted = accept(accountId, candidate.copy(isSaved = true))
        val canonical = accepted.candidate
        if (cache.get(accountId, "route_planner.accepted.v2", canonical.id, "und") == null) {
            ownedUpsert(owner, AccountCacheEntity(accountId, "route_planner.accepted.v2", canonical.id, "und",
                PlainstrideJson.encodeToString(accepted), null, System.currentTimeMillis(), null))
        }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        return accepted
    }
    override suspend fun accept(accountId: String, candidate: PlannerCandidate): AcceptedPlannerRoute {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        val canonical = candidate.copy(
            id = if (candidate.source == PlannerSource.GENERATED && !candidate.id.startsWith("generated:")) "generated:${candidate.id}" else candidate.id,
            name = candidate.name ?: context.getString(R.string.planner_generated),
        )
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        return AcceptedPlannerRoute(accountId, canonical)
    }
    override fun event(result: String, activity: PlannerActivity, source: PlannerSource?) {
        val mode = when (result) { "finder_opened", "mode_nearby" -> "nearby"; "mode_saved" -> "saved"; "mode_create" -> "generate"; else -> null }
        if (mode != null) analytics.record(AnalyticsEvent("activity_configuration_changed", mapOf(
            AnalyticsProperty.ChangeType to if (result == "finder_opened") "route_entry" else "route_library_tab",
            AnalyticsProperty.SelectionType to mode,
        )))
        analytics.record(AnalyticsEvent("route_planner_result",buildMap { put(AnalyticsProperty.Result,result);put(AnalyticsProperty.ActivityType,activity.name.lowercase());source?.let{put(AnalyticsProperty.Source,it.name.lowercase())} }))
    }
}
private fun PlannerCoordinate.dto() = RoutePlanningRequestCoordinate(latitude,longitude)
