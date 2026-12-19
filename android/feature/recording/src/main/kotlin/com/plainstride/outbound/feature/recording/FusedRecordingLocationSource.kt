package com.plainstride.outbound.feature.recording

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.os.Looper
import android.util.Log
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await

/**
 * Thin platform adapter. Permission requests remain an Activity/UI responsibility;
 * this source only reacts to the externally supplied permission state.
 */
class FusedRecordingLocationSource(
    context: Context,
    private val permissionState: StateFlow<LocationPermissionState>,
    private val scope: CoroutineScope,
    private val client: FusedLocationProviderClient =
        LocationServices.getFusedLocationProviderClient(context.applicationContext),
) {
    private val _samples = MutableSharedFlow<RecordedLocationSample>(
        extraBufferCapacity = 32,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )
    val samples: SharedFlow<RecordedLocationSample> = _samples

    private val lifecycleLock = Any()
    private var permissionJob: Job? = null
    private var closed = false

    fun start(): Unit = synchronized(lifecycleLock) {
        if (closed || permissionJob?.isActive == true) return@synchronized
        val job = scope.launch(start = CoroutineStart.LAZY) {
            permissionState.collectLatest { state ->
                if (state == LocationPermissionState.PRECISE || state == LocationPermissionState.APPROXIMATE) {
                    collectLocations(state)
                }
            }
        }
        permissionJob = job
        job.start()
    }

    fun stop() = synchronized(lifecycleLock) {
        permissionJob?.cancel()
        permissionJob = null
    }

    fun close() = synchronized(lifecycleLock) {
        closed = true
        stop()
    }

    @SuppressLint("MissingPermission")
    private suspend fun collectLocations(permission: LocationPermissionState) {
        val registration = currentCoroutineContext().job
        val callback = object : LocationCallback() {
            override fun onLocationResult(result: LocationResult) {
                synchronized(lifecycleLock) {
                    if (registration.isActive) result.locations.forEach { _samples.tryEmit(it.toRecordingSample()) }
                }
            }
        }
        val priority = if (permission == LocationPermissionState.PRECISE) {
            Priority.PRIORITY_HIGH_ACCURACY
        } else {
            Priority.PRIORITY_BALANCED_POWER_ACCURACY
        }
        val request = LocationRequest.Builder(priority, 1_000L)
            .setMinUpdateIntervalMillis(500L)
            .setMinUpdateDistanceMeters(0f) // Stops still need observations; route filtering removes jitter.
            .setWaitForAccurateLocation(permission == LocationPermissionState.PRECISE)
            .build()
        try {
            registration.ensureActive()
            client.requestLocationUpdates(request, callback, Looper.getMainLooper())
                .addOnSuccessListener {
                    if (!registration.isActive) removeUpdates(callback)
                }
                .await()
            awaitCancellation()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            Log.w(TAG, "location_register_failed type=${error.javaClass.simpleName}")
        } finally {
            removeUpdates(callback)
        }
    }

    private fun removeUpdates(callback: LocationCallback) {
        try {
            client.removeLocationUpdates(callback).addOnFailureListener { error ->
                Log.w(TAG, "location_remove_failed type=${error.javaClass.simpleName}")
            }
        } catch (error: Exception) {
            Log.w(TAG, "location_remove_failed type=${error.javaClass.simpleName}")
        }
    }

    private companion object {
        const val TAG = "RecordingLocation"
    }
}

private fun Location.toRecordingSample() = RecordedLocationSample(
    latitude = latitude,
    longitude = longitude,
    altitudeMeters = if (hasAltitude()) altitude else null,
    horizontalAccuracyMeters = if (hasAccuracy()) accuracy.toDouble() else Double.POSITIVE_INFINITY,
    verticalAccuracyMeters = if (android.os.Build.VERSION.SDK_INT >= 26 && hasVerticalAccuracy()) {
        verticalAccuracyMeters.toDouble()
    } else null,
    speedMetersPerSecond = if (hasSpeed()) speed.toDouble() else null,
    speedAccuracyMetersPerSecond = if (android.os.Build.VERSION.SDK_INT >= 26 && hasSpeedAccuracy()) {
        speedAccuracyMetersPerSecond.toDouble()
    } else null,
    capturedAtEpochMilliseconds = time,
    capturedAtElapsedRealtimeNanos = elapsedRealtimeNanos,
)
