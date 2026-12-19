package com.plainstride.outbound.feature.recording

import com.plainstride.outbound.core.data.AccountConfigurationStore
import com.plainstride.outbound.core.data.AccountConfigurationValue
import com.plainstride.outbound.core.data.AccountLaunchPreference
import android.content.Context
import android.util.Log
import android.media.ExifInterface
import java.io.File
import java.security.MessageDigest
import java.time.Instant
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import java.util.UUID
import java.util.Locale
import java.text.SimpleDateFormat
import javax.inject.Inject
import kotlinx.serialization.encodeToString
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.data.ActivityMediaStore
import com.plainstride.outbound.core.data.ActivityRepository
import com.plainstride.outbound.core.data.ActivitySyncScheduler
import com.plainstride.outbound.core.data.RecordedActivityDraft
import com.plainstride.outbound.core.data.RecordedActivityFactory
import com.plainstride.outbound.core.data.RecordedTrackPointDraft
import com.plainstride.outbound.core.model.activity.ActivityCompanionType
import com.plainstride.outbound.core.model.activity.ActivityPhoto
import com.plainstride.outbound.core.model.activity.ActivityReflection
import com.plainstride.outbound.core.model.activity.ActivityType
import com.plainstride.outbound.core.model.activity.SavedActivity
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.core.model.activity.WorkoutCalorieEstimator
import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.PlanningApiService
import com.plainstride.outbound.core.network.WorkoutFeedbackRequest
import kotlinx.serialization.json.Json
import kotlinx.coroutines.withTimeoutOrNull

enum class RecordingPhotoCapture { IN_APP, SYSTEM_CAMERA }

data class RecordingUiState(
    val launch: RecordingLaunchConfiguration = RecordingLaunchConfiguration(),
    val mode: RecordingSurfaceMode = RecordingSurfaceMode.MAP,
    val countdown: Int? = null,
    val countdownVoiceReady: Boolean = false,
    val reflection: ReflectionChoice? = null,
    val sessionEffortRating: Int? = null,
    val continuationCapacity: ContinuationCapacity? = null,
    val photoPaths: List<String> = emptyList(),
    val importedPhotoPaths: Set<String> = emptySet(),
    val showFinishConfirmation: Boolean = false,
    val showDiscardConfirmation: Boolean = false,
    val startRequested: Boolean = false,
    val saving: Boolean = false,
    val discarding: Boolean = false,
    val participants: List<com.plainstride.outbound.core.model.activity.GroupActivityParticipant> = emptyList(),
    val pendingPhotoCapture: RecordingPhotoCapture? = null,
) {
    val pendingMedia: Boolean get() = pendingPhotoCapture != null
}

data class RecordedActivitySaveResult(
    val saved: Boolean,
    val photoAlbumExport: ActivityPhotoAlbumExportResult? = null,
    val activity: SavedActivity? = null,
)

@HiltViewModel
class RecordingViewModel @Inject constructor(
    @param:ApplicationContext private val context: Context,
    private val analytics: ProductAnalytics,
    private val appReviewPolicy: com.plainstride.outbound.core.data.AppReviewRequestPolicy,
    private val groups: com.plainstride.outbound.core.data.GroupActivityRepository,
    private val activities: ActivityRepository,
    private val media: ActivityMediaStore,
    private val syncScheduler: ActivitySyncScheduler,
    private val voice: RecordingVoiceCoordinator,
    private val planningApi: PlanningApiService,
    private val accessTokens: AccessTokenProvider,
    private val database: com.plainstride.outbound.core.database.PlainstrideDatabase,
) : ViewModel() {
    private val photoAlbumExporter = ActivityPhotoAlbumExporter(context)
    private val launchJson=Json{ignoreUnknownKeys=true;explicitNulls=false}
    private val client = RecordingSessionClient(context).apply { connect() }
    private val mutableState = MutableStateFlow(RecordingUiState())
    val state: StateFlow<RecordingUiState> = mutableState.asStateFlow()
    val snapshot: StateFlow<RecordingSnapshot> = client.snapshots.stateIn(
        viewModelScope,
        SharingStarted.WhileSubscribed(5_000),
        RecordingSnapshot(),
    )
    private var recoveryAccountId: String? = null
    private var preparingCountdown = false
    private var savedSessionCompleted = false
    private val mutableStartLocation = MutableStateFlow<android.location.Location?>(null)
    val startLocationUpdates = mutableStartLocation.asStateFlow()
    private var startLocation: android.location.Location?
        get() = mutableStartLocation.value
        set(value) { mutableStartLocation.value = value }
    fun updateStartLocation(location: android.location.Location) {
        val age = android.os.SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos
        if (!location.hasAccuracy() || location.accuracy > 80f || age !in 0..15_000_000_000L) return
        val current = recentStartLocation()
        if (current != null) {
            if (location.elapsedRealtimeNanos < current.elapsedRealtimeNanos) return
            val currentAge = android.os.SystemClock.elapsedRealtimeNanos() - current.elapsedRealtimeNanos
            // Keep a fresh, more accurate fix when the difference is within
            // uncertainty, but follow meaningful movement rather than freezing
            // the map at an older position with a smaller accuracy radius.
            val movedBeyondUncertainty = current.distanceTo(location) > maxOf(25f, current.accuracy + location.accuracy)
            if (currentAge <= 10_000_000_000L && current.accuracy < location.accuracy && !movedBeyondUncertainty) return
        }
        startLocation = android.location.Location(location)
    }
    fun hasAccurateStartLocation(): Boolean {
        val location = recentStartLocation() ?: return false
        val age = android.os.SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos
        return location.accuracy <= 25f && age <= 10_000_000_000L
    }
    fun startWarmupRefreshDelayMillis(): Long {
        val location = recentStartLocation() ?: return 250L
        val ageMillis = (android.os.SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos) / 1_000_000L
        return (10_000L - ageMillis).coerceIn(250L, 10_000L)
    }
    fun trackStartWarmupResult() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(
        AnalyticsProperty.Feature to "adaptive_start_location_warmup",
        AnalyticsProperty.Result to when {
            hasAccurateStartLocation() -> "accurate"
            hasRecentStartLocation() -> "usable"
            else -> "unavailable"
        },
    )))
    fun recentStartLocation(): android.location.Location? = startLocation?.takeIf { hasRecentStartLocation() }
    fun hasRecentStartLocation(): Boolean {
        val location = startLocation ?: return false
        val age = android.os.SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos
        return location.hasAccuracy() && location.accuracy <= 80f && age in 0..15_000_000_000L
    }
    fun warmStartVoice() = viewModelScope.launch {
        try { voice.prepare() } catch (error: kotlinx.coroutines.CancellationException) {
            throw error
        } catch (error: Exception) {
            logError("start_voice_warmup_failed type=${error.javaClass.simpleName}")
        }
    }
    private var liveGroupSharing = false
    private var startedWithGroup = false
    fun setLiveGroupSharing(enabled: Boolean) { liveGroupSharing = enabled }
    private var didAutoPauseAtGoal = false
    private var routeBeforeSimulation: FollowedRouteConfiguration? = null
    private var presentationUnitSystem = MeasurementUnitSystem.metric
    val voiceListening: StateFlow<Boolean> = voice.listening
    init {
        voice.observe(viewModelScope, snapshot = { snapshot.value }, ::pause, ::resume, ::requestFinish, speechEnabled = { snapshot.value.liveVoiceGuideEnabled ?: mutableState.value.launch.voiceGuideEnabled })
        viewModelScope.launch {
            var registeredSession: String? = null
            var rememberedSession: String? = null
            var persistedLaunchSession: String? = null
            var restoredLaunchSession: String? = null
            snapshot.collect { value ->
                if(value.recovered && value.accountId == AccountConfigurationStore.accountId && value.sessionId != null && restoredLaunchSession != value.sessionId && !mutableState.value.startRequested) {
                    restoredLaunchSession=value.sessionId
                    val launch = readActiveLaunch(value) ?: if (value.watchOwned) RecordingLaunchConfiguration(activityKind = value.activityKind, indoor = value.isIndoor, entrySource = "wear") else mutableState.value.launch
                    mutableState.value = mutableState.value.copy(launch = launch.copy(indoor = value.isIndoor, activityKind = value.activityKind))
                }
                if (value.status == RecordingStatus.ACTIVE && value.accountId == AccountConfigurationStore.accountId && mutableState.value.startRequested && persistedLaunchSession != value.sessionId) {
                    persistedLaunchSession=value.sessionId
                    persistActiveLaunch(mutableState.value.launch, value.accountId)
                }
                if (value.status == RecordingStatus.ACTIVE && !value.recovered && mutableState.value.startRequested && rememberedSession != value.sessionId) {
                    rememberedSession = value.sessionId
                    rememberStartedConfiguration()
                }
                val event = mutableState.value.launch.activityEventId
                if (value.status == RecordingStatus.AWAITING_SAVE && event != null) {
                    val preferences = context.getSharedPreferences("group_recording_${value.accountId}", Context.MODE_PRIVATE)
                    val completed = preferences.getStringSet("completed_events", emptySet()).orEmpty() + event
                    preferences.edit().putStringSet("completed_events", completed).remove("selected_event").apply()
                }
                if (value.status == RecordingStatus.ACTIVE && event != null && registeredSession != value.sessionId) {
                    registeredSession = value.sessionId
                    groups.enqueueStart(event)
                    viewModelScope.launch { groups.flush() }
                }
            }
        }
    }
    private fun rememberStartedConfiguration() {
        val launch = mutableState.value.launch
        if (launch.plannedWorkoutId != null || launch.standaloneWorkoutId != null || launch.raceIntent != null || launch.goal.type == RecordingGoalType.WORKOUT) return
        if (snapshot.value.accountId != AccountConfigurationStore.accountId) return
        val sport = when (launch.activityKind) {
            ActivityKind.RUNNING -> "run"; ActivityKind.WALKING -> "walk"; ActivityKind.HIKING -> "hike"
            ActivityKind.CYCLING -> "bike"; ActivityKind.SWIMMING -> "swim"
        }
        val mode = launch.goal.type.name.lowercase()
        val old = AccountConfigurationStore.record("launch/$sport")?.value?.launch ?: AccountLaunchPreference()
        val history = (old.goalModeStartHistory + mode).takeLast(3)
        val preference = old.copy(
            preferredGoalModeRawValue = if (history.size == 3 && history.all { it == mode }) mode else old.preferredGoalModeRawValue,
            goalModeStartHistory = history,
            distanceMeters = launch.goal.targetDistanceMeters?.takeIf { it.isFinite() && it > 0 } ?: old.distanceMeters,
            timeSeconds = launch.goal.targetDurationSeconds?.takeIf { it in 1..Int.MAX_VALUE.toLong() }?.toInt() ?: old.timeSeconds,
            calories = launch.goal.targetCalories?.takeIf { it > 0 } ?: old.calories,
        )
        AccountConfigurationStore.set("launch/lastSport", AccountConfigurationValue(selection = sport))
        AccountConfigurationStore.set("launch/$sport", AccountConfigurationValue(launch = preference))
    }

    fun attachGroupActivity(eventId: String, eventTitle: String) {
        if (snapshot.value.status !in setOf(RecordingStatus.ACTIVE, RecordingStatus.PAUSED)) return
        if (mutableState.value.launch.activityEventId != null) return
        val launch = mutableState.value.launch.copy(activityEventId = eventId, activityEventTitle = eventTitle)
        mutableState.value = mutableState.value.copy(launch = launch)
        startedWithGroup = true
        persistActiveLaunch(launch)
        groups.enqueueStart(eventId)
        viewModelScope.launch { groups.flush(); refreshGroupParticipants() }
        analytics.record(AnalyticsEvent("group_activity_recording_selection_changed", mapOf(AnalyticsProperty.SelectionType to "joined", AnalyticsProperty.EntrySource to "group_activity")))
    }

    suspend fun refreshGroupParticipants(): Boolean {
        val event = mutableState.value.launch.activityEventId ?: return false
        val detail = groups.detail(event) ?: return false
        if (mutableState.value.launch.activityEventId != event) return false
        mutableState.value = mutableState.value.copy(participants = detail.participants)
        return true
    }
    suspend fun flushGroupParticipation() = groups.flush()
    fun trackGroupPresenceViewed() = analytics.record(AnalyticsEvent("group_activity_presence_viewed", mapOf(
        AnalyticsProperty.ParticipantCountBucket to photoCountBucket(mutableState.value.participants.size)
    )))
    fun listen(permissionGranted: Boolean) = voice.listen(permissionGranted)

    fun configure(configuration: RecordingLaunchConfiguration, unitSystem: MeasurementUnitSystem = MeasurementUnitSystem.metric) {
        if (mutableState.value.startRequested) return
        presentationUnitSystem = unitSystem
        val isDebugRouteTestLaunch = BuildConfig.DEBUG && RouteTestMode.enabled &&
            configuration.followedRoute != null
        val restored = readActiveLaunch(snapshot.value)
        // Restore only the immutable launch belonging to this account's exact active session.
        // A fresh setup never inherits a route or goal from a previous recording.
        val base = restored ?: configuration
        val audioPreferences = com.plainstride.outbound.core.model.activity.ActivityAudioPreferences(context)
        val effective = base.copy(
            voiceGuideEnabled = audioPreferences.voiceEnabled,
            aiCoachEnabled = audioPreferences.aiCoachEnabled,
            autoStopAtGoal = if (restored != null) base.autoStopAtGoal == true else
                configuration.autoStopAtGoal ?: context.getSharedPreferences("today_display", Context.MODE_PRIVATE).getBoolean("auto_stop_at_goal", false),
            // This is a navigation-time decision from Today, not a persisted setup preference.
            startImmediately = configuration.startImmediately,
            simulatedRunEnabled = BuildConfig.DEBUG && if (base.followedRoute != null) RouteTestMode.enabled else base.simulatedRunEnabled,
            followedRoute = base.followedRoute,
        )
        mutableState.value = if (savedSessionCompleted && snapshot.value.status == RecordingStatus.IDLE) {
            savedSessionCompleted = false
            RecordingUiState(launch = effective)
        } else mutableState.value.copy(launch = effective)
        if (isDebugRouteTestLaunch) analytics.record(AnalyticsEvent("activity_configuration_changed", mapOf(
            AnalyticsProperty.ChangeType to "route_test_mode",
            AnalyticsProperty.SelectionType to "enabled",
        )))
        debugLog("configure source=${effective.entrySource} direct=${configuration.startImmediately} restoredApplied=${restored != null} requestedVoice=${configuration.voiceGuideEnabled} restoredVoice=${restored?.voiceGuideEnabled} effectiveVoice=${effective.voiceGuideEnabled}")
        if (!effective.startImmediately) analytics.record(AnalyticsEvent("activity_setup_viewed", mapOf(
                AnalyticsProperty.Source to effective.entrySource,
                AnalyticsProperty.ActivityType to effective.activityKind.name.lowercase(),
                AnalyticsProperty.GoalType to (if (effective.raceIntent != null) "race" else effective.goal.type.name.lowercase()),
                AnalyticsProperty.UnitSystem to unitSystem.name,
            )))
    }

    suspend fun beginCountdown() {
        if (preparingCountdown || mutableState.value.countdown != null || mutableState.value.startRequested || snapshot.value.status != RecordingStatus.IDLE) {
            debugLog("countdown_begin_skipped preparing=$preparingCountdown countdown=${mutableState.value.countdown != null} startRequested=${mutableState.value.startRequested} status=${snapshot.value.status}")
            return
        }
        preparingCountdown = true
        val voiceGuideEnabled = mutableState.value.launch.voiceGuideEnabled
        debugLog("countdown_begin voiceEnabled=$voiceGuideEnabled indoor=${mutableState.value.launch.indoor} source=${mutableState.value.launch.entrySource}")
        try {
            // Start immediately; local preparation is background work, never a recording gate.
            val voiceReady = voiceGuideEnabled && voice.isCountdownReady()
            if (voiceGuideEnabled && !voiceReady) warmStartVoice()
            debugLog("countdown_voice_ready enabled=$voiceGuideEnabled ready=$voiceReady")
            if (voiceGuideEnabled && !voiceReady) {
                android.widget.Toast.makeText(context, R.string.recording_countdown_voice_unavailable, android.widget.Toast.LENGTH_LONG).show()
            }
            if (mutableState.value.startRequested || snapshot.value.status != RecordingStatus.IDLE) return
            mutableState.value = mutableState.value.copy(countdown = 3, countdownVoiceReady = voiceReady)
            if (voiceGuideEnabled) analytics.record(AnalyticsEvent(
                "activity_countdown_voice_prepared",
                mapOf(AnalyticsProperty.Result to if (voiceReady) "success" else "unavailable"),
            ))
        } finally {
            preparingCountdown = false
        }
    }

    fun updateCountdown(value: Int) { mutableState.value = mutableState.value.copy(countdown = value) }

    fun cancelCountdown() {
        voice.stopSpeech()
        clearCountdown()
    }

    fun clearCountdown() {
        mutableState.value = mutableState.value.copy(countdown = null, countdownVoiceReady = false)
    }

    fun start(accountId: String, permission: LocationPermissionState) {
        val launch = mutableState.value.launch
        startedWithGroup = liveGroupSharing || launch.activityEventId != null
        didAutoPauseAtGoal = false
        mutableState.value = mutableState.value.copy(startRequested = true, countdown = null, countdownVoiceReady = false)
        persistActiveLaunch(launch, accountId)
        client.start(
            accountId,
            launch.activityKind,
            permission,
            newCommandId(),
            isIndoor = launch.indoor,
            companionType = launch.companionType,
            simulatedRun = BuildConfig.DEBUG && launch.simulatedRunEnabled,
            simulatedRoute = launch.followedRoute,
        )
        analytics.record(AnalyticsEvent("activity_started", mapOf(
            AnalyticsProperty.Source to launch.entrySource,
            AnalyticsProperty.ActivityType to launch.activityKind.name.lowercase(),
            AnalyticsProperty.GoalType to (if (launch.raceIntent != null) "race" else launch.goal.type.name.lowercase()),
            AnalyticsProperty.Permission to permission.name.lowercase(),
            AnalyticsProperty.GroupRunEnabled to startedWithGroup,
            AnalyticsProperty.VoiceGuideEnabled to launch.voiceGuideEnabled,
            AnalyticsProperty.AICoachEnabled to (launch.activityKind == ActivityKind.RUNNING && launch.aiCoachEnabled),
            AnalyticsProperty.AutoPauseEnabled to (!launch.indoor && AutoPauseDefaults.enabled(launch.activityKind)),
            AnalyticsProperty.AutoStopAtGoal to (launch.supportsPauseAtGoal && launch.autoStopAtGoal == true),
            AnalyticsProperty.DogCompanionEnabled to (launch.companionType != null),
            AnalyticsProperty.UnitSystem to presentationUnitSystem.name,
        )))
    }

    fun recover(accountId: String, permission: LocationPermissionState) {
        if (recoveryAccountId == accountId) return
        recoveryAccountId = accountId
        client.recover(accountId, permission, newCommandId())
    }
    fun updatePermission(permission: LocationPermissionState) = client.updatePermission(permission)
    fun setPauseAtGoalEnabled(enabled: Boolean) {
        val current = mutableState.value.launch
        context.getSharedPreferences("today_display", Context.MODE_PRIVATE)
            .edit().putBoolean("auto_stop_at_goal", enabled).apply()
        mutableState.value = mutableState.value.copy(launch = current.copy(autoStopAtGoal = enabled))
        analytics.record(AnalyticsEvent("activity_configuration_changed", mapOf(
            AnalyticsProperty.ChangeType to "auto_stop_at_goal",
            AnalyticsProperty.SelectionType to if (enabled) "enabled" else "disabled",
            AnalyticsProperty.ActivityType to current.activityKind.name.lowercase(),
        )))
    }
    fun setLiveOption(option: String, enabled: Boolean, goalAlreadyReached: Boolean = false) {
        if (option == "ai_coach") com.plainstride.outbound.core.model.activity.ActivityAudioPreferences(context).aiCoachEnabled = enabled
        if (option == "voice_guide" && !enabled) voice.stopSpeech()
        client.updateLiveOptions(newCommandId(),
            voice = enabled.takeIf { option == "voice_guide" },
            aiCoach = enabled.takeIf { option == "ai_coach" },
            goal = enabled.takeIf { option == "auto_stop_at_goal" },
            handled = true.takeIf { option == "auto_stop_at_goal" && enabled && goalAlreadyReached },
        )
        analytics.record(AnalyticsEvent("activity_configuration_changed", mapOf(
            AnalyticsProperty.ChangeType to option,
            AnalyticsProperty.SelectionType to if (enabled) "enabled" else "disabled",
            AnalyticsProperty.SourceType to "live_workout",
            AnalyticsProperty.ActivityType to snapshot.value.activityKind.name.lowercase(),
        )))
    }
    fun pause() = client.pause(newCommandId())
    fun resume() = client.resume(newCommandId())
    fun requestFinish() { mutableState.value = mutableState.value.copy(showFinishConfirmation = true) }
    fun pauseAtGoal(distanceGoalMeters: Double?) {
        if (!mutableState.value.launch.supportsPauseAtGoal) return
        if (didAutoPauseAtGoal || (snapshot.value.livePauseAtGoalEnabled ?: mutableState.value.launch.autoStopAtGoal) != true || snapshot.value.goalPauseHandled || snapshot.value.status != RecordingStatus.ACTIVE) return
        didAutoPauseAtGoal = true
        client.pauseAtGoal(distanceGoalMeters, newCommandId())
    }
    fun cancelFinish() { mutableState.value = mutableState.value.copy(showFinishConfirmation = false) }
    fun finish() {
        if (mutableState.value.pendingMedia) return
        mutableState.value = mutableState.value.copy(showFinishConfirmation = false)
        mutableState.value = mutableState.value.copy(launch = mutableState.value.launch.copy(simulatedRunEnabled = false))
        client.finish(newCommandId())
        val current = snapshot.value
        analytics.record(AnalyticsEvent("activity_finished", mapOf(
            AnalyticsProperty.ActivityType to current.activityKind.name.lowercase(),
            AnalyticsProperty.MovingTimeMethod to "gps_observations_v2",
            AnalyticsProperty.ElapsedDurationBucket to durationBucket(((current.recordedAtEpochMilliseconds - (current.startedAtEpochMilliseconds ?: current.recordedAtEpochMilliseconds)) / 1000).coerceAtLeast(current.movingSeconds)),
            AnalyticsProperty.DurationBucket to durationBucket(current.movingSeconds),
            AnalyticsProperty.DistanceBucket to distanceBucket(current.distanceMeters),
        )))
    }
    fun requestDiscard() {
        mutableState.value = mutableState.value.copy(showDiscardConfirmation = true)
        val current = snapshot.value
        analytics.record(AnalyticsEvent("activity_discard_prompted", mapOf(
            AnalyticsProperty.DurationBucket to durationBucket(current.elapsedSeconds),
            AnalyticsProperty.DistanceBucket to distanceBucket(current.distanceMeters),
            AnalyticsProperty.PhotoCountBucket to photoCountBucket(mutableState.value.photoPaths.size),
        )))
    }
    fun cancelDiscard() { mutableState.value = mutableState.value.copy(showDiscardConfirmation = false) }
    suspend fun discard(): Boolean {
        if (mutableState.value.discarding) return false
        mutableState.value = mutableState.value.copy(showDiscardConfirmation = false, discarding = true)
        client.discard(newCommandId())
        val discarded = withTimeoutOrNull(5_000) {
            snapshot.first { it.status == RecordingStatus.IDLE }
        } != null
        if (!discarded) {
            mutableState.value = mutableState.value.copy(discarding = false, showDiscardConfirmation = true)
            return false
        }
        mutableState.value.launch.activityEventId?.let { groups.enqueueDiscard(it); viewModelScope.launch { groups.flush() } }
        val finishedSnapshot = snapshot.value
        analytics.record(AnalyticsEvent("activity_discarded", mapOf(
            AnalyticsProperty.DurationBucket to durationBucket(finishedSnapshot.elapsedSeconds),
            AnalyticsProperty.DistanceBucket to distanceBucket(finishedSnapshot.distanceMeters),
            AnalyticsProperty.PhotoCountBucket to photoCountBucket(mutableState.value.photoPaths.size),
        )))
        mutableState.value = RecordingUiState(launch = mutableState.value.launch)
        clearLaunch()
        return true
    }

    suspend fun playCountdownBeat(value: Int, minimumBeatMilliseconds: Long) =
        voice.playCountdownBeat(value, minimumBeatMilliseconds)
    fun setMode(mode: RecordingSurfaceMode) {
        val current = mutableState.value
        if (current.pendingMedia) return
        mutableState.value = current.copy(mode = mode)
        analytics.record(AnalyticsEvent("activity_surface_changed", mapOf(AnalyticsProperty.Result to mode.name.lowercase())))
    }
    fun setReflection(choice: ReflectionChoice) {
        mutableState.value = mutableState.value.copy(
            reflection = choice,
            continuationCapacity = if (choice == ReflectionChoice.EASY) mutableState.value.continuationCapacity else null,
        )
    }
    fun setSessionEffortRating(rating: Int?) {
        require(rating == null || rating in 1..10)
        mutableState.value = mutableState.value.copy(sessionEffortRating = rating)
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to if (rating == null) "session_effort_cleared" else "session_effort_selected")))
    }
    fun setContinuationCapacity(capacity: ContinuationCapacity) { mutableState.value = mutableState.value.copy(continuationCapacity = capacity) }
    fun setPhotoPaths(paths: List<String>) {
        mutableState.value = mutableState.value.copy(photoPaths = paths, importedPhotoPaths = mutableState.value.importedPhotoPaths.intersect(paths.toSet()))
    }
    internal fun beginPhotoCapture(capture: RecordingPhotoCapture): Boolean {
        val current = mutableState.value
        if (current.pendingMedia || current.saving || current.discarding) return false
        mutableState.value = current.copy(pendingPhotoCapture = capture)
        return true
    }
    internal fun completePhotoCapture(capture: RecordingPhotoCapture, path: String?, sourceType: String = "finish_review") {
        val current = mutableState.value
        if (current.pendingPhotoCapture != capture) {
            path?.let { File(it).delete() }
            return
        }
        mutableState.value = current.copy(
            photoPaths = if (path == null) current.photoPaths else current.photoPaths + path,
            pendingPhotoCapture = null,
        )
        if (path == null) return
        analytics.record(AnalyticsEvent("photo_captured", mapOf(
            AnalyticsProperty.SourceType to sourceType,
            AnalyticsProperty.LocationAttached to (snapshot.value.latestLocation != null),
        )))
    }
    fun trackPhotoLocationPermission(result: String) {
        analytics.record(AnalyticsEvent("photo_import_location_access", mapOf(
            AnalyticsProperty.SourceType to "finish_photo_library", AnalyticsProperty.Result to result,
        )))
    }

    fun addImportedFinishPhotos(paths: List<String>) {
        if (paths.isEmpty()) return
        val current = mutableState.value
        mutableState.value = current.copy(
            photoPaths = current.photoPaths + paths,
            importedPhotoPaths = current.importedPhotoPaths + paths,
        )
        val locationAttached = paths.any { path -> finishPhotoMetadata(File(path), snapshot.value, isImported = true).latitude != null }
        analytics.record(AnalyticsEvent("photo_captured", mapOf(
            AnalyticsProperty.SourceType to "finish_photo_library",
            AnalyticsProperty.LocationAttached to locationAttached,
        )))
    }
    fun trackWorkoutFeedbackOpened() {
        analytics.record(AnalyticsEvent("workout_feedback_opened", mapOf(AnalyticsProperty.SourceType to "finish_review")))
        if (mutableState.value.launch.activityKind == ActivityKind.RUNNING) analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "session_effort_optional")))
    }

    fun trackPhotoRemoved() = analytics.record(AnalyticsEvent("photo_removed", mapOf(AnalyticsProperty.SourceType to "finish_review")))
    fun trackPhotoPreviewed() = analytics.record(AnalyticsEvent("photo_previewed", mapOf(AnalyticsProperty.SourceType to "finish_review")))
    fun trackPhotoReordered() = analytics.record(AnalyticsEvent("photo_reordered", mapOf(AnalyticsProperty.SourceType to "finish_review")))
    fun trackPhotoAttempt(sourceType: String = "finish_review") = analytics.record(AnalyticsEvent("photo_capture_attempted", mapOf(
        AnalyticsProperty.SourceType to sourceType,
    )))
    fun trackPhotoAlbumPermissionDenied() = analytics.record(AnalyticsEvent(
        "photo_album_export_completed",
        mapOf(
            AnalyticsProperty.Result to "permission_denied",
            AnalyticsProperty.SourceType to "automatic",
            AnalyticsProperty.CountBucket to "one",
        ),
    ))
    fun trackSaveIneligible() {
        val current = snapshot.value
        analytics.record(AnalyticsEvent("activity_save_ineligible_shown", mapOf(
            AnalyticsProperty.ActivityType to current.activityKind.name.lowercase(),
            AnalyticsProperty.DurationBucket to durationBucket(current.elapsedSeconds),
            AnalyticsProperty.DistanceBucket to distanceBucket(current.distanceMeters),
        )))
    }
    suspend fun fetchStretchAudio(cue: String, locale: String, voiceProfileId: String): ByteArray? {
        val token = accessTokens.validAccessToken() ?: return null
        return try {
            val response = planningApi.stretchAudio("Bearer $token", com.plainstride.outbound.core.network.StretchAudioRequest(cue, locale, voiceProfileId))
            if (!response.isSuccessful) {
                Log.w("StretchAudio", "Fetch failed status=${response.code()} cue=$cue")
                null
            } else response.body()?.use { body ->
                if (body.contentType()?.toString()?.startsWith("audio/wav") != true || body.contentLength() > 512 * 1024) {
                    Log.w("StretchAudio", "Invalid audio response cue=$cue")
                    null
                } else body.bytes().let { bytes ->
                    if (bytes.size in 44..512 * 1024) bytes else {
                        Log.w("StretchAudio", "Invalid audio size cue=$cue")
                        null
                    }
                }
            }
        } catch (error: kotlinx.coroutines.CancellationException) { throw error }
        catch (error: Exception) {
            Log.w("StretchAudio", "Fetch failed cue=$cue type=${error.javaClass.simpleName}")
            null
        }
    }

    fun trackStretchEvent(event: StretchSessionEvent, kind: ActivityKind? = null) {
        val properties = mutableMapOf<AnalyticsProperty, Any>(
            AnalyticsProperty.SourceType to event.source.wireName,
            AnalyticsProperty.StretchCustomized to event.customized,
        )
        kind?.let { properties[AnalyticsProperty.ActivityType] = it.name.lowercase() }
        event.routineID?.let { properties[AnalyticsProperty.RoutineId] = it }
        if (event.name == "post_workout_stretch_started") properties[AnalyticsProperty.Control] = "clock_tick"
        if (event.name == "post_workout_stretch_started" || event.name == "stretch_routine_edited" && event.result in listOf("saved", "reset")) {
            properties[AnalyticsProperty.CountBucket] = when { event.postureCount <= 3 -> "one_to_three"; event.postureCount <= 6 -> "four_to_six"; else -> "seven_plus" }
            properties[AnalyticsProperty.DurationBucket] = when { event.totalSeconds < 180 -> "under_3_min"; event.totalSeconds < 360 -> "3_to_6_min"; else -> "6_plus_min" }
        }
        event.result?.let { properties[AnalyticsProperty.Result] = it }
        event.seconds?.let { properties[AnalyticsProperty.CountBucket] = when { it == 0 -> "zero"; it < 20 -> "under_20"; it < 60 -> "20_to_59"; else -> "60_plus" } }
        if (event.name.startsWith("post_workout_stretch_") || event.name in setOf("stretch_routine_edited", "stretch_interface_used")) analytics.record(AnalyticsEvent(event.name, properties))
    }

    fun trackStartPreflight() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(
        AnalyticsProperty.Feature to "activity_start_preflight",
    )))

    suspend fun groupWorkoutCandidate(activity: SavedActivity): com.plainstride.outbound.core.model.PlannedWorkout? {
        if (activity.activityEventId == null || activity.performedWorkoutReference != null) return null
        val owner = accessTokens.captureAccount(activity.accountId) ?: return null
        val token = accessTokens.validAccessToken(owner) ?: return null
        val response = planningApi.state("Bearer $token")
        if (!accessTokens.isCurrent(owner)) throw kotlinx.coroutines.CancellationException()
        if (!response.isSuccessful) {
            Log.w("PlainstridePlanning", "group_completion_candidate_failed status=${response.code()}")
            return null
        }
        val planning = response.body() ?: return null
        val zone = java.time.ZoneId.of(planning.calendar?.timeZone ?: "UTC")
        val today = java.time.LocalDate.now(zone)
        if (Instant.parse(activity.startedAt).atZone(zone).toLocalDate() != today) return null
        val matches = planning.workouts.orEmpty().filter { workout ->
            workout.prescription?.get("optional")?.toString() != "true" && workout.status in setOf("planned", "missed")
                && workout.scheduledDate.take(10) == today.toString() && activity.durationSecs >= workout.durationSeconds / 2
                && when (workout.modality) {
                    com.plainstride.outbound.core.model.Modality.run -> activity.type == ActivityType.running
                    com.plainstride.outbound.core.model.Modality.walk -> activity.type in setOf(ActivityType.walking, ActivityType.hiking)
                    com.plainstride.outbound.core.model.Modality.bike -> activity.type == ActivityType.cycling
                    else -> activity.type.name.equals(workout.modality.name, true)
                }
        }
        return matches.singleOrNull()
    }

    suspend fun linkGroupWorkout(activity: SavedActivity, workout: com.plainstride.outbound.core.model.PlannedWorkout): String {
        val owner = accessTokens.captureAccount(activity.accountId) ?: return "failure"
        try {
            activities.synchronize(activity.accountId)
            if (!accessTokens.isCurrent(owner)) throw kotlinx.coroutines.CancellationException()
            val canonical = activities.activity(activity.accountId, activity.id)?.serverActivityId ?: return "pending"
            val token = accessTokens.validAccessToken(owner) ?: return "failure"
            val response = planningApi.completeWorkout("Bearer $token", workout.id, com.plainstride.outbound.core.network.PlannedWorkoutCompletionRequest(manualAction = "link", activityId = canonical))
            if (!accessTokens.isCurrent(owner)) throw kotlinx.coroutines.CancellationException()
            val state = response.body()
            if (!response.isSuccessful || state == null) {
                Log.w("PlainstridePlanning", "group_completion_failed status=${response.code()}")
                analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "group_workout_completion", AnalyticsProperty.Result to "failure")))
                return "failure"
            }
            com.plainstride.outbound.core.data.AccountReadRepository(database, accessTokens).acceptPlanning(owner, state, command = true)
            try { activities.synchronize(activity.accountId) }
            catch (error: Exception) {
                if (error is kotlinx.coroutines.CancellationException) throw error
                Log.w("PlainstridePlanning", "group_completion_refresh_failed category=${error.javaClass.simpleName}")
            }
            if (!accessTokens.isCurrent(owner)) throw kotlinx.coroutines.CancellationException()
            analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "group_workout_completion", AnalyticsProperty.Result to "success")))
            return "success"
        } catch (error: Exception) {
            if (error is kotlinx.coroutines.CancellationException) throw error
            Log.w("PlainstridePlanning", "group_completion_failed category=${error.javaClass.simpleName}")
            return "failure"
        }
    }

    fun trackPostSaveCelebrationExposed() {
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "activity_post_save_celebration",
        )))
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "fox_companion_presence",
            AnalyticsProperty.Result to "celebration",
        )))
    }
    fun trackMotionAuthorization(result: String?) = analytics.record(AnalyticsEvent(
        if (result == null) "motion_authorization_requested" else "motion_authorization_completed",
        if (result == null) emptyMap() else mapOf(AnalyticsProperty.Result to result),
    ))

    fun trackCadenceExposure(feature: String) = analytics.record(AnalyticsEvent(
        "feature_exposed", mapOf(AnalyticsProperty.Feature to feature),
    ))

    fun trackRouteGuidanceDisplayed() = analytics.record(AnalyticsEvent(
        "feature_exposed", mapOf(AnalyticsProperty.Feature to "route_guidance", AnalyticsProperty.SourceType to "live_map")
    ))

    fun trackRouteStartDirectionsOpened(opened: Boolean) = analytics.record(AnalyticsEvent(
        "route_start_directions_opened", mapOf(AnalyticsProperty.Result to if (opened) "success" else "failure")
    ))

    fun trackMapRecentered() = analytics.record(AnalyticsEvent(
        "activity_map_recentered", mapOf(AnalyticsProperty.SourceType to "live_recording"),
    ))

    fun trackGroupParticipantFocused(source: String) = analytics.record(AnalyticsEvent(
        "group_participant_focused", mapOf(AnalyticsProperty.SourceType to source),
    ))

    fun trackGroupParticipantLocationUnavailable(source: String) = analytics.record(AnalyticsEvent(
        "group_participant_location_unavailable", mapOf(AnalyticsProperty.SourceType to source),
    ))

    fun trackDashboardChanged(expanded: Boolean) {
        analytics.record(AnalyticsEvent("activity_dashboard_changed",
            mapOf(AnalyticsProperty.Result to if (expanded) "expanded" else "compact")))
        if (expanded && mutableState.value.launch.workoutPhases().isNotEmpty()) analytics.record(AnalyticsEvent(
            "feature_exposed", mapOf(AnalyticsProperty.Feature to "live_workout_structure"),
        ))
    }
    fun newCommandId(): String = UUID.randomUUID().toString()
    fun markSaved() {
        savedSessionCompleted = true
        client.markSaved(newCommandId())
        clearLaunch()
        // This ViewModel survives navigation back to Today. Release the previous start
        // request so the next launch can configure its choices and begin its countdown.
        mutableState.value = mutableState.value.copy(startRequested = false)
        debugLog("saved_activity_start_request_cleared")
    }
    fun configureSimulatedRun(enabled: Boolean) {
        if (!BuildConfig.DEBUG || snapshot.value.status != RecordingStatus.IDLE) return
        val current = mutableState.value.launch
        if (enabled) routeBeforeSimulation = current.followedRoute
        val route = if (enabled) HarvestRunSimulation.route else if (current.followedRoute?.id == HarvestRunSimulation.ROUTE_ID) routeBeforeSimulation else current.followedRoute
        // Simulation changes the location source; a selected run remains the prescription.
        val running = if (current.activityKind == ActivityKind.RUNNING) current else RecordingLaunchConfiguration(
            activityKind = ActivityKind.RUNNING,
            entrySource = current.entrySource,
            voiceGuideEnabled = current.voiceGuideEnabled,
            aiCoachEnabled = current.aiCoachEnabled,
            activityEventId = current.activityEventId,
            activityEventTitle = current.activityEventTitle,
        )
        mutableState.value = mutableState.value.copy(launch = running.copy(
            simulatedRunEnabled = enabled,
            followedRoute = route,
            indoor = false,
        ))
        analytics.record(AnalyticsEvent("activity_configuration_changed", mapOf(
            AnalyticsProperty.ChangeType to "run_simulation",
            AnalyticsProperty.SelectionType to if (enabled) "enabled" else "disabled",
        )))
        if (!enabled) routeBeforeSimulation = null
    }
    fun setRunSimulationTimeRate(rate: Int) {
        if (!BuildConfig.DEBUG) return
        client.setRunSimulationTimeRate(rate)
        trackSimulationControl("time_rate", "rate_${rate}x")
    }
    fun adjustRunSimulationSpeed(deltaKilometersPerHour: Double) {
        if (!BuildConfig.DEBUG) return
        client.adjustRunSimulationSpeed(deltaKilometersPerHour)
        val speed = snapshot.value.runSimulation?.speedKilometersPerHour ?: 10.0
        trackSimulationControl("speed", HarvestRunSimulation.speedBucket((speed + deltaKilometersPerHour).coerceIn(4.0, 24.0)))
    }
    fun toggleRunSimulationClock() {
        if (!BuildConfig.DEBUG) return
        val wasRunning = snapshot.value.runSimulation?.isClockRunning == true
        client.toggleRunSimulationClock()
        trackSimulationControl("clock", if (wasRunning) "paused" else "playing")
    }
    fun advanceRunSimulation(seconds: Int) {
        if (!BuildConfig.DEBUG) return
        client.advanceRunSimulation(seconds)
        trackSimulationControl("time_advance", if (seconds == 60) "1m" else "5m")
    }
    private fun trackSimulationControl(control: String, selection: String) = analytics.record(AnalyticsEvent(
        "activity_simulation_control_used",
        mapOf(AnalyticsProperty.Control to control, AnalyticsProperty.SelectionType to selection),
    ))
    private fun readActiveLaunch(active: RecordingSnapshot): RecordingLaunchConfiguration? {
        if(active.accountId != AccountConfigurationStore.accountId || active.sessionId == null || active.status == RecordingStatus.IDLE) return null
        val preferences=context.getSharedPreferences("${LAUNCH_PREFERENCES}_${active.accountId}",Context.MODE_PRIVATE)
        if(preferences.getString("session",null) != active.sessionId) return null
        return preferences.getString(LAUNCH_KEY,null)?.let { json ->
            try { launchJson.decodeFromString<RecordingLaunchConfiguration>(json) }
            catch(error:kotlinx.serialization.SerializationException){android.util.Log.w("PlainstrideRecording","active_launch_decode failed type=${error.javaClass.simpleName}");null}
        }
    }
    private fun persistActiveLaunch(launch: RecordingLaunchConfiguration, accountId: String? = snapshot.value.accountId) {
        if(accountId == null || accountId != AccountConfigurationStore.accountId) return
        val preferences=context.getSharedPreferences("${LAUNCH_PREFERENCES}_$accountId",Context.MODE_PRIVATE)
        preferences.edit().putString(LAUNCH_KEY,launchJson.encodeToString(launch))
            .putString("session",snapshot.value.sessionId.takeIf { snapshot.value.accountId==accountId }).apply()
    }
    private fun clearLaunch(){
        val accountId=snapshot.value.accountId ?: AccountConfigurationStore.accountId ?: return
        context.getSharedPreferences("${LAUNCH_PREFERENCES}_$accountId",Context.MODE_PRIVATE).edit().remove(LAUNCH_KEY).remove("session").apply()
    }

    private fun companionTitleRes(kind: ActivityKind): Int = when (kind) {
        ActivityKind.WALKING -> R.string.recording_companion_title_walk
        ActivityKind.HIKING -> R.string.recording_companion_title_hike
        ActivityKind.CYCLING -> R.string.recording_companion_title_ride
        else -> R.string.recording_companion_title_run
    }

    /** Freestyle saves earn a localized Dog run/walk/hike/ride title; planned and curated keep theirs. */
    private fun savedActivityTitle(launch: RecordingLaunchConfiguration): String = launch.title
        ?: launch.companionType?.let { context.getString(companionTitleRes(launch.activityKind)) }
        ?: context.getString(R.string.recording_default_activity_title)

    /** Returns only after the activity and its outbox operation are committed to Room. */
    suspend fun saveFinished(
        review: RecordedActivityReview,
        savePhotoToAlbum: Boolean,
        weightKilograms: Double? = null,
    ): RecordedActivitySaveResult {
        if (mutableState.value.saving) return RecordedActivitySaveResult(saved = false)
        mutableState.value = mutableState.value.copy(saving = true)
        val sourcePhotos = review.photoPaths.mapNotNull { it.let(::File).takeIf(File::isFile) }
        val persistedPhotoPaths = mutableListOf<String>()
        return runCatching {
            val snapshot = review.snapshot
            val accountId = requireNotNull(snapshot.accountId)
            val sessionId = requireNotNull(snapshot.sessionId)
            val startedAt = requireNotNull(snapshot.startedAtEpochMilliseconds)
            val savedAt = Instant.now()
            val base = RecordedActivityFactory.create(
                RecordedActivityDraft(
                    sessionId = sessionId,
                    accountId = accountId,
                    type = snapshot.activityKind.toActivityType(),
                    title = savedActivityTitle(mutableState.value.launch),
                    startedAtEpochMs = startedAt,
                    endedAtEpochMs = snapshot.recordedAtEpochMilliseconds,
                    durationSecs = snapshot.movingSeconds.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(),
                    distanceM = snapshot.distanceMeters,
                    elevationGainM = snapshot.elevationGainMeters,
                    energyKilocalories = WorkoutCalorieEstimator.estimate(
                        activityType = snapshot.activityKind.toActivityType(),
                        distanceMeters = snapshot.distanceMeters,
                        durationSeconds = snapshot.elapsedSeconds.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(),
                        elevationGainMeters = snapshot.elevationGainMeters,
                        weightKilograms = weightKilograms,
                    ).kilocalories,
                    track = snapshot.track.mapIndexed { index, point ->
                        RecordedTrackPointDraft(
                            timestampEpochMs = point.capturedAtEpochMilliseconds,
                            latitude = point.latitude,
                            longitude = point.longitude,
                            altitude = point.altitudeMeters,
                            verticalAccuracy = point.verticalAccuracyMeters,
                        startsNewSegment = index == 0 || index in snapshot.trackSegmentStartIndices,
                        )
                    },
                    companionType = mutableState.value.launch.companionType,
                ),
                savedAt,
            ).copy(activityEventId = mutableState.value.launch.activityEventId)
            val photos = sourcePhotos.map { file ->
                val bytes = file.readBytes()
                val persistedPhotoPath = media.write(accountId, sessionId, bytes)
                persistedPhotoPaths += persistedPhotoPath
                val photoMetadata = finishPhotoMetadata(file, snapshot, isImported = file.path in review.importedPhotoPaths)
                ActivityPhoto(
                    id = UUID.randomUUID().toString(),
                    takenAt = photoMetadata.takenAt.toString(),
                    paceAtShot = photoMetadata.pace,
                    heartRateAtShot = null,
                    distanceAtShotM = photoMetadata.distanceMeters,
                    latitude = photoMetadata.latitude,
                    longitude = photoMetadata.longitude,
                    captureContext = photoMetadata.captureContext,
                    localRelativePath = persistedPhotoPath,
                    byteSize = bytes.size.toLong(),
                    sha256 = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) },
                )
            }
            val shortSession = snapshot.elapsedSeconds <= 600
            val reflectionTitle = context.getString(if (shortSession) R.string.recording_reflection_promise_title else R.string.recording_nice_work)
            val reflectionBody = context.getString(if (shortSession) R.string.recording_reflection_promise_body else R.string.recording_reflection_body)
            val savedActivity = base.copy(
                title = savedActivityTitle(mutableState.value.launch),
                sessionEffortRating = review.sessionEffortRating.takeIf { snapshot.activityKind == ActivityKind.RUNNING },
                performedWorkoutReference = mutableState.value.launch.performedWorkoutReference,
                plannedWorkoutCompletionQuality = review.reflection?.let { when (it) {
                    ReflectionChoice.EASY -> "feltEasy"
                    ReflectionChoice.ABOUT_RIGHT -> "completed"
                    ReflectionChoice.TOO_HARD -> "tooHard"
                } },
                companionType = mutableState.value.launch.companionType,
                gearJson=mutableState.value.launch.gearId?.let { "{\"id\":\"$it\"}" },
                indoorJson = kotlinx.serialization.json.Json.encodeToString(com.plainstride.outbound.core.model.activity.IndoorWorkoutMetadata(snapshot.isIndoor, snapshot.indoorWorkoutLocation)),
                cadenceJson = snapshot.cadenceState?.summary()?.let { kotlinx.serialization.json.Json.encodeToString(it) },
                followedRouteId=mutableState.value.launch.followedRoute?.takeIf { it.source == FollowedRouteSource.COMMUNITY }?.id,
                followedRouteCompleted=mutableState.value.launch.followedRoute?.let{route->snapshot.latestLocation?.let{last->route.points.lastOrNull()?.let{end->distanceMeters(last.latitude,last.longitude,end.latitude,end.longitude)<=50}}}==true,
                reflection = ActivityReflection(
                    title = reflectionTitle,
                    body = reflectionBody,
                    highlight = context.getString(R.string.recording_reflection_highlight, formatDuration(snapshot.elapsedSeconds)),
                    progressNote = mutableState.value.launch.workoutGuideline?.takeIf(String::isNotBlank),
                ),
                photos = photos,
            )
            activities.save(savedActivity)
            kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) {
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    try { appReviewPolicy.recordSuccessfulSave(savedActivity.id) }
                    catch (error: Exception) { Log.w("AppReview", "Persist recording milestone failed type=${error.javaClass.simpleName}") }
                }
            }
            if (savedActivity.performedWorkoutReference != null) analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "performed_workout_saved")))
            if (savedActivity.sessionEffortRating != null) analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "session_effort_saved")))
            syncScheduler.schedule(accountId)
            val cameraPhotos = sourcePhotos.filter { it.path !in review.importedPhotoPaths }
            val photoAlbumExport = if (savePhotoToAlbum && cameraPhotos.isNotEmpty()) {
                runCatching {
                    photoAlbumExporter.export(cameraPhotos.first(), sessionId, savedAt.toEpochMilli())
                }.getOrDefault(ActivityPhotoAlbumExportResult.FAILED).also { result ->
                    analytics.record(AnalyticsEvent("photo_album_export_completed", mapOf(
                        AnalyticsProperty.Result to when (result) {
                            ActivityPhotoAlbumExportResult.SAVED -> "success"
                            ActivityPhotoAlbumExportResult.ALREADY_SAVED -> "already_saved"
                            ActivityPhotoAlbumExportResult.PERMISSION_DENIED -> "permission_denied"
                            ActivityPhotoAlbumExportResult.FAILED -> "failure"
                        },
                        AnalyticsProperty.SourceType to "automatic",
                        AnalyticsProperty.CountBucket to cameraPhotos.size.coerceAtMost(10).toString(),
                    )))
                }
            } else {
                null
            }
            sourcePhotos.forEach(File::delete)
            if (review.reflection != null) viewModelScope.launch { submitWorkoutFeedback(review) }
            analytics.record(AnalyticsEvent("activity_saved_locally", mapOf(
                AnalyticsProperty.Result to "success",
                AnalyticsProperty.ActivityType to snapshot.activityKind.name.lowercase(),
                AnalyticsProperty.DogCompanionEnabled to (mutableState.value.launch.companionType != null),
            )))
            val currentLaunch = mutableState.value.launch
            analytics.record(AnalyticsEvent("activity_saved", mapOf(
                AnalyticsProperty.ActivityType to snapshot.activityKind.name.lowercase(),
                AnalyticsProperty.GoalType to (if (currentLaunch.raceIntent != null) "race" else currentLaunch.goal.type.name.lowercase()),
                AnalyticsProperty.DurationBucket to durationBucket(snapshot.movingSeconds),
                AnalyticsProperty.MovingTimeMethod to "gps_observations_v2",
            AnalyticsProperty.ElapsedDurationBucket to durationBucket(((snapshot.recordedAtEpochMilliseconds - (snapshot.startedAtEpochMilliseconds ?: snapshot.recordedAtEpochMilliseconds)) / 1000).coerceAtLeast(snapshot.movingSeconds)),
                AnalyticsProperty.DistanceBucket to distanceBucket(snapshot.distanceMeters),
                AnalyticsProperty.PhotoCountBucket to photoCountBucket(review.photoPaths.size),
                AnalyticsProperty.RouteSelected to (currentLaunch.followedRoute != null),
                AnalyticsProperty.ShoeSelected to (currentLaunch.gearId != null),
                AnalyticsProperty.Indoor to currentLaunch.indoor,
                AnalyticsProperty.GroupRunEnabled to (startedWithGroup || currentLaunch.activityEventId != null),
                AnalyticsProperty.DogCompanionEnabled to (currentLaunch.companionType != null),
            )))
            RecordedActivitySaveResult(saved = true, photoAlbumExport = photoAlbumExport, activity = savedActivity)
        }.getOrElse {
            persistedPhotoPaths.forEach(media::delete)
            analytics.record(AnalyticsEvent("activity_saved_locally", mapOf(AnalyticsProperty.Result to "failure")))
            RecordedActivitySaveResult(saved = false)
        }.also { mutableState.value = mutableState.value.copy(saving = false) }
    }

    private suspend fun submitWorkoutFeedback(review: RecordedActivityReview) {
        val effortChoice = review.reflection ?: return
        val workoutId = mutableState.value.launch.plannedWorkoutId
            ?: mutableState.value.launch.suggestionId
            ?: mutableState.value.launch.standaloneWorkoutId
            ?: "freestyle-run"
        val token = accessTokens.validAccessToken()?.let { "Bearer $it" } ?: return
        val effort = when (effortChoice) {
            ReflectionChoice.EASY -> "easy"
            ReflectionChoice.ABOUT_RIGHT -> "aboutRight"
            ReflectionChoice.TOO_HARD -> "tooHard"
        }
        val continuationCapacity = review.continuationCapacity?.let {
            when (it) {
                ContinuationCapacity.NONE -> "none"
                ContinuationCapacity.TEN_MINUTES -> "tenMinutes"
                ContinuationCapacity.MUCH_LONGER -> "muchLonger"
            }
        }
        runCatching {
            planningApi.feedback(
                token,
                workoutId,
                WorkoutFeedbackRequest(
                    idempotencyKey = UUID.randomUUID().toString(),
                    workoutId = workoutId,
                    recordedAt = Instant.now().toString(),
                    effort = effort,
                    continuationCapacity = continuationCapacity,
                ),
            ).also { check(it.isSuccessful) }
        }.onSuccess {
            analytics.record(AnalyticsEvent("workout_feedback_submitted", mapOf(AnalyticsProperty.Result to "success")))
        }.onFailure {
            analytics.record(AnalyticsEvent("workout_feedback_submitted", mapOf(AnalyticsProperty.Result to "failure")))
        }
    }

    private data class FinishPhotoMetadata(
        val takenAt: Instant,
        val pace: Double?,
        val distanceMeters: Double,
        val latitude: Double?,
        val longitude: Double?,
        val captureContext: String,
    )

    private fun finishPhotoMetadata(file: File, snapshot: RecordingSnapshot, isImported: Boolean): FinishPhotoMetadata {
        val exif = runCatching { ExifInterface(file) }.getOrNull()
        val exifTime = exif?.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
            ?: exif?.getAttribute(ExifInterface.TAG_DATETIME_DIGITIZED)
            ?: exif?.getAttribute(ExifInterface.TAG_DATETIME)
        val parsedDate = exifTime?.let { raw ->
            runCatching {
                val localDate = SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US).parse(raw) ?: return@runCatching null
                val offset = exif?.getAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL)
                    ?: exif?.getAttribute(ExifInterface.TAG_OFFSET_TIME_DIGITIZED)
                    ?: exif?.getAttribute(ExifInterface.TAG_OFFSET_TIME)
                offset?.let {
                    java.time.LocalDateTime.ofInstant(localDate.toInstant(), java.time.ZoneId.systemDefault())
                        .atOffset(java.time.ZoneOffset.of(it)).toInstant()
                }
                    ?: localDate.toInstant()
            }.getOrNull()
        }
        val takenAt = parsedDate ?: Instant.now()
        val samples = snapshot.track
        val start = snapshot.startedAtEpochMilliseconds?.let(Instant::ofEpochMilli) ?: takenAt
        val end = Instant.ofEpochMilli(snapshot.recordedAtEpochMilliseconds)
        val nearest = samples.minByOrNull { kotlin.math.abs(it.capturedAtEpochMilliseconds - takenAt.toEpochMilli()) }
        val routeCoordinate = nearest?.let { it.latitude to it.longitude }
        val exifCoordinate = FloatArray(2).let { out ->
            if (exif?.getLatLong(out) == true) out[0].toDouble() to out[1].toDouble() else null
        }
        val embeddedCoordinate = exifCoordinate?.takeIf { candidate ->
            candidate.first.isFinite() && candidate.second.isFinite() &&
                candidate.first in -90.0..90.0 && candidate.second in -180.0..180.0 &&
                if (isImported) {
                    samples.any { distanceMeters(candidate.first, candidate.second, it.latitude, it.longitude) <= 500.0 }
                } else {
                    routeCoordinate != null && distanceMeters(candidate.first, candidate.second, routeCoordinate.first, routeCoordinate.second) <= 500.0
                }
        }
        // Camera photos often have no GPS EXIF. Their capture time still identifies a
        // route sample, including the first sample for a pre-run photo.
        val attachedCoordinate = embeddedCoordinate ?: routeCoordinate.takeUnless { isImported }
        if (isImported) {
            val result = when {
                embeddedCoordinate != null -> "gps"
                exifCoordinate == null -> "missing_gps"
                samples.isEmpty() -> "missing_route"
                else -> "outside_route"
            }
            Log.i("PlainstrideRecording", "imported_photo_placement result=$result")
        }
        val captureContext = when {
            takenAt.isBefore(start) -> "pre_activity"
            !takenAt.isBefore(end) -> "paused"
            else -> "active"
        }
        val cumulativeDistances = DoubleArray(samples.size)
        for (index in 1 until samples.size) {
            cumulativeDistances[index] = cumulativeDistances[index - 1]
            if (index !in snapshot.trackSegmentStartIndices) {
                val before = samples[index - 1]
                val after = samples[index]
                cumulativeDistances[index] += distanceMeters(before.latitude, before.longitude, after.latitude, after.longitude)
            }
        }
        val distanceAtShot = when {
            samples.isEmpty() -> 0.0
            takenAt.toEpochMilli() <= samples.first().capturedAtEpochMilliseconds -> cumulativeDistances.first()
            takenAt.toEpochMilli() >= samples.last().capturedAtEpochMilliseconds -> cumulativeDistances.last()
            else -> {
                val upper = samples.indexOfFirst { it.capturedAtEpochMilliseconds >= takenAt.toEpochMilli() }.coerceAtLeast(1)
                val before = samples[upper - 1]
                val after = samples[upper]
                val fraction = ((takenAt.toEpochMilli() - before.capturedAtEpochMilliseconds).toDouble() /
                    (after.capturedAtEpochMilliseconds - before.capturedAtEpochMilliseconds).coerceAtLeast(1)).coerceIn(0.0, 1.0)
                cumulativeDistances[upper - 1] + (cumulativeDistances[upper] - cumulativeDistances[upper - 1]) * fraction
            }
        }
        val averagePace = snapshot.distanceMeters.takeIf { it > 0.0 }
            ?.let { snapshot.movingSeconds / (it / 1_000.0) }
        return FinishPhotoMetadata(takenAt, averagePace, distanceAtShot, attachedCoordinate?.first, attachedCoordinate?.second, captureContext)
    }

    private fun distanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val radius = 6_371_000.0
        val dLat = Math.toRadians(lat2 - lat1)
        val dLon = Math.toRadians(lon2 - lon1)
        val a = kotlin.math.sin(dLat / 2).let { it * it } + kotlin.math.cos(Math.toRadians(lat1)) * kotlin.math.cos(Math.toRadians(lat2)) * kotlin.math.sin(dLon / 2).let { it * it }
        return radius * 2 * kotlin.math.atan2(kotlin.math.sqrt(a), kotlin.math.sqrt(1 - a))
    }

    override fun onCleared() {
        voice.close()
        client.close()
        super.onCleared()
    }
    private companion object {
        const val TAG = "RecordingStart"
        const val LAUNCH_PREFERENCES = "recording_launch"
        const val LAUNCH_KEY = "active"
    }

    private fun debugLog(message: String) {
        if (BuildConfig.DEBUG) Log.d(TAG, message)
    }

    private fun logError(message: String) {
        if (BuildConfig.DEBUG) Log.e(TAG, message)
    }
}

private fun durationBucket(seconds: Long) = when {
    seconds < 300 -> "under_5m"
    seconds < 1_800 -> "5_29m"
    seconds < 3_600 -> "30_59m"
    else -> "60m_plus"
}

private fun distanceBucket(meters: Double) = when {
    meters < 500 -> "under_500m"
    meters < 5_000 -> "500m_4k"
    meters < 10_000 -> "5k_9k"
    else -> "10k_plus"
}

private fun photoCountBucket(count: Int) = when (count.coerceAtLeast(0)) {
    0 -> "0"
    1 -> "1"
    in 2..3 -> "2_3"
    in 4..7 -> "4_7"
    else -> "8_plus"
}

private fun distanceMeters(aLat:Double,aLon:Double,bLat:Double,bLon:Double):Double{val p1=Math.toRadians(aLat);val p2=Math.toRadians(bLat);val dp=p2-p1;val dl=Math.toRadians(bLon-aLon);val h=kotlin.math.sin(dp/2)*kotlin.math.sin(dp/2)+kotlin.math.cos(p1)*kotlin.math.cos(p2)*kotlin.math.sin(dl/2)*kotlin.math.sin(dl/2);return 6371000*2*kotlin.math.atan2(kotlin.math.sqrt(h),kotlin.math.sqrt(1-h))}

private fun ActivityKind.toActivityType() = ActivityType.valueOf(name.lowercase())
