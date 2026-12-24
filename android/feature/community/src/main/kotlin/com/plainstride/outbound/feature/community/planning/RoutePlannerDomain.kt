package com.plainstride.outbound.feature.community.planning

import kotlinx.serialization.Serializable
import com.plainstride.outbound.core.model.RoutePlanningQuality
import com.plainstride.outbound.core.model.RoutePlanningProvenance
import kotlin.math.*

@Serializable data class PlannerCoordinate(val latitude: Double, val longitude: Double, val altitude: Double? = null) {
    val valid get() = latitude.isFinite() && longitude.isFinite() && latitude in -90.0..90.0 && longitude in -180.0..180.0
}
@Serializable data class PlannerPlace(
    val coordinate: PlannerCoordinate,
    val name: String? = null,
    val geographicContext: String? = null,
)
@Serializable enum class PlannerActivity { RUNNING, WALKING, HIKING, CYCLING }
@Serializable enum class PlannerSource { COMMUNITY, IMPORTED, GENERATED, RACE_COURSE }
@Serializable data class PlannerCandidate(
    val id: String, val source: PlannerSource, val name: String?, val activity: PlannerActivity,
    val points: List<PlannerCoordinate>, val distanceM: Double, val elevationGainM: Double?,
    val attribution: String?, val requestedStart: PlannerCoordinate,
    val snappedStart:PlannerCoordinate?=null, val shape:String?=null, val quality:RoutePlanningQuality?=null, val provenance:RoutePlanningProvenance?=null, val elevationLossM:Double?=null, @kotlinx.serialization.Transient val personalMatch: Boolean = false, val race: com.plainstride.outbound.feature.community.RaceCourseMetadata? = null, val isSaved: Boolean = false,
) { val startDisplacementM get() = points.firstOrNull()?.let { distanceBetween(requestedStart, it) } ?: 0.0 }
data class PlannerRequest(val start: PlannerCoordinate, val waypoints: List<PlannerCoordinate>, val targetDistanceM: Double, val activity: PlannerActivity, val lessClimbing: Boolean, val variationSeed: Int, val shape:String="loop", val pageToken:String?=null,val enrichmentEnabled:Boolean=false, val reuseExisting: Boolean = false, val cachedCandidates: List<PlannerCandidate> = emptyList(), val generatedOnly: Boolean = false)
/** Private attachment target, independent of candidate geometry length and workout goals. */
@Serializable data class AcceptedPlannerRoute(val accountId: String, val candidate: PlannerCandidate, val reverse: Boolean = false, val plannerTargetDistanceM: Double? = null)
data class PlannerResults(val candidates: List<PlannerCandidate>, val generationUnavailable: Boolean = false, val nextPageToken:String?=null,val continuationExpired:Boolean=false, val providerAttempted: Boolean = true, val generatedCandidates: List<PlannerCandidate> = candidates.filter { it.source == PlannerSource.GENERATED }, val rateLimited: Boolean = false)
data class RestoredPlannerSuggestions(val request: PlannerRequest, val candidates: List<PlannerCandidate>)
interface PlannerServices {
    suspend fun savedRoutes(accountId: String, activity: PlannerActivity): List<PlannerCandidate> = emptyList()
    suspend fun mapFirstEnabled(accountId: String): Boolean = false
    suspend fun nearbyRoutes(accountId: String, start: PlannerCoordinate, activity: PlannerActivity, distanceM: Double, radiusM: Double = 10000.0): List<PlannerCandidate> = emptyList()
    suspend fun restoredSuggestions(accountId: String, selected: PlannerCandidate, targetDistanceM: Double, hybridEnabled: Boolean, enrichmentEnabled: Boolean): RestoredPlannerSuggestions? = null
    suspend fun cachedSuggestions(accountId: String, request: PlannerRequest): List<PlannerCandidate> = emptyList()
    suspend fun saveSuggestions(accountId: String, request: PlannerRequest, candidates: List<PlannerCandidate>) {}
    suspend fun nearbyPlaces(start: PlannerCoordinate): List<PlannerPlace> = emptyList()
    suspend fun hybridEnabled(accountId:String):Boolean = false
    suspend fun enrichmentEnabled(accountId:String):Boolean = false
    suspend fun nearbyTrails(accountId:String,start:PlannerCoordinate,activity:PlannerActivity):List<PlannerTrail> = emptyList()
    fun accountGuard(accountId: String): () -> Boolean
    suspend fun search(query: String): List<PlannerPlace>
    suspend fun currentLocation(): PlannerPlace?
    suspend fun candidates(accountId: String, request: PlannerRequest, onExisting: (List<PlannerCandidate>) -> Unit): PlannerResults
    suspend fun saveRoute(accountId: String, candidate: PlannerCandidate): AcceptedPlannerRoute = accept(accountId, candidate)
    suspend fun accept(accountId: String, candidate: PlannerCandidate): AcceptedPlannerRoute
    fun event(result: String, activity: PlannerActivity, source: PlannerSource? = null)
}
fun distanceBetween(a: PlannerCoordinate, b: PlannerCoordinate): Double {
    val lat = Math.toRadians(b.latitude-a.latitude); val lon = Math.toRadians(b.longitude-a.longitude)
    val h = sin(lat/2).pow(2)+cos(Math.toRadians(a.latitude))*cos(Math.toRadians(b.latitude))*sin(lon/2).pow(2)
    return 6371000*2*asin(sqrt(h.coerceIn(0.0,1.0)))
}
/** Metric samples and point-to-segment corridor distance ignore provider vertex density. */
fun sameCorridor(a: List<PlannerCoordinate>, b: List<PlannerCoordinate>): Boolean {
    if(a.size<2 || b.size<2) return false
    fun samples(points: List<PlannerCoordinate>): List<PlannerCoordinate> = buildList {
        add(points.first())
        var remaining=50.0
        points.zipWithNext().forEach { (start,end) ->
            val length=distanceBetween(start,end)
            var travelled=remaining
            while(travelled<length && size<1200) {
                val fraction=travelled/length
                add(PlannerCoordinate(start.latitude+(end.latitude-start.latitude)*fraction,start.longitude+(end.longitude-start.longitude)*fraction))
                travelled+=50
            }
            remaining=(travelled-length).coerceAtLeast(.001)
        }
        add(points.last())
    }
    val one=samples(a);val two=samples(b)
    return one.count{distanceToRouteMeters(it,b)<60}.toDouble()/one.size>.8 && two.count{distanceToRouteMeters(it,a)<60}.toDouble()/two.size>.8
}

fun distanceToRouteMeters(point: PlannerCoordinate, line: List<PlannerCoordinate>): Double = line.zipWithNext().minOfOrNull { (start,end) ->
    val scale=cos(Math.toRadians(point.latitude))*111195.0
    val ax=(start.longitude-point.longitude)*scale; val ay=(start.latitude-point.latitude)*111195
    val bx=(end.longitude-point.longitude)*scale; val by=(end.latitude-point.latitude)*111195
    val dx=bx-ax;val dy=by-ay;val length=dx*dx+dy*dy
    val t=if(length==0.0)0.0 else (-(ax*dx+ay*dy)/length).coerceIn(0.0,1.0)
    hypot(ax+t*dx,ay+t*dy)
} ?: Double.POSITIVE_INFINITY

data class PlannerTrail(val candidate:PlannerCandidate,val accessOffsetM:Double,val section:Boolean)
fun canonicalDistance(points:List<PlannerCoordinate>)=points.zipWithNext().sumOf{distanceBetween(it.first,it.second)}
fun plannerBacktrack(points:List<PlannerCoordinate>,origin:PlannerCoordinate):Pair<Set<String>,Double> {
    val cells=mutableListOf<String>();var carried=0.0
    fun add(p:PlannerCoordinate){val key="${floor((p.longitude-origin.longitude)*111320*cos(Math.toRadians(origin.latitude))/50).toInt()},${floor((p.latitude-origin.latitude)*111320/50).toInt()}";if(cells.lastOrNull()!=key)cells.add(key)}
    points.firstOrNull()?.let(::add)
    for((a,b) in points.zipWithNext()){val length=distanceBetween(a,b);var at=25-carried;while(at<=length){val t=at/length;add(PlannerCoordinate(a.latitude+t*(b.latitude-a.latitude),a.longitude+t*(b.longitude-a.longitude)));at+=25};carried=(carried+length)%25}
    val unique=cells.toSet();return unique to 1-unique.size.toDouble()/maxOf(1,cells.size)
}
/** Earliest nondecreasing progress within 100m, including coincident points. */
fun visitsWaypointsInOrder(points:List<PlannerCoordinate>,waypoints:List<PlannerCoordinate>):Boolean {
    var progress=0.0
    for(point in waypoints){
        var found=false
        for(i in floor(progress).toInt() until points.size-1){
            val a=points[i];val b=points[i+1];val scale=111195*cos(Math.toRadians(point.latitude))
            fun wrap(longitude:Double)=((longitude-point.longitude+540)%360)-180
            val ax=wrap(a.longitude)*scale;val ay=(a.latitude-point.latitude)*111195
            val dx=wrap(b.longitude)*scale-ax;val dy=(b.latitude-point.latitude)*111195-ay
            val length=dx*dx+dy*dy;val minimum=max(0.0,progress-i)
            if(length==0.0){if(hypot(ax,ay)<=100){progress=i+minimum;found=true;break};continue}
            val dot=ax*dx+ay*dy;val center=-dot/length;val perpendicular=ax*ax+ay*ay-dot*dot/length
            if(perpendicular>10000)continue
            val radius=sqrt(max(0.0,(10000-perpendicular)/length))
            val first=max(minimum,max(0.0,center-radius));val last=min(1.0,center+radius)
            if(first<=last+1e-9){progress=i+min(first,1.0);found=true;break}
        }
        if(!found)return false
    }
    return true
}
fun matchesPlannerIntent(c:PlannerCandidate,r:PlannerRequest):Boolean {
    if(c.points.size !in 3..100000 || c.points.any{!it.valid} || c.quality?.restricted==true)return false
    val length=canonicalDistance(c.points)
    return length in r.targetDistanceM*.9..r.targetDistanceM*1.1 && distanceBetween(c.points.first(),c.points.last())<=100 && distanceBetween(r.start,c.points.first())<=50 && distanceBetween(r.start,c.points.last())<=50 && distanceBetween(r.start,c.snappedStart ?: c.points.first())<=50 && (r.waypoints.size<=5 && r.waypoints.all { it.valid } && visitsWaypointsInOrder(c.points,r.waypoints)) && (r.shape=="outback_allowed"||plannerBacktrack(c.points,r.start).second<.45)
}
fun rankPlannerCandidates(candidates:List<PlannerCandidate>,request:PlannerRequest):List<PlannerCandidate>{
    val current = if (request.enrichmentEnabled) candidates else candidates
        .filterNot { it.source == PlannerSource.GENERATED && !it.personalMatch && it.provenance?.provider in setOf("osm", "waymarked") }
        .map { candidate -> candidate.copy(quality = candidate.quality?.let { quality ->
            quality.copy(
                algorithmVersion = "provider-only-v1", dataVersion = null,
                coverage = "unknown", coverageFraction = 0.0, confidence = "unknown",
                mappedCrossings = null, signalCrossings = null,
                pathFraction = quality.pathFraction.takeIf { quality.surfaceEvidence == "provider" },
                roadFraction = quality.roadFraction.takeIf { quality.surfaceEvidence == "provider" },
                surfaceEvidence = quality.surfaceEvidence.takeIf { it == "provider" },
            )
        }) }
    val scored=current.filter{matchesPlannerIntent(it,request)}.map{it.copy(distanceM=canonicalDistance(it.points)) to plannerBacktrack(it.points,request.start)}
    val sorted=scored.sortedWith { a,b ->
        var comparison=if(request.lessClimbing)(a.first.elevationGainM ?: Double.POSITIVE_INFINITY).compareTo(b.first.elevationGainM ?: Double.POSITIVE_INFINITY) else 0
        val qa=a.first.quality;val qb=b.first.quality
        val supportA=if(qa?.confidence=="supported")0 else 1;val supportB=if(qb?.confidence=="supported")0 else 1
        if(comparison==0)comparison=supportA.compareTo(supportB)
        if(comparison==0 && supportA==0){
            comparison=(qa?.mappedCrossings ?: Int.MAX_VALUE).compareTo(qb?.mappedCrossings ?: Int.MAX_VALUE)
        }
        fun basisPoints(value:Double?):Int = value?.takeIf { it.isFinite() }
            ?.let { floor(it.coerceIn(0.0,1.0)*10000+0.5).toInt() } ?: 0
        fun utility(item:Pair<PlannerCandidate,Pair<Set<String>,Double>>):Int {
            val route=item.first;val provider=route.provenance?.provider=="trailrouter"
            return (4*basisPoints(route.quality?.pathFraction)
                +4*basisPoints(route.quality?.trailRouterGreenScore.takeIf { provider })
                +3*basisPoints(route.quality?.namedRunPathFraction.takeIf { provider })
                -4*basisPoints(item.second.second)-basisPoints(abs(route.distanceM/request.targetDistanceM-1)))
        }
        if(comparison==0)comparison=utility(b).compareTo(utility(a))
        fun recommendationRank(route:PlannerCandidate):Int = route.quality?.trailRouterRecommendationRank
            ?.takeIf { route.provenance?.provider=="trailrouter" && it in 0..39 } ?: Int.MAX_VALUE
        if(comparison==0)comparison=recommendationRank(a.first).compareTo(recommendationRank(b.first))
        if(comparison==0)comparison=basisPoints(a.second.second).compareTo(basisPoints(b.second.second))
        if(comparison==0)comparison=basisPoints(abs(a.first.distanceM/request.targetDistanceM-1)).compareTo(basisPoints(abs(b.first.distanceM/request.targetDistanceM-1)))
        comparison
    }
    val selected=mutableListOf<Pair<PlannerCandidate,Pair<Set<String>,Double>>>()
    for(item in sorted){if(selected.any{old->old.first.id==item.first.id||old.second.first.intersect(item.second.first).size.toDouble()/maxOf(1,minOf(old.second.first.size,item.second.first.size))>.8})continue;selected.add(item);if(selected.size==3)break}
    return selected.map{it.first}
}

/** Only generated strict-loop suggestions enter this private, expiring cache. */
@Serializable data class PlannerSuggestion(
    val candidate: PlannerCandidate, val waypoints: List<PlannerCoordinate>, val lessClimbing: Boolean,
    val shape: String, val enrichmentEnabled: Boolean, val createdAt: Long,
    val policy: String = "hybrid-repetition-utility-v5",
)

/** Nearby relevance never applies generated-route closure, exact-start, or waypoint gates. */
fun rankNearbyPlannerRoutes(routes: List<PlannerCandidate>, start: PlannerCoordinate, activity: PlannerActivity, distanceM: Double, radiusM: Double = 10000.0): List<PlannerCandidate> =
    routes.filter { it.activity == activity && it.points.size in 2..100000 && it.points.all { point -> point.valid } && it.quality?.restricted != true && it.distanceM.isFinite() && it.distanceM in distanceM * .7..distanceM * 1.3 && distanceBetween(start,it.points.first()) <= radiusM }
        .distinctBy { it.id }.sortedWith(compareBy<PlannerCandidate> { kotlin.math.abs(it.distanceM-distanceM) + .5 * distanceBetween(start,it.points.first()) }.thenBy { it.id })
        .map { it.copy(requestedStart = start) }

/** A displayed page may act only after native paging settles against the same canonical deck. */
internal fun settledPlannerCard(page: Int, settledPage: Int, scrolling: Boolean, candidate: PlannerCandidate,
    renderedDeck: List<PlannerCandidate>, currentDeck: List<PlannerCandidate>, selectedId: String?): Boolean =
    !scrolling && page == settledPage && renderedDeck == currentDeck && currentDeck.getOrNull(page) == candidate && selectedId == candidate.id
