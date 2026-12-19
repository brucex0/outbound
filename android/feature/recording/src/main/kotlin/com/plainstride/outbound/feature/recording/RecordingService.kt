package com.plainstride.outbound.feature.recording

import android.app.Notification
import com.plainstride.outbound.core.data.TodayActionRailPreferences
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Binder
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.content.getSystemService
import dagger.hilt.android.AndroidEntryPoint
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.model.activity.ActivityCompanionType
import java.io.File
import java.util.UUID
import javax.inject.Inject

/** Canonical process owner for recording state, location collection, and recovery journal writes. */
@AndroidEntryPoint
class RecordingService : Service() {
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val permissionState = MutableStateFlow(LocationPermissionState.NOT_REQUESTED)
    private val binder = LocalBinder()
    private lateinit var locationSource: FusedRecordingLocationSource
    private lateinit var autoPauseProbe: AutoPauseProbeSpool
    lateinit var coordinator: RecordingCoordinator
        private set
    @Inject lateinit var journal: RecordingJournal
    @Inject lateinit var wearRecoveries: com.plainstride.outbound.core.data.WearRecoveryRepository
    @Inject lateinit var analytics: ProductAnalytics
    @Inject lateinit var socialRepository: com.plainstride.outbound.feature.social.SocialRepository

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
        locationSource = FusedRecordingLocationSource(applicationContext, permissionState, serviceScope)
        autoPauseProbe = AutoPauseProbeSpool(File(noBackupFilesDir, "recording-probes")) { operation, error ->
            Log.w("RecordingProbe", "probe_${operation}_failed type=${error.javaClass.simpleName}")
        }
        coordinator = RecordingCoordinator(
            journal = journal,
            locationSource = locationSource,
            autoPauseProbe = autoPauseProbe,
            permissionState = permissionState,
            scope = serviceScope,
            analytics = analytics,
            onRunningStartCommitted = { accountId, sessionId ->
                TodayActionRailPreferences(applicationContext, accountId).recordRunningStart(sessionId)
            },
            stepSource = StepDetectorSource(applicationContext),
        )
        WorkoutPresenceController(socialRepository).observe(coordinator.snapshot, serviceScope)
        serviceScope.launch {
            var previousPhone: com.plainstride.outbound.core.model.activity.SessionStateEnvelope? = null
            coordinator.snapshot.collect { snapshot ->
                if (snapshot.sessionId != null && !snapshot.watchOwned) {
                    previousPhone = snapshot.toPhoneProtocol()
                    try { PhoneWearTransport.publish(this@RecordingService, previousPhone!!) }
                    catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                    catch (error: Exception) { android.util.Log.w("RecordingService", "wear_publish failed type=${error.javaClass.simpleName}") }
                }
                if (snapshot.sessionId == null) {
                    previousPhone?.takeIf { it.phase != com.plainstride.outbound.core.model.activity.SessionPhase.FINISHED }?.let { previous ->
                        try { PhoneWearTransport.publish(this@RecordingService, previous.copy(phase = com.plainstride.outbound.core.model.activity.SessionPhase.FINISHED, revision = previous.revision + 1, updatedAtEpochMs = System.currentTimeMillis())) }
                        catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                        catch (error: Exception) { android.util.Log.w("RecordingService", "wear_publish_terminal failed type=${error.javaClass.simpleName}") }
                    }
                    previousPhone = null
                }
                if (snapshot.status != RecordingStatus.IDLE) {
                    getSystemService<NotificationManager>()?.notify(NOTIFICATION_ID, notification(snapshot.status))
                }
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: return START_NOT_STICKY
        // Android requires foreground promotion before asynchronous command handling.
        startAsForeground(RecordingStatus.ACTIVE)
        val commandId = intent.getStringExtra(EXTRA_COMMAND_ID) ?: UUID.randomUUID().toString()
        permissionState.value = intent.permissionStateExtra() ?: permissionState.value
        serviceScope.launch {
            val external = coordinator.snapshot.value
            val remoteCommand = when(action) {
                ACTION_PAUSE, ACTION_PAUSE_AT_GOAL -> com.plainstride.outbound.core.model.activity.SessionProtocolCommand.PAUSE
                ACTION_RESUME -> com.plainstride.outbound.core.model.activity.SessionProtocolCommand.RESUME
                ACTION_FINISH, ACTION_DISCARD -> com.plainstride.outbound.core.model.activity.SessionProtocolCommand.FINISH
                else -> null
            }
            if (external.watchOwned && remoteCommand != null) {
                try {
                    if (action == ACTION_DISCARD) wearRecoveries.skipSession(requireNotNull(external.accountId), requireNotNull(external.sessionId))
                    val command = com.plainstride.outbound.core.model.activity.SessionCommandEnvelope(commandId, requireNotNull(external.sessionId), com.plainstride.outbound.core.model.activity.SessionOwner.WATCH, remoteCommand, external.revision + 1, System.currentTimeMillis())
                    val nodes = com.google.android.gms.wearable.Wearable.getNodeClient(this@RecordingService).connectedNodes.await()
                    if (nodes.isEmpty()) throw java.io.IOException("wear_peer_unavailable")
                    nodes.forEach { com.google.android.gms.wearable.Wearable.getMessageClient(this@RecordingService).sendMessage(it.id, PhoneWearSessionService.COMMAND_PATH, Json.encodeToString(command).encodeToByteArray()).await() }
                } catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
                catch (error: Exception) {
                    android.util.Log.e("RecordingService", "wear_control failed operation=$remoteCommand type=${error.javaClass.simpleName}")
                    kotlinx.coroutines.withContext(Dispatchers.Main) { android.widget.Toast.makeText(this@RecordingService, R.string.recording_watch_control_failed, android.widget.Toast.LENGTH_LONG).show() }
                }
                return@launch
            }
            when (action) {
                ACTION_START -> coordinator.start(
                    commandId = commandId,
                    accountId = intent.requireStringExtra(EXTRA_ACCOUNT_ID),
                    activityKind = intent.activityKindExtra(),
                    isIndoor = intent.getBooleanExtra(EXTRA_IS_INDOOR, false),
                    sessionId = intent.getStringExtra(EXTRA_SESSION_ID) ?: UUID.randomUUID().toString(),
                    companionType = intent.getStringExtra(EXTRA_COMPANION_TYPE)?.let { raw ->
                        runCatching { ActivityCompanionType.valueOf(raw) }.getOrNull()
                    },
                    simulatedRun = BuildConfig.DEBUG && intent.getBooleanExtra(EXTRA_SIMULATED_RUN, false),
                    simulatedRoute = if (BuildConfig.DEBUG && intent.getBooleanExtra(EXTRA_SIMULATED_RUN, false)) {
                        intent.getStringExtra(EXTRA_SIMULATED_ROUTE)?.let { runCatching { Json.decodeFromString<FollowedRouteConfiguration>(it) }.getOrNull() }
                            ?: HarvestRunSimulation.route
                    } else null,
                )
                ACTION_RECOVER -> coordinator.recover(intent.requireStringExtra(EXTRA_ACCOUNT_ID), commandId)
                ACTION_LIVE_OPTIONS -> coordinator.updateLiveOptions(
                    commandId,
                    if (intent.hasExtra("live_voice")) intent.getBooleanExtra("live_voice", false) else null,
                    if (intent.hasExtra("live_goal")) intent.getBooleanExtra("live_goal", false) else null,
                    if (intent.hasExtra("live_goal_handled")) intent.getBooleanExtra("live_goal_handled", false) else null,
                    if (intent.hasExtra("live_ai_coach")) intent.getBooleanExtra("live_ai_coach", false) else null,
                )
                ACTION_PAUSE -> coordinator.pause(commandId)
                ACTION_PAUSE_AT_GOAL -> coordinator.pauseAtGoal(
                    commandId,
                    intent.getDoubleExtra(EXTRA_DISTANCE_GOAL_METERS, Double.NaN).takeIf { it.isFinite() },
                )
                ACTION_RESUME -> coordinator.resume(commandId)
                ACTION_FINISH -> coordinator.finish(commandId)
                ACTION_SAVED -> {
                    coordinator.markSaved(commandId)
                    if (coordinator.snapshot.value.status == RecordingStatus.IDLE) {
                        stopForeground(STOP_FOREGROUND_REMOVE)
                        stopSelf()
                    }
                }
                ACTION_DISCARD -> {
                    coordinator.discard(commandId)
                    if (coordinator.snapshot.value.status == RecordingStatus.IDLE) {
                        stopForeground(STOP_FOREGROUND_REMOVE)
                        stopSelf()
                    }
                }
            }
            // A non-start command may be redelivered after process death before the UI
            // supplies its account-scoped RECOVER command. Do not leave a phantom FGS;
            // the Room journal remains intact for explicit recovery.
            if (coordinator.snapshot.value.status == RecordingStatus.IDLE &&
                action != ACTION_START && action != ACTION_RECOVER
            ) {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        return START_REDELIVER_INTENT
    }

    override fun onDestroy() {
        locationSource.close()
        val recordingJob = serviceScope.coroutineContext.job
        serviceScope.cancel()
        CoroutineScope(Dispatchers.IO).launch {
            recordingJob.join()
            autoPauseProbe.clear()
        }
        super.onDestroy()
    }

    private fun startAsForeground(status: RecordingStatus) {
        ServiceCompat.startForeground(
            this,
            NOTIFICATION_ID,
            notification(status),
            if (Build.VERSION.SDK_INT >= 29) android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0,
        )
    }

    private fun notification(status: RecordingStatus): Notification {
        val isPaused = status == RecordingStatus.PAUSED || status == RecordingStatus.AWAITING_SAVE
        val toggleAction = if (isPaused) ACTION_RESUME else ACTION_PAUSE
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_recording_notification)
            .setContentTitle(getString(R.string.recording_notification_title))
            .setContentText(getString(if (isPaused) R.string.recording_notification_paused else R.string.recording_notification_active))
            .setOngoing(status != RecordingStatus.AWAITING_SAVE)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_WORKOUT)
        if (status != RecordingStatus.AWAITING_SAVE) {
            builder.addAction(
                0,
                getString(if (isPaused) R.string.recording_notification_resume_action else R.string.recording_notification_pause_action),
                commandPendingIntent(toggleAction),
            )
        }
        return builder.build()
    }

    private fun commandPendingIntent(action: String): PendingIntent {
        val intent = Intent(this, RecordingService::class.java)
            .setAction(action)
            .putExtra(EXTRA_COMMAND_ID, UUID.randomUUID().toString())
        return PendingIntent.getService(
            this,
            action.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < 26) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.recording_notification_channel_name),
            NotificationManager.IMPORTANCE_LOW,
        ).apply { description = getString(R.string.recording_notification_channel_description) }
        getSystemService<NotificationManager>()?.createNotificationChannel(channel)
    }

    inner class LocalBinder : Binder() {
        fun service(): RecordingService = this@RecordingService
        fun updatePermission(state: LocationPermissionState) {
            permissionState.value = state
        }
        fun recover(accountId: String, commandId: String) {
            serviceScope.launch { coordinator.recover(accountId, commandId) }
        }
        fun setRunSimulationTimeRate(rate: Int) { serviceScope.launch { coordinator.setRunSimulationTimeRate(rate) } }
        fun adjustRunSimulationSpeed(delta: Double) { serviceScope.launch { coordinator.adjustRunSimulationSpeed(delta) } }
        fun toggleRunSimulationClock() { serviceScope.launch { coordinator.toggleRunSimulationClock() } }
        fun advanceRunSimulation(seconds: Int) { serviceScope.launch { coordinator.advanceRunSimulation(seconds) } }
    }

    companion object {
        private const val CHANNEL_ID = "activity_recording"
        private const val NOTIFICATION_ID = 4_101
        private const val EXTRA_COMMAND_ID = "recording.command_id"
        private const val EXTRA_ACCOUNT_ID = "recording.account_id"
        private const val EXTRA_SESSION_ID = "recording.session_id"
        private const val EXTRA_ACTIVITY_KIND = "recording.activity_kind"
        private const val EXTRA_IS_INDOOR = "recording.is_indoor"
        private const val EXTRA_PERMISSION = "recording.permission"
        private const val EXTRA_COMPANION_TYPE = "recording.companion_type"
        private const val EXTRA_SIMULATED_RUN = "recording.simulated_run"
        private const val EXTRA_SIMULATED_ROUTE = "recording.simulated_route"
        private const val EXTRA_DISTANCE_GOAL_METERS = "recording.distance_goal_meters"
        private const val ACTION_START = "com.plainstride.outbound.recording.START"
        private const val ACTION_RECOVER = "com.plainstride.outbound.recording.RECOVER"
        private const val ACTION_PAUSE = "com.plainstride.outbound.recording.PAUSE"
        private const val ACTION_PAUSE_AT_GOAL = "com.plainstride.outbound.recording.PAUSE_AT_GOAL"
        private const val ACTION_RESUME = "com.plainstride.outbound.recording.RESUME"
        private const val ACTION_FINISH = "com.plainstride.outbound.recording.FINISH"
        private const val ACTION_SAVED = "com.plainstride.outbound.recording.SAVED"
        private const val ACTION_DISCARD = "com.plainstride.outbound.recording.DISCARD"

        fun start(
            context: Context,
            accountId: String,
            activityKind: ActivityKind,
            permission: LocationPermissionState,
            commandId: String = UUID.randomUUID().toString(),
            sessionId: String = UUID.randomUUID().toString(),
            isIndoor: Boolean = false,
            companionType: ActivityCompanionType? = null,
            simulatedRun: Boolean = false,
            simulatedRoute: FollowedRouteConfiguration? = null,
        ) = dispatch(context, ACTION_START, commandId) {
            require((simulatedRun && BuildConfig.DEBUG) || permission == LocationPermissionState.PRECISE || permission == LocationPermissionState.APPROXIMATE) {
                "Location permission must be granted before starting an outdoor recording."
            }
            putExtra(EXTRA_ACCOUNT_ID, accountId)
            putExtra(EXTRA_ACTIVITY_KIND, activityKind.name)
            putExtra(EXTRA_PERMISSION, permission.name)
            putExtra(EXTRA_SESSION_ID, sessionId)
            putExtra(EXTRA_IS_INDOOR, isIndoor)
            companionType?.let { putExtra(EXTRA_COMPANION_TYPE, it.name) }
            if (simulatedRun && BuildConfig.DEBUG) {
                putExtra(EXTRA_SIMULATED_RUN, true)
                putExtra(EXTRA_SIMULATED_ROUTE, Json.encodeToString(simulatedRoute ?: HarvestRunSimulation.route))
            }
        }

        fun recover(
            context: Context,
            accountId: String,
            permission: LocationPermissionState,
            commandId: String = UUID.randomUUID().toString(),
        ) = dispatch(context, ACTION_RECOVER, commandId) {
            putExtra(EXTRA_ACCOUNT_ID, accountId)
            putExtra(EXTRA_PERMISSION, permission.name)
        }

        private const val ACTION_LIVE_OPTIONS = "recording.live_options"
        fun updateLiveOptions(context: Context, commandId: String, voice: Boolean?, goal: Boolean?, handled: Boolean?, aiCoach: Boolean? = null) =
            dispatch(context, ACTION_LIVE_OPTIONS, commandId) {
                voice?.let { putExtra("live_voice", it) }
                aiCoach?.let { putExtra("live_ai_coach", it) }
                goal?.let { putExtra("live_goal", it) }
                handled?.let { putExtra("live_goal_handled", it) }
            }

        fun pause(context: Context, commandId: String = UUID.randomUUID().toString()) =
            dispatch(context, ACTION_PAUSE, commandId)

        fun pauseAtGoal(context: Context, distanceGoalMeters: Double?, commandId: String = UUID.randomUUID().toString()) =
            dispatch(context, ACTION_PAUSE_AT_GOAL, commandId) {
                distanceGoalMeters?.let { putExtra(EXTRA_DISTANCE_GOAL_METERS, it) }
            }

        fun resume(context: Context, commandId: String = UUID.randomUUID().toString()) =
            dispatch(context, ACTION_RESUME, commandId)

        fun finish(context: Context, commandId: String = UUID.randomUUID().toString()) =
            dispatch(context, ACTION_FINISH, commandId)

        fun markSaved(context: Context, commandId: String = UUID.randomUUID().toString()) =
            dispatch(context, ACTION_SAVED, commandId)

        fun discard(context: Context, commandId: String = UUID.randomUUID().toString()) =
            dispatch(context, ACTION_DISCARD, commandId)

        private fun dispatch(
            context: Context,
            action: String,
            commandId: String,
            extras: Intent.() -> Unit = {},
        ) {
            val intent = Intent(context, RecordingService::class.java)
                .setAction(action)
                .putExtra(EXTRA_COMMAND_ID, commandId)
                .apply(extras)
            ContextCompat.startForegroundService(context, intent)
        }
    }
}

private fun Intent.requireStringExtra(key: String): String =
    requireNotNull(getStringExtra(key)) { "Missing required recording command extra: $key" }

private fun Intent.activityKindExtra(): ActivityKind =
    getStringExtra("recording.activity_kind")?.let(ActivityKind::valueOf) ?: ActivityKind.RUNNING

private fun Intent.permissionStateExtra(): LocationPermissionState? =
    getStringExtra("recording.permission")?.let(LocationPermissionState::valueOf)
