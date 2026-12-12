package com.plainstride.outbound.feature.recording

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.ExperimentalCoroutinesApi
import com.plainstride.outbound.core.model.activity.ActivityCompanionType
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Lifecycle-neutral UI gateway; a ViewModel can connect/disconnect without owning recording. */
@OptIn(ExperimentalCoroutinesApi::class)
class RecordingSessionClient(context: Context) : AutoCloseable {
    private val appContext = context.applicationContext
    private val coordinator = MutableStateFlow<RecordingCoordinator?>(null)
    private var bound = false
    private var pendingRecovery: PendingRecovery? = null

    val snapshots: Flow<RecordingSnapshot> = coordinator.filterNotNull().flatMapLatest { it.snapshot }
    val simulationSnapshots: Flow<RecordingSnapshot> = coordinator.filterNotNull().flatMapLatest { it.simulationSnapshots }
    val events: Flow<RecordingEvent> = coordinator.flatMapLatest { it?.events ?: emptyFlow() }

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            lastBinder = service as? RecordingService.LocalBinder
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            lastBinder = null
        }
    }

    fun connect(): Boolean {
        if (bound) return true
        bound = appContext.bindService(
            Intent(appContext, RecordingService::class.java),
            connection,
            Context.BIND_AUTO_CREATE,
        )
        return bound
    }

    suspend fun currentSnapshot(): RecordingSnapshot = kotlinx.coroutines.withTimeout(10_000) { coordinator.filterNotNull().first().snapshot.value }

    suspend fun mirrorWatch(state: com.plainstride.outbound.core.model.activity.SessionStateEnvelope, accountId: String) {
        kotlinx.coroutines.withTimeout(10_000) { coordinator.filterNotNull().first().mirrorWatch(state, accountId) }
    }

    fun updatePermission(state: LocationPermissionState) {
        // Permission state stays outside the service and is pushed in after each UI permission result.
        lastBinder?.updatePermission(state)
    }

    fun start(
        accountId: String,
        activityKind: ActivityKind,
        permission: LocationPermissionState,
        commandId: String,
        isIndoor: Boolean = false,
        companionType: ActivityCompanionType? = null,
        simulatedRun: Boolean = false,
        simulatedRoute: FollowedRouteConfiguration? = null,
    ) = RecordingService.start(appContext, accountId, activityKind, permission, commandId, isIndoor = isIndoor, companionType = companionType, simulatedRun = simulatedRun, simulatedRoute = simulatedRoute)

    fun recover(
        accountId: String,
        permission: LocationPermissionState,
        commandId: String,
    ) {
        pendingRecovery = PendingRecovery(accountId, permission, commandId)
        deliverPendingRecovery()
    }

    fun pause(commandId: String) = RecordingService.pause(appContext, commandId)
    fun updateLiveOptions(commandId: String, voice: Boolean? = null, goal: Boolean? = null, handled: Boolean? = null, aiCoach: Boolean? = null) =
        RecordingService.updateLiveOptions(appContext, commandId, voice, goal, handled, aiCoach)

    fun pauseAtGoal(distanceGoalMeters: Double?, commandId: String) = RecordingService.pauseAtGoal(appContext, distanceGoalMeters, commandId)
    fun resume(commandId: String) = RecordingService.resume(appContext, commandId)
    fun finish(commandId: String) = RecordingService.finish(appContext, commandId)
    fun discard(commandId: String) = RecordingService.discard(appContext, commandId)

    fun markSaved(commandId: String) = RecordingService.markSaved(appContext, commandId)
    fun setRunSimulationTimeRate(rate: Int) = lastBinder?.setRunSimulationTimeRate(rate)
    fun adjustRunSimulationSpeed(deltaKilometersPerHour: Double) = lastBinder?.adjustRunSimulationSpeed(deltaKilometersPerHour)
    fun toggleRunSimulationClock() = lastBinder?.toggleRunSimulationClock()
    fun advanceRunSimulation(seconds: Int) = lastBinder?.advanceRunSimulation(seconds)

    override fun close() {
        if (bound) appContext.unbindService(connection)
        bound = false
        coordinator.value = null
        lastBinder = null
    }

    private var lastBinder: RecordingService.LocalBinder? = null
        set(value) {
            field = value
            coordinator.value = value?.service()?.coordinator
            deliverPendingRecovery()
        }

    private fun deliverPendingRecovery() {
        val binder = lastBinder ?: return
        val pending = pendingRecovery ?: return
        binder.updatePermission(pending.permission)
        binder.recover(pending.accountId, pending.commandId)
        pendingRecovery = null
    }

    private data class PendingRecovery(
        val accountId: String,
        val permission: LocationPermissionState,
        val commandId: String,
    )
}
