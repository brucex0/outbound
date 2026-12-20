package com.plainstride.outbound.feature.community

import com.plainstride.outbound.feature.community.planning.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi

@Serializable data class FindRoutesNear(val latitude: Double, val longitude: Double, val radiusKm: Double = 10.0)
@OptIn(ExperimentalSerializationApi::class)
@Serializable data class FindRoutesRequest(
    @EncodeDefault(EncodeDefault.Mode.NEVER) val q: String? = null,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val activityType: String? = null,
    val savedOnly: Boolean = false, val raceOnly: Boolean = false,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val near: FindRoutesNear? = null,
    val limit: Int = 30,
    @EncodeDefault(EncodeDefault.Mode.NEVER) val cursor: String? = null,
)
@Serializable data class RaceBookmarkRequest(val revisionId: String)
@Serializable data class RaceCourseMetadata(val year: Int, val distanceCategory: String, val city: String, val revisionId: String, val sourceUrl: String, val attribution: String? = null, val access: String, val hasGeometry: Boolean)
@Serializable data class FindRouteSummary(
    val id: String, val source: String, val name: String, val activityType: String, val distanceM: Double? = null,
    val elevationGainM: Double? = null, val start: RoutePlanningRequestCoordinate? = null, val isSaved: Boolean = false,
    val distanceFromSearchM: Double? = null, val race: RaceCourseMetadata? = null,
    val points: List<GeneratedRouteCoordinate>? = null, val routeShape: String? = null,
    val isOwner: Boolean = false,
) {
    val identity get() = "$source:$id"
    val usableRace get() = source == "race_course" && race?.access == "verified_public" && race.hasGeometry
}
@Serializable data class FindRoutesResponse(val routes: List<FindRouteSummary> = emptyList(), val nextCursor: String? = null, @kotlinx.serialization.Transient val refreshFailed: Boolean = false)

/** Saved/private copies enrich the authoritative row without duplicating its identity. */
fun mergeFindRoutes(server: List<FindRouteSummary>, local: List<FindRouteSummary>, query: String, savedOnly: Boolean, raceOnly: Boolean): List<FindRouteSummary> {
    val rows = linkedMapOf<String, FindRouteSummary>()
    (server + local.filter { query.isBlank() || it.name.contains(query.trim(),true) || it.race?.city?.contains(query.trim(),true)==true }).forEach { row ->
        val previous = rows[row.identity]
        rows[row.identity] = previous ?: row
    }
    return rows.values.filter { (!savedOnly || it.isSaved) && (!raceOnly || it.source == "race_course") }
}
fun CommunityRoute.findSummary() = FindRouteSummary(id, when(source){CommunityRouteSource.RACE_COURSE->"race_course";CommunityRouteSource.IMPORTED->"imported";CommunityRouteSource.GENERATED->"generated";else->"community"}, name, activityType, distanceM, elevationGainM, isSaved = isOwner || isBookmarked || source != CommunityRouteSource.COMMUNITY, race = plannerSnapshot?.race, isOwner = isOwner)
fun PlannerCandidate.findSummary() = asCommunityRoute().findSummary().copy(isSaved = isSaved)
fun FindRouteSummary.previewCoordinates(): List<PlannerCoordinate> {
    val coordinates=points?.map { PlannerCoordinate(it.latitude,it.longitude,it.altitude) }.orEmpty()
    return coordinates.takeIf { it.size in 2..100000 && it.all { p->p.valid } && it.zipWithNext().any { (a,b)->a.latitude!=b.latitude || a.longitude!=b.longitude } }.orEmpty()
}
data class ResolvedFindRoute(val summary: FindRouteSummary, val candidate: PlannerCandidate?)
fun FindRouteSummary.raceCandidate(): PlannerCandidate? {
    if (!usableRace) return null
    val coordinates = previewCoordinates().takeIf { it.isNotEmpty() } ?: return null
    val meters = distanceM?.takeIf { it.isFinite() && it > 0 } ?: canonicalDistance(coordinates)
    val activity = plannerActivity(activityType) ?: return null
    return PlannerCandidate(id, PlannerSource.RACE_COURSE, name, activity, coordinates, meters, elevationGainM, race?.attribution,
        coordinates.first(), coordinates.first(), routeShape ?: "point_to_point", race = race, isSaved = isSaved)
}
