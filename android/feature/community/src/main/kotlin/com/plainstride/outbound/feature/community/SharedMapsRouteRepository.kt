package com.plainstride.outbound.feature.community

import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.AccountRequestContext
import com.plainstride.outbound.feature.community.planning.PlannerActivity
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

enum class ShareRouteSource(val eventValue: String) {
    GOOGLE_MAPS("google_maps"), APPLE_MAPS("apple_maps"), GPX("gpx"), GEOJSON("geojson"), UNKNOWN("unknown");

    val isMaps get() = this == GOOGLE_MAPS || this == APPLE_MAPS
}

class SharedMapsRoutePlan internal constructor(
    val source: ShareRouteSource,
    internal val details: MapsRoutePlan,
) {
    val destination get() = details.stops.last().name
    val needsStart get() = details.needsStart
    val driving get() = details.mode == MapsTravelMode.DRIVING
}

class SharedMapsRouteException(
    val source: ShareRouteSource,
    val problem: MapsLinkProblem,
    val diagnostic: String? = null,
) : Exception(problem.eventValue)

/** Adapts native share text and an explicit start to the shared Maps import service. */
class SharedMapsRouteRepository @Inject internal constructor(
    private val imports: MapsRouteImportService,
    private val tokens: AccessTokenProvider,
) {
    suspend fun plan(text: String): SharedMapsRoutePlan = withContext(Dispatchers.Default) {
        val link = MapsRouteLink.extract(text)
            ?: throw SharedMapsRouteException(ShareRouteSource.UNKNOWN, MapsLinkProblem.INVALID)
        val source = when (link.provider) {
            MapsLinkProvider.GOOGLE_MAPS -> ShareRouteSource.GOOGLE_MAPS
            MapsLinkProvider.APPLE_MAPS -> ShareRouteSource.APPLE_MAPS
        }
        handleMapsError(source) { SharedMapsRoutePlan(source, imports.parse(link)) }
    }

    suspend fun rebuild(
        owner: AccountRequestContext,
        draft: SharedMapsRoutePlan,
        startInput: String?,
    ): CommunityRoute = withContext(Dispatchers.Default) {
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        handleMapsError(draft.source) {
            val start = if (draft.needsStart) {
                val input = try {
                    mapsStop(startInput.orEmpty())
                } catch (_: MapsLinkException) {
                    throw MapsLinkException(MapsLinkProblem.START)
                }
                MapsImportStop(input)
            } else null
            val resolved = imports.resolve(draft.details.asImportDraft(start))
            if (resolved.stops.any { it.issue == MapsLinkProblem.UNAVAILABLE }) {
                throw MapsLinkException(MapsLinkProblem.UNAVAILABLE)
            }
            if (start != null && resolved.stops.first().coordinate == null) throw MapsLinkException(MapsLinkProblem.START)
            if (resolved.stops.any { it.coordinate == null }) throw MapsLinkException(MapsLinkProblem.PLACE)
            imports.rebuild(owner, PlannerActivity.WALKING, resolved)
        }
    }

    private inline fun <T> handleMapsError(source: ShareRouteSource, action: () -> T): T = try {
        action()
    } catch (error: MapsLinkException) {
        throw SharedMapsRouteException(source, error.problem, error.diagnostic)
    }
}
