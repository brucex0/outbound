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
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import kotlinx.coroutines.*
import kotlinx.coroutines.tasks.await
import kotlinx.serialization.encodeToString
import java.util.Locale

/** Provider DTOs, Android location, geocoding and durable snapshots stop at this adapter. */
class AndroidPlannerServices @Inject constructor(
    private val api: CommunityRoutesApi, private val tokens: AccessTokenProvider,
    private val cache: AccountCacheDao, private val analytics: ProductAnalytics,
    @ApplicationContext private val context: Context,
) : PlannerServices {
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
    override suspend fun candidates(accountId: String, request: PlannerRequest, onExisting: (List<PlannerCandidate>) -> Unit): PlannerResults = try { withContext(Dispatchers.Default) {
        val owner=tokens.captureAccount(accountId) ?: error("account_changed")
        val token=tokens.validAccessToken(owner) ?: error("signed_out")
        val auth="Bearer $token"
        val community=async {
            val nearby=apiCall { api.nearby(auth,request.start.latitude,request.start.longitude) }.also { if(!tokens.isCurrent(owner))throw CancellationException("account_changed") }
            val summaries=when(nearby) {
                is ApiResult.Success -> { cache.upsert(AccountCacheEntity(accountId,"route_planner.nearby","latest","und",PlainstrideJson.encodeToString(nearby.value),null,System.currentTimeMillis(),null));nearby.value.routes }
                is ApiResult.Failure -> { Log.w("PlainstridePlanner","nearby_routes failed status=${nearby.error.httpStatus} code=${nearby.error.code}");cache.get(accountId,"route_planner.nearby","latest","und")?.let { PlainstrideJson.decodeFromString<RoutesResponse>(it.payloadJson).routes }.orEmpty() }
            }
            summaries.filter { it.activityType.equals(request.activity.name,true) && it.routeShape.lowercase() in (if(request.shape=="outback_allowed")setOf("loop","out_and_back","round_trip","roundtrip") else setOf("loop","round_trip","roundtrip")) && it.distanceM in request.targetDistanceM*.9..request.targetDistanceM*1.1 }.take(12).mapNotNull { summary ->
                val detail=if(summary.geometry!=null) summary else when(val response=apiCall { api.detail(auth,summary.id) }.also { if(!tokens.isCurrent(owner))throw CancellationException("account_changed") }) {
                    is ApiResult.Success -> { cache.upsert(AccountCacheEntity(accountId,"routes.detail",summary.id,"und",PlainstrideJson.encodeToString(response.value),null,System.currentTimeMillis(),null)); response.value }
                    is ApiResult.Failure -> { Log.w("PlainstridePlanner","route_detail failed status=${response.error.httpStatus}");cache.get(accountId,"routes.detail",summary.id,"und")?.let { PlainstrideJson.decodeFromString<CommunityRoute>(it.payloadJson) } }
                }
                detail?.let { route ->
                    val points=route.guidancePoints().map { PlannerCoordinate(it.latitude,it.longitude,it.altitudeM) }
                    if(points.size<3 || points.any{!it.valid} || distanceBetween(points.first(),points.last())>100 || distanceBetween(request.start,points.first())>50 || distanceBetween(request.start,points.last())>50 || request.via?.let{via->distanceToRouteMeters(via,points)>100}==true) null
                    else PlannerCandidate(route.id,PlannerSource.COMMUNITY,route.name,request.activity,points,canonicalDistance(points),route.elevationGainM,route.owner.displayName,request.start,points.first(),route.routeShape)
                }
            }
        }
        val generated=async {
            val response=apiCall { api.generate(auth,GenerateRouteRequest(request.start.dto(),request.via?.dto(),request.targetDistanceM,request.activity.name.lowercase(),if(request.lessClimbing) "less_climbing" else "balanced",request.variationSeed,request.shape.takeIf{it!="loop"},request.pageToken)) }
            when(response) {
                is ApiResult.Success -> response.value.candidates.map { candidate -> PlannerCandidate(candidate.id,PlannerSource.GENERATED,candidate.name,request.activity,candidate.points.map{PlannerCoordinate(it.latitude,it.longitude,it.altitude)},candidate.distanceM,candidate.elevationGainM,candidate.attribution,request.start,PlannerCoordinate(candidate.snappedStart.latitude,candidate.snappedStart.longitude),candidate.shape,candidate.quality,candidate.provenance,candidate.elevationLossM) } to Triple(false,response.value.nextPageToken,false)
                is ApiResult.Failure -> { Log.w("PlainstridePlanner","generate_routes failed status=${response.error.httpStatus} code=${response.error.code}"); emptyList<PlannerCandidate>() to Triple(true,null,response.error.httpStatus==409) }
            }
        }
        var existing=community.await()
        if(request.enrichmentEnabled && existing.isNotEmpty()){
            when(val assessed=apiCall{api.assess(auth,AssessRoutesRequest(existing.take(6).map{AssessRouteGeometry(it.points.map{p->p.dto()})}))}){
                is ApiResult.Success -> { if(!tokens.isCurrent(owner))throw CancellationException("account_changed");existing=existing.mapIndexed{i,c->c.copy(quality=assessed.value.assessments.getOrNull(i)?.quality?.let{c.quality?.mergingAssessment(it) ?: it} ?: c.quality)} }
                is ApiResult.Failure -> Log.w("PlainstridePlanner","assess_routes failed status=${assessed.error.httpStatus}")
            }
        }
        withContext(Dispatchers.Main.immediate){if(tokens.isCurrent(owner))onExisting(rankPlannerCandidates(existing,request))}
        val (created,status)=generated.await()
        if(!tokens.isCurrent(owner))throw CancellationException("account_changed")
        PlannerResults(rankPlannerCandidates(existing+created,request),status.first,status.second,status.third)
    }
    } catch(e:CancellationException){throw e} catch(e:Exception){Log.w("PlainstridePlanner","plan_routes failed type=${e.javaClass.simpleName}");throw e}
    override suspend fun accept(accountId: String, candidate: PlannerCandidate): AcceptedPlannerRoute {
        val owner=tokens.captureAccount(accountId) ?: error("account_changed")
        check(tokens.isCurrent(owner))
        val accepted=AcceptedPlannerRoute(accountId,candidate)
        try { cache.upsert(AccountCacheEntity(accountId,"route_planner.accepted.v2",candidate.id,"und",PlainstrideJson.encodeToString(accepted),null,System.currentTimeMillis(),null)) }
        catch(e: CancellationException){throw e} catch(e: Exception){Log.w("PlainstridePlanner","accept_route_save failed type=${e.javaClass.simpleName}");throw e}
        check(tokens.isCurrent(owner))
        return accepted
    }
    override fun event(result: String, activity: PlannerActivity, source: PlannerSource?) {
        analytics.record(AnalyticsEvent("route_planner_result",buildMap { put(AnalyticsProperty.Result,result);put(AnalyticsProperty.ActivityType,activity.name.lowercase());source?.let{put(AnalyticsProperty.Source,it.name.lowercase())} }))
    }
}
private fun PlannerCoordinate.dto() = RoutePlanningRequestCoordinate(latitude,longitude)
