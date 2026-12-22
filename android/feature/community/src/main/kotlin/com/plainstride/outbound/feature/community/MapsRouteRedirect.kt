package com.plainstride.outbound.feature.community

import android.util.Log
import java.io.IOException
import java.net.URI
import java.net.URISyntaxException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response

internal data class MapsRedirectResponse(val status: Int, val destination: String?)

internal class MapsRouteRedirect(
    private val request: suspend (URI, String) -> MapsRedirectResponse = ::requestMapsRedirect,
) {
    suspend fun expand(initial: MapsRouteLink): MapsRouteLink {
        var current = initial
        val visited = mutableSetOf<URI>()
        repeat(5) {
            if (!current.isShort) return current
            if (!visited.add(current.uri)) redirectFailure("cycle")
            val apple = current.provider == MapsLinkProvider.APPLE_MAPS
            val response = try {
                val first = request(current.uri, if (apple) "GET" else "HEAD")
                if (!apple && (first.status in 200..299 || first.status in setOf(403, 405, 501))) {
                    request(current.uri, "GET")
                } else first
            } catch (error: IOException) {
                Log.w("PlainstrideRoutes", "maps_redirect failed type=${error.javaClass.simpleName}")
                throw MapsLinkException(MapsLinkProblem.REDIRECT)
            }
            if (response.status !in setOf(301, 302, 303, 307, 308)) redirectFailure("status_${response.status}")
            val destination = response.destination ?: redirectFailure("missing_location")
            if (destination.length > 16_384) redirectFailure("location_too_long")
            val next = try {
                MapsRouteLink.identify(current.uri.resolve(URI(destination)).toString())
            } catch (_: URISyntaxException) { null }
            current = next?.takeIf { it.provider == initial.provider } ?: redirectFailure("unsupported_target")
        }
        if (!current.isShort) return current
        redirectFailure("hop_limit")
    }

    private fun redirectFailure(reason: String): Nothing {
        Log.w("PlainstrideRoutes", "maps_redirect failed reason=$reason")
        throw MapsLinkException(MapsLinkProblem.REDIRECT)
    }
}

// A Maps redirect must not inherit the authenticated API client's headers, cookies, or redirects.
private val redirectClient = OkHttpClient.Builder()
    .followRedirects(false)
    .followSslRedirects(false)
    .callTimeout(10, TimeUnit.SECONDS)
    .build()

private suspend fun requestMapsRedirect(uri: URI, method: String): MapsRedirectResponse =
    suspendCancellableCoroutine { continuation ->
        val call = redirectClient.newCall(Request.Builder().url(uri.toString()).method(method, null).build())
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (continuation.isActive) continuation.resumeWithException(e)
            }

            override fun onResponse(call: Call, response: Response) {
                response.use {
                    if (continuation.isActive) continuation.resume(MapsRedirectResponse(it.code, it.header("Location")))
                }
            }
        })
    }
