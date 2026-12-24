package com.plainstride.outbound.feature.community.planning

import android.content.Context
import android.location.Address
import android.location.Geocoder
import android.os.Build
import java.io.IOException
import java.util.Locale
import java.util.concurrent.FutureTask
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

private const val MATCH_LIMIT = 10
private const val LOOKUP_TIMEOUT_MS = 12_000L

/** Android's native provider owns ranking; the app passes no geographic search bounds. */
internal suspend fun searchAndroidRoutePlaces(context: Context, query: String): List<PlannerPlace> {
    if (query.isBlank()) return emptyList()
    routePlaceFromCoordinateQuery(query)?.let { return listOf(it) }
    val addresses = withTimeoutOrNull(LOOKUP_TIMEOUT_MS) {
        withContext(Dispatchers.IO) {
            if (!Geocoder.isPresent()) throw RoutePlaceSearchUnavailableException()
            Geocoder(context, Locale.getDefault()).globalMatches(query)
        }
    } ?: throw IOException("geocoder_timeout")

    return addresses.mapNotNull { address ->
        if (!address.hasLatitude() || !address.hasLongitude()) return@mapNotNull null
        RoutePlaceAddress(
            coordinate = PlannerCoordinate(address.latitude, address.longitude),
            feature = address.featureName,
            number = address.subThoroughfare,
            street = address.thoroughfare,
            locality = address.locality ?: address.subAdminArea,
            region = address.adminArea,
            country = address.countryName,
            fullAddress = address.getAddressLine(0),
        ).asPlace()
    }.distinct()
}

private suspend fun Geocoder.globalMatches(query: String): List<Address> =
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        suspendCancellableCoroutine { continuation ->
            getFromLocationName(query, MATCH_LIMIT, object : Geocoder.GeocodeListener {
                override fun onGeocode(addresses: MutableList<Address>) = continuation.resume(addresses)

                override fun onError(errorMessage: String?) {
                    // The provider's error message may contain the search text.
                    continuation.resumeWithException(IOException("geocoder_failed"))
                }
            })
        }
    } else {
        suspendCancellableCoroutine { continuation ->
            // A legacy binder call can outlive the lookup's deadline. Don't wait
            // for its thread to return before reporting cancellation or timeout.
            val request = FutureTask {
                try {
                    @Suppress("DEPRECATION")
                    val addresses = getFromLocationName(query, MATCH_LIMIT).orEmpty()
                    continuation.resume(addresses)
                } catch (error: Exception) {
                    continuation.resumeWithException(error)
                }
            }
            continuation.invokeOnCancellation { request.cancel(true) }
            Dispatchers.IO.asExecutor().execute(request)
        }
    }
