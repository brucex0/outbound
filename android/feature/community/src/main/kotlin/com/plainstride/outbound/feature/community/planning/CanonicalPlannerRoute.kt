package com.plainstride.outbound.feature.community.planning

import com.plainstride.outbound.feature.community.*
import kotlinx.serialization.json.*

fun plannerActivity(value: String): PlannerActivity? = when (value.lowercase()) {
    "run", "running" -> PlannerActivity.RUNNING; "walk", "walking" -> PlannerActivity.WALKING
    "hike", "hiking" -> PlannerActivity.HIKING; "bike", "cycling", "biking" -> PlannerActivity.CYCLING
    else -> null
}
fun PlannerCandidate.asCommunityRoute(): CommunityRoute = CommunityRoute(
    id = id, name = name.orEmpty(), activityType = activity.name.lowercase(), distanceM = distanceM,
    elevationGainM = elevationGainM, routeShape = shape ?: "loop", owner = RouteOwner("local", attribution.orEmpty()),
    geometry = buildJsonObject { put("type", "LineString"); put("coordinates", buildJsonArray {
        points.forEach { point -> add(buildJsonArray { add(point.longitude); add(point.latitude); point.altitude?.let { add(it) } }) }
    }) }, source = if (source == PlannerSource.GENERATED) CommunityRouteSource.GENERATED else CommunityRouteSource.COMMUNITY, plannerSnapshot = this,
)
fun CommunityRoute.asPlannerCandidate(): PlannerCandidate? {
    plannerSnapshot?.let { return it }
    val activity = plannerActivity(activityType) ?: return null
    val points = guidancePoints().map { PlannerCoordinate(it.latitude, it.longitude, it.altitudeM) }
    if (points.size < 2 || points.any { !it.valid }) return null
    return PlannerCandidate(id, PlannerSource.COMMUNITY, name, activity, points, canonicalDistance(points), elevationGainM, owner.displayName, points.first(), points.first(), routeShape)
}

fun asPlannerCandidateForHost(route: CommunityRoute): PlannerCandidate? = route.asPlannerCandidate()
