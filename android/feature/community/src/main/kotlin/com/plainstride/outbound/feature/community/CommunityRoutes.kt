package com.plainstride.outbound.feature.community

import kotlinx.serialization.*
import com.plainstride.outbound.core.model.RoutePlanningQuality
import com.plainstride.outbound.core.model.RoutePlanningProvenance
import kotlinx.serialization.json.JsonObject
import retrofit2.Response
import retrofit2.http.*
import okhttp3.OkHttpClient
import okhttp3.MediaType.Companion.toMediaType
import retrofit2.Retrofit
import retrofit2.converter.kotlinx.serialization.asConverterFactory
import com.plainstride.outbound.core.network.PlainstrideJson

@Serializable data class RouteOwner(val id: String, val displayName: String, val username: String? = null, val avatarUrl: String? = null)
@Serializable enum class CommunityRouteSource { COMMUNITY, IMPORTED, GENERATED, RACE_COURSE }
@Serializable data class CommunityRoute(
 val id: String, val name: String, val description: String? = null, val activityType: String, val distanceM: Double,
 val elevationGainM: Double? = null, val routeShape: String, val bookmarkCount: Int = 0, val completionCount: Int = 0,
 val isOwner: Boolean = false, val isBookmarked: Boolean = false, val owner: RouteOwner, val geometry: JsonObject? = null, val source: CommunityRouteSource = CommunityRouteSource.COMMUNITY, val plannerSnapshot: com.plainstride.outbound.feature.community.planning.PlannerCandidate? = null,
 val distanceFromSearchM: Double? = null,
)
@Serializable data class RoutesResponse(val routes: List<CommunityRoute> = emptyList())
@Serializable data class PublishRouteRequest(val name: String, val description: String? = null)

@Serializable data class GeneratedRouteCoordinate(val latitude: Double, val longitude: Double, val altitude: Double? = null)
@Serializable data class RoutePlanningRequestCoordinate(val latitude:Double,val longitude:Double)
@Serializable data class RebuildRouteRequest(val stops: List<RoutePlanningRequestCoordinate>, val mode: String)
@Serializable data class RebuiltRouteResponse(val points: List<GeneratedRouteCoordinate>, val distanceM: Double, val attribution: String)
@OptIn(ExperimentalSerializationApi::class)
@Serializable data class GenerateRouteRequest(val start: RoutePlanningRequestCoordinate, @EncodeDefault(EncodeDefault.Mode.NEVER) val waypoints: List<RoutePlanningRequestCoordinate> = emptyList(), val targetDistanceM: Double, val activityType: String, val preference: String, val variationSeed: Int, @EncodeDefault(EncodeDefault.Mode.NEVER) val shape:String?=null, @EncodeDefault(EncodeDefault.Mode.NEVER) val pageToken:String?=null)
@Serializable data class GeneratedRouteCandidate(val id: String, val points: List<GeneratedRouteCoordinate>, val distanceM: Double, val elevationGainM: Double? = null, val attribution: String, val requestedStart: GeneratedRouteCoordinate, val snappedStart: GeneratedRouteCoordinate, val name:String?=null, val shape:String?=null, val elevationLossM:Double?=null, val quality:RoutePlanningQuality?=null, val provenance:RoutePlanningProvenance?=null)
@Serializable data class GenerateRoutesResponse(val candidates: List<GeneratedRouteCandidate> = emptyList(), val toleranceFraction: Double = .1, val nextPageToken:String?=null)
@Serializable data class RoutePlanningCapabilities(val hybridEnabled:Boolean=false,val enrichmentEnabled:Boolean=false,val publicRoutesEnabled:Boolean=false,val mapFirstRouteFinderEnabled:Boolean=false)
@Serializable data class NearbyTrailRequest(val start:RoutePlanningRequestCoordinate,val activityType:String)
@Serializable data class NearbyTrail(val id:String,val name:String?=null,val points:List<GeneratedRouteCoordinate>,val distanceM:Double,val elevationGainM:Double?=null,val attribution:String,val start:GeneratedRouteCoordinate,val accessOffsetM:Double,val shape:String?=null,val section:Boolean?=null,val quality:RoutePlanningQuality?=null,val provenance:RoutePlanningProvenance?=null)
@Serializable data class PublicRoutesResponse(val trails:List<NearbyTrail> = emptyList(), val coverage:String = "unavailable")
@Serializable data class NearbyTrailResponse(val trails:List<NearbyTrail> = emptyList())
@Serializable data class AssessRouteGeometry(val points:List<RoutePlanningRequestCoordinate>)
@Serializable data class AssessRoutesRequest(val routes:List<AssessRouteGeometry>)
@Serializable data class RouteAssessment(val quality:RoutePlanningQuality)
@Serializable data class AssessRoutesResponse(val assessments:List<RouteAssessment>)
interface CommunityRoutesApi {
 @POST("v1/routes/find") suspend fun find(@Header("Authorization") auth: String, @Body request: FindRoutesRequest): Response<FindRoutesResponse>
 @GET("v1/routes/race-courses/{id}") suspend fun raceCourse(@Header("Authorization") auth: String, @Path("id") id: String, @Query("revisionId") revisionId: String): Response<FindRouteSummary>
 @PUT("v1/routes/race-courses/{id}/bookmark") suspend fun saveRace(@Header("Authorization") auth: String, @Path("id") id: String, @Body request: RaceBookmarkRequest): Response<Unit>
 @DELETE("v1/routes/race-courses/{id}/bookmark") suspend fun unsaveRace(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
 @GET("v1/routes/capabilities") suspend fun capabilities(@Header("Authorization") auth:String):Response<RoutePlanningCapabilities>
 @POST("v1/routes/public-routes") suspend fun publicRoutes(@Header("Authorization") auth:String,@Body request:NearbyTrailRequest):Response<PublicRoutesResponse>
 @POST("v1/routes/nearby-trails") suspend fun nearbyTrails(@Header("Authorization") auth:String,@Body request:NearbyTrailRequest):Response<NearbyTrailResponse>
 @POST("v1/routes/assess") suspend fun assess(@Header("Authorization") auth:String,@Body request:AssessRoutesRequest):Response<AssessRoutesResponse>
 @POST("v1/routes/rebuild") suspend fun rebuild(@Header("Authorization") auth: String, @Body request: RebuildRouteRequest): Response<RebuiltRouteResponse>
 @POST("v1/routes/generate") suspend fun generate(@Header("Authorization") auth: String, @Body request: GenerateRouteRequest): Response<GenerateRoutesResponse>
 @GET("v1/routes/nearby") suspend fun nearby(@Header("Authorization") auth: String, @Query("latitude") latitude: Double, @Query("longitude") longitude: Double, @Query("radiusKm") radiusKm: Int = 25): Response<RoutesResponse>
 @GET("v1/routes/search") suspend fun search(@Header("Authorization") auth: String, @Query("q") query: String): Response<RoutesResponse>
 @GET("v1/routes/mine") suspend fun mine(@Header("Authorization") auth: String): Response<RoutesResponse>
 @GET("v1/routes/{id}") suspend fun detail(@Header("Authorization") auth: String, @Path("id") id: String): Response<CommunityRoute>
 @POST("v1/routes/from-activity/{id}") suspend fun publish(@Header("Authorization") auth: String, @Path("id") activityId: String, @Body body: PublishRouteRequest): Response<CommunityRoute>
 @PUT("v1/routes/{id}/bookmark") suspend fun bookmark(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
 @DELETE("v1/routes/{id}/bookmark") suspend fun unbookmark(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
 @DELETE("v1/routes/{id}") suspend fun remove(@Header("Authorization") auth: String, @Path("id") id: String): Response<Unit>
}
fun createCommunityRoutesApi(baseUrl:String,client:OkHttpClient):CommunityRoutesApi=Retrofit.Builder().baseUrl(if(baseUrl.endsWith('/'))baseUrl else "$baseUrl/").client(client).addConverterFactory(PlainstrideJson.asConverterFactory("application/json".toMediaType())).build().create(CommunityRoutesApi::class.java)
