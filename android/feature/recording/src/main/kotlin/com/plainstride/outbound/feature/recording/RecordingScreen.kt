package com.plainstride.outbound.feature.recording

import com.plainstride.outbound.core.designsystem.PlainstrideIcons
import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.widget.Toast
import android.util.Log
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.automirrored.filled.DirectionsRun
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.Map
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.window.Dialog
import androidx.compose.foundation.Canvas
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import com.plainstride.outbound.core.designsystem.GroupSpeakingWaveform
import androidx.compose.material.icons.filled.LocationOff
import androidx.compose.material.icons.filled.LocationOn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.invisibleToUser
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull
import com.google.android.gms.location.CurrentLocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import kotlin.math.roundToInt
import com.plainstride.outbound.core.designsystem.MapCameraSnapshot
import com.plainstride.outbound.core.designsystem.LocalPlainstrideThemeColors
import com.plainstride.outbound.core.designsystem.MapCoordinate
import com.plainstride.outbound.core.designsystem.LocationEnableChip
import com.plainstride.outbound.core.designsystem.LocationPermissionEducationDialog
import com.plainstride.outbound.core.location.LocationPermissionAccess
import com.plainstride.outbound.core.designsystem.MapRouteSegment
import com.plainstride.outbound.core.designsystem.PlainstrideLiveRouteMap
import com.plainstride.outbound.core.designsystem.PlainstrideRouteMap
import com.plainstride.outbound.core.designsystem.rememberMapTrackCoordinates
import com.plainstride.outbound.core.model.activity.ActivityType
import com.plainstride.outbound.core.model.activity.DistanceUnit
import com.plainstride.outbound.core.model.activity.ElevationUnit
import com.plainstride.outbound.core.model.activity.SavedActivity
import com.plainstride.outbound.feature.activity.ActivitySharingPreview
import com.plainstride.outbound.feature.activity.rememberActivityPhotoImportLauncher
import com.plainstride.outbound.feature.activity.copyActivityPhotoSource
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.core.model.activity.SharedLiveRun
import com.plainstride.outbound.core.model.activity.GroupActivityParticipant
import com.plainstride.outbound.core.model.activity.GroupActivityPerson
import com.plainstride.outbound.core.model.activity.SessionFormatting
import com.plainstride.outbound.core.model.activity.WorkoutCalorieEstimator

data class RecordedActivityReview(
    val snapshot: RecordingSnapshot,
    val reflection: ReflectionChoice?,
    val continuationCapacity: ContinuationCapacity?,
    /** App-private path; callers must not expose it without an explicit share action. */
    val photoPaths: List<String>,
    val importedPhotoPaths: Set<String>,
    val sessionEffortRating: Int? = null,
)

@Composable
fun RecordingRoute(
    accountId: String,
    launch: RecordingLaunchConfiguration,
    isOffline: Boolean = false,
    onSaved: (RecordedActivityReview, ActivityPhotoAlbumExportResult?) -> Unit,
    onSavedSideEffects: (RecordedActivityReview) -> Unit = {},
    onExit: () -> Unit,
    onOpenAssistant: () -> Unit = {},
    onCheerMeOn: () -> Unit = {},
    cheerSelectedName: String? = null,
    cheerSelectedCount: Int = 0,
    liveSharingEnabled: Boolean = false,
    saveActivityPhotosToAlbum: Boolean = true,
    onPhotoAlbumPermissionDenied: () -> Unit = {},
    onPrepareActivityStart: () -> Unit = {},
    allowActivityStart: () -> Boolean = { true },
    onActivityStarted: () -> Unit = {},
    onIdleLaunchChanged: suspend (RecordingLaunchConfiguration) -> Unit = {},
    modifier: Modifier = Modifier,
    unitSystem: MeasurementUnitSystem = MeasurementUnitSystem.metric,
    weightKilograms: Double? = null,
    sessionEffect: @Composable (RecordingSnapshot, RecordingLaunchConfiguration) -> Unit = { _, _ -> },
    stretchVoiceProfileId: String? = null,
    guidanceReport: WorkoutGuidanceReport = WorkoutGuidanceReport(),
    coachingAdvice: String? = null,
    selectedGuidanceFeedback: WorkoutGuidanceFeedback? = null,
    onGuidanceFeedbackSelect: (WorkoutGuidanceFeedback) -> Unit = {},
    onGuidanceFeedbackSubmit: () -> Unit = {},
    routeGuidanceContent: @Composable (RecordingSnapshot, FollowedRouteConfiguration, MeasurementUnitSystem, (Boolean) -> Unit) -> Unit = { _, _, _, _ -> },
    groupRun: SharedLiveRun? = null,
    groupRunJoining: Boolean = false,
    voiceParticipants: List<GroupActivityPerson> = emptyList(),
    speakingParticipantId: String? = null,
    selectedVoiceParticipantId: String? = null,
    voiceBusy: Boolean = false,
    onParticipantSelected: (GroupActivityPerson) -> Unit = {},
    onSpeakingPromoted: () -> Unit = {},
    participantVoiceContent: @Composable () -> Unit = {},
    participantVoiceActions: @Composable ((GroupActivityPerson) -> Unit) -> Unit = { _ -> },
    cameraVoiceContent: @Composable () -> Unit = {},
    cameraVoiceActions: @Composable () -> Unit = {},
    postSaveGroupCoachContent: @Composable () -> Unit = {},
    postSaveRecap: @Composable (
        SavedActivity,
        shareVisible: Boolean,
        content: @Composable (@Composable () -> Unit) -> Unit,
    ) -> Unit = { _, _, content -> content {} },
    onToggleActivityLiveMap: () -> Unit = {},
    onStopActivityLiveMap: () -> Unit = {},
    viewModel: RecordingViewModel = hiltViewModel(),
    initialMapCamera: MapCameraSnapshot? = null,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()
    val ui by viewModel.state.collectAsStateWithLifecycle()
    LaunchedEffect(ui.launch.activityEventId) {
        var tracked = false
        while (ui.launch.activityEventId != null) {
            if (viewModel.refreshGroupParticipants() && !tracked) { tracked = true; viewModel.trackGroupPresenceViewed() }
            kotlinx.coroutines.delay(15_000)
        }
    }
    val snapshot by viewModel.snapshot.collectAsStateWithLifecycle()
    val sharedStartLocation by viewModel.startLocationUpdates.collectAsStateWithLifecycle()
    // Display framing can reuse Today's last fix while the service gets its first
    // sample. Location preflight still validates freshness/accuracy independently.
    val mapStartLocation = sharedStartLocation?.let { MapCoordinate(it.latitude, it.longitude) } ?: initialMapCamera?.target
    val voiceListening by viewModel.voiceListening.collectAsStateWithLifecycle()
    var askedForLocation by remember(context) {
        mutableStateOf(LocationPermissionAccess.wasRequestedBefore(context))
    }
    var permissionRevision by remember { mutableIntStateOf(0) }
    var locationWaitJob by remember { mutableStateOf<Job?>(null) }
    var showGpsWait by remember { mutableStateOf(false) }
    DisposableEffect(Unit) {
        onDispose { locationWaitJob?.cancel() }
    }
    var pendingStartAfterSettings by remember { mutableStateOf(false) }
    var pendingResume by remember { mutableStateOf(false) }
    var showLocationEducation by remember { mutableStateOf(false) }
    var showCameraEducation by remember { mutableStateOf(false) }
    var pendingPhotoAlbumSave by remember { mutableStateOf<RecordedActivityReview?>(null) }
    var postSaveStretchKind by remember { mutableStateOf<ActivityKind?>(null) }
    var postSaveIndoor by remember { mutableStateOf(false) }
    var postSaveReview by remember { mutableStateOf<RecordedActivityReview?>(null) }
    var postSavePhotoAlbumExport by remember { mutableStateOf<ActivityPhotoAlbumExportResult?>(null) }
    var postSaveCelebrationReview by remember { mutableStateOf<RecordedActivityReview?>(null) }
    var postSaveActivity by remember { mutableStateOf<SavedActivity?>(null) }
    var showPostSaveShare by remember { mutableStateOf(false) }
    var didDismissPostSaveCelebration by remember { mutableStateOf(false) }
    val saveSnackbar = remember { SnackbarHostState() }
    val saveFailedMessage = stringResource(R.string.recording_save_failed)
    val eventGroupRun = groupRun?.takeIf { run ->
        run.activityEventId == ui.launch.activityEventId
    }
    val eventGroupSharing = eventGroupRun?.participants?.any { participant ->
        participant.userId == eventGroupRun.currentUserId && participant.status in setOf("active", "stale")
    } == true
    LaunchedEffect(showGpsWait) {
        if (showGpsWait) viewModel.trackStartPreflight()
    }
    LaunchedEffect(eventGroupSharing) { viewModel.setLiveGroupSharing(eventGroupSharing) }
    val otherActiveGroupRun = groupRun?.takeIf { run ->
        run.status == "active" && run.activityEventId != ui.launch.activityEventId && run.participants.any { participant ->
            participant.userId == run.currentUserId && participant.status in setOf("active", "stale")
        }
    }

    fun finishPostSaveCelebration() {
        if (didDismissPostSaveCelebration) return
        didDismissPostSaveCelebration = true
        postSaveCelebrationReview = null
        if (postSaveStretchKind == null) {
            val review = postSaveReview ?: return
            val export = postSavePhotoAlbumExport
            postSaveReview = null
            postSavePhotoAlbumExport = null
            onSaved(review, export)
        }
    }

    LaunchedEffect(postSaveCelebrationReview?.snapshot?.sessionId) {
        if (postSaveCelebrationReview != null) {
            didDismissPostSaveCelebration = false
            viewModel.trackPostSaveCelebrationExposed()
        }
    }

    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                scope.launch { viewModel.flushGroupParticipation() }
                askedForLocation = LocationPermissionAccess.wasRequestedBefore(context)
                permissionRevision++
                viewModel.updatePermission(recordingLocationPermission(context, LocationPermissionAccess.wasRequestedBefore(context)))
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    val saveReview: (RecordedActivityReview, Boolean, ActivityPhotoAlbumExportResult?) -> Unit =
        { review, exportPhoto, overrideResult ->
            scope.launch {
                val result = viewModel.saveFinished(review, exportPhoto, weightKilograms)
                if (result.saved) {
                    postSaveActivity = requireNotNull(result.activity)
                    postSaveIndoor = ui.launch.indoor
                    viewModel.markSaved()
                    onSavedSideEffects(review)
                    postSaveReview = review
                    postSavePhotoAlbumExport = overrideResult ?: result.photoAlbumExport
                    postSaveStretchKind = review.snapshot.activityKind.takeIf { it != ActivityKind.WALKING }
                    postSaveCelebrationReview = review
                } else {
                    saveSnackbar.showSnackbar(saveFailedMessage)
                }
            }
        }

    val photoAlbumPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        val review = pendingPhotoAlbumSave ?: return@rememberLauncherForActivityResult
        pendingPhotoAlbumSave = null
        if (!granted) {
            viewModel.trackPhotoAlbumPermissionDenied()
            onPhotoAlbumPermissionDenied()
        }
        saveReview(
            review,
            granted,
            if (granted) null else ActivityPhotoAlbumExportResult.PERMISSION_DENIED,
        )
    }

    fun permissionState(): LocationPermissionState {
        permissionRevision
        return recordingLocationPermission(context, askedForLocation)
    }

    suspend fun waitForUsableLocation(): Boolean {
        val client = LocationServices.getFusedLocationProviderClient(context)
        fun isUsable(location: android.location.Location?): Boolean {
            if (location == null || !location.hasAccuracy() || location.accuracy > 80f) return false
            val ageNanos = SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos
            return ageNanos in 0..15_000_000_000L
        }

        (try { client.lastLocation.await() } catch (error: CancellationException) { throw error } catch (error: Exception) {
            Log.w("RecordingStart", "location_preflight_last_fix_failed type=${error.javaClass.simpleName}")
            null
        }).takeIf(::isUsable)?.let { viewModel.updateStartLocation(it); return true }
        while (true) {
            val permission = recordingLocationPermission(context, LocationPermissionAccess.wasRequestedBefore(context))
            if (permission != LocationPermissionState.PRECISE && permission != LocationPermissionState.APPROXIMATE) return false
            val current = withTimeoutOrNull(12_000L) {
                val cancellation = CancellationTokenSource()
                try {
                    client.getCurrentLocation(
                        CurrentLocationRequest.Builder()
                            .setPriority(Priority.PRIORITY_HIGH_ACCURACY)
                            .setDurationMillis(10_000L)
                            .build(),
                        cancellation.token,
                    ).await()
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    Log.w("RecordingStart", "location_preflight_current_fix_failed type=${error.javaClass.simpleName}")
                    null
                } finally {
                    cancellation.cancel()
                }
            }
            if (isUsable(current)) { viewModel.updateStartLocation(requireNotNull(current)); return true }
            delay(500L)
        }
    }

    fun showLocationRequired() {
        showGpsWait = false
        showLocationEducation = true
    }

    var motionRequested by rememberSaveable {
        mutableStateOf(context.getSharedPreferences("motion_permission", Context.MODE_PRIVATE).getBoolean("requested", false))
    }
    var pendingMotionStart by remember { mutableStateOf(false) }
    val motionPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        viewModel.trackMotionAuthorization(if (granted) "authorized" else "denied")
        pendingMotionStart = true
    }

    fun cancelStart() {
        locationWaitJob?.cancel()
        locationWaitJob = null
        showGpsWait = false
        pendingMotionStart = false
        pendingStartAfterSettings = false
        viewModel.cancelCountdown()
        onExit()
    }

    fun validatePendingStart(): Boolean {
        // Planning changes only invalidate preparation, never an already-issued
        // start command or a recovered/active recording.
        if (viewModel.state.value.startRequested || viewModel.snapshot.value.status != RecordingStatus.IDLE) return true
        if (allowActivityStart()) return true
        cancelStart()
        return false
    }

    fun beginCountdown() {
        if (!validatePendingStart()) return
        val startState = viewModel.state.value
        val configuration = startState.launch
        if (configuration.activityKind in setOf(ActivityKind.RUNNING, ActivityKind.WALKING) &&
            !(BuildConfig.DEBUG && configuration.simulatedRunEnabled) && android.os.Build.VERSION.SDK_INT >= 29 &&
            !motionRequested && context.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) != PackageManager.PERMISSION_GRANTED &&
            context.getSystemService(android.hardware.SensorManager::class.java)?.getDefaultSensor(android.hardware.Sensor.TYPE_STEP_DETECTOR) != null
        ) {
            motionRequested = true
            context.getSharedPreferences("motion_permission", Context.MODE_PRIVATE).edit().putBoolean("requested", true).apply()
            viewModel.trackMotionAuthorization(null)
            motionPermissionLauncher.launch(Manifest.permission.ACTIVITY_RECOGNITION)
            return
        }
        pendingResume = false
        onPrepareActivityStart()
        if (locationWaitJob?.isActive == true || startState.startRequested || startState.countdown != null) return
        val permission = permissionState()
        val simulated = BuildConfig.DEBUG && configuration.simulatedRunEnabled
        if (permission != LocationPermissionState.PRECISE && permission != LocationPermissionState.APPROXIMATE) {
            showLocationRequired()
            return
        }
        locationWaitJob = scope.launch {
            try {
                if (!configuration.indoor && !simulated) {
                    showGpsWait = !viewModel.hasRecentStartLocation()
                    if (!waitForUsableLocation()) {
                        showLocationRequired()
                        return@launch
                    }
                }
                showGpsWait = false
                if (!validatePendingStart()) return@launch
                if (configuration.activityKind in setOf(ActivityKind.WALKING, ActivityKind.HIKING)) {
                    viewModel.start(accountId, permissionState())
                    onActivityStarted()
                } else {
                    viewModel.beginCountdown()
                }
            } finally {
                showGpsWait = false
                locationWaitJob = null
            }
        }
    }

    LaunchedEffect(pendingMotionStart) {
        if (pendingMotionStart) {
            pendingMotionStart = false
            beginCountdown()
        }
    }

    LaunchedEffect(permissionRevision) {
        if (!pendingStartAfterSettings) return@LaunchedEffect
        val permission = recordingLocationPermission(context, LocationPermissionAccess.wasRequestedBefore(context))
        pendingStartAfterSettings = false
        if (permission == LocationPermissionState.PRECISE || permission == LocationPermissionState.APPROXIMATE) beginCountdown()
        else if (launch.startImmediately || ui.launch.startImmediately) showLocationRequired()
    }

    LaunchedEffect(launch, unitSystem) {
        viewModel.configure(launch, unitSystem)
        if (launch.startImmediately && snapshot.status == RecordingStatus.IDLE) beginCountdown()
        // Collect from the owner only after configure: a lifecycle UI collector can
        // still hold the previous/default launch during the first composition.
        viewModel.state.collect { latest ->
            if (viewModel.snapshot.value.status == RecordingStatus.IDLE && !latest.startRequested) onIdleLaunchChanged(latest.launch)
        }
    }

    LaunchedEffect(snapshot.status) {
        if (snapshot.status == RecordingStatus.AWAITING_SAVE && snapshot.cadenceState?.summary() != null)
            viewModel.trackCadenceExposure("running_cadence_summary")
    }
    LaunchedEffect(accountId) { viewModel.recover(accountId, permissionState()) }

    val locationPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) {
        askedForLocation = true
        LocationPermissionAccess.markRequested(context)
        viewModel.updatePermission(permissionState())
        if (pendingResume) {
            pendingResume = false
            if (permissionState() == LocationPermissionState.PRECISE || permissionState() == LocationPermissionState.APPROXIMATE) viewModel.resume()
        } else if (permissionState() == LocationPermissionState.PRECISE || permissionState() == LocationPermissionState.APPROXIMATE) beginCountdown()
        else if (launch.startImmediately || ui.launch.startImmediately) showLocationRequired()
    }
    val cameraPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        showCameraEducation = !granted
        if (granted) viewModel.setMode(RecordingSurfaceMode.CAMERA)
    }
    val microphonePermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        viewModel.listen(granted)
    }
    fun listenForCommand() {
        val granted = context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (granted) viewModel.listen(true) else microphonePermissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
    }
    var pendingPhotoPath by rememberSaveable { mutableStateOf<String?>(null) }
    val photoLauncher = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { saved ->
        val path = pendingPhotoPath
        pendingPhotoPath = null
        if (!saved) path?.let { File(it).delete() }
        viewModel.completePhotoCapture(RecordingPhotoCapture.SYSTEM_CAMERA, path.takeIf { saved })
    }
    val importPhotoLauncher = rememberActivityPhotoImportLauncher(viewModel::trackPhotoLocationPermission) { uris ->
        if (uris.isNotEmpty()) scope.launch {
            val directory = File(context.filesDir, "activity_photos").apply { mkdirs() }
            val imported = uris.mapNotNull { uri ->
                importFinishPhoto(context, uri, directory)?.absolutePath
            }
            if (imported.isNotEmpty()) {
                viewModel.addImportedFinishPhotos(imported)
            }
        }
    }
    fun capturePhoto(sourceType: String = "recording") {
        if (viewModel.state.value.pendingMedia) return
        viewModel.trackPhotoAttempt(sourceType)
        if (context.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            cameraPermissionLauncher.launch(Manifest.permission.CAMERA)
            return
        }
        if (!viewModel.beginPhotoCapture(RecordingPhotoCapture.SYSTEM_CAMERA)) return
        try {
            val directory = File(context.filesDir, "activity_photos").apply { mkdirs() }
            val file = File(directory, "${UUID.randomUUID()}.jpg")
            pendingPhotoPath = file.absolutePath
            val uri = androidx.core.content.FileProvider.getUriForFile(context, "${context.packageName}.activityphotos", file)
            photoLauncher.launch(uri)
        } catch (error: RuntimeException) {
            Log.w("RecordingCamera", "system camera launch failed type=${error.javaClass.simpleName}")
            pendingPhotoPath?.let { File(it).delete() }
            pendingPhotoPath = null
            viewModel.completePhotoCapture(RecordingPhotoCapture.SYSTEM_CAMERA, null)
        }
    }
    fun closeReview() {
        if (viewModel.state.value.pendingMedia) return
        if (snapshot.saveEligibility == ActivitySaveEligibility.ELIGIBLE) {
            viewModel.requestDiscard()
        } else {
            scope.launch {
                ui.photoPaths.forEach { File(it).delete() }
                if (viewModel.discard()) onExit()
            }
        }
    }

    LaunchedEffect(ui.countdown) {
        val current = ui.countdown ?: return@LaunchedEffect
        if (!validatePendingStart()) return@LaunchedEffect
        if (BuildConfig.DEBUG) Log.d("RecordingStart", "countdown_step=$current voiceReady=${ui.countdownVoiceReady}")
        val minimumBeat = if (current == 0) 420L else 1_000L
        if (ui.countdownVoiceReady) {
            // Await rendered audio, including first-beat output startup, before advancing.
            viewModel.playCountdownBeat(current, minimumBeat)
        } else {
            delay(minimumBeat)
        }
        if (!validatePendingStart()) return@LaunchedEffect
        if (current > 0) viewModel.updateCountdown(current - 1)
        else {
            val permission = permissionState()
            if (!ui.launch.indoor && !(BuildConfig.DEBUG && ui.launch.simulatedRunEnabled) && permission != LocationPermissionState.PRECISE && permission != LocationPermissionState.APPROXIMATE) {
                viewModel.clearCountdown()
                showLocationRequired()
            } else {
                if (!ui.launch.indoor && !(BuildConfig.DEBUG && ui.launch.simulatedRunEnabled)) {
                    showGpsWait = true
                    val ready = waitForUsableLocation()
                    showGpsWait = false
                    if (!ready) {
                        viewModel.clearCountdown()
                        if (permissionState() == LocationPermissionState.DENIED) showLocationRequired()
                        return@LaunchedEffect
                    }
                }
                if (!validatePendingStart()) return@LaunchedEffect
                viewModel.start(accountId, permission)
                onActivityStarted()
            }
        }
    }

    LaunchedEffect(snapshot.status) {
        if (snapshot.status != RecordingStatus.IDLE && ui.countdown != null) {
            if (ui.startRequested) viewModel.clearCountdown() else viewModel.cancelCountdown()
        }
    }

    LaunchedEffect(
        snapshot.status,
        snapshot.elapsedSeconds,
        snapshot.distanceMeters,
        snapshot.elevationGainMeters,
        snapshot.livePauseAtGoalEnabled,
        ui.launch.autoStopAtGoal,
        ui.launch.goal,
        weightKilograms,
    ) {
        if (!ui.launch.supportsPauseAtGoal) return@LaunchedEffect
        if ((snapshot.livePauseAtGoalEnabled ?: ui.launch.autoStopAtGoal) != true || snapshot.goalPauseHandled || snapshot.status != RecordingStatus.ACTIVE) return@LaunchedEffect
        val goal = ui.launch.pauseAtGoalTarget ?: return@LaunchedEffect
        val reached = when (goal.type) {
            RecordingGoalType.DISTANCE -> goal.targetDistanceMeters?.let { snapshot.distanceMeters >= it } == true
            RecordingGoalType.TIME, RecordingGoalType.WORKOUT -> goal.targetDurationSeconds?.let { snapshot.elapsedSeconds >= it } == true
            RecordingGoalType.CALORIES -> goal.targetCalories?.let { target ->
                WorkoutCalorieEstimator.liveEnergyKilocalories(
                    activityType = snapshot.activityKind.toActivityType(),
                    distanceMeters = snapshot.distanceMeters,
                    durationSeconds = snapshot.elapsedSeconds.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(),
                    elevationGainMeters = snapshot.elevationGainMeters,
                    weightKilograms = weightKilograms,
                )?.let { it >= target } == true
            } == true
            RecordingGoalType.FREESTYLE -> false
        }
        if (reached) {
            val distanceGoal = goal.targetDistanceMeters.takeIf { goal.type == RecordingGoalType.DISTANCE }
            viewModel.pauseAtGoal(distanceGoal)
        }
    }

    val showFinishConfirmation = ui.showFinishConfirmation &&
        (snapshot.status == RecordingStatus.ACTIVE || snapshot.status == RecordingStatus.PAUSED)
    BackHandler(enabled = !showFinishConfirmation && !ui.showDiscardConfirmation) {
        when (snapshot.status) {
            RecordingStatus.ACTIVE, RecordingStatus.PAUSED -> viewModel.requestFinish()
            RecordingStatus.AWAITING_SAVE -> closeReview()
            RecordingStatus.IDLE -> {
                if (!ui.startRequested) {
                    cancelStart()
                }
            }
        }
    }

    LaunchedEffect(snapshot.status, snapshot.saveEligibility) {
        if (snapshot.status == RecordingStatus.AWAITING_SAVE && snapshot.saveEligibility == ActivitySaveEligibility.TOO_SHORT) {
            viewModel.trackSaveIneligible()
        }
    }

    // A Watch can finish the session while CameraX still owes us the accepted photo.
    val reviewing = snapshot.status == RecordingStatus.AWAITING_SAVE &&
        ui.pendingPhotoCapture != RecordingPhotoCapture.IN_APP
    val content: @Composable () -> Unit = {
        when {
            reviewing -> ReflectionScreen(
                snapshot = snapshot,
                launch = ui.launch,
                unitSystem = unitSystem,
                weightKilograms = weightKilograms,
                selected = ui.reflection,
                sessionEffortRating = ui.sessionEffortRating,
                onSessionEffortRating = viewModel::setSessionEffortRating,
                guidanceReport = guidanceReport,
                selectedGuidanceFeedback = selectedGuidanceFeedback,
                onGuidanceFeedbackSelect = onGuidanceFeedbackSelect,
                onFeedbackOpened = viewModel::trackWorkoutFeedbackOpened,
                photoPaths = ui.photoPaths,
                importedPhotoPaths = ui.importedPhotoPaths,
                continuationCapacity = ui.continuationCapacity,
                onSelect = viewModel::setReflection,
                onCapacitySelect = viewModel::setContinuationCapacity,
                onTakePhoto = { capturePhoto("finish_review") },
                onImportPhotos = { viewModel.trackPhotoAttempt("finish_photo_library"); importPhotoLauncher() },
                onPhotoPreviewed = viewModel::trackPhotoPreviewed,
                onRemovePhotos = { paths -> paths.forEach { File(it).delete() }; viewModel.setPhotoPaths(ui.photoPaths - paths.toSet()); viewModel.trackPhotoRemoved() },
                onReorderPhotos = { paths -> viewModel.setPhotoPaths(paths); viewModel.trackPhotoReordered() },
                onSave = save@{
                    if (viewModel.state.value.pendingMedia) return@save
                    onGuidanceFeedbackSubmit()
                    val reflection = ui.reflection
                    val review = RecordedActivityReview(snapshot, reflection, ui.continuationCapacity, ui.photoPaths, ui.importedPhotoPaths, ui.sessionEffortRating)
                    val needsLegacyStoragePermission = saveActivityPhotosToAlbum &&
                        ui.photoPaths.any { it !in ui.importedPhotoPaths } &&
                        Build.VERSION.SDK_INT <= Build.VERSION_CODES.P &&
                        context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
                            PackageManager.PERMISSION_GRANTED
                    if (needsLegacyStoragePermission) {
                        pendingPhotoAlbumSave = review
                        photoAlbumPermissionLauncher.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
                    } else {
                        saveReview(review, saveActivityPhotosToAlbum, null)
                    }
                },
                saving = ui.saving,
                onClose = ::closeReview,
            )
            snapshot.status != RecordingStatus.IDLE -> LiveRecordingScreen(
                snapshot = snapshot,
                startLocation = mapStartLocation,
                initialMapCamera = initialMapCamera,
                configuration = ui.launch,
                coachingAdvice = coachingAdvice,
                groupRun = eventGroupRun,
                participants = ui.participants,
                voiceParticipants = voiceParticipants,
                speakingParticipantId = speakingParticipantId,
                selectedVoiceParticipantId = selectedVoiceParticipantId,
                voiceBusy = voiceBusy,
                onParticipantSelected = onParticipantSelected,
                onSpeakingPromoted = onSpeakingPromoted,
                participantVoiceContent = participantVoiceContent,
                participantVoiceActions = participantVoiceActions,
                cameraVoiceContent = cameraVoiceContent,
                cameraVoiceActions = cameraVoiceActions,
                liveMapBusy = groupRunJoining || otherActiveGroupRun != null,
                onToggleActivityLiveMap = onToggleActivityLiveMap,
                locationPermission = permissionState(),
                unitSystem = unitSystem,
                weightKilograms = weightKilograms,
                mode = ui.mode,
                photoPath = ui.photoPaths.lastOrNull(),
                photoPending = ui.pendingMedia,
                onMode = { mode ->
                    if (!viewModel.state.value.pendingMedia) {
                        if (mode == RecordingSurfaceMode.CAMERA && context.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                            cameraPermissionLauncher.launch(Manifest.permission.CAMERA)
                        } else viewModel.setMode(mode)
                    }
                },
                onTakePhoto = {
                    viewModel.completePhotoCapture(RecordingPhotoCapture.IN_APP, null)
                    capturePhoto("recording")
                },
                onPhotoCaptured = { path -> viewModel.completePhotoCapture(RecordingPhotoCapture.IN_APP, path, "recording") },
                onBeginPhotoCapture = { viewModel.beginPhotoCapture(RecordingPhotoCapture.IN_APP) },
                onPhotoCancelled = { viewModel.completePhotoCapture(RecordingPhotoCapture.IN_APP, null) },
                onPause = {
                    if (snapshot.status == RecordingStatus.ACTIVE) viewModel.pause()
                },
                onResume = {
                    if (viewModel.snapshot.value.status == RecordingStatus.PAUSED) {
                        val permission = permissionState()
                        if (permission == LocationPermissionState.PRECISE || permission == LocationPermissionState.APPROXIMATE) viewModel.resume()
                        else { pendingResume = true; showLocationEducation = true }
                    }
                },
                onFinish = viewModel::requestFinish,
                onOpenAssistant = {
                    if (!viewModel.state.value.pendingMedia) onOpenAssistant()
                },
                onRecenter = viewModel::trackMapRecentered,
                onParticipantFocused = viewModel::trackGroupParticipantFocused,
                onParticipantLocationUnavailable = viewModel::trackGroupParticipantLocationUnavailable,
                workoutOptions = {
                    LiveWorkoutOptions(snapshot, ui.launch, weightKilograms, onCheerMeOn, if (liveSharingEnabled) 1 else 0) { option, enabled, reached ->
                        viewModel.setLiveOption(option, enabled, reached)
                    }
                },
                onDashboardChanged = { expanded ->
                    viewModel.trackDashboardChanged(expanded)
                    if (expanded && snapshot.activityKind == ActivityKind.RUNNING) viewModel.trackCadenceExposure("running_cadence_live")
                },
                runSimulation = snapshot.runSimulation,
                    onSimulationRate = viewModel::setRunSimulationTimeRate,
                onSimulationSpeed = viewModel::adjustRunSimulationSpeed,
                onSimulationClock = viewModel::toggleRunSimulationClock,
                onSimulationAdvance = viewModel::advanceRunSimulation,
                onStopActivityLiveMap = onStopActivityLiveMap,
                routeGuidanceContent = {
                    ui.launch.followedRoute?.let { route ->
                        routeGuidanceContent(snapshot, route, unitSystem, viewModel::trackRouteStartDirectionsOpened)
                    }
                },
            )
            ui.countdown != null -> CountdownScreen(
                startLocation = mapStartLocation,
                initialMapCamera = initialMapCamera,
                value = ui.countdown!!,
                snapshot = snapshot,
                configuration = ui.launch,
                locationPermission = permissionState(),
                runSimulation = snapshot.runSimulation,
                onCancel = {
                    cancelStart()
                },
            )
            launch.startImmediately || ui.launch.startImmediately || locationWaitJob != null || ui.startRequested -> ActivityStartSurface(
                configuration = ui.launch,
                permission = permissionState(),
                startLocation = mapStartLocation,
                initialMapCamera = initialMapCamera,
                acquiringLocation = showGpsWait,
                canCancel = !ui.startRequested,
                onCancel = ::cancelStart,
            )
            else -> ActivitySetupScreen(
                configuration = ui.launch,
                activityLiveMapEnabled = eventGroupSharing,
                activityLiveMapJoining = groupRunJoining,
                activityLiveMapBlocked = otherActiveGroupRun != null,
                onToggleActivityLiveMap = onToggleActivityLiveMap,
                onStopActivityLiveMap = onStopActivityLiveMap,
                permission = permissionState(),
                onStart = ::beginCountdown,
                onRequestLocationAccess = { showLocationEducation = true },
                onCheerMeOn = onCheerMeOn,
                cheerSelectedName = cheerSelectedName,
                cheerSelectedCount = cheerSelectedCount,
                onExit = onExit,
                onSimulationChanged = viewModel::configureSimulatedRun,
                onPauseAtGoalChanged = viewModel::setPauseAtGoalEnabled,
            )
        }
    }

    Box(modifier.fillMaxSize()) {
        if (postSaveStretchKind != null || postSaveCelebrationReview != null) {
            val activity = requireNotNull(postSaveActivity)
            postSaveRecap(activity, showPostSaveShare) { recapContent ->
                val completionContent: @Composable () -> Unit = {
                    Column {
                        GroupWorkoutCompletionPrompt(activity, viewModel::groupWorkoutCandidate, viewModel::linkGroupWorkout)
                        postSaveGroupCoachContent()
                    }
                }
                if (postSaveStretchKind != null) {
                    val review = requireNotNull(postSaveReview)
                    val export = postSavePhotoAlbumExport
                    PostWorkoutStretchRoute(
                        onShare = { showPostSaveShare = true },
                        completionContent = completionContent,
                        recapContent = recapContent,
                        fetchAudio = viewModel::fetchStretchAudio,
                        voiceProfileId = stretchVoiceProfileId,
                        isIndoor = postSaveIndoor,
                        kind = requireNotNull(postSaveStretchKind),
                        track = review.snapshot.track,
                        sessionKey = review.snapshot.sessionId ?: review.snapshot.recordedAtEpochMilliseconds.toString(),
                        onDone = {
                            postSaveCelebrationReview = null
                            postSaveReview = null
                            postSavePhotoAlbumExport = null
                            postSaveStretchKind = null
                            onSaved(review, export)
                        },
                        onEvent = { event -> viewModel.trackStretchEvent(event, requireNotNull(postSaveStretchKind)) },
                    )
                } else {
                    val review = requireNotNull(postSaveCelebrationReview)
                    PostSaveCelebration(
                        track = review.snapshot.track,
                        sessionKey = review.snapshot.sessionId ?: review.snapshot.recordedAtEpochMilliseconds.toString(),
                        onShare = { showPostSaveShare = true },
                        onDone = ::finishPostSaveCelebration,
                        completionContent = completionContent,
                        recapContent = recapContent,
                    )
                }
            }
        } else {
            RecordingPhotoContent(content)
            SnackbarHost(saveSnackbar, Modifier.align(Alignment.BottomCenter))
        }
        if (showPostSaveShare && postSaveActivity != null) {
            ActivitySharingPreview(
                activity = requireNotNull(postSaveActivity),
                unitSystem = unitSystem,
                sourceType = "post_save",
                onClose = { showPostSaveShare = false },
            )
        }
        if (isOffline && postSaveStretchKind == null && postSaveCelebrationReview == null) {
            Surface(
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 8.dp)
                    .semantics { contentDescription = context.getString(R.string.recording_offline_accessibility) },
                shape = RoundedCornerShape(50),
                color = MaterialTheme.colorScheme.surface.copy(alpha = 0.94f),
                shadowElevation = 6.dp,
            ) {
                Row(
                    Modifier.padding(horizontal = 14.dp).height(36.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    Icon(Icons.Default.CloudOff, null, tint = MaterialTheme.colorScheme.tertiary, modifier = Modifier.size(16.dp))
                    Text(stringResource(R.string.recording_offline_status), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        sessionEffect(snapshot, ui.launch.copy(
            voiceGuideEnabled = snapshot.liveVoiceGuideEnabled ?: ui.launch.voiceGuideEnabled,
            aiCoachEnabled = snapshot.liveAICoachEnabled ?: ui.launch.aiCoachEnabled,
        ))
    }

    if (showLocationEducation) LocationPermissionEducationDialog(
        onEnable = {
            showLocationEducation = false
            if (askedForLocation) {
                pendingStartAfterSettings = true
                context.openAppSettings()
            }
            else {
                LocationPermissionAccess.markRequested(context)
                askedForLocation = true
                locationPermissionLauncher.launch(LocationPermissionAccess.requestPermissions)
            }
        },
        onClose = {
            showLocationEducation = false
            if (launch.startImmediately || ui.launch.startImmediately) onExit()
        },
    )
    if (showCameraEducation) PermissionEducationDialog(
        title = stringResource(R.string.recording_camera_permission_title),
        body = stringResource(R.string.recording_camera_permission_body),
        confirm = stringResource(R.string.recording_open_settings),
        onConfirm = { showCameraEducation = false; context.openAppSettings() },
        onDismiss = { showCameraEducation = false },
    )
    if (showFinishConfirmation) AlertDialog(
        onDismissRequest = viewModel::cancelFinish,
        title = { Text(stringResource(R.string.recording_finish_title)) },
        text = { Text(stringResource(R.string.recording_finish_body)) },
        confirmButton = { TextButton(onClick = viewModel::finish, enabled = !ui.pendingMedia) { Text(stringResource(R.string.recording_finish)) } },
        dismissButton = { TextButton(onClick = viewModel::cancelFinish) { Text(stringResource(R.string.recording_keep_going)) } },
    )
    if (ui.showDiscardConfirmation) AlertDialog(
        onDismissRequest = viewModel::cancelDiscard,
        title = { Text(stringResource(R.string.recording_discard_review_title)) },
        text = { Text(stringResource(R.string.recording_discard_review_message)) },
        confirmButton = { TextButton(
            enabled = !ui.discarding,
            onClick = {
                scope.launch {
                    if (viewModel.discard()) {
                        ui.photoPaths.forEach { File(it).delete() }
                        onExit()
                    }
                }
            },
        ) { Text(stringResource(R.string.recording_discard)) } },
        dismissButton = { TextButton(onClick = viewModel::cancelDiscard) { Text(stringResource(R.string.recording_cancel)) } },
    )
}

@Composable
private fun ActivitySetupScreen(
    configuration: RecordingLaunchConfiguration,
    activityLiveMapEnabled: Boolean,
    activityLiveMapJoining: Boolean,
    activityLiveMapBlocked: Boolean,
    onToggleActivityLiveMap: () -> Unit,
    onStopActivityLiveMap: () -> Unit,
    permission: LocationPermissionState,
    onStart: () -> Unit,
    onRequestLocationAccess: () -> Unit,
    onCheerMeOn: () -> Unit,
    cheerSelectedName: String?,
    cheerSelectedCount: Int,
    onExit: () -> Unit,
    onSimulationChanged: (Boolean) -> Unit,
    onPauseAtGoalChanged: (Boolean) -> Unit,
) {
    Scaffold(contentWindowInsets = WindowInsets.safeDrawing) { padding ->
        LazyColumn(
            modifier = Modifier.fillMaxSize().padding(padding).padding(horizontal = 20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            item {
                TextButton(onClick = onExit) { Text(stringResource(R.string.recording_close)) }
                Text(configuration.title ?: stringResource(R.string.recording_freestyle), style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.Bold)
                Text(goalLabel(configuration.goal), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            configuration.activityEventId?.let { eventId ->
                item {
                    val sharing = activityLiveMapEnabled
                    val liveShareAccessibilityLabel = stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_share_location)
                    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer)) {
                        Row(Modifier.fillMaxWidth().padding(16.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)) {
                                Text(liveShareAccessibilityLabel,style=MaterialTheme.typography.titleSmall,fontWeight=FontWeight.SemiBold)
                                Text(stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_share_location_detail),style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            Switch(
                                checked = sharing,
                                onCheckedChange = { if (it != sharing) onToggleActivityLiveMap() },
                                enabled = !activityLiveMapJoining && !activityLiveMapBlocked,
                                modifier = Modifier.semantics { contentDescription = liveShareAccessibilityLabel },
                            )
                        }
                    }
                    if(activityLiveMapJoining)LinearProgressIndicator(Modifier.fillMaxWidth())
                }
            }
            if (configuration.workoutSteps.isNotEmpty()) {
                item { Text(stringResource(R.string.recording_workout_plan), style = MaterialTheme.typography.titleMedium) }
                itemsIndexed(configuration.workoutSteps) { index, step -> WorkoutStepRow(index, step) }
            }
            item {
                val pauseAtGoalLabel = stringResource(R.string.live_pause_at_goal)
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer)) {
                    Row(
                        Modifier.fillMaxWidth().padding(16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(pauseAtGoalLabel, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                        }
                        Switch(
                            checked = configuration.autoStopAtGoal == true,
                            onCheckedChange = onPauseAtGoalChanged,
                            modifier = Modifier.semantics { contentDescription = pauseAtGoalLabel },
                        )
                    }
                }
            }
            item {
                val hasCheerRecipients = cheerSelectedCount > 0
                OutlinedButton(
                    onClick = onCheerMeOn,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp),
                    colors = ButtonDefaults.outlinedButtonColors(
                        containerColor = if (hasCheerRecipients) MaterialTheme.colorScheme.primaryContainer else Color.Transparent,
                        contentColor = if (hasCheerRecipients) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.primary,
                    ),
                ) {
                    Icon(if (hasCheerRecipients) Icons.Default.Check else PlainstrideIcons.Cheer, null)
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.Start) {
                        Text(stringResource(R.string.recording_cheer_on), fontWeight = FontWeight.SemiBold)
                        Text(
                            when {
                                cheerSelectedCount > 1 -> stringResource(R.string.recording_cheer_selected_count, cheerSelectedCount)
                                cheerSelectedName != null -> stringResource(R.string.recording_cheer_selected, cheerSelectedName)
                                cheerSelectedCount == 1 -> stringResource(R.string.recording_cheer_generic)
                                else -> stringResource(R.string.recording_cheer_off)
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = if (hasCheerRecipients) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
            if (BuildConfig.DEBUG) {
                item {
                    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer)) {
                        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(stringResource(R.string.recording_simulation_testing_section), style = MaterialTheme.typography.labelLarge)
                                    Text(stringResource(R.string.recording_simulation_setup_title), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                                }
                                Switch(configuration.simulatedRunEnabled, onCheckedChange = onSimulationChanged)
                            }
                            Text(stringResource(R.string.recording_simulation_setup_detail), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            if (configuration.simulatedRunEnabled) {
                                Text(stringResource(R.string.recording_simulation_route_name), style = MaterialTheme.typography.labelMedium)
                            }
                        }
                    }
                }
            }
            item {
                if (!configuration.indoor && (permission == LocationPermissionState.NOT_REQUESTED || permission == LocationPermissionState.DENIED)) {
                    LocationEnableChip(onClick = onRequestLocationAccess)
                }
                if (permission == LocationPermissionState.APPROXIMATE) {
                    PermissionBanner(stringResource(R.string.recording_approximate_warning))
                }
                Button(onClick = onStart, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) {
                    Icon(Icons.Default.PlayArrow, null)
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.recording_start))
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }
}

@Composable
private fun CountdownScreen(
    startLocation: MapCoordinate?,
    value: Int,
    snapshot: RecordingSnapshot,
    configuration: RecordingLaunchConfiguration,
    locationPermission: LocationPermissionState,
    runSimulation: RunSimulationState?,
    onCancel: () -> Unit,
    initialMapCamera: MapCameraSnapshot? = null,
) {
    val progress = (4 - value.coerceIn(0, 3)) / 4f
    val label = if (value == 0) stringResource(R.string.recording_go) else value.toString()
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        TrackMap(snapshot, configuration, Modifier.fillMaxSize(), startLocation = startLocation, initialMapCamera = initialMapCamera)
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.42f)))
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(20.dp)) {
            Box(Modifier.size(188.dp), contentAlignment = Alignment.Center) {
                Canvas(Modifier.fillMaxSize()) {
                    val stroke = 8.dp.toPx()
                    drawArc(
                        color = Color.White.copy(alpha = 0.2f),
                        startAngle = -90f,
                        sweepAngle = 360f,
                        useCenter = false,
                        style = Stroke(stroke),
                    )
                    drawArc(
                        color = Color(0xFFFF9F0A),
                        startAngle = -90f,
                        sweepAngle = 360f * progress,
                        useCenter = false,
                        style = Stroke(stroke, cap = StrokeCap.Round),
                    )
                }
                Text(
                    label,
                    style = if (value == 0) MaterialTheme.typography.displayMedium else MaterialTheme.typography.displayLarge,
                    color = Color.White,
                    fontWeight = FontWeight.Black,
                    maxLines = 1,
                    modifier = Modifier.semantics { contentDescription = label },
                )
            }
            Text("Plainstride", style = MaterialTheme.typography.titleMedium, color = Color.White.copy(alpha = 0.86f), fontWeight = FontWeight.SemiBold)
        }
        TextButton(onClick = onCancel, modifier = Modifier.align(Alignment.BottomCenter).padding(32.dp)) {
            Text(stringResource(R.string.recording_cancel), color = Color.White)
        }
    }
}

@Composable
private fun ActivityStartSurface(
    configuration: RecordingLaunchConfiguration,
    permission: LocationPermissionState,
    startLocation: MapCoordinate?,
    acquiringLocation: Boolean,
    canCancel: Boolean,
    onCancel: () -> Unit,
    initialMapCamera: MapCameraSnapshot? = null,
) {
    Box(Modifier.fillMaxSize()) {
        PlainstrideRouteMap(
            points = configuration.followedRoute?.points.orEmpty().map { MapCoordinate(it.latitude, it.longitude) },
            modifier = Modifier.fillMaxSize(),
            showUserLocation = permission == LocationPermissionState.PRECISE || permission == LocationPermissionState.APPROXIMATE,
            preciseLocationGranted = permission == LocationPermissionState.PRECISE,
            focusOnUser = true,
            initialCameraCoordinate = startLocation,
            initialCameraSnapshot = initialMapCamera,
            deferUntilInitialCameraCoordinate = configuration.followedRoute?.points.isNullOrEmpty(),
            followZoom = initialMapCamera?.zoom ?: 17f,
            bottomContentPadding = 128.dp,
        )
        if (acquiringLocation) Surface(
            modifier = Modifier.align(Alignment.BottomCenter).padding(24.dp),
            shape = RoundedCornerShape(24.dp),
            color = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f),
            shadowElevation = 6.dp,
        ) {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                Text(stringResource(R.string.recording_acquiring_location), Modifier.weight(1f))
                if (canCancel) TextButton(onClick = onCancel) { Text(stringResource(R.string.recording_cancel)) }
            }
        }
    }
}

@Composable
private fun LiveRecordingScreen(
    snapshot: RecordingSnapshot,
    startLocation: MapCoordinate?,
    initialMapCamera: MapCameraSnapshot?,
    configuration: RecordingLaunchConfiguration,
    groupRun: SharedLiveRun?,
    participants: List<com.plainstride.outbound.core.model.activity.GroupActivityParticipant>,
    voiceParticipants: List<GroupActivityPerson>,
    speakingParticipantId: String?,
    selectedVoiceParticipantId: String?,
    voiceBusy: Boolean,
    onParticipantSelected: (GroupActivityPerson) -> Unit,
    onSpeakingPromoted: () -> Unit,
    participantVoiceContent: @Composable () -> Unit,
    participantVoiceActions: @Composable ((GroupActivityPerson) -> Unit) -> Unit,
    cameraVoiceContent: @Composable () -> Unit,
    cameraVoiceActions: @Composable () -> Unit,
    liveMapBusy: Boolean,
    onToggleActivityLiveMap: () -> Unit,
    locationPermission: LocationPermissionState,
    unitSystem: MeasurementUnitSystem,
    weightKilograms: Double?,
    mode: RecordingSurfaceMode,
    photoPath: String?,
    photoPending: Boolean,
    onMode: (RecordingSurfaceMode) -> Unit,
    onTakePhoto: () -> Unit,
    onPhotoCaptured: (String) -> Unit,
    onBeginPhotoCapture: () -> Boolean,
    onPhotoCancelled: () -> Unit,
    onPause: () -> Unit,
    onResume: () -> Unit,
    onFinish: () -> Unit,
    onOpenAssistant: () -> Unit,
    onDashboardChanged: (Boolean) -> Unit,
    workoutOptions: @Composable () -> Unit,
    onRecenter: () -> Unit,
    onParticipantFocused: (String) -> Unit,
    onParticipantLocationUnavailable: (String) -> Unit,
    runSimulation: RunSimulationState?,
    onSimulationRate: (Int) -> Unit,
    onSimulationSpeed: (Double) -> Unit,
    onSimulationClock: () -> Unit,
    onSimulationAdvance: (Int) -> Unit,
    onStopActivityLiveMap: () -> Unit = {},
    routeGuidanceContent: @Composable () -> Unit,
    coachingAdvice: String? = null,
) {
    val density = LocalDensity.current
    val context = LocalContext.current
    var bottomControlsHeight by remember { mutableStateOf(128.dp) }
    var focusedParticipant by remember { mutableStateOf<String?>(null) }
    var recenterRequest by remember { mutableIntStateOf(0) }
    var dashboardExpanded by remember { mutableStateOf(false) }
    val participantScroll = androidx.compose.foundation.lazy.rememberLazyListState()
    var participantStripTouched by remember { mutableStateOf(false) }
    var promotedIds by remember(configuration.activityEventId) { mutableStateOf(emptyList<String>()) }
    LaunchedEffect(speakingParticipantId, selectedVoiceParticipantId, voiceBusy, participantScroll.isScrollInProgress, participantStripTouched) {
        val speaker = speakingParticipantId
        if (speaker != null && speaker != selectedVoiceParticipantId && !voiceBusy && !participantScroll.isScrollInProgress && !participantStripTouched) {
            promotedIds = listOf(speaker) + promotedIds.filterNot { it == speaker }
            participantScroll.scrollToItem(0)
            onSpeakingPromoted()
        }
    }
    val topCardsInset = if(mode==RecordingSurfaceMode.MAP)16.dp else 76.dp
    val recenterBottomInset = 28.dp
    val recenterSize = 48.dp
    val overlayGap = 12.dp
    val locationClock = rememberGroupLocationClock(groupRun?.id)
    val liveParticipants = groupRun?.participants.orEmpty().filter { it.status != "left" }

    fun locationUnavailable(source: String) {
        onParticipantLocationUnavailable(source)
        Toast.makeText(context, com.plainstride.outbound.core.designsystem.R.string.group_activity_location_unavailable, Toast.LENGTH_SHORT).show()
    }

    fun focusParticipant(userId: String, source: String) {
        val live = liveParticipants.firstOrNull { it.userId == userId }
        val isCurrentUser = userId == groupRun?.currentUserId
        val hasVisibleLocation = live?.latitude != null && live.longitude != null &&
            (live.status in setOf("active", "stale") || (groupLocationAgeSeconds(live.lastLocationAt, locationClock)?.let { it < 300 } == true))
        if (live == null || (if (isCurrentUser) snapshot.latestLocation == null else !hasVisibleLocation)) {
            locationUnavailable(source)
            return
        }
        focusedParticipant = live.id.takeUnless { isCurrentUser }
        recenterRequest++
        onParticipantFocused(source)
    }

    val energyKilocalories = WorkoutCalorieEstimator.liveEnergyKilocalories(
        activityType = snapshot.activityKind.toActivityType(),
        distanceMeters = snapshot.distanceMeters,
        durationSeconds = snapshot.elapsedSeconds.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(),
        elevationGainMeters = snapshot.elevationGainMeters,
        weightKilograms = weightKilograms,
    )
    BoxWithConstraints(Modifier.fillMaxSize().background(if (mode == RecordingSurfaceMode.CAMERA) Color.Black else MaterialTheme.colorScheme.surface)) {
        // Let the map own its gestures, as on iOS. Switch back using the surface button.
        TrackMap(snapshot, configuration, Modifier.fillMaxSize().then(if(mode==RecordingSurfaceMode.CAMERA)Modifier.clearAndSetSemantics { invisibleToUser() } else Modifier), groupRun, focusedParticipant, startLocation = startLocation, initialMapCamera = initialMapCamera, recenterRequest = recenterRequest) {
            focusedParticipant = it
            recenterRequest++
            onParticipantFocused("map_pin")
        }
        if (mode == RecordingSurfaceMode.CAMERA) CameraSurface(
            photoPath = photoPath,
            photoPending = photoPending,
            onBeginCapture = onBeginPhotoCapture,
            onCaptured = onPhotoCaptured,
            onTakePhoto = onTakePhoto,
            onCancelled = onPhotoCancelled,
            modifier = Modifier.fillMaxSize().pointerInput(photoPending) {
                detectHorizontalDragGestures { _, amount ->
                    if (!photoPending && amount < -18) onMode(RecordingSurfaceMode.MAP)
                }
            },
            captureBottomInset=bottomControlsHeight+recenterBottomInset+recenterSize+8.dp,
        )

        if (!dashboardExpanded) Row(Modifier.align(Alignment.TopEnd).padding(16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val controlColor = if (mode == RecordingSurfaceMode.CAMERA) Color.Black.copy(alpha = 0.52f) else MaterialTheme.colorScheme.surface.copy(alpha = 0.94f)
            val controlContentColor = if (mode == RecordingSurfaceMode.CAMERA) Color.White else MaterialTheme.colorScheme.onSurface
            Surface(shape = CircleShape, color = controlColor, contentColor = controlContentColor, tonalElevation = 6.dp) {
                IconButton(onClick = onOpenAssistant, enabled = !photoPending) {
                    Icon(Icons.Default.AutoAwesome, contentDescription = stringResource(R.string.recording_open_assistant))
                }
            }

        }
        // Reserve the recenter button's entire touch target below the scrollable
        // cards, including on short screens and with an expanded Group roster.
        val maxCardsHeight = if (mode == RecordingSurfaceMode.MAP) {
            (maxHeight - bottomControlsHeight - topCardsInset - recenterBottomInset - (recenterSize*2+8.dp) - overlayGap).coerceAtLeast(0.dp)
        } else {
            (maxHeight - bottomControlsHeight - 180.dp).coerceAtLeast(120.dp)
        }
        Column(Modifier.align(Alignment.TopCenter).padding(top = topCardsInset, start = 12.dp, end = 12.dp)
            .heightIn(max = maxCardsHeight)
            .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (BuildConfig.DEBUG && runSimulation != null) {
                RunSimulationControls(
                    state = runSimulation,
                    isActive = snapshot.status == RecordingStatus.ACTIVE,
                    onRate = onSimulationRate,
                    onSpeed = onSimulationSpeed,
                    onClock = onSimulationClock,
                    onAdvance = onSimulationAdvance,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (!dashboardExpanded && configuration.activityEventId != null) {
                com.plainstride.outbound.core.designsystem.GroupActivityPresencePanel(configuration.activityEventTitle ?: stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_label), participants, groupRun?.participants?.any { it.userId == groupRun.currentUserId && it.status in setOf("active", "stale") } == true, liveMapBusy, onToggleActivityLiveMap,
                    Modifier.fillMaxWidth().padding(end=if(mode==RecordingSurfaceMode.MAP)64.dp else 0.dp),
                    avatar = { person -> com.plainstride.outbound.feature.social.SocialProfileAvatar(com.plainstride.outbound.feature.social.SocialPerson(person.id, person.displayName, avatarUrl = person.avatarUrl), entrySource = "live_group_roster", size = 40.dp) },
                    showsParticipantRoster = mode == RecordingSurfaceMode.CAMERA)
            }
            if (mode == RecordingSurfaceMode.MAP && !dashboardExpanded) {
                participantVoiceActions { person -> focusParticipant(person.id,"voice_roster") }
                val attendees = if (configuration.activityEventId != null) {
                    val eventAttendees = participants.filter { it.status in setOf("going", "participating") || it.startedAt != null || it.isRecording }
                    val attendeeIds = eventAttendees.map { it.person.id }.toSet()
                    // Live membership can arrive before the next event-roster refresh.
                    eventAttendees + liveParticipants.filter { it.userId !in attendeeIds }.map {
                        GroupActivityParticipant(GroupActivityPerson(it.userId, it.displayName))
                    }
                } else liveParticipants.filter { it.userId != groupRun?.currentUserId }.map {
                    GroupActivityParticipant(GroupActivityPerson(it.userId, it.displayName))
                }
                val allAttendees = (attendees + voiceParticipants.filter { voice -> attendees.none { it.person.id == voice.id } }.map { GroupActivityParticipant(it) })
                    .sortedBy { promotedIds.indexOf(it.person.id).takeIf { index -> index >= 0 } ?: Int.MAX_VALUE }
                if (allAttendees.isNotEmpty()) GroupParticipantStrip(
                    attendees = allAttendees,
                    groupRun = groupRun,
                    displayedAt = locationClock,
                    onSelect = { live -> focusParticipant(live.userId, "participant_pill") },
                    onPersonSelected = onParticipantSelected,
                    speakingParticipantId = speakingParticipantId.takeUnless { it == selectedVoiceParticipantId },
                    scrollState = participantScroll,
                    onTouchChanged = { participantStripTouched = it },
                    focusedParticipantId = focusedParticipant,
                    onLocationUnavailable = { locationUnavailable("participant_pill") },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (mode == RecordingSurfaceMode.MAP && !dashboardExpanded) {
                participantVoiceContent()
            }
            if (mode == RecordingSurfaceMode.CAMERA && !dashboardExpanded) cameraVoiceContent()
        }
        if (mode==RecordingSurfaceMode.CAMERA && !dashboardExpanded) {
            Box(Modifier.align(Alignment.BottomEnd).padding(end=16.dp,bottom=bottomControlsHeight+recenterBottomInset+recenterSize*3+64.dp)) { cameraVoiceActions() }
        }
        if (!dashboardExpanded) {
            Column(Modifier.align(Alignment.BottomEnd).padding(bottom=bottomControlsHeight+recenterBottomInset,end=16.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                Surface(Modifier.size(recenterSize),shape=CircleShape,color=if(mode==RecordingSurfaceMode.CAMERA)MaterialTheme.colorScheme.scrim.copy(alpha=.6f) else MaterialTheme.colorScheme.surface.copy(alpha=.94f),contentColor=if(mode==RecordingSurfaceMode.CAMERA)Color.White else MaterialTheme.colorScheme.onSurface,tonalElevation=6.dp) {
                    IconButton(
                        onClick = { onMode(if (mode == RecordingSurfaceMode.MAP) RecordingSurfaceMode.CAMERA else RecordingSurfaceMode.MAP) },
                        enabled = !photoPending,
                    ) {
                        Icon(if(mode==RecordingSurfaceMode.MAP)Icons.Default.CameraAlt else Icons.Default.Map,stringResource(if(mode==RecordingSurfaceMode.MAP)R.string.recording_show_camera else R.string.recording_show_map))
                    }
                }
                if(mode==RecordingSurfaceMode.MAP)Surface(Modifier.size(recenterSize),shape=CircleShape,tonalElevation=6.dp) {
                    IconButton(onClick={focusedParticipant=null;recenterRequest++;onRecenter()}) {Icon(Icons.Default.MyLocation,stringResource(R.string.recording_recenter))}
                }
            }
        }
        if (configuration.activityEventId == null && groupRun != null && !dashboardExpanded) {
            TextButton(onClick = onStopActivityLiveMap, modifier = Modifier.align(Alignment.TopCenter).padding(top = 62.dp)) { Text(stringResource(R.string.recording_group_stop_sharing)) }
        }
        if (snapshot.status != RecordingStatus.AWAITING_SAVE) Column(
            Modifier.align(Alignment.BottomCenter).onSizeChanged { bottomControlsHeight = with(density) { it.height.toDp() } },
        ) {
            if (mode == RecordingSurfaceMode.MAP && !dashboardExpanded) {
                Box(Modifier.padding(horizontal = 16.dp)) { routeGuidanceContent() }
            }
            if (!coachingAdvice.isNullOrBlank()) {
                Surface(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.surfaceVariant) {
                    Text(coachingAdvice, Modifier.padding(14.dp), style = MaterialTheme.typography.bodyMedium)
                }
            }
            SessionDashboard(snapshot, configuration, unitSystem, energyKilocalories, dashboardExpanded, {
                if (dashboardExpanded != it) {
                    dashboardExpanded = it
                    onDashboardChanged(it)
                }
            }, Modifier, onPause, onResume, onFinish, !photoPending, workoutOptions)
        }
    }
}

@Composable
private fun RunSimulationControls(
    state: RunSimulationState,
    isActive: Boolean,
    onRate: (Int) -> Unit,
    onSpeed: (Double) -> Unit,
    onClock: () -> Unit,
    onAdvance: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val timeRateLabel = stringResource(R.string.recording_simulation_time_rate)
    val decreaseSpeedLabel = stringResource(R.string.recording_simulation_speed_decrease)
    val increaseSpeedLabel = stringResource(R.string.recording_simulation_speed_increase)
    var showRateMenu by remember { mutableStateOf(false) }
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.96f),
        shadowElevation = 8.dp,
        border = androidx.compose.foundation.BorderStroke(1.dp, Color(0xFFFF9800).copy(alpha = 0.6f)),
    ) {
        Column(Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                Icon(Icons.AutoMirrored.Filled.DirectionsRun, contentDescription = null, tint = Color(0xFFEF6C00))
                Text(stringResource(R.string.recording_simulation_title), style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                Text(formatDuration(state.elapsedSeconds.toLong()), style = MaterialTheme.typography.labelMedium, fontFamily = FontFamily.Monospace)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Button(onClick = onClock, enabled = isActive && !state.isComplete) {
                    Icon(if (state.isClockRunning) Icons.Default.Pause else Icons.Default.PlayArrow, contentDescription = null)
                    Text(stringResource(if (state.isClockRunning) R.string.recording_simulation_pause_button else R.string.recording_simulation_start_button))
                }
                Text(timeRateLabel, style = MaterialTheme.typography.labelMedium)
                Box {
                    OutlinedButton(onClick = { showRateMenu = true }, enabled = !state.isComplete,
                        modifier = Modifier.semantics { contentDescription = "$timeRateLabel ${state.timeRate}×" },
                        contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 8.dp)) {
                        Text("${state.timeRate}×")
                        Icon(Icons.Default.ArrowDropDown, contentDescription = null)
                    }
                    DropdownMenu(expanded = showRateMenu, onDismissRequest = { showRateMenu = false }) {
                        listOf(1, 10, 60).forEach { rate ->
                            DropdownMenuItem(
                                text = { Text("${rate}×") },
                                leadingIcon = { if (rate == state.timeRate) Icon(Icons.Default.Check, contentDescription = null) },
                                onClick = { onRate(rate); showRateMenu = false },
                            )
                        }
                    }
                }
                Spacer(Modifier.weight(1f))
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                TextButton(
                    onClick = { onSpeed(-1.0) },
                    modifier = Modifier.semantics { contentDescription = decreaseSpeedLabel },
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 7.dp),
                ) { Text("−") }
                Text(String.format(java.util.Locale.getDefault(), stringResource(R.string.recording_simulation_speed_format), state.speedKilometersPerHour), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace)
                TextButton(
                    onClick = { onSpeed(1.0) },
                    modifier = Modifier.semantics { contentDescription = increaseSpeedLabel },
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 7.dp),
                ) { Text("+") }
                Spacer(Modifier.weight(1f))
                OutlinedButton(onClick = { onAdvance(60) }, enabled = isActive && !state.isComplete, contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 8.dp)) {
                    Text(stringResource(R.string.recording_simulation_advance_one_minute))
                }
                OutlinedButton(onClick = { onAdvance(300) }, enabled = isActive && !state.isComplete, contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 8.dp)) {
                    Text(stringResource(R.string.recording_simulation_advance_five_minutes))
                }
            }
        }
    }
}

/** One-second display clock so pins and pill copy expire without incoming updates. */
@Composable
internal fun rememberGroupLocationClock(groupRunId: String?): java.time.Instant {
    var displayedAt by remember { mutableStateOf(java.time.Instant.now()) }
    LaunchedEffect(groupRunId) {
        while (groupRunId != null) {
            displayedAt = java.time.Instant.now()
            delay(1_000)
        }
    }
    return displayedAt
}

/** Age of a participant's last GPS measurement relative to the displayed clock. */
internal fun groupLocationAgeSeconds(lastLocationAt: String?, displayedAt: java.time.Instant): Long? =
    lastLocationAt?.let {
        runCatching { java.time.Duration.between(java.time.Instant.parse(it), displayedAt).seconds.coerceAtLeast(0) }.getOrNull()
    }

/** A fix is stale once it is older than 15 seconds or the server marks it stale. */
internal fun groupLocationIsStale(status: String, ageSeconds: Long?): Boolean =
    status == "stale" || (ageSeconds ?: 0) > 15

/** Stale participant pins fade; fresh ones stay fully opaque. */
internal fun groupMarkerAlpha(status: String, ageSeconds: Long?): Float =
    if (status == "active" && ageSeconds != null && ageSeconds <= 15) 1f else 0.52f

/** Runner pills for the live group map: name, update age, and reported GPS accuracy. */
@Composable
internal fun GroupParticipantStrip(
    attendees: List<com.plainstride.outbound.core.model.activity.GroupActivityParticipant>,
    groupRun: SharedLiveRun?,
    displayedAt: java.time.Instant,
    onSelect: (com.plainstride.outbound.core.model.activity.SharedLiveParticipant) -> Unit,
    modifier: Modifier = Modifier,
    avatar: @Composable (com.plainstride.outbound.core.model.activity.GroupActivityPerson) -> Unit = { person ->
        com.plainstride.outbound.feature.social.SocialProfileAvatar(
            com.plainstride.outbound.feature.social.SocialPerson(person.id, person.displayName, avatarUrl = person.avatarUrl),
            entrySource = "live_group_map_strip", size = 36.dp,
        )
    },
    onLocationUnavailable: () -> Unit = {},
    onPersonSelected: (GroupActivityPerson) -> Unit = {},
    speakingParticipantId: String? = null,
    scrollState: androidx.compose.foundation.lazy.LazyListState = androidx.compose.foundation.lazy.rememberLazyListState(),
    focusedParticipantId: String? = null,
    onTouchChanged: (Boolean) -> Unit = {},
) {
    val touchChanged by rememberUpdatedState(onTouchChanged)
    androidx.compose.foundation.lazy.LazyRow(modifier.pointerInput(Unit) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed=false,pass=PointerEventPass.Initial)
            touchChanged(true)
            try { do { val event=awaitPointerEvent(PointerEventPass.Initial) } while(event.changes.any { it.pressed }) }
            finally { touchChanged(false) }
        }
    }, state = scrollState, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(attendees.size, key = { attendees[it].person.id }) { index ->
            val person = attendees[index].person
            val live = groupRun?.participants?.firstOrNull { it.userId == person.id && it.status != "left" }
            val age = groupLocationAgeSeconds(live?.lastLocationAt, displayedAt)
            val status = when {
                live == null || live.status !in setOf("active", "stale") -> stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_not_sharing)
                live.latitude == null || live.longitude == null -> stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_waiting)
                groupLocationIsStale(live.status, age) -> stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_stale, formatDuration(age ?: 0))
                else -> stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_recent, formatDuration(age ?: 0))
            }
            val accuracy = live?.accuracyMeters?.takeIf { it.isFinite() && it >= 0 }?.let {
                stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_location_accuracy,it.toInt())
            }
            val speaking = if(speakingParticipantId==person.id)stringResource(R.string.recording_group_speaking) else null
            val description = listOfNotNull(speaking,status,accuracy).joinToString(", ")
            Row(verticalAlignment = Alignment.CenterVertically) {
                avatar(person)
                Surface(shape = CircleShape, tonalElevation = 6.dp,
                    border = androidx.compose.foundation.BorderStroke(1.dp, if(live?.id != null && live.id==focusedParticipantId)LocalPlainstrideThemeColors.current.action else MaterialTheme.colorScheme.outlineVariant)) {
                    Row(Modifier.heightIn(min = 48.dp).clickable {
                        if (live != null) onSelect(live) else onLocationUnavailable()
                        onPersonSelected(person)
                    }.semantics(mergeDescendants = true) {
                        contentDescription = person.displayName
                        stateDescription = description
                    }.padding(horizontal = 10.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                        Text(groupParticipantShortName(person,attendees.map { it.person }),Modifier.widthIn(min=48.dp,max=96.dp),style=MaterialTheme.typography.labelMedium,maxLines=1,overflow=TextOverflow.Ellipsis)
                        if (speaking != null) GroupSpeakingWaveform(null, Modifier.size(18.dp))
                        Icon(if(live?.status in setOf("active","stale"))Icons.Default.LocationOn else Icons.Default.LocationOff,null,Modifier.size(14.dp),tint=if(live?.status in setOf("active","stale"))MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

/** Match the shared compact roster while disambiguating duplicate first names. */
internal fun groupParticipantShortName(person:GroupActivityPerson,people:List<GroupActivityPerson>):String {
    val parts=person.displayName.trim().split(Regex("\\s+"))
    val first=parts.firstOrNull().orEmpty()
    val duplicate=people.count { it.displayName.trim().substringBefore(' ').equals(first,ignoreCase=true) }>1
    return if(duplicate&&parts.size>1)"$first ${parts.last().first()}." else first
}

@Composable
private fun TrackMap(
    snapshot: RecordingSnapshot,
    configuration: RecordingLaunchConfiguration,
    modifier: Modifier = Modifier,
    groupRun: SharedLiveRun? = null,
    focusedParticipant: String? = null,
    startLocation: MapCoordinate? = null,
    recenterRequest: Int = 0,
    initialMapCamera: MapCameraSnapshot? = null,
    onFocus: (String?) -> Unit = {},
) {
    val locationClock = rememberGroupLocationClock(groupRun?.id)
    val recorded = rememberMapTrackCoordinates(snapshot.track) { MapCoordinate(it.latitude, it.longitude) }
    val plannedPoints = configuration.followedRoute?.points.orEmpty()
    val planned = remember(plannedPoints) { plannedPoints.map { MapCoordinate(it.latitude, it.longitude) } }
    val trackColor = MaterialTheme.colorScheme.primary
    val recordedSegments = remember(recorded, snapshot.trackSegmentStartIndices, trackColor) {
        buildList {
            val starts = (snapshot.trackSegmentStartIndices + 0).filter { it in recorded.indices }.sorted()
            starts.forEachIndexed { index, start ->
                val end = starts.getOrNull(index + 1) ?: recorded.size
                if (end - start > 1) add(MapRouteSegment(recorded.subList(start, end), trackColor))
            }
        }
    }
    PlainstrideLiveRouteMap(
        additionalMarkers = groupRun?.participants.orEmpty().filter { it.userId != groupRun?.currentUserId && it.status != "left" && (it.status in setOf("active", "stale") || it.lastLocationAt?.let { timestamp -> runCatching { java.time.Duration.between(java.time.Instant.parse(timestamp), java.time.Instant.now()).seconds < 300 }.getOrDefault(false) } == true) }.mapNotNull { participant ->
            val latitude = participant.latitude ?: return@mapNotNull null
            val longitude = participant.longitude ?: return@mapNotNull null
            val age = groupLocationAgeSeconds(participant.lastLocationAt, locationClock)
            com.plainstride.outbound.core.designsystem.MapRouteMarker(participant.id, MapCoordinate(latitude, longitude), participant.displayName,
                selected = participant.id == focusedParticipant,
                animatePosition = participant.id != focusedParticipant,
                alpha = groupMarkerAlpha(participant.status, age),
                participantInitials = participant.displayName.split(" ").filter { it.isNotEmpty() }.take(2)
                    .joinToString("") { part -> part.substring(0, part.offsetByCodePoints(0, 1)) }.uppercase().ifEmpty { "?" })
        },
        onAdditionalMarkerClick = { id -> onFocus(id.takeUnless { it == "live-runner" }) },
        followRunner = focusedParticipant == null,
        recenterRequest = recenterRequest,
        resumeFollowAfterGesture = false,
        deferUntilInitialCameraCoordinate = true,
        zoom = initialMapCamera?.zoom ?: 17f,
        initialCameraSnapshot = initialMapCamera,
        recordedRoute = recorded,
        plannedRoute = planned,
        recordedRouteSegments = recordedSegments,
        runnerLocation = snapshot.latestLocation?.let { MapCoordinate(it.latitude, it.longitude) } ?: startLocation,
        modifier = modifier,
        showRunnerMascot = true,
        runnerMoving = snapshot.status == RecordingStatus.ACTIVE,
        showEndpointMarkers = planned.size > 1,
        bottomContentPadding = 128.dp,
    )
    Box(modifier, contentAlignment = Alignment.Center) {
        if (snapshot.latestLocation == null && startLocation == null) Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Default.MyLocation, null)
            Text(stringResource(R.string.recording_acquiring_location))
        }
    }
}


@Composable
private fun CameraSurface(
    photoPath: String?,
    photoPending: Boolean,
    onBeginCapture: () -> Boolean,
    onCaptured: (String) -> Unit,
    onTakePhoto: () -> Unit,
    onCancelled: () -> Unit,
    modifier: Modifier = Modifier,
    captureBottomInset: androidx.compose.ui.unit.Dp?=null,
) {
    Box(modifier) {
        InAppCamera(
            capturePending = photoPending,
            onBeginCapture = onBeginCapture,
            onCaptured = onCaptured,
            onUnavailable = onTakePhoto,
            onCancelled = onCancelled,
            modifier = Modifier.fillMaxSize(),
            captureBottomInset = captureBottomInset,
        )
        RecordingPhoto(
            photoPath,
            description = stringResource(R.string.recording_activity_photo),
            contentScale = ContentScale.Crop,
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .padding(end = 28.dp, bottom = 164.dp)
                .size(58.dp)
                .clip(RoundedCornerShape(12.dp))
                .border(2.dp, Color.White, RoundedCornerShape(12.dp)),
        )
    }
}

@Composable
private fun SessionDashboard(
    snapshot: RecordingSnapshot,
    configuration: RecordingLaunchConfiguration,
    unitSystem: MeasurementUnitSystem,
    energyKilocalories: Double?,
    expanded: Boolean,
    onExpandedChanged: (Boolean) -> Unit,
    modifier: Modifier,
    onPause: () -> Unit,
    onResume: () -> Unit,
    onFinish: () -> Unit,
    finishEnabled:Boolean,
    workoutOptions: @Composable () -> Unit,
) {
    val theme = LocalPlainstrideThemeColors.current
    Card(
        modifier = if (expanded) {
            modifier.fillMaxSize()
        } else {
            modifier.padding(horizontal = 16.dp, vertical = 12.dp).fillMaxWidth()
        },
        shape = if (expanded) RoundedCornerShape(0.dp) else RoundedCornerShape(topStart=24.dp,topEnd=24.dp,bottomStart=0.dp,bottomEnd=0.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        elevation = CardDefaults.cardElevation(if (expanded) 0.dp else 10.dp),
    ) {
        if (expanded) ExpandedSessionDashboard(
            snapshot = snapshot,
            configuration = configuration,
            unitSystem = unitSystem,
            energyKilocalories = energyKilocalories,
            onCollapse = { onExpandedChanged(false) },
            onPause = onPause,
            onResume = onResume,
            onFinish = onFinish,
            finishEnabled = finishEnabled,
            actionColor = theme.action,
            finishColor = theme.secondary,
            workoutOptions = workoutOptions,
        ) else CompactSessionDashboard(
            snapshot = snapshot,
            configuration = configuration,
            unitSystem = unitSystem,
            energyKilocalories = energyKilocalories,
            onExpand = { onExpandedChanged(true) },
            onPause = onPause,
            onResume = onResume,
            onFinish = onFinish,
            finishEnabled = finishEnabled,
            actionColor = theme.action,
        )
    }
}

@Composable
private fun DashboardGrabber(expanded: Boolean, onExpandedChanged: (Boolean) -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .height(if (expanded) 76.dp else 28.dp)
            .padding(top = if (expanded) 48.dp else 0.dp)
            .clickable { onExpandedChanged(!expanded) }
            .pointerInput(expanded) {
                detectVerticalDragGestures { _, amount ->
                    if (amount < -12) onExpandedChanged(true)
                    if (amount > 12) onExpandedChanged(false)
                }
            },
        verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(Modifier.size(width = 42.dp, height = 5.dp).background(MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.38f), CircleShape))
        Icon(
            if (expanded) Icons.Default.ExpandMore else Icons.Default.ExpandLess,
            contentDescription = stringResource(R.string.recording_activity_in_progress),
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(14.dp),
        )
    }
}

@Composable
private fun CompactSessionDashboard(
    snapshot: RecordingSnapshot,
    configuration: RecordingLaunchConfiguration,
    unitSystem: MeasurementUnitSystem,
    energyKilocalories: Double?,
    onExpand: () -> Unit,
    onPause: () -> Unit,
    onResume: () -> Unit,
    onFinish: () -> Unit,
    finishEnabled: Boolean,
    actionColor: Color,
) {
    Column(Modifier.padding(bottom = 12.dp)) {
        DashboardGrabber(false) { onExpand() }
        CompactWorkoutPhase(snapshot, configuration, unitSystem)
        Row(
            Modifier.fillMaxWidth().height(50.dp).padding(horizontal = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            CompactMetric(liveElapsedText(snapshot, configuration.goal), Modifier.weight(1f))
            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if(snapshot.status==RecordingStatus.ACTIVE)HoldToPauseControl(onPause=onPause,compact=true)
                else FilledIconButton(onClick=onResume,modifier=Modifier.size(54.dp),colors=IconButtonDefaults.filledIconButtonColors(containerColor=actionColor,contentColor=LocalPlainstrideThemeColors.current.actionForeground)) {
                    Icon(Icons.Default.PlayArrow,stringResource(R.string.recording_resume))
                }
                if (snapshot.status == RecordingStatus.PAUSED) FilledIconButton(
                    onClick = onFinish,
                    enabled = finishEnabled,
                    modifier = Modifier.size(48.dp).alpha(if (finishEnabled) 1f else 0.55f),
                    colors = IconButtonDefaults.filledIconButtonColors(containerColor = actionColor, contentColor = LocalPlainstrideThemeColors.current.actionForeground),
                ) { Icon(Icons.Default.Stop, stringResource(R.string.recording_finish)) }
            }
            CompactMetric(liveDistanceText(snapshot, configuration.goal, unitSystem, energyKilocalories), Modifier.weight(1f))
        }
    }
}

@Composable
private fun ExpandedSessionDashboard(
    snapshot: RecordingSnapshot,
    configuration: RecordingLaunchConfiguration,
    unitSystem: MeasurementUnitSystem,
    energyKilocalories: Double?,
    onCollapse: () -> Unit,
    onPause: () -> Unit,
    onResume: () -> Unit,
    onFinish: () -> Unit,
    finishEnabled: Boolean,
    actionColor: Color,
    finishColor: Color,
    workoutOptions: @Composable () -> Unit,
) {
    val paused = snapshot.status == RecordingStatus.PAUSED
    Column(Modifier.fillMaxSize()) {
        DashboardGrabber(true) { onCollapse() }
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp).clickable(onClick = onCollapse),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(Modifier.size(8.dp).background(if (paused) finishColor else actionColor, CircleShape))
            Column(Modifier.weight(1f)) {
                Text(
                    configuration.title ?: configuration.activityEventTitle ?: stringResource(R.string.recording_activity_in_progress),
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = FontWeight.Bold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    stringResource(if (paused) R.string.recording_notification_paused else R.string.recording_in_progress),
                    style = MaterialTheme.typography.labelSmall,
                    fontWeight = FontWeight.SemiBold,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (configuration.companionType != null) {
                Icon(
                    imageVector = PlainstrideIcons.Dog,
                    contentDescription = stringResource(R.string.recording_companion_accessibility),
                    tint = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.size(20.dp),
                )
            }
        }
        BoxWithConstraints(Modifier.weight(1f)) {
        val heroLeadIn=if(LocalDensity.current.fontScale<1.3f)maxHeight*.4f else 0.dp
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Spacer(Modifier.height(heroLeadIn))
            PrimaryGoalMetric(snapshot, configuration.goal, unitSystem, energyKilocalories)
            ExpandedMetricGrid(snapshot, unitSystem)
            WorkoutPhaseList(snapshot, configuration, unitSystem)
            configuration.followedRoute?.let { route ->
                Surface(shape = RoundedCornerShape(14.dp), color = MaterialTheme.colorScheme.surfaceVariant) {
                    Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Icon(Icons.Default.Map, null, tint = MaterialTheme.colorScheme.primary)
                        Text(route.name, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            workoutOptions()
        }
        }
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 24.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if(!paused)HoldToPauseControl(onPause=onPause,compact=false,modifier=Modifier.weight(1f))
            else Button(
                onClick = onResume,
                modifier = Modifier.weight(1f).height(62.dp),
                shape = RoundedCornerShape(18.dp),
                colors = ButtonDefaults.buttonColors(containerColor = actionColor, contentColor = LocalPlainstrideThemeColors.current.actionForeground),
            ) {
                Icon(if (paused) Icons.Default.PlayArrow else Icons.Default.Pause, null)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(if (paused) R.string.recording_resume else R.string.recording_pause), fontWeight = FontWeight.Bold)
            }
            if (paused) Button(
                onClick = onFinish,
                enabled = finishEnabled,
                modifier = Modifier.weight(1f).height(62.dp).alpha(if (finishEnabled) 1f else 0.55f),
                shape = RoundedCornerShape(18.dp),
                colors = ButtonDefaults.buttonColors(containerColor = actionColor, contentColor = LocalPlainstrideThemeColors.current.actionForeground),
            ) {
                Icon(Icons.Default.Stop, null)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.recording_finish), fontWeight = FontWeight.Bold)
            }
        }
    }
}

@Composable
private fun PrimaryGoalMetric(
    snapshot: RecordingSnapshot,
    goal: RecordingGoal,
    unitSystem: MeasurementUnitSystem,
    energyKilocalories: Double?,
) {
    val (label, value) = when (goal.type) {
        RecordingGoalType.TIME -> stringResource(R.string.recording_time) to liveElapsedText(snapshot, goal)
        RecordingGoalType.DISTANCE -> stringResource(R.string.recording_distance) to liveDistanceText(snapshot, goal, unitSystem, energyKilocalories)
        RecordingGoalType.CALORIES -> stringResource(R.string.recording_goal_calories, goal.targetCalories ?: 0) to liveDistanceText(snapshot, goal, unitSystem, energyKilocalories)
        RecordingGoalType.WORKOUT -> stringResource(R.string.recording_time) to liveElapsedText(snapshot, goal)
        RecordingGoalType.FREESTYLE -> stringResource(R.string.recording_distance) to liveDistanceText(snapshot, goal, unitSystem, energyKilocalories)
    }
    Column(Modifier.fillMaxWidth().padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            value,
            style = MaterialTheme.typography.displayMedium,
            fontWeight = FontWeight.Black,
            fontSize = 54.sp,
            maxLines = 1,
        )
        Text(label, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        goalProgress(snapshot, goal, energyKilocalories)?.let { progress ->
            LinearProgressIndicator(progress = { progress }, modifier = Modifier.width(260.dp))
        }
    }
}

@Composable
private fun ExpandedMetricGrid(snapshot: RecordingSnapshot, unitSystem: MeasurementUnitSystem) {
    val pace = if (snapshot.status == RecordingStatus.PAUSED && snapshot.distanceMeters > 0) {
        snapshot.movingSeconds / (snapshot.distanceMeters / 1_000.0)
    } else snapshot.currentPaceSecondsPerKilometer
    val metrics = listOf(
        stringResource(R.string.recording_time) to formatDuration(snapshot.movingSeconds),
        stringResource(R.string.recording_distance) to liveDistanceText(snapshot,RecordingGoal(),unitSystem,null),
        stringResource(if (snapshot.activityKind == ActivityKind.CYCLING) R.string.recording_speed else if (snapshot.status == RecordingStatus.PAUSED) R.string.recording_avg_pace else R.string.recording_pace) to (if (snapshot.activityKind == ActivityKind.CYCLING) formatCyclingSpeed(pace, unitSystem) else formatPace(pace, unitSystem)),
        stringResource(R.string.recording_elevation_with_unit,if(unitSystem==MeasurementUnitSystem.metric)"m" else "ft") to "%.0f".format(SessionFormatting.elevation(snapshot.elevationGainMeters,unitSystem).value),
    ) + if (snapshot.activityKind == ActivityKind.RUNNING) listOf(
        stringResource(com.plainstride.outbound.core.designsystem.R.string.running_cadence_live_label) to
            (snapshot.currentCadenceStepsPerMinute?.let { "%,d".format(it) } ?: "—"),
    ) else emptyList()
    val columns = if (LocalDensity.current.fontScale >= 1.3f) 2 else 3
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        metrics.chunked(columns).forEach { rowMetrics ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                rowMetrics.forEach { (label, value) -> ExpandedMetric(label, value, Modifier.weight(1f)) }
                repeat(columns - rowMetrics.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun ExpandedMetric(label: String, value: String, modifier: Modifier = Modifier) {
    Column(modifier.heightIn(min=72.dp).padding(horizontal=6.dp,vertical=12.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(5.dp)) {
        Text(value,style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold,maxLines=1)
        Text(label,style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant,textAlign=TextAlign.Center)
    }
}

@Composable
private fun CompactMetric(value: String, modifier: Modifier = Modifier) {
    Text(
        value,
        modifier = modifier,
        style = MaterialTheme.typography.titleMedium,
        fontWeight = FontWeight.Bold,
        fontFamily = FontFamily.Monospace,
        textAlign = TextAlign.Center,
        maxLines = 1,
    )
}

@Composable
private fun WorkoutPhaseList(snapshot: RecordingSnapshot, configuration: RecordingLaunchConfiguration, unitSystem: MeasurementUnitSystem) {
    val phases = configuration.workoutPhases()
    if (phases.isEmpty()) return
    val current = phases.currentPhaseIndex(snapshot.elapsedSeconds, snapshot.distanceMeters)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        phases.forEachIndexed { index, phase ->
            val complete = phase.isComplete(snapshot.elapsedSeconds, snapshot.distanceMeters)
            val active = index == current
            Surface(shape = RoundedCornerShape(14.dp), color = if (active) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant) {
                Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(stringResource(when { complete -> R.string.recording_phase_completed; active -> R.string.recording_phase_current; else -> R.string.recording_phase_upcoming }),
                        style = MaterialTheme.typography.labelSmall)
                    Text(phase.title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                    Text(phaseRange(phase, unitSystem), style = MaterialTheme.typography.labelMedium)
                    phase.detail?.takeIf(String::isNotBlank)?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                    if (active) {
                        Text(phaseRemaining(phase, snapshot, unitSystem), style = MaterialTheme.typography.labelMedium)
                        LinearProgressIndicator(progress = { phase.progress(snapshot.elapsedSeconds, snapshot.distanceMeters) }, modifier = Modifier.fillMaxWidth())
                    }
                }
            }
        }
    }
}

@Composable
private fun CompactWorkoutPhase(snapshot: RecordingSnapshot, configuration: RecordingLaunchConfiguration, unitSystem: MeasurementUnitSystem) {
    val phases = configuration.workoutPhases()
    val current = phases.currentPhaseIndex(snapshot.elapsedSeconds, snapshot.distanceMeters)
    val phase = current?.let(phases::get) ?: phases.lastOrNull()?.takeIf { it.isComplete(snapshot.elapsedSeconds, snapshot.distanceMeters) } ?: return
    Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Text(phase.title, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
        if (current == null) Text(stringResource(R.string.recording_phase_completed), style = MaterialTheme.typography.labelSmall)
        Text(phaseRemaining(phase, snapshot, unitSystem), style = MaterialTheme.typography.labelSmall)
        LinearProgressIndicator(progress = { phase.progress(snapshot.elapsedSeconds, snapshot.distanceMeters) }, modifier = Modifier.fillMaxWidth())
    }
}

private fun phaseRange(phase: WorkoutPhase, unitSystem: MeasurementUnitSystem): String =
    if (phase.startMeters != null && phase.endMeters != null) {
        val start = SessionFormatting.distance(phase.startMeters, unitSystem)
        val end = SessionFormatting.distance(phase.endMeters, unitSystem)
        "${String.format(java.util.Locale.getDefault(), "%.1f", start.value)}–${String.format(java.util.Locale.getDefault(), "%.1f", end.value)} ${end.unit.shortLabel}"
    } else formatDuration((phase.endSeconds ?: 0) - (phase.startSeconds ?: 0))

@Composable
private fun phaseRemaining(phase: WorkoutPhase, snapshot: RecordingSnapshot, unitSystem: MeasurementUnitSystem): String =
    if (phase.endMeters != null) {
        val remaining = SessionFormatting.distance((phase.endMeters - snapshot.distanceMeters).coerceAtLeast(0.0), unitSystem)
        stringResource(R.string.recording_phase_distance_remaining, "${String.format(java.util.Locale.getDefault(), "%.2f", remaining.value)} ${remaining.unit.shortLabel}")
    } else formatDuration(((phase.endSeconds ?: 0) - snapshot.elapsedSeconds).coerceAtLeast(0))

private fun liveElapsedText(snapshot: RecordingSnapshot, goal: RecordingGoal): String {
    val current = formatDuration(snapshot.movingSeconds)
    val target = goal.targetDurationSeconds?.takeIf {
        (goal.type == RecordingGoalType.TIME || goal.type == RecordingGoalType.WORKOUT) && it > 0
    } ?: return current
    return "$current/${compactDuration(target)}"
}

private fun liveDistanceText(
    snapshot: RecordingSnapshot,
    goal: RecordingGoal,
    unitSystem: MeasurementUnitSystem,
    energyKilocalories: Double?,
): String {
    if (goal.type == RecordingGoalType.CALORIES) return "${(energyKilocalories ?: 0.0).roundToInt()}/${goal.targetCalories ?: 0}kcal"
    val currentDistance = SessionFormatting.distance(snapshot.distanceMeters, unitSystem)
    val currentValue = currentDistance.value
    val unit = currentDistance.unit.shortLabel
    val targetMeters = goal.targetDistanceMeters?.takeIf { goal.type == RecordingGoalType.DISTANCE && it > 0 }
        ?: return "%.2f%s".format(currentValue, unit)
    val targetValue = SessionFormatting.distance(targetMeters, unitSystem).value
    val current = if (currentValue < 1) "%.2f".format(currentValue) else "%.1f".format(currentValue).trimEnd('0').trimEnd('.')
    val target = if (targetValue % 1.0 == 0.0) "%.0f".format(targetValue) else "%.1f".format(targetValue).trimEnd('0').trimEnd('.')
    return "$current/$target$unit"
}

private fun compactDuration(seconds: Long): String = when {
    seconds < 60 -> "${seconds}s"
    seconds < 3_600 -> if (seconds % 60 == 0L) "${seconds / 60}min" else "${seconds / 60}:${(seconds % 60).toString().padStart(2, '0')}"
    seconds % 3_600 == 0L -> "${seconds / 3_600}h"
    else -> "${seconds / 3_600}h${seconds % 3_600 / 60}m"
}

private val DistanceUnit.shortLabel: String get() = if (this == DistanceUnit.kilometer) "km" else "mi"

private fun ActivityKind.toActivityType(): ActivityType = when (this) {
    ActivityKind.RUNNING -> ActivityType.running
    ActivityKind.WALKING -> ActivityType.walking
    ActivityKind.HIKING -> ActivityType.hiking
    ActivityKind.CYCLING -> ActivityType.cycling
    ActivityKind.SWIMMING -> ActivityType.swimming
}

@Composable private fun Metric(label: String, value: String) = Column(horizontalAlignment = Alignment.CenterHorizontally) {
    Text(value, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
    Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ReflectionScreen(
    snapshot: RecordingSnapshot,
    launch: RecordingLaunchConfiguration,
    unitSystem: MeasurementUnitSystem,
    weightKilograms: Double?,
    selected: ReflectionChoice?,
    sessionEffortRating: Int?,
    onSessionEffortRating: (Int?) -> Unit,
    guidanceReport: WorkoutGuidanceReport,
    selectedGuidanceFeedback: WorkoutGuidanceFeedback?,
    onGuidanceFeedbackSelect: (WorkoutGuidanceFeedback) -> Unit,
    onFeedbackOpened: () -> Unit,
    photoPaths: List<String>,
    importedPhotoPaths: Set<String>,
    continuationCapacity: ContinuationCapacity?,
    onSelect: (ReflectionChoice) -> Unit,
    onCapacitySelect: (ContinuationCapacity) -> Unit,
    onTakePhoto: () -> Unit,
    onImportPhotos: () -> Unit,
    onPhotoPreviewed: () -> Unit,
    onRemovePhotos: (List<String>) -> Unit,
    onReorderPhotos: (List<String>) -> Unit,
    onSave: () -> Unit,
    saving: Boolean,
    onClose: () -> Unit,
) {
    var showFeedback by rememberSaveable { mutableStateOf(false) }
    var selectedPhotos by remember(photoPaths) { mutableStateOf(emptySet<String>()) }
    var previewPhoto by remember { mutableStateOf<String?>(null) }
    val photoTrackDistances = remember(snapshot.track, snapshot.trackSegmentStartIndices) {
        lazy(LazyThreadSafetyMode.NONE) {
            val starts = snapshot.trackSegmentStartIndices.toHashSet()
            var cumulative = 0.0
            DoubleArray(snapshot.track.size) { pointIndex ->
                if (pointIndex > 0 && pointIndex !in starts) {
                    val previous = snapshot.track[pointIndex - 1]
                    val point = snapshot.track[pointIndex]
                    cumulative += routeDistanceMeters(previous.latitude, previous.longitude, point.latitude, point.longitude)
                }
                cumulative
            }
        }
    }
    val paceSecondsPerKm = snapshot.distanceMeters.takeIf { it > 0 }
        ?.let { snapshot.movingSeconds / (it / 1_000.0) }
    val calories = WorkoutCalorieEstimator.estimate(
        activityType = snapshot.activityKind.toActivityType(),
        distanceMeters = snapshot.distanceMeters,
        durationSeconds = snapshot.elapsedSeconds.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(),
        elevationGainMeters = snapshot.elevationGainMeters,
        weightKilograms = weightKilograms,
    )
    val heroPageCount = (if (snapshot.track.size > 1) 1 else 0) + photoPaths.size
    val pagerState = rememberPagerState(pageCount = { maxOf(1, heroPageCount) })
    Scaffold(contentWindowInsets = WindowInsets.safeDrawing) { padding ->
        LazyColumn(Modifier.fillMaxSize().padding(padding), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            item {
                Box(Modifier.fillMaxWidth().height(280.dp).background(MaterialTheme.colorScheme.primaryContainer)) {
                    HorizontalPager(state = pagerState, modifier = Modifier.fillMaxSize()) { page ->
                        if (snapshot.track.size > 1 && page == 0) {
                            PlainstrideRouteMap(
                                points = rememberMapTrackCoordinates(snapshot.track) { MapCoordinate(it.latitude, it.longitude) },
                                modifier = Modifier.fillMaxSize(),
                                interactive = false,
                            )
                        } else if (photoPaths.isNotEmpty()) {
                            val photoIndex = page - if (snapshot.track.size > 1) 1 else 0
                            val path = photoPaths.getOrNull(photoIndex)
                            RecordingPhoto(path, stringResource(R.string.recording_activity_photo), Modifier.fillMaxSize(), ContentScale.Crop)
                        } else {
                            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                Icon(Icons.AutoMirrored.Filled.DirectionsRun, null, Modifier.size(72.dp), tint = MaterialTheme.colorScheme.primary)
                            }
                        }
                    }
                    if (pagerState.pageCount > 1) {
                        Text("${pagerState.currentPage + 1} / ${pagerState.pageCount}", Modifier.align(Alignment.BottomCenter).padding(12.dp), color = Color.White, style = MaterialTheme.typography.labelMedium)
                    }
                    Surface(shape = CircleShape, tonalElevation = 6.dp, modifier = Modifier.align(Alignment.TopStart).padding(16.dp)) {
                        IconButton(onClick = onClose, enabled = !saving) { Icon(Icons.Default.Close, stringResource(R.string.recording_discard)) }
                    }
                    Row(Modifier.align(Alignment.TopEnd).padding(start = 80.dp, end = 16.dp, top = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = onSave,
                        enabled = snapshot.saveEligibility == ActivitySaveEligibility.ELIGIBLE && !saving,
                        modifier = Modifier.weight(1f, fill = false).heightIn(min = 48.dp),
                    ) {
                        Text(stringResource(if (saving) R.string.recording_saving_activity else if (snapshot.saveEligibility == ActivitySaveEligibility.ELIGIBLE) R.string.recording_save_activity else R.string.recording_too_short_to_save))
                    }
                    }
                }
            }
            item {
                val shortSession = snapshot.elapsedSeconds <= 600
                Card(
                    Modifier.fillMaxWidth().padding(horizontal = 20.dp),
                    colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.55f)),
                ) {
                    Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        val completedWorkoutContext = launch.performedWorkoutReference?.displayContext
                            ?.takeIf { launch.followedRoute == null }
                        if (completedWorkoutContext != null) {
                            com.plainstride.outbound.core.designsystem.CompletedWorkoutTitle(
                                completedWorkoutContext.workoutTitle, completedWorkoutContext,
                                titleStyle = MaterialTheme.typography.headlineSmall,
                                titleWeight = FontWeight.Bold,
                            )
                        } else {
                            Text(stringResource(if (shortSession) R.string.recording_reflection_promise_title else R.string.recording_nice_work), style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                        }
                        Text(stringResource(if (shortSession) R.string.recording_reflection_promise_body else R.string.recording_reflection_body), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        launch.workoutGuideline?.takeIf(String::isNotBlank)?.let { Text(it, fontWeight = FontWeight.SemiBold) }
                        Text(stringResource(R.string.recording_reflection_highlight, formatDuration(snapshot.elapsedSeconds)), color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
                    }
                }
            }
            if (snapshot.saveEligibility == ActivitySaveEligibility.ELIGIBLE) {
                item {
                    WorkoutFeedbackEntryPoint(
                        hasFeedback = sessionEffortRating != null || selected != null || selectedGuidanceFeedback != null,
                        enabled = !saving,
                        onClick = { showFeedback = true; onFeedbackOpened() },
                        modifier = Modifier.padding(horizontal = 20.dp),
                    )
                }
            }
            item {
                Column(Modifier.padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.recording_review_photo_section_title), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                        Spacer(Modifier.weight(1f))
                        if (selectedPhotos.isNotEmpty()) {
                            TextButton(onClick = { onRemovePhotos(selectedPhotos.toList()); selectedPhotos = emptySet() }) { Text(stringResource(R.string.recording_review_photo_delete_selected)) }
                            TextButton(onClick = { selectedPhotos = emptySet() }) { Text(stringResource(R.string.recording_cancel)) }
                        } else {
                            TextButton(onClick = onTakePhoto) { Text(stringResource(R.string.recording_review_photo_take)) }
                            TextButton(onClick = onImportPhotos) { Text(stringResource(R.string.recording_review_photo_import)) }
                        }
                    }
                    if (photoPaths.isEmpty()) {
                        Text(stringResource(R.string.recording_review_photo_empty), color = MaterialTheme.colorScheme.onSurfaceVariant)
                    } else {
                        androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            itemsIndexed(photoPaths, key = { _, path -> path }) { index, path ->
                                Box(
                                    Modifier.size(width = 116.dp, height = 104.dp)
                                        .clip(RoundedCornerShape(12.dp))
                                        .combinedClickable(
                                            onClick = {
                                                if (selectedPhotos.isEmpty()) { previewPhoto = path; onPhotoPreviewed() }
                                                else selectedPhotos = if (path in selectedPhotos) selectedPhotos - path else selectedPhotos + path
                                            },
                                            onLongClick = { selectedPhotos = selectedPhotos + path },
                                        )
                                        .border(if (path in selectedPhotos) 3.dp else 0.dp, if (path in selectedPhotos) MaterialTheme.colorScheme.primary else Color.Transparent, RoundedCornerShape(12.dp))
                                ) {
                                    RecordingPhoto(path, stringResource(R.string.recording_activity_photo), Modifier.fillMaxSize(), ContentScale.Crop)
                                    Text(
                                        finishPhotoCaption(path, index, photoPaths.lastIndex, path in importedPhotoPaths, snapshot, photoTrackDistances, unitSystem),
                                        Modifier.align(Alignment.BottomStart).fillMaxWidth().background(Color.Black.copy(alpha = .65f)).padding(8.dp),
                                        color = Color.White,
                                        style = MaterialTheme.typography.labelSmall,
                                    )
                                }
                                if (path in selectedPhotos) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                                        TextButton(enabled = index > 0, onClick = { val updated = photoPaths.toMutableList(); updated.removeAt(index); updated.add(index - 1, path); onReorderPhotos(updated) }) { Text("↑") }
                                        TextButton(enabled = index < photoPaths.lastIndex, onClick = { val updated = photoPaths.toMutableList(); updated.removeAt(index); updated.add(index + 1, path); onReorderPhotos(updated) }) { Text("↓") }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            item {
                Card(Modifier.fillMaxWidth().padding(horizontal = 20.dp)) { Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                        val distance = SessionFormatting.distance(snapshot.distanceMeters, unitSystem)
                        Metric(stringResource(R.string.recording_distance), "%.2f %s".format(distance.value, distance.unit.shortLabel))
                        Metric(stringResource(R.string.recording_moving_time), formatDuration(snapshot.movingSeconds))
                        Metric(stringResource(if (snapshot.activityKind == ActivityKind.CYCLING) R.string.recording_speed else R.string.recording_avg_pace), if (snapshot.activityKind == ActivityKind.CYCLING) formatCyclingSpeed(paceSecondsPerKm, unitSystem) else formatPace(paceSecondsPerKm, unitSystem))
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                        val totalSeconds = ((snapshot.recordedAtEpochMilliseconds - (snapshot.startedAtEpochMilliseconds ?: snapshot.recordedAtEpochMilliseconds)) / 1000).coerceAtLeast(snapshot.movingSeconds)
                        Metric(stringResource(R.string.recording_elapsed_time), formatDuration(totalSeconds))
                        val elevation = SessionFormatting.elevation(snapshot.elevationGainMeters, unitSystem)
                        Metric(stringResource(R.string.recording_elevation), "${elevation.value.toInt()} ${if (unitSystem == MeasurementUnitSystem.metric) "m" else "ft"}")
                        Metric(stringResource(R.string.recording_review_calories), calories.kilocalories?.toString() ?: "—")
                    }
                } }
            }
            snapshot.cadenceState?.summary()?.let { cadence ->
                item {
                    com.plainstride.outbound.core.designsystem.StepsPerMinuteChart(
                        cadence, Modifier.fillMaxWidth().padding(20.dp),
                    )
                }
            }
            item {
                if (snapshot.saveEligibility == ActivitySaveEligibility.TOO_SHORT) {
                    Text(stringResource(R.string.recording_save_ineligible_explanation), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp))
                }
            }
        }
    }
    if (showFeedback) {
        WorkoutFeedbackSheet(
            selected = selected,
            sessionEffortRating = sessionEffortRating,
            onSessionEffortRating = onSessionEffortRating,
            showsSessionEffort = snapshot.activityKind == ActivityKind.RUNNING,
            continuationCapacity = continuationCapacity,
            onSelect = onSelect,
            onCapacitySelect = onCapacitySelect,
            guidanceReport = guidanceReport,
            selectedGuidanceFeedback = selectedGuidanceFeedback,
            onGuidanceFeedbackSelect = onGuidanceFeedbackSelect,
            onDismiss = { showFeedback = false },
        )
    }
    previewPhoto?.let {
        Dialog(onDismissRequest = { previewPhoto = null }) {
            Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
                val selectedIndex = photoPaths.indexOf(it).coerceAtLeast(0)
                val previewPager = rememberPagerState(initialPage = selectedIndex, pageCount = { photoPaths.size })
                HorizontalPager(state = previewPager, modifier = Modifier.fillMaxSize()) { page ->
                    val path = photoPaths.getOrNull(page)
                    RecordingPhoto(path, stringResource(R.string.recording_activity_photo), Modifier.fillMaxSize(), ContentScale.Fit)
                }
                IconButton(onClick = { previewPhoto = null }, modifier = Modifier.align(Alignment.TopEnd)) { Icon(Icons.Default.Close, stringResource(R.string.recording_close), tint = Color.White) }
            }
        }
    }
}

@Composable
private fun finishPhotoCaption(
    path: String,
    index: Int,
    lastIndex: Int,
    isImported: Boolean,
    snapshot: RecordingSnapshot,
    photoTrackDistances: Lazy<DoubleArray>,
    unitSystem: MeasurementUnitSystem,
): String {
    val takenAt = remember(path) {
        val raw = runCatching { ExifInterface(path).getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL) }.getOrNull()
            ?: runCatching { ExifInterface(path).getAttribute(ExifInterface.TAG_DATETIME) }.getOrNull()
        raw?.let { runCatching { java.text.SimpleDateFormat("yyyy:MM:dd HH:mm:ss", java.util.Locale.US).parse(it)?.time }.getOrNull() }
    }
    if (takenAt != null) {
        val startedAt = snapshot.startedAtEpochMilliseconds ?: takenAt
        if (takenAt < startedAt) return stringResource(R.string.recording_review_photo_start)
        val captureContext = when {
            takenAt < (snapshot.startedAtEpochMilliseconds ?: takenAt) -> "pre_activity"
            takenAt >= snapshot.recordedAtEpochMilliseconds -> "paused"
            else -> "active"
        }
        if (isImported) {
            if (captureContext == "pre_activity") return stringResource(R.string.recording_review_photo_start)
            if (captureContext == "paused") return stringResource(R.string.recording_review_photo_finish)
        } else {
            if (captureContext == "pre_activity") return stringResource(R.string.recording_review_photo_start)
            if (captureContext == "paused" || index == lastIndex) return stringResource(R.string.recording_review_photo_finish)
        }
        val points = snapshot.track
        val distances = photoTrackDistances.value
        val shotDistance = when {
            points.isEmpty() -> snapshot.distanceMeters
            takenAt <= points.first().capturedAtEpochMilliseconds -> distances.first()
            takenAt >= points.last().capturedAtEpochMilliseconds -> distances.last()
            else -> {
                val upper = points.indexOfFirst { it.capturedAtEpochMilliseconds >= takenAt }.coerceAtLeast(1)
                val before = points[upper - 1]
                val after = points[upper]
                val duration = (after.capturedAtEpochMilliseconds - before.capturedAtEpochMilliseconds).coerceAtLeast(1)
                val progress = (takenAt - before.capturedAtEpochMilliseconds).toDouble() / duration
                distances[upper - 1] + (distances[upper] - distances[upper - 1]) * progress
            }
        }
        val distance = SessionFormatting.distance(shotDistance, unitSystem)
        return "%.1f %s".format(distance.value, distance.unit.shortLabel)
    }
    return stringResource(R.string.recording_review_photo_finish)
}

private fun routeDistanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
    val p1 = Math.toRadians(lat1)
    val p2 = Math.toRadians(lat2)
    val deltaLat = p2 - p1
    val deltaLon = Math.toRadians(lon2 - lon1)
    val a = kotlin.math.sin(deltaLat / 2).let { it * it } + kotlin.math.cos(p1) * kotlin.math.cos(p2) * kotlin.math.sin(deltaLon / 2).let { it * it }
    return 6_371_000.0 * 2 * kotlin.math.atan2(kotlin.math.sqrt(a), kotlin.math.sqrt(1 - a))
}

private fun importFinishPhoto(context: Context, uri: Uri, directory: File): File? {
    val source = File(directory, "${UUID.randomUUID()}.source")
    val destination = File(directory, "${UUID.randomUUID()}.jpg")
    return runCatching {
        copyActivityPhotoSource(context, uri, source)
        val originalExif = ExifInterface(source)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.absolutePath, bounds)
        var sample = 1
        while (maxOf(bounds.outWidth / sample, bounds.outHeight / sample) > 2048 * 2) sample *= 2
        val decoded = BitmapFactory.decodeFile(source.absolutePath, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: return null
        val scale = minOf(1.0, 2048.0 / maxOf(decoded.width, decoded.height))
        val scaled = if (scale < 1.0) Bitmap.createScaledBitmap(decoded, (decoded.width * scale).toInt().coerceAtLeast(1), (decoded.height * scale).toInt().coerceAtLeast(1), true) else decoded
        val transform = Matrix()
        when (originalExif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
            ExifInterface.ORIENTATION_ROTATE_90 -> transform.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> transform.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> transform.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> transform.preScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> transform.preScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { transform.preScale(-1f, 1f); transform.postRotate(270f) }
            ExifInterface.ORIENTATION_TRANSVERSE -> { transform.preScale(-1f, 1f); transform.postRotate(90f) }
        }
        val oriented = if (!transform.isIdentity) Bitmap.createBitmap(scaled, 0, 0, scaled.width, scaled.height, transform, true) else scaled
        FileOutputStream(destination).use { output -> oriented.compress(Bitmap.CompressFormat.JPEG, 90, output) }
        val normalizedExif = ExifInterface(destination)
        listOf(
            ExifInterface.TAG_DATETIME_ORIGINAL, ExifInterface.TAG_DATETIME_DIGITIZED, ExifInterface.TAG_DATETIME,
            ExifInterface.TAG_OFFSET_TIME_ORIGINAL, ExifInterface.TAG_OFFSET_TIME_DIGITIZED, ExifInterface.TAG_OFFSET_TIME,
            ExifInterface.TAG_GPS_LATITUDE, ExifInterface.TAG_GPS_LATITUDE_REF, ExifInterface.TAG_GPS_LONGITUDE,
            ExifInterface.TAG_GPS_LONGITUDE_REF, ExifInterface.TAG_GPS_ALTITUDE, ExifInterface.TAG_GPS_ALTITUDE_REF,
            ExifInterface.TAG_GPS_TIMESTAMP, ExifInterface.TAG_GPS_DATESTAMP,
        ).forEach { tag -> originalExif.getAttribute(tag)?.let { normalizedExif.setAttribute(tag, it) } }
        normalizedExif.setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL.toString())
        normalizedExif.saveAttributes()
        if (decoded !== scaled) decoded.recycle()
        if (scaled !== oriented && scaled !== decoded) scaled.recycle()
        if (oriented !== scaled) oriented.recycle()
        destination
    }.getOrElse { error ->
        Log.w("PlainstrideRecording", "finish_photo_import failed type=${error.javaClass.simpleName}")
        destination.delete(); null
    }.also { source.delete() }
}

@Composable private fun WorkoutStepRow(index: Int, step: StructuredWorkoutStep) = Card(Modifier.fillMaxWidth()) {
    Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
        Surface(shape = CircleShape, color = MaterialTheme.colorScheme.primaryContainer) { Text("${index + 1}", Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) }
        Spacer(Modifier.width(12.dp)); Column { Text(step.title, fontWeight = FontWeight.SemiBold); step.detail?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant) } }
    }
}

@Composable private fun PermissionBanner(text: String) = Surface(color = MaterialTheme.colorScheme.secondaryContainer, shape = RoundedCornerShape(16.dp)) {
    Text(text, Modifier.fillMaxWidth().padding(16.dp), color = MaterialTheme.colorScheme.onSecondaryContainer)
}

@Composable private fun PermissionEducationDialog(title: String, body: String, confirm: String, onConfirm: () -> Unit, onDismiss: () -> Unit) = AlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(title) }, text = { Text(body) },
    confirmButton = { TextButton(onClick = onConfirm) { Text(confirm) } },
    dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.recording_not_now)) } },
)

@Composable private fun goalLabel(goal: RecordingGoal): String = when (goal.type) {
    RecordingGoalType.FREESTYLE -> stringResource(R.string.recording_goal_freestyle)
    RecordingGoalType.DISTANCE -> stringResource(R.string.recording_goal_distance, formatDistance(goal.targetDistanceMeters ?: 0.0))
    RecordingGoalType.TIME -> stringResource(R.string.recording_goal_time, formatDuration(goal.targetDurationSeconds ?: 0))
    RecordingGoalType.CALORIES -> stringResource(R.string.recording_goal_calories, goal.targetCalories ?: 0)
    RecordingGoalType.WORKOUT -> stringResource(R.string.recording_goal_workout)
}

private fun goalProgress(snapshot: RecordingSnapshot, goal: RecordingGoal, energyKilocalories: Double? = null): Float? = when (goal.type) {
    RecordingGoalType.DISTANCE -> goal.targetDistanceMeters?.takeIf { it > 0 }?.let { (snapshot.distanceMeters / it).toFloat().coerceIn(0f, 1f) }
    RecordingGoalType.TIME -> goal.targetDurationSeconds?.takeIf { it > 0 }?.let { (snapshot.elapsedSeconds.toDouble() / it).toFloat().coerceIn(0f, 1f) }
    RecordingGoalType.WORKOUT -> goal.targetDurationSeconds?.takeIf { it > 0 }?.let { (snapshot.elapsedSeconds.toDouble() / it).toFloat().coerceIn(0f, 1f) }
    RecordingGoalType.CALORIES -> goal.targetCalories?.takeIf { it > 0 }?.let { ((energyKilocalories ?: 0.0) / it).toFloat().coerceIn(0f, 1f) }
    else -> null
}

internal fun formatDuration(seconds: Long): String = if (seconds >= 3_600) {
    "%d:%02d:%02d".format(seconds / 3_600, seconds / 60 % 60, seconds % 60)
} else {
    "%d:%02d".format(seconds / 60, seconds % 60)
}
internal fun formatDistance(meters: Double): String = "%.2f km".format(meters / 1_000)
private fun formatDistance(meters: Double, unitSystem: MeasurementUnitSystem): String {
    val distance = SessionFormatting.distance(meters, unitSystem)
    return "%.2f %s".format(distance.value, distance.unit.shortLabel)
}
internal fun formatPace(seconds: Double?): String = seconds?.takeIf { it.isFinite() && it < 3_600 }?.let { "%d:%02d /km".format(it.toInt() / 60, it.toInt() % 60) } ?: "—"
private fun formatCyclingSpeed(paceSecondsPerKm: Double?, unitSystem: MeasurementUnitSystem): String {
    val pace = paceSecondsPerKm?.takeIf { it.isFinite() && it > 0 } ?: return "—"
    val speed = 3600 / pace / if (unitSystem == MeasurementUnitSystem.imperial) 1.609344 else 1.0
    return "%.1f %s".format(speed, if (unitSystem == MeasurementUnitSystem.imperial) "mi/h" else "km/h")
}

private fun formatPace(seconds: Double?, unitSystem: MeasurementUnitSystem): String = seconds
    ?.takeIf { it.isFinite() && it < 3_600 }
    ?.let { SessionFormatting.pace(it, unitSystem) }
    ?.let { "%d:%02d /%s".format(it.minutes, it.seconds, it.unit.shortLabel) }
    ?: "—"
private fun formatElevation(meters: Double, unitSystem: MeasurementUnitSystem): String {
    val elevation = SessionFormatting.elevation(meters, unitSystem)
    val unit = if (elevation.unit == ElevationUnit.meter) "m" else "ft"
    return "%.0f %s".format(elevation.value, unit)
}
private fun Context.openAppSettings() = startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

private fun recordingLocationPermission(context: Context, askedBefore: Boolean): LocationPermissionState = when {
    LocationPermissionAccess.hasPrecisePermission(context) -> LocationPermissionState.PRECISE
    LocationPermissionAccess.hasApproximatePermission(context) -> LocationPermissionState.APPROXIMATE
    askedBefore || LocationPermissionAccess.wasRequestedBefore(context) -> LocationPermissionState.DENIED
    else -> LocationPermissionState.NOT_REQUESTED
}


@Composable
internal fun LiveWorkoutOptions(
    snapshot: RecordingSnapshot,
    launch: RecordingLaunchConfiguration,
    weightKilograms: Double?,
    onCheerMeOn: () -> Unit,
    recipientCount: Int,
    onChange: (String, Boolean, Boolean) -> Unit,
) {
    Surface(color = MaterialTheme.colorScheme.surface) {
        Column(Modifier.fillMaxWidth()) {
            Text(stringResource(R.string.live_workout_options), style = MaterialTheme.typography.titleMedium)
            @Composable fun option(label: String, checked: Boolean, name: String, reached: Boolean = false) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(label, Modifier.weight(1f))
                    Switch(checked = checked, onCheckedChange = { onChange(name, it, reached) }, modifier = Modifier.semantics { contentDescription = label })
                }
            }
            option(stringResource(R.string.live_voice_guide), snapshot.liveVoiceGuideEnabled ?: launch.voiceGuideEnabled, "voice_guide")
            if (snapshot.activityKind == ActivityKind.RUNNING) {
                option(stringResource(R.string.live_ai_coach), snapshot.liveAICoachEnabled ?: launch.aiCoachEnabled, "ai_coach")
                Text(stringResource(R.string.live_ai_coach_detail), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (launch.supportsPauseAtGoal) {
                val energy = WorkoutCalorieEstimator.liveEnergyKilocalories(snapshot.activityKind.toActivityType(), snapshot.distanceMeters, snapshot.elapsedSeconds.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(), snapshot.elevationGainMeters, weightKilograms)
                val reached = (goalProgress(snapshot, launch.pauseAtGoalTarget ?: launch.goal, energy) ?: 0f) >= 1f
                option(stringResource(R.string.live_pause_at_goal), snapshot.livePauseAtGoalEnabled ?: (launch.autoStopAtGoal == true), "auto_stop_at_goal", reached)
            }
            TextButton(onClick = onCheerMeOn, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(stringResource(R.string.recording_cheer_on), Modifier.weight(1f), textAlign = TextAlign.Start)
                Text(stringResource(if (recipientCount > 0) R.string.live_sharing_on else R.string.live_sharing_off))
            }
        }
    }
}

/** Developer fixture adapter around the production phase-progress component. */
@Composable
fun DebugRunningPhase(elapsedSeconds: Long, steps: List<StructuredWorkoutStep>) = WorkoutPhaseList(RecordingSnapshot(elapsedSeconds = elapsedSeconds), RecordingLaunchConfiguration(workoutSteps = steps), MeasurementUnitSystem.metric)
