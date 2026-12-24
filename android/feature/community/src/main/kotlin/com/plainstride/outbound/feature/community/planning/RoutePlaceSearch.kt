package com.plainstride.outbound.feature.community.planning

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

internal sealed interface RoutePlaceSearchState {
    data object Idle : RoutePlaceSearchState
    data object Loading : RoutePlaceSearchState
    data class Matches(val places: List<PlannerPlace>) : RoutePlaceSearchState
    data object Failed : RoutePlaceSearchState
    data object Unavailable : RoutePlaceSearchState
}

internal class RoutePlaceSearchUnavailableException : Exception()

/** Each presentation owns its job, while Find and Create share lookup and cancellation behavior. */
internal class RoutePlaceSearch(
    private val scope: CoroutineScope,
    private val lookup: suspend (String) -> List<PlannerPlace>,
    private val isCurrent: () -> Boolean,
    private val onSettled: (RoutePlaceSearchState) -> Unit,
    private val onFailure: (Exception) -> Unit,
) {
    private val mutable = MutableStateFlow<RoutePlaceSearchState>(RoutePlaceSearchState.Idle)
    val state = mutable.asStateFlow()
    private var job: Job? = null

    fun search(query: String) {
        val text = query.trim()
        job?.cancel()
        if (text.isEmpty() || !isCurrent()) {
            clear()
            return
        }
        mutable.value = RoutePlaceSearchState.Loading
        job = scope.launch {
            delay(300)
            val result = try {
                RoutePlaceSearchState.Matches(lookup(text))
            } catch (error: CancellationException) {
                throw error
            } catch (error: RoutePlaceSearchUnavailableException) {
                ensureActive()
                if (isCurrent()) onFailure(error)
                RoutePlaceSearchState.Unavailable
            } catch (error: Exception) {
                ensureActive()
                if (isCurrent()) onFailure(error)
                RoutePlaceSearchState.Failed
            }
            ensureActive()
            if (isCurrent()) {
                mutable.value = result
                onSettled(result)
            }
        }
    }

    fun clear() {
        job?.cancel()
        job = null
        mutable.value = RoutePlaceSearchState.Idle
    }

    fun isSelectable(place: PlannerPlace): Boolean =
        isCurrent() && (state.value as? RoutePlaceSearchState.Matches)?.places?.contains(place) == true
}

internal data class RoutePlaceAddress(
    val coordinate: PlannerCoordinate,
    val feature: String?,
    val number: String?,
    val street: String?,
    // Providers may use either locality or sub-admin area for the city.
    val locality: String?,
    val region: String?,
    val country: String?,
    val fullAddress: String?,
)

internal fun RoutePlaceAddress.asPlace(): PlannerPlace? {
    if (!coordinate.valid) return null
    val house = number?.trim().orEmpty()
    val road = street?.trim().orEmpty()
    val streetAddress = listOf(house, road).filter(String::isNotEmpty).joinToString(" ")
    val firstLine = fullAddress?.substringBefore(',')?.trim()?.takeIf(String::isNotEmpty)
    val featureName = feature?.trim()?.takeIf { it.isNotEmpty() && !it.equals(house, ignoreCase = true) }
    val city = locality?.trim()?.takeIf(String::isNotEmpty)
    val name = when {
        featureName == null || (road.isNotEmpty() && featureName.equals(road, ignoreCase = true)) ->
            streetAddress.ifEmpty { city ?: firstLine ?: return null }
        else -> featureName
    }
    val context = listOf(streetAddress, city, region, country)
        .mapNotNull { it?.trim()?.takeIf(String::isNotEmpty) }
        .filterNot { it.equals(name, ignoreCase = true) }
        .distinctBy { it.lowercase() }
        .joinToString(", ")
        .ifEmpty { fullAddress?.trim()?.takeIf { it.isNotEmpty() && !it.equals(name, ignoreCase = true) } }
    return PlannerPlace(coordinate, name, context)
}

private val coordinateDelimiter = Regex("\\s*,\\s*|\\s+")

internal fun routePlaceFromCoordinateQuery(query: String): PlannerPlace? {
    val components = query.trim().split(coordinateDelimiter)
    if (components.size != 2) return null
    val latitude = components[0].toDoubleOrNull() ?: return null
    val longitude = components[1].toDoubleOrNull() ?: return null
    val point = PlannerCoordinate(latitude, longitude).takeIf { it.valid } ?: return null
    return PlannerPlace(point, "${point.latitude}, ${point.longitude}")
}
