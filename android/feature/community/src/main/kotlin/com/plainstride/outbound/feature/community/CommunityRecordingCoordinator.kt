package com.plainstride.outbound.feature.community

import com.plainstride.outbound.feature.recording.ActivityKind
import com.plainstride.outbound.feature.recording.FollowedRouteConfiguration
import com.plainstride.outbound.feature.recording.RecordingLaunchConfiguration
import com.plainstride.outbound.feature.recording.RecordingRoutePoint

/** Keeps route-to-recording integration inside the route feature rather than the app shell. */
object CommunityRecordingCoordinator {
    fun launch(route: CommunityRoute, reverse: Boolean): RecordingLaunchConfiguration {
        val points = route.guidancePoints()
        return RecordingLaunchConfiguration(
            activityKind = when (route.activityType.lowercase()) {
                "walking" -> ActivityKind.WALKING
                "cycling" -> ActivityKind.CYCLING
                "hiking" -> ActivityKind.HIKING
                else -> ActivityKind.RUNNING
            },
            title = route.name,
            entrySource = "community_route",
            followedRoute = FollowedRouteConfiguration(
                id = route.id,
                source = when (route.source) {
                    CommunityRouteSource.RACE_COURSE -> com.plainstride.outbound.feature.recording.FollowedRouteSource.RACE_COURSE
                    CommunityRouteSource.GENERATED -> com.plainstride.outbound.feature.recording.FollowedRouteSource.GENERATED
                    CommunityRouteSource.IMPORTED -> com.plainstride.outbound.feature.recording.FollowedRouteSource.IMPORTED
                    else -> com.plainstride.outbound.feature.recording.FollowedRouteSource.COMMUNITY
                },
                attribution = route.plannerSnapshot?.attribution,
                quality = route.plannerSnapshot?.quality, provenance = route.plannerSnapshot?.provenance,
                elevationLossMeters = if (reverse) route.plannerSnapshot?.elevationGainM else route.plannerSnapshot?.elevationLossM,
                name = route.name,
                shape = route.routeShape,
                distanceMeters = route.distanceM,
                elevationGainMeters = if (reverse) route.plannerSnapshot?.elevationLossM else route.elevationGainM,
                reverse = reverse,
                points = points.map { RecordingRoutePoint(it.latitude, it.longitude, it.altitudeM) },
            ),
        )
    }
}
