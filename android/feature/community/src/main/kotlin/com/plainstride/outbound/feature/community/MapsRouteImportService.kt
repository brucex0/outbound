package com.plainstride.outbound.feature.community

import android.util.Log
import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.AccountRequestContext
import com.plainstride.outbound.core.network.ApiResult
import com.plainstride.outbound.core.network.apiCall
import com.plainstride.outbound.feature.community.planning.AndroidPlannerServices
import com.plainstride.outbound.feature.community.planning.PlannerActivity
import com.plainstride.outbound.feature.community.planning.PlannerCandidate
import com.plainstride.outbound.feature.community.planning.PlannerSource
import com.plainstride.outbound.feature.community.planning.asCommunityRoute
import com.plainstride.outbound.feature.community.planning.canonicalDistance
import java.io.IOException
import java.util.UUID
import com.plainstride.outbound.feature.community.planning.PlannerCoordinate
import javax.inject.Inject
import kotlinx.coroutines.CancellationException

internal data class MapsImportStop(
    val input: MapsStop,
    val currentLocation: Boolean = false,
    val coordinate: PlannerCoordinate? = input.coordinate,
    val issue: MapsLinkProblem? = null,
)

internal data class MapsImportDraft(
    val name: String,
    val mode: MapsTravelMode,
    val stops: List<MapsImportStop>,
    val reference: PlannerCoordinate?,
)

internal class MapsRouteImportService @Inject constructor(
    private val planner: AndroidPlannerServices,
    private val api: CommunityRoutesApi,
    private val tokens: AccessTokenProvider,
) {
    private val redirects = MapsRouteRedirect()

    suspend fun parse(link: MapsRouteLink): MapsRoutePlan = redirects.expand(link).parse()

    suspend fun plan(link: MapsRouteLink, currentLocation: String): MapsImportDraft {
        val plan = parse(link)
        val start = if (plan.needsStart) MapsImportStop(MapsStop(currentLocation), currentLocation = true) else null
        return plan.asImportDraft(start)
    }

    suspend fun resolve(draft: MapsImportDraft): MapsImportDraft {
        val stops = ArrayList<MapsImportStop>(draft.stops.size)
        var near = draft.reference
        for ((index, stop) in draft.stops.withIndex()) {
            var lookupUnavailable = false
            val coordinate = stop.coordinate ?: try {
                resolveStop(stop, near)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                Log.w("PlainstrideRoutes", "maps_stop_lookup failed index=$index type=${error.javaClass.simpleName}")
                lookupUnavailable = error is IOException
                null
            }
            val issue = when {
                coordinate != null -> null
                lookupUnavailable -> MapsLinkProblem.UNAVAILABLE
                stop.currentLocation -> MapsLinkProblem.START
                else -> MapsLinkProblem.PLACE
            }
            if (issue != null) Log.w("PlainstrideRoutes", "maps_stop_lookup unresolved index=$index reason=$issue")
            stops.add(stop.copy(coordinate = coordinate, issue = issue))
            if (coordinate != null) near = coordinate
        }
        return draft.copy(stops = stops)
    }

    suspend fun rebuild(accountId: String, activity: PlannerActivity, draft: MapsImportDraft): CommunityRoute {
        val owner = tokens.captureAccount(accountId) ?: throw CancellationException("account_changed")
        return rebuild(owner, activity, draft)
    }

    suspend fun rebuild(owner: AccountRequestContext, activity: PlannerActivity, draft: MapsImportDraft): CommunityRoute {
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        val stops = draft.stops.map { requireNotNull(it.coordinate) }
        val coordinates = stops.map { RoutePlanningRequestCoordinate(it.latitude, it.longitude) }
        if (coordinates.distinct().size < 2) throw MapsLinkException(MapsLinkProblem.NO_ROUTE)
        val token = tokens.validAccessToken(owner) ?: throw MapsLinkException(MapsLinkProblem.UNAVAILABLE)
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        val response = apiCall { api.rebuild("Bearer $token", RebuildRouteRequest(coordinates, draft.mode.wireName)) }
        if (!tokens.isCurrent(owner)) throw CancellationException("account_changed")
        val rebuilt = when (response) {
            is ApiResult.Success -> response.value
            is ApiResult.Failure -> {
                val error = response.error
                Log.w("PlainstrideRoutes", "maps_rebuild failed status=${error.httpStatus} category=${error.code}")
                throw MapsLinkException(when (error.httpStatus) {
                    400, 413 -> MapsLinkProblem.INVALID
                    422 -> MapsLinkProblem.NO_ROUTE
                    429 -> MapsLinkProblem.RATE_LIMITED
                    else -> MapsLinkProblem.UNAVAILABLE
                })
            }
        }
        if (rebuilt.points.size !in 2..50_000 || !rebuilt.distanceM.isFinite() || rebuilt.distanceM <= 0) {
            throw MapsLinkException(MapsLinkProblem.NO_ROUTE)
        }
        val points = rebuilt.points.map { PlannerCoordinate(it.latitude, it.longitude, it.altitude) }
        if (points.any { !it.valid || it.altitude?.isFinite() == false }) throw MapsLinkException(MapsLinkProblem.NO_ROUTE)
        val distance = canonicalDistance(points)
        if (!distance.isFinite() || distance <= 0) throw MapsLinkException(MapsLinkProblem.NO_ROUTE)
        return PlannerCandidate(
            id = "import:${UUID.randomUUID()}",
            source = PlannerSource.IMPORTED,
            name = draft.name,
            activity = if (draft.mode == MapsTravelMode.CYCLING) PlannerActivity.CYCLING else activity.takeUnless {
                it == PlannerActivity.CYCLING
            } ?: PlannerActivity.WALKING,
            points = points,
            distanceM = distance,
            elevationGainM = null,
            attribution = rebuilt.attribution.take(1_000),
            requestedStart = stops.first(),
            snappedStart = points.first(),
            shape = "full",
            isSaved = true,
        ).asCommunityRoute()
    }

    private suspend fun resolveStop(stop: MapsImportStop, near: PlannerCoordinate?): PlannerCoordinate? {
        if (stop.currentLocation) return planner.currentLocation()?.coordinate
        val query = stop.input.lookup
        val plus = MapsPlusCode.from(query)
        if (plus != null) {
            val local = plus.locality?.let { search(it, near) }
            return plus.coordinate(local ?: near)
        }
        return search(query, near)
    }

    private suspend fun search(query: String, near: PlannerCoordinate?): PlannerCoordinate? =
        planner.searchForImport(query, near)
}

internal fun MapsRoutePlan.asImportDraft(start: MapsImportStop?): MapsImportDraft =
    MapsImportDraft(stops.last().name.take(120), mode, listOfNotNull(start) + stops.map { MapsImportStop(it) }, reference)
