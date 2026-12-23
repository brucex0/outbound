package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.isCurrent
import com.plainstride.outbound.core.designsystem.PlainstrideIcons
import com.plainstride.outbound.core.data.ActivityHistorySummary
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.ExpandLess
import com.plainstride.outbound.core.data.AccountConfigurationStore
import com.plainstride.outbound.core.data.TodayActionRailPreferences
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch

import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.background
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.Surface
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Checkbox
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.VolumeUp
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Warning
import com.plainstride.outbound.core.designsystem.LocalPlainstrideThemeColors
import com.plainstride.outbound.core.designsystem.plainstrideWarningColor
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Checklist
import androidx.compose.material.icons.filled.DirectionsBike
import androidx.compose.material.icons.filled.DirectionsRun
import androidx.compose.material.icons.filled.DirectionsWalk
import androidx.compose.material.icons.filled.Hiking
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Mail
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Verified
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.pm.PackageManager
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.provider.Settings
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.LocalUriHandler
import android.widget.Toast
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material.icons.filled.AccessTime
import androidx.compose.material.icons.filled.Battery2Bar
import androidx.compose.material.icons.filled.Healing
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.Sync
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp

import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonArray
import androidx.compose.foundation.rememberScrollState
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.currentStateAsState
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.runtime.DisposableEffect
import java.text.DateFormat
import java.util.Date
import com.plainstride.outbound.core.model.ActivitySuggestion
import com.plainstride.outbound.core.model.AdjustmentProposal
import com.plainstride.outbound.core.model.Modality
import com.plainstride.outbound.core.model.StandaloneWorkout
import com.plainstride.outbound.core.designsystem.MapCameraSnapshotReader
import com.plainstride.outbound.core.designsystem.PlainstrideRouteMap
import com.plainstride.outbound.core.designsystem.PrimaryBottomToolbarClearance
import com.plainstride.outbound.core.designsystem.LocationEnableChip
import com.plainstride.outbound.core.designsystem.LocationPermissionEducationDialog
import com.plainstride.outbound.core.location.LocationPermissionAccess
import com.plainstride.outbound.core.model.planUnavailableToday
import com.plainstride.outbound.core.model.planAvailability
import com.plainstride.outbound.core.model.activity.PlannedCalorieEstimate

data class TodayShoeOption(val id: String, val displayName: String)
data class TodayRouteSelection(
    val id: String,
    val name: String,
    val distanceLabel: String,
    val points: List<com.plainstride.outbound.core.designsystem.MapCoordinate>,
    val reverse: Boolean = false,
    val distanceMeters: Double = 0.0,
)

data class TodayGroupRouteOption(
    val name: String?,
    val loading: Boolean,
    val failed: Boolean,
    val canUse: Boolean,
    val onUse: () -> Unit,
    val onRetry: () -> Unit,
    val groupLinked: Boolean = true,
)

enum class TodayActivityChoice { PLANNED, RUN, WALK, HIKE, BIKE }
enum class TodayGoalChoice { CURATED, RACE, FREE, DISTANCE, TIME, CALORIES }

data class TodayManualLaunch(
    val activity: TodayActivityChoice,
    val goal: TodayGoalChoice,
    val distanceMeters: Double = 5_000.0,
    val durationSeconds: Long = 1_800,
    val calories: Int = 300,
    val indoor: Boolean = false,
    val voiceGuideEnabled: Boolean = true,
    val curatedWorkout: StandaloneWorkout? = null,
    val curatedWorkoutCatalogVersion: Int? = null,
    val companionType: com.plainstride.outbound.core.model.activity.ActivityCompanionType? = null,
    val autoStopAtGoal: Boolean = false,
    val racePlan: TodayRacePlan? = null,
    val raceTitle: String? = null,
    val raceGuideline: String? = null,
    val aiCoachEnabled: Boolean = true,
)
data class TodayLaunchOptions(
    val indoor: Boolean,
    val voiceGuideEnabled: Boolean,
    val companionType: com.plainstride.outbound.core.model.activity.ActivityCompanionType? = null,
    val aiCoachEnabled: Boolean = true,
    val autoStopAtGoal: Boolean = false,
)

private val todayLaunchProcess = java.util.UUID.randomUUID().toString()

@Composable
fun TodayRoute(
    accountId: String,
    localeTag: String,
    viewModel: TodayViewModel,
    activeSession: Boolean,
    completedToday: Boolean,
    onStartWorkout: (WorkoutLaunchIntent, TodayLaunchOptions, ActivitySuggestion?) -> Unit,
    onStartFreestyle: (TodayLaunchOptions) -> Unit,
    onReturnToSession: () -> Unit,
    onSetUpPlan: () -> Unit,
    onBuildPlan: () -> Unit = onSetUpPlan,
    onOpenCompletedActivity: (String) -> Unit = {},
    onStartManual: (TodayManualLaunch) -> Unit,
    shoes: List<TodayShoeOption> = emptyList(),
    selectedShoeId: String? = null,
    onSelectShoe: (TodayShoeOption) -> Unit = {},
    onAddShoe: () -> Unit,
    onOpenPlan: (() -> Unit)? = null,
    onOpenLiveTrack: () -> Unit,
    cheerRecipientsSelected: Boolean = false,
    onOpenInbox: () -> Unit,
    onOpenStretch: () -> Unit,
    onOpenRunTogether: () -> Unit,
    onJoinGroupRun: () -> Unit = onOpenRunTogether,
    externalRailObscured: Boolean = false,
    logWeightAction: TodayLogWeightAction? = null,
    plannedWorkoutWarmupDuration: String? = null,
    onFindRoute: (TodayActivityChoice, Double?) -> Unit,
    selectedRoute: TodayRouteSelection? = null,
    groupRouteOption: TodayGroupRouteOption? = null,
    onRemoveRoute: () -> Unit = {},
    onRouteDirectionChanged: (Boolean) -> Unit = {},
    unitSystem: com.plainstride.outbound.core.model.activity.MeasurementUnitSystem = com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric,
    useFahrenheit: Boolean,
    inboxCount: Int,
    onMessage: suspend (TodayMessage) -> Unit,
    initialWorkoutId: String? = null,
    guidanceContent: @Composable () -> Unit = {},
    groupActivityContent: (@Composable (compact: Boolean) -> Unit)? = null,
    startRequest: Int = 0,
    refreshRequest: Int = 0,
    mapLocation: android.location.Location? = null,
    onMapCameraSnapshotReader: ((MapCameraSnapshotReader?) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    LaunchedEffect(accountId, localeTag) { viewModel.configure(accountId, localeTag) }
    LaunchedEffect(refreshRequest) { if (refreshRequest > 0) viewModel.refresh() }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val weather by viewModel.weather.collectAsStateWithLifecycle()
    val planPicker by viewModel.planPicker.collectAsStateWithLifecycle()
    var locationGranted by remember(context) { mutableStateOf(LocationPermissionAccess.hasPermission(context)) }
    var showsLocationPermission by remember { mutableStateOf(false) }
    var pendingWeatherRefresh by remember { mutableStateOf(false) }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        locationGranted = LocationPermissionAccess.hasPermission(context)
        pendingWeatherRefresh = false
        if (locationGranted) viewModel.refreshWeather()
    }
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                locationGranted = LocationPermissionAccess.hasPermission(context)
                if (locationGranted && pendingWeatherRefresh) {
                    pendingWeatherRefresh = false
                    viewModel.refreshWeather()
                }
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    LaunchedEffect(activeSession, completedToday) { viewModel.updateSessionState(activeSession, completedToday) }
    LaunchedEffect(viewModel) { viewModel.messages.collect(onMessage) }
    val completedWorkoutIds by viewModel.completedWorkoutIds.collectAsStateWithLifecycle()
    val raceHistory by viewModel.raceHistory.collectAsStateWithLifecycle()
    val railPhoto by viewModel.railPhoto.collectAsStateWithLifecycle()
    // Restore navigation drafts in this process; cold launch resolves Planned afresh.
    androidx.compose.runtime.key(todayLaunchProcess, accountId) {
    TodayScreen(
        onOpenCompletedActivity = { viewModel.trackCompletedPlanActivityOpened(); onOpenCompletedActivity(it) },
        onCachedCompletionCandidates = viewModel::cachedCompletionCandidates,
        raceHistory = raceHistory, completedWorkoutIds = completedWorkoutIds, onCompletionChoice = viewModel::trackCompletionChoice,
        unitSystem = unitSystem,
        state = state,
        groupActivityContent = groupActivityContent,
        weather = weather,
        onRefresh = viewModel::refresh,
        onStart = { suggestion, source, options ->
            if (viewModel.canLaunch(suggestion)) {
                onStartWorkout(viewModel.launchIntent(suggestion, source), options, suggestion)
            }
        },
        onStartChangedRun = { reason, minutes, options ->
            val source = "today_changed_run"
            onStartWorkout(WorkoutLaunchIntent(
                suggestionId = "changed-${reason.wireValue}-$minutes",
                plannedWorkoutId = null,
                title = context.getString(R.string.today_changed_run_title, minutes),
                modality = Modality.run,
                stimulus = com.plainstride.outbound.core.model.TrainingStimulus.easyAerobic,
                durationSeconds = minutes * 60,
                distanceMeters = null,
                targetCalories = null,
                effortLabel = context.getString(R.string.today_changed_run_detail, minutes),
                intensityModel = "veryEasy",
                steps = emptyList(),
                source = source,
                guideLine = context.getString(R.string.today_changed_run_guide),
            ), options, null)
        },
        onStartFreestyle = onStartFreestyle,
        onReturnToSession = onReturnToSession,
        onSetUpPlan = onSetUpPlan,
        onBuildPlan = onBuildPlan,
        planPicker = planPicker,
        onPlanScheduleWeekToggled = viewModel::trackPlanScheduleWeekToggled,
        onRunningBenchmarkOpened = viewModel::trackRunningBenchmarkOpened,
        onUpdateRunningBenchmark = viewModel::updateRunningBenchmark,
        onUpdateRaceGoal = viewModel::updateRaceGoal,
        onManualCompletion = viewModel::setManualCompletion,
        onCompletionCandidates = viewModel::completionCandidates,
        onRaceGoalOpened = viewModel::trackRaceGoalOpened,
        onEventUnitSelected = viewModel::trackEventUnitSelected,
        onWorkoutChangeOpened = viewModel::trackWorkoutChangeOpened,
        onRecoveryAdviceShown = viewModel::trackRecoveryAdviceShown,
        onRecoveryAdviceOpened = viewModel::trackRecoveryAdviceOpened,
        onDismissPlanPicker = viewModel::closePlanPicker,
        onRetryPlanPicker = { viewModel.openPlanPicker(refreshRequestedByUser = true) },
        onChangePlan = { viewModel.openPlanPicker("plan_details_change") },
        onEndPlan = viewModel::endPlan,
        onPlanDetailsOpened = viewModel::trackPlanDetailsOpened,
        onScheduledPlanWorkoutOpened = viewModel::trackScheduledPlanWorkoutOpened,
        onPlanPhaseSummaryShown = viewModel::trackPlanPhaseSummaryShown,
        onDailyRecommendationDetailsOpened = viewModel::trackDailyRecommendationDetailsOpened,
        onEndPlanConfirmation = viewModel::trackEndPlanConfirmation,
        onSelectPlan = viewModel::selectPlanRecommendation,
        onUsePlan = { recommendation, replacing -> viewModel.confirmPlanRecommendation(recommendation, replacing) },
        onStartManual = { setup -> viewModel.trackManualWorkoutStarted(setup.activity, setup.goal); onStartManual(setup) },
        shoes = shoes,
        selectedShoeId = selectedShoeId,
        onSelectShoe = onSelectShoe,
        onAddShoe = onAddShoe,
        onOpenPlan = onOpenPlan,
        onFeatureExposed = viewModel::trackLaunchFeatureExposed,
        onOpenLiveTrack = onOpenLiveTrack,
        cheerRecipientsSelected = cheerRecipientsSelected,
        onOpenInbox = onOpenInbox,
        onOpenStretch = onOpenStretch,
        onOpenRunTogether = onOpenRunTogether,
        onJoinGroupRun = onJoinGroupRun,
        externalRailObscured = externalRailObscured || showsLocationPermission,
        logWeightAction = logWeightAction,
        railAccountId = accountId,
        railPhoto = railPhoto?.takeIf { it.first == accountId }?.second,
        onRailPhotoChanged = { viewModel.setRailPhoto(accountId, it) },
        onRailAction = viewModel::trackTodayActionRail,
        plannedWorkoutWarmupDuration = plannedWorkoutWarmupDuration,
        onOpenPlannedWorkoutWarmup = { viewModel.trackPlannedWorkoutWarmupOpened(); onOpenStretch() },
        onFindRoute = onFindRoute,
        selectedRoute = selectedRoute,
        groupRouteOption = groupRouteOption,
        onRemoveRoute = onRemoveRoute,
        onRouteDirectionChanged = onRouteDirectionChanged,
        useFahrenheit = useFahrenheit,
        inboxCount = inboxCount,
        onSubmitConstraint = viewModel::submitConstraint,
        onDecideAdjustment = viewModel::decideAdjustment,
        onCardDisplayChanged = viewModel::trackCardDisplayChanged,
        onWeatherDetailsOpened = viewModel::trackWeatherDetailsOpened,
        onWeatherAttributionOpened = viewModel::trackWeatherAttributionOpened,
        onRacePlanApplied = viewModel::trackRacePlanApplied,
        onRacePlannerOpened = viewModel::trackRacePlannerOpened,
        onLaunchConfigurationChanged = viewModel::trackLaunchConfiguration,
        calorieEstimate = viewModel::calorieEstimate,
        readGoalProfile = viewModel::readGoalProfile,
        onGoalEditorOpened = viewModel::trackGoalEditorOpened,
        saveGoalWeight = viewModel::saveGoalWeight,
        guidanceContent = guidanceContent,
        startRequest = startRequest,
        initialWorkoutId = initialWorkoutId,
        locationGranted = locationGranted,
        mapLocation = mapLocation,
        onMapCameraSnapshotReader = onMapCameraSnapshotReader,
        onRequestLocationAccess = {
            if (locationGranted) viewModel.refreshWeather()
            else showsLocationPermission = true
        },
        modifier = modifier,
    )
    }
    if (showsLocationPermission) LocationPermissionEducationDialog(
        onEnable = {
            showsLocationPermission = false
            pendingWeatherRefresh = true
            if (LocationPermissionAccess.wasRequestedBefore(context)) {
                context.openAppLocationSettings()
            } else {
                LocationPermissionAccess.markRequested(context)
                permissionLauncher.launch(LocationPermissionAccess.requestPermissions)
            }
        },
        onClose = { showsLocationPermission = false },
    )
}

@Composable
fun TodayScreen(
    state: TodayUiState,
    raceHistory: List<ActivityHistorySummary> = emptyList(),
    completedWorkoutIds: Set<String> = emptySet(),
    onCompletionChoice: (String) -> Unit = {},
    onCachedCompletionCandidates: suspend (com.plainstride.outbound.core.model.PlannedWorkout) -> List<com.plainstride.outbound.core.model.activity.WorkoutLinkCandidate> = { emptyList() },
    weather: WeatherGuidance?,
    onRefresh: () -> Unit,
    onStart: (ActivitySuggestion, String, TodayLaunchOptions) -> Unit,
    onStartChangedRun: (TodayConstraint, Int, TodayLaunchOptions) -> Unit = { _, _, _ -> },
    onStartFreestyle: (TodayLaunchOptions) -> Unit,
    onReturnToSession: () -> Unit,
    onSetUpPlan: () -> Unit,
    onBuildPlan: () -> Unit,
    onOpenCompletedActivity: (String) -> Unit = {},
    planPicker: PlanPickerUiState = PlanPickerUiState(),
    onChangePlan: () -> Unit = {},
    onEndPlan: () -> Unit = {},
    onPlanDetailsOpened: (Int, String) -> Unit = { _, _ -> },
    onScheduledPlanWorkoutOpened: () -> Unit = {},
    onPlanPhaseSummaryShown: () -> Unit = {},
    onDailyRecommendationDetailsOpened: (String) -> Unit = {},
    onEndPlanConfirmation: () -> Unit = {},
    onManualCompletion: suspend (String, String, String?) -> Boolean = { _, _, _ -> false },
    onCompletionCandidates: suspend (com.plainstride.outbound.core.model.PlannedWorkout) -> List<com.plainstride.outbound.core.model.activity.WorkoutLinkCandidate> = { emptyList() },
    onUpdateRaceGoal: suspend (String, com.plainstride.outbound.core.network.RaceGoalUpdateRequest) -> Boolean = { _, _ -> false },
    onRunningBenchmarkOpened: () -> Unit = {},
    onPlanScheduleWeekToggled: (Boolean) -> Unit = {},
    onUpdateRunningBenchmark: suspend (String, com.plainstride.outbound.core.model.RunningBenchmarkReport?) -> Boolean = { _, _ -> false },
    onRaceGoalOpened: () -> Unit = {},
    onEventUnitSelected: (String) -> Unit = {},
    onWorkoutChangeOpened: () -> Unit = {},
    onRecoveryAdviceShown: () -> Unit = {},
    onRecoveryAdviceOpened: () -> Unit = {},
    onDismissPlanPicker: () -> Unit = {},
    onRetryPlanPicker: () -> Unit = {},
    onSelectPlan: (com.plainstride.outbound.core.network.PlanRecommendation?) -> Unit = {},
    onUsePlan: (com.plainstride.outbound.core.network.PlanRecommendation, Boolean) -> Unit = { _, _ -> },
    onStartManual: (TodayManualLaunch) -> Unit = {},
    shoes: List<TodayShoeOption> = emptyList(),
    selectedShoeId: String? = null,
    onSelectShoe: (TodayShoeOption) -> Unit = {},
    onAddShoe: () -> Unit = {},
    onOpenPlan: (() -> Unit)? = null,
    onFeatureExposed: (String) -> Unit = {},
    onOpenLiveTrack: () -> Unit = {},
    cheerRecipientsSelected: Boolean = false,
    onOpenInbox: () -> Unit = {},
    onOpenStretch: () -> Unit = {},
    onOpenRunTogether: (() -> Unit)? = null,
    onJoinGroupRun: (() -> Unit)? = null,
    externalRailObscured: Boolean = false,
    logWeightAction: TodayLogWeightAction? = null,
    railAccountId: String? = null,
    railPhoto: Bitmap? = null,
    onRailPhotoChanged: (Bitmap?) -> Unit = {},
    onRailAction: (TodayRailEvent) -> Unit = {},
    plannedWorkoutWarmupDuration: String? = null,
    onOpenPlannedWorkoutWarmup: () -> Unit = onOpenStretch,
    onFindRoute: (TodayActivityChoice, Double?) -> Unit = { _, _ -> },
    selectedRoute: TodayRouteSelection? = null,
    groupRouteOption: TodayGroupRouteOption? = null,
    onRemoveRoute: () -> Unit = {},
    onRouteDirectionChanged: (Boolean) -> Unit = {},
    unitSystem: com.plainstride.outbound.core.model.activity.MeasurementUnitSystem = com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric,
    useFahrenheit: Boolean = false,
    inboxCount: Int = 0,
    onSubmitConstraint: (TodayConstraint, ActivitySuggestion, String?, Int) -> Unit,
    onDecideAdjustment: (String, Boolean) -> Unit,
    onCardDisplayChanged: (Boolean) -> Unit = {},
    onWeatherDetailsOpened: () -> Unit = {},
    onWeatherAttributionOpened: () -> Unit = {},
    onRacePlanApplied: (TodayRacePlan) -> Unit = {},
    onRacePlannerOpened: () -> Unit = {},
    onLaunchConfigurationChanged: (String, String) -> Unit = { _, _ -> },
    calorieEstimate:suspend (TodayActivityChoice,Int)->PlannedCalorieEstimate?={_,_->null},
    readGoalProfile: suspend () -> com.plainstride.outbound.core.model.TrainingProfile? = { null },
    onGoalEditorOpened: (TodayActivityChoice, TodayGoalChoice, Boolean) -> Unit = { _, _, _ -> },
    saveGoalWeight: suspend (Double) -> Boolean = { false },
    guidanceContent: @Composable () -> Unit = {},
    groupActivityContent: (@Composable (compact: Boolean) -> Unit)? = null,
    startRequest: Int = 0,
    initialWorkoutId: String? = null,
    locationGranted: Boolean = false,
    mapLocation: android.location.Location? = null,
    onMapCameraSnapshotReader: ((MapCameraSnapshotReader?) -> Unit)? = null,
    onRequestLocationAccess: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    var showsTodayWorkoutDetails by rememberSaveable { mutableStateOf(false) }
    var showsPlanDetails by rememberSaveable { mutableStateOf(false) }
    var resolvesPlanSetup by rememberSaveable { mutableStateOf(false) }
    var detailsActivePlanId by rememberSaveable { mutableStateOf<String?>(null) }
    val planning = state.planningSnapshot
    val activePlan = planning?.plan
    val dailyRecommendation = state.currentRecommendationSnapshot
    val confirmedNoPlan = state.hasConfirmedNoPlan && dailyRecommendation == null
    val hasPlanDetails = !confirmedNoPlan
    fun openPlanDetails(entrySource: String) {
        if (onOpenPlan != null && (activePlan != null || dailyRecommendation == null)) { onOpenPlan(); return }
        if (activePlan == null && dailyRecommendation != null) onDailyRecommendationDetailsOpened(entrySource)
        else onPlanDetailsOpened(planning?.planWeekSnapshot()?.targetSessions ?: 0, entrySource)
        resolvesPlanSetup = activePlan == null && dailyRecommendation == null
        detailsActivePlanId = activePlan?.id
        showsPlanDetails = true
        if (activePlan == null && dailyRecommendation == null) onRefresh()
    }
    LaunchedEffect(showsPlanDetails, activePlan?.id, dailyRecommendation?.primary?.id, confirmedNoPlan) {
        if (showsPlanDetails && detailsActivePlanId != null && planning != null && activePlan == null) {
            // A successful End plan must dismiss its page even if a standalone recommendation arrives.
            showsPlanDetails = false
            resolvesPlanSetup = false
            detailsActivePlanId = null
        }
        if (activePlan != null || dailyRecommendation != null) {
            resolvesPlanSetup = false
            if (showsPlanDetails) detailsActivePlanId = activePlan?.id
        }
        if (showsPlanDetails && confirmedNoPlan) {
            showsPlanDetails = false
            if (resolvesPlanSetup) onSetUpPlan()
            resolvesPlanSetup = false
        }
    }
    var showsChange by rememberSaveable { mutableStateOf(false) }
    var showsWeather by rememberSaveable { mutableStateOf(false) }
    var showsRacePlanner by rememberSaveable { mutableStateOf(false) }
    var racePlan by rememberSaveable(saver = androidx.compose.runtime.saveable.listSaver<androidx.compose.runtime.MutableState<TodayRacePlan?>, Any>(
        save = { state -> state.value?.let { listOf(it.distanceMeters, it.goalTimeSeconds ?: -1, it.targetPaceSecondsPerKilometer ?: -1.0, it.pacingStrategy, it.recommendationSource) } ?: emptyList() },
        restore = { values -> mutableStateOf(if (values.isEmpty()) null else TodayRacePlan(values[0] as Double, (values[1] as Int).takeIf { it >= 0 }, (values[2] as Double).takeIf { it >= 0 }, values[3] as String, values[4] as String)) },
    )) { mutableStateOf<TodayRacePlan?>(null) }
    var showsCatalog by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val displayPreferences = remember(context) { context.getSharedPreferences("today_display", android.content.Context.MODE_PRIVATE) }
    var cardMinimized by rememberSaveable { mutableStateOf(displayPreferences.getBoolean("planned_workout_minimized", true)) }
    val accountKey = AccountConfigurationStore.accountId
    val launchPreferences = remember(accountKey) { TodayLaunchPreferences(context, accountKey) }
    var moreMenuExpanded by remember(accountKey) { mutableStateOf(false) }
    val initialActivity = remember(accountKey) {
        state.initialSelection(launchPreferences.lastSport)
    }
    val initialPreference = remember(accountKey) { launchPreferences.preference(launchPreferences.lastSport) }
    var activityChoice by rememberSaveable(accountKey) { mutableStateOf(initialActivity) }
    var goalChoice by rememberSaveable(accountKey) { mutableStateOf(if (initialActivity == TodayActivityChoice.RUN) TodayGoalChoice.FREE else initialPreference.manualMode(launchPreferences.lastSport)) }
    var indoor by rememberSaveable { mutableStateOf(false) }
    val audioPreferences = remember(context) { com.plainstride.outbound.core.model.activity.ActivityAudioPreferences(context) }
    var voiceGuideEnabled by remember { mutableStateOf(audioPreferences.voiceEnabled) }
    var aiCoachEnabled by remember { mutableStateOf(audioPreferences.aiCoachEnabled) }
    androidx.compose.runtime.DisposableEffect(audioPreferences) {
        val listener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { _, _ ->
            voiceGuideEnabled = audioPreferences.voiceEnabled
            aiCoachEnabled = audioPreferences.aiCoachEnabled
        }
        audioPreferences.storage.registerOnSharedPreferenceChangeListener(listener)
        onDispose { audioPreferences.storage.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    var companionType by rememberSaveable { mutableStateOf<com.plainstride.outbound.core.model.activity.ActivityCompanionType?>(null) }
    val curatedWorkoutSaver = androidx.compose.runtime.saveable.Saver<androidx.compose.runtime.MutableState<StandaloneWorkout?>, String>(
        save = { state -> state.value?.let { kotlinx.serialization.json.Json.encodeToString(StandaloneWorkout.serializer(), it) } ?: "" },
        restore = { encoded -> mutableStateOf(encoded.takeIf(String::isNotEmpty)?.let { kotlinx.serialization.json.Json.decodeFromString(StandaloneWorkout.serializer(), it) }) },
    )
    var curatedWorkout by rememberSaveable(saver = curatedWorkoutSaver) { mutableStateOf<StandaloneWorkout?>(null) }
    var curatedWorkoutCatalogVersion by rememberSaveable { mutableStateOf<Int?>(null) }
    var distanceMeters by rememberSaveable(accountKey) { mutableStateOf(initialPreference.distanceMeters ?: 5_000.0) }
    var durationSeconds by rememberSaveable(accountKey) { mutableStateOf(initialPreference.timeSeconds?.toLong() ?: 1_800L) }
    var calories by rememberSaveable(accountKey) { mutableStateOf(initialPreference.calories ?: 300) }
    var caloriePlan by remember { mutableStateOf<PlannedCalorieEstimate?>(null) }
    val manualDrafts = rememberSaveable(accountKey, saver = androidx.compose.runtime.saveable.listSaver<MutableMap<TodayActivityChoice, Triple<Double, Long, Int>>, Any>(
        save = { drafts -> drafts.entries.flatMap { (activity, values) -> listOf(activity.name, values.first, values.second, values.third) } },
        restore = { values -> mutableMapOf<TodayActivityChoice, Triple<Double, Long, Int>>().apply {
            values.chunked(4).forEach { row -> put(TodayActivityChoice.valueOf(row[0] as String), Triple(row[1] as Double, row[2] as Long, row[3] as Int)) }
        } },
    )) { mutableMapOf() }
    val manualModes = rememberSaveable(accountKey, saver = androidx.compose.runtime.saveable.listSaver<MutableMap<TodayActivityChoice, TodayGoalChoice>, Any>(
        save = { modes -> modes.entries.flatMap { (activity, mode) -> listOf(activity.name, mode.name) } },
        restore = { values -> mutableMapOf<TodayActivityChoice, TodayGoalChoice>().apply {
            values.chunked(2).forEach { row -> put(TodayActivityChoice.valueOf(row[0] as String), TodayGoalChoice.valueOf(row[1] as String)) }
        } },
    )) { mutableMapOf() }
    val locallyEdited = rememberSaveable(accountKey, saver = androidx.compose.runtime.saveable.listSaver<MutableSet<TodayActivityChoice>, Any>(
        save = { it.map(TodayActivityChoice::name) },
        restore = { it.mapTo(mutableSetOf()) { name -> TodayActivityChoice.valueOf(name as String) } },
    )) { mutableSetOf() }
    fun saveManualDraft(markEdited: Boolean = true) {
        if (activityChoice != TodayActivityChoice.PLANNED) {
            manualDrafts[activityChoice] = Triple(distanceMeters, durationSeconds, calories)
            if (goalChoice in setOf(TodayGoalChoice.FREE, TodayGoalChoice.DISTANCE, TodayGoalChoice.TIME, TodayGoalChoice.CALORIES)) {
                manualModes[activityChoice] = goalChoice
            }
            if (markEdited) {
                locallyEdited.add(activityChoice)
                launchPreferences.remember(activityChoice, goalChoice, distanceMeters, durationSeconds, calories)
            }
        }
    }
    fun restoreManualDraft() {
        if (activityChoice == TodayActivityChoice.PLANNED) return
        val saved = launchPreferences.preference(activityChoice)
        val draft = manualDrafts[activityChoice]
        if (activityChoice in locallyEdited && draft != null) {
            distanceMeters = draft.first; durationSeconds = draft.second; calories = draft.third
            goalChoice = manualModes[activityChoice] ?: saved.manualMode(activityChoice)
        } else {
            distanceMeters = saved.distanceMeters ?: 5_000.0
            durationSeconds = saved.timeSeconds?.toLong() ?: 1_800L
            calories = saved.calories ?: 300
            goalChoice = saved.manualMode(activityChoice)
        }
    }

    var editingGoal by rememberSaveable { mutableStateOf(false) }
    var choosingGoalMode by rememberSaveable { mutableStateOf(false) }
    var restorePlannedOnGoalCancel by rememberSaveable(accountKey) { mutableStateOf(false) }
    var needsGoalWeight by rememberSaveable(accountKey) { mutableStateOf(false) }
    var goalProfileBusy by remember(accountKey) { mutableStateOf(false) }
    val goalScope = androidx.compose.runtime.key(accountKey) { rememberCoroutineScope() }
    var goalRequestGeneration by remember(accountKey) { mutableStateOf(0L) }
    var pendingGoalJob by remember(accountKey) { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    fun cancelPendingGoalRequest() {
        goalRequestGeneration += 1
        pendingGoalJob?.cancel()
        pendingGoalJob = null
        goalProfileBusy = false
        needsGoalWeight = false
    }
    var previousGoalContext by remember { mutableStateOf(Triple(activityChoice.resolvedSport(state.primarySuggestion?.modality), accountKey, state.activeSession)) }
    LaunchedEffect(activityChoice, accountKey, state.activeSession) {
        val current = Triple(activityChoice.resolvedSport(state.primarySuggestion?.modality), accountKey, state.activeSession)
        if (current != previousGoalContext) {
            cancelPendingGoalRequest()
            choosingGoalMode = false
            editingGoal = false
            previousGoalContext = current
        }
    }
    var autoStopAtGoal by rememberSaveable { mutableStateOf(displayPreferences.getBoolean("auto_stop_at_goal", false)) }
    DisposableEffect(displayPreferences) {
        val listener = android.content.SharedPreferences.OnSharedPreferenceChangeListener { preferences, key ->
            if (key == "auto_stop_at_goal") autoStopAtGoal = preferences.getBoolean(key, false)
        }
        displayPreferences.registerOnSharedPreferenceChangeListener(listener)
        autoStopAtGoal = displayPreferences.getBoolean("auto_stop_at_goal", false)
        onDispose { displayPreferences.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    var handledStartRequest by rememberSaveable { mutableStateOf(startRequest) }
    var mapOverlayBottomPadding by remember { mutableStateOf(0.dp) }
    var mapHeader by remember { mutableStateOf(TodayHeaderGeometry()) }
    var mapLoaded by remember { mutableStateOf(false) }
    var recenterRequest by remember { mutableIntStateOf(0) }
    val density = LocalDensity.current
    // Leave a separate lane for native Google attribution just above the dock.
    val mapAttributionLaneHeight = 48.dp
    val lifecycleState by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val railPreferences = remember(context, railAccountId) {
        railAccountId?.let { TodayActionRailPreferences(context, it) }
    }
    var railExpanded by remember(railPreferences) { mutableStateOf(railPreferences?.isExpanded ?: true) }
    var showsPhotoPreview by rememberSaveable(railAccountId) { mutableStateOf(false) }
    var capturingPhoto by rememberSaveable(railAccountId) { mutableStateOf(false) }
    var returningFromRetake by rememberSaveable(railAccountId) { mutableStateOf(false) }
    fun finishPhotoCapture() {
        capturingPhoto = false
        showsPhotoPreview = returningFromRetake
        returningFromRetake = false
    }
    val photoLauncher = rememberLauncherForActivityResult(ActivityResultContracts.TakePicturePreview()) { photo ->
        if (photo != null) onRailPhotoChanged(photo)
        finishPhotoCapture()
    }
    fun reportCameraLaunchFailure(error: RuntimeException) {
        android.util.Log.w("TodayPhoto", "camera_launch_failed type=${error.javaClass.simpleName}")
        finishPhotoCapture()
        Toast.makeText(context, R.string.today_rail_camera_unavailable, Toast.LENGTH_SHORT).show()
    }
    fun launchCamera() {
        try {
            photoLauncher.launch(null)
        } catch (error: ActivityNotFoundException) {
            reportCameraLaunchFailure(error)
        } catch (error: SecurityException) {
            reportCameraLaunchFailure(error)
        }
    }
    val cameraPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) launchCamera() else {
            finishPhotoCapture()
            Toast.makeText(context, R.string.today_rail_camera_permission, Toast.LENGTH_SHORT).show()
        }
    }
    fun capturePhoto(retake: Boolean) {
        if (capturingPhoto) return
        returningFromRetake = retake
        showsPhotoPreview = false
        capturingPhoto = true
        val permission = android.Manifest.permission.CAMERA
        if (context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) launchCamera()
        else cameraPermission.launch(permission)
    }
    val photoPreviewVisible = showsPhotoPreview && railPhoto != null
    // Popup focus changes do not change whether Today’s tools are available.
    // Lifecycle and the explicit covering surfaces below own visibility.
    val railEligible = lifecycleState == Lifecycle.State.RESUMED &&
        !state.activeSession && !externalRailObscured &&
        !showsTodayWorkoutDetails && !showsPlanDetails && !planPicker.open && !showsChange && !showsWeather &&
        !showsRacePlanner && !showsCatalog && !choosingGoalMode && !needsGoalWeight && !editingGoal &&
        !capturingPhoto && !photoPreviewVisible
    var railLabelsVisible by remember { mutableStateOf(false) }
    val sportTip = rememberTodaySportTipState(railEligible && !moreMenuExpanded && !railLabelsVisible, onFeatureExposed, onLaunchConfigurationChanged)
    val suggestion = state.primarySuggestion
    val selectedSport = activityChoice.resolvedSport(suggestion?.modality)
    val hasUsablePlannedRun = state.hasUsablePlannedRun
    val showsScheduleCard = state.showsScheduleCard(activityChoice)
    // An obsolete prescription cannot leave Start bound to a completed/resting plan.
    // A manual override stays independent of later prescription refreshes.
    LaunchedEffect(state.hasUsablePlannedWorkout, suggestion?.id, state.scheduledRestDay, state.restRecommended, state.planTabStatus, state.completedPlannedWorkoutToday?.id) {
        if (activityChoice == TodayActivityChoice.PLANNED && state.suggestion !is CachedResource.Loading &&
            !state.hasUsablePlannedWorkout) {
            activityChoice = TodayActivityChoice.RUN
            goalChoice = TodayGoalChoice.FREE
            restorePlannedOnGoalCancel = false
            onFeatureExposed("activity_launch_unavailable_plan_fallback")
        }
    }
    val companionEligible = activityChoice.isCompanionEligible(
        suggestion?.modality,
        plannedPreselectionAllowed = state.scheduledRestDay || state.restRecommended ||
            (suggestion == null && state.completedPlannedWorkoutToday == null && confirmedNoPlan),
    )
    val completionDecision = dailyRecommendation?.takeIf { it.isCurrent(zone = planning?.calendar?.zone() ?: java.time.ZoneOffset.UTC) }
        ?.decision?.reasons?.contains("planned_workout_completed_today") == true
    var plannedCalorieEstimate by remember(accountKey, suggestion?.id, suggestion?.targetCalories) { mutableStateOf<PlannedCalorieEstimate?>(null) }
    LaunchedEffect(accountKey, suggestion?.id, suggestion?.targetCalories, activityChoice) {
        val target = suggestion?.targetCalories
        plannedCalorieEstimate = if (showsScheduleCard && target != null && suggestion.modality in setOf(Modality.run, Modality.walk)) {
            val type = if (suggestion.modality == Modality.walk) TodayActivityChoice.WALK else TodayActivityChoice.RUN
            calorieEstimate(type, target)
        } else null
    }
    LaunchedEffect(selectedRoute?.id, selectedRoute?.reverse) {
        if ((selectedRoute?.points?.size ?: 0) > 1) onFeatureExposed("route_direction_arrows")
    }
    LaunchedEffect(activityChoice, calories, goalChoice, accountKey) {
        caloriePlan = if (goalChoice == TodayGoalChoice.CALORIES) {
            calorieEstimate(activityChoice, calories)
        } else {
            null
        }
    }
    val raceTitle = stringResource(R.string.race_planner_race_day)
    val raceGuideline = racePlan?.let { raceExecution(it, unitSystem) }
    val findRoute = {
        val sport = if(activityChoice == TodayActivityChoice.PLANNED) when(suggestion?.modality) {
            Modality.walk -> TodayActivityChoice.WALK
            Modality.bike -> TodayActivityChoice.BIKE
            else -> TodayActivityChoice.RUN
        } else activityChoice
        val explicitDistance = if(activityChoice == TodayActivityChoice.PLANNED) suggestion?.effectiveWorkout?.targetDistanceMeters else when(goalChoice) {
            TodayGoalChoice.DISTANCE -> distanceMeters
            TodayGoalChoice.RACE -> racePlan?.distanceMeters
            TodayGoalChoice.CURATED -> curatedWorkout?.targetDistanceMeters
            else -> null
        }
        onFindRoute(sport,explicitDistance)
    }
    val launchPreparedActivity = launch@ {
        cancelPendingGoalRequest()
        choosingGoalMode = false
        editingGoal = false
        if (activityChoice == TodayActivityChoice.PLANNED) {
            if (state.scheduledRestDay) {
                Toast.makeText(context, context.getString(R.string.today_scheduled_rest_body), Toast.LENGTH_SHORT).show()
                return@launch
            }
            if (state.restRecommended || state.mutationInFlight) return@launch
            if (suggestion != null) {
                onStart(suggestion, "today_planned", TodayLaunchOptions(indoor, voiceGuideEnabled, companionType, aiCoachEnabled, autoStopAtGoal))
            } else if (activePlan == null && confirmedNoPlan) {
                onStartFreestyle(TodayLaunchOptions(indoor, voiceGuideEnabled, companionType, aiCoachEnabled, autoStopAtGoal))
            }
        } else {
            val catalogVersion = curatedWorkoutCatalogVersion
                ?: (state.catalog as? CachedResource.Available)?.value?.version
            if (goalChoice == TodayGoalChoice.RACE && racePlan == null) { showsRacePlanner = true; return@launch }
            onStartManual(TodayManualLaunch(activityChoice, goalChoice, distanceMeters, durationSeconds, calories, indoor, voiceGuideEnabled, curatedWorkout, catalogVersion, companionType, autoStopAtGoal, racePlan.takeIf { goalChoice == TodayGoalChoice.RACE }, raceTitle.takeIf { goalChoice == TodayGoalChoice.RACE }, raceGuideline.takeIf { goalChoice == TodayGoalChoice.RACE }, aiCoachEnabled))
        }
    }
    LaunchedEffect(startRequest) {
        if (startRequest != handledStartRequest) {
            handledStartRequest = startRequest
            if (!state.activeSession) launchPreparedActivity()
        }
    }
    LaunchedEffect(initialWorkoutId, suggestion?.id, suggestion?.plannedWorkoutId) {
        if (initialWorkoutId != null && (suggestion?.id == initialWorkoutId || suggestion?.plannedWorkoutId == initialWorkoutId)) openPlanDetails("today_planned_card")
    }

    // Keep the map in the upper region, matching iOS Today; the dock owns the separate lower region.
    Column(modifier.observeSportTipTaps(sportTip).fillMaxSize().padding(bottom = PrimaryBottomToolbarClearance)) {
        BoxWithConstraints(Modifier.fillMaxWidth().weight(1f)) {
            PlainstrideRouteMap(
                points = selectedRoute?.let { if (it.reverse) it.points.reversed() else it.points }.orEmpty(),
                modifier = Modifier.fillMaxSize(),
                showUserLocation = locationGranted,
                useSuppliedUserLocation = true,
                suppliedUserLocation = mapLocation,
                suppliedLocationRecenterRequest = recenterRequest,
                onMapLoadedCallback = { mapLoaded = true },
                onCameraSnapshotReader = onMapCameraSnapshotReader,
                preciseLocationGranted = locationGranted,
                focusOnUser = selectedRoute == null,
                launchRouteStyle = true,
                bottomContentPadding = 0.dp,
                routeFitBottomPadding = mapOverlayBottomPadding,
                topContentPadding = mapHeader.height + 8.dp,
            )
            TodayMapControls(
                weather = weather,
                useFahrenheit = useFahrenheit,
                inboxCount = inboxCount,
                railEligible = railEligible,
                logWeightAction = logWeightAction,
                expanded = railExpanded,
                discoveryHints = railPreferences?.showsDiscoveryHints ?: false,
                onDiscoveryLabelsVisible = { railLabelsVisible = it },
                photo = railPhoto,
                availableHeight = (maxHeight - mapOverlayBottomPadding).coerceAtLeast(0.dp),
                header = mapHeader,
                onHeaderGeometryChanged = { mapHeader = it },
                onToggle = {
                    railExpanded = !railExpanded
                    railPreferences?.setExpanded(railExpanded)
                    onRailAction(if (railExpanded) TodayRailEvent.EXPANDED else TodayRailEvent.COLLAPSED)
                },
                onWeather = {
                    if (locationGranted && weather != null) {
                        onWeatherDetailsOpened()
                        showsWeather = true
                    } else onRequestLocationAccess()
                },
                onInbox = onOpenInbox,
                onOpenStretch = onOpenStretch,
                onOpenPhoto = {
                    if (railPhoto == null) capturePhoto(retake = false) else showsPhotoPreview = true
                },
                onOpenRunTogether = onOpenRunTogether,
                onAction = onRailAction,
            )
            if (mapLoaded && locationGranted) {
                Box(Modifier.align(Alignment.BottomEnd).padding(end = 12.dp)) {
                    TodayRecenterButton(enabled = mapLocation != null, onRecenter = { recenterRequest++ })
                }
            }
            val summaryHeightLimit = maxHeight * .65f
            // Preserve room to scroll the rail even when large weather and workout
            // content share a short map. The summary already has its own scroller.
            val summaryHeight = if (state.activeSession) summaryHeightLimit else {
                (maxHeight - mapHeader.minimumRailBottom - mapAttributionLaneHeight)
                    .coerceIn(minOf(88.dp, summaryHeightLimit), summaryHeightLimit)
            }
            Column(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth()
                    .padding(bottom = mapAttributionLaneHeight)
                    .heightIn(max = summaryHeight)
                    .onSizeChanged { mapOverlayBottomPadding = with(density) { it.height.toDp() } + mapAttributionLaneHeight }
                    .verticalScroll(rememberScrollState(), reverseScrolling = groupActivityContent != null)
                    .padding(start = 16.dp, top = 12.dp, end = 16.dp, bottom = 4.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                val launchSummary: @Composable () -> Unit = {
                    TodayLaunchSummaryLayout(Modifier.fillMaxWidth()) {
                        selectedRoute?.let { route ->
                            SelectedRoutePill(route, Modifier, findRoute, onRemoveRoute, onRouteDirectionChanged,
                                goalMeters = if (activityChoice == TodayActivityChoice.PLANNED) suggestion?.effectiveWorkout?.targetDistanceMeters
                                    else if (goalChoice == TodayGoalChoice.DISTANCE) distanceMeters else if (goalChoice == TodayGoalChoice.RACE) racePlan?.distanceMeters
                                    else if (goalChoice == TodayGoalChoice.CURATED) curatedWorkout?.targetDistanceMeters else null,
                                units = unitSystem)
                        }
                        if (!state.activeSession) {
                            ManualGoalCard(goalChoice, racePlan, unitSystem, curatedWorkout, distanceMeters, durationSeconds, calories, caloriePlan, autoStopAtGoal, Modifier.testTag("today.goal.pill"), plannedSelected = activityChoice == TodayActivityChoice.PLANNED, plannedTitle = suggestion?.title, plannedPauseAtGoalAvailable = suggestion?.hasPauseAtGoalEndpoint() == true) {
                                cancelPendingGoalRequest()
                                onGoalEditorOpened(selectedSport, goalChoice, activityChoice == TodayActivityChoice.PLANNED)
                                choosingGoalMode = true
                            }
                        }
                    }
                }
                if (groupActivityContent == null) launchSummary()
                val keepsPlannedCard = showsScheduleCard &&
                    (suggestion != null || state.completedPlannedWorkoutToday != null ||
                        state.pendingWorkoutToday != null || planning?.planUnavailableToday() == true ||
                        state.scheduledRestDay || state.restRecommended)
                when {
                    groupActivityContent != null && !keepsPlannedCard -> groupActivityContent.invoke(false)
                    state.completedPlannedWorkoutToday != null && showsScheduleCard -> WorkoutRecommendationCard(
                        suggestion = null, stale = state.isStale, updatedAtEpochMs = state.suggestionUpdatedAtEpochMs,
                        completedToday = false, recoveryChangeRecommended = false, onRecoveryAdviceShown = {},
                        weather = null, minimized = cardMinimized,
                        onToggleMinimized = {
                            cardMinimized = !cardMinimized
                            displayPreferences.edit().putBoolean("planned_workout_minimized", cardMinimized).apply()
                            onCardDisplayChanged(cardMinimized)
                        },
                        onOpen = { onScheduledPlanWorkoutOpened(); showsTodayWorkoutDetails = true }, onChange = {},
                        completedWorkout = state.completedPlannedWorkoutToday,
                        completedUnits = unitSystem,
                        completedAction = {
                            val workout = state.completedPlannedWorkoutToday!!
                            val hasLinkedActivity = raceHistory.any { it.linksWorkout(workout.id) }
                            if (!hasLinkedActivity && workout.completionMode == "manual_unrecorded" && workout.id !in completedWorkoutIds) {
                                PlannedWorkoutCompletionControls(workout, true, planning?.calendar?.zone() ?: java.time.ZoneOffset.UTC, unitSystem, onCompletionCandidates, onManualCompletion, todayFooter = true, loadCachedCandidates = onCachedCompletionCandidates)
                            } else CompletedPlanActivity(workout, raceHistory, onOpenCompletedActivity, showsHeading = false, todayFooter = true)
                        },
                    )
                    state.pendingWorkoutToday != null && showsScheduleCard -> Card {
                        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(state.pendingWorkoutToday!!.title, style = MaterialTheme.typography.titleLarge)
                            Text(stringResource(R.string.plan_details_pending), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    state.planTabStatus == PlanTabStatus.Paused && showsScheduleCard -> Unit
                    planning?.planUnavailableToday() == true && showsScheduleCard -> Card {
                        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(stringResource(if (planning.planAvailability?.paused == true) R.string.plan_adjust_today_paused else R.string.plan_adjust_today_unavailable))
                            OutlinedButton(onClick = { openPlanDetails("today_plan_availability") }) { Text(stringResource(R.string.today_plan)) }
                        }
                    }
                    state.suggestion is CachedResource.Loading && state.refreshError == null && showsScheduleCard -> TodaySkeleton()
                    suggestion != null && showsScheduleCard -> WorkoutRecommendationCard(
                        suggestion = suggestion,
                        plannedCalorieEstimate = plannedCalorieEstimate,
                        allowsChange = !completionDecision,
                        stale = state.isStale,
                        updatedAtEpochMs = state.suggestionUpdatedAtEpochMs,
                        completedToday = state.currentRecommendationSnapshot?.relationship == "optionalRecovery",
                        recoveryChangeRecommended = state.recoveryChangeRecommended,
                        onRecoveryAdviceShown = onRecoveryAdviceShown,
                        onRecoveryAdviceOpened = onRecoveryAdviceOpened,
                        weather = weather,
                        minimized = cardMinimized,
                        warmupDuration = plannedWorkoutWarmupDuration.takeIf { !state.activeSession && suggestion.modality == Modality.run },
                        onOpenWarmup = onOpenPlannedWorkoutWarmup,
                        onToggleMinimized = {
                            cardMinimized = !cardMinimized
                            displayPreferences.edit().putBoolean("planned_workout_minimized", cardMinimized).apply()
                            onCardDisplayChanged(cardMinimized)
                        },
                        onOpen = { onScheduledPlanWorkoutOpened(); showsTodayWorkoutDetails = true },
                        onChange = { onWorkoutChangeOpened(); showsChange = true },
                        plannedWorkout = planning?.issuedPlanWorkouts()?.firstOrNull { it.id == suggestion.plannedWorkoutId },
                        completedUnits = unitSystem,
                    )
                    state.planTabStatus == PlanTabStatus.RestDay && showsScheduleCard -> Unit
                    state.scheduledRestDay && showsScheduleCard -> WorkoutRecommendationCard(
                        suggestion = null,
                        stale = false,
                        updatedAtEpochMs = null,
                        completedToday = false,
                        recoveryChangeRecommended = false,
                        onRecoveryAdviceShown = {},
                        weather = null,
                        minimized = false,
                        scheduledRest = true,
                        onToggleMinimized = {},
                        onOpen = {},
                        onChange = {},
                    )
                    state.restRecommended && showsScheduleCard -> Card {
                        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(stringResource(R.string.today_change_rest_heading), style = MaterialTheme.typography.titleLarge)
                            Text(
                                stringResource(R.string.today_change_rest_body),
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    confirmedNoPlan && showsScheduleCard -> NoPlanCard(
                        onStartFreestyle = { onStartFreestyle(TodayLaunchOptions(indoor, voiceGuideEnabled, companionType, aiCoachEnabled, autoStopAtGoal)) },
                        onSetUpPlan = onSetUpPlan,
                    )
                }
                if (keepsPlannedCard) Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { groupActivityContent?.invoke(true) }
                if (groupActivityContent != null) launchSummary()
                guidanceContent()
            }
            }
            if (!locationGranted && !indoor && !state.activeSession) {
                Box(Modifier.fillMaxWidth().padding(bottom = 8.dp), contentAlignment = Alignment.Center) {
                    LocationEnableChip(onClick = onRequestLocationAccess)
                }
            }
            if (companionType != null && !companionEligible) {
                companionType = null
                Toast.makeText(context, context.getString(R.string.today_companion_cleared_message), Toast.LENGTH_SHORT).show()
            }
            ActivityLaunchDock(
                settingsExpanded = moreMenuExpanded,
                onSettingsExpandedChanged = { moreMenuExpanded = it },
                suggestion = suggestion,
                activeSession = state.activeSession,
                completedToday = state.completedToday && state.completedPlannedWorkoutToday == null && suggestion?.plannedWorkoutId == null,
                activityChoice = activityChoice,
                goalChoice = goalChoice,
                indoor = indoor,
                voiceGuideEnabled = voiceGuideEnabled,
                aiCoachEnabled = aiCoachEnabled,
                companionType = companionType,
                companionEligible = companionEligible,
                onActivityChoice = { sport ->
                    cancelPendingGoalRequest()
                    restorePlannedOnGoalCancel = false
                    saveManualDraft(markEdited = false)
                    activityChoice = state.selectionForSport(sport)
                    launchPreferences.rememberSport(sport)
                    curatedWorkout = null
                    curatedWorkoutCatalogVersion = null
                    if (activityChoice != TodayActivityChoice.PLANNED) {
                        restoreManualDraft()
                        if (sport == TodayActivityChoice.RUN) goalChoice = TodayGoalChoice.FREE
                    }
                    onLaunchConfigurationChanged("activity_type", sport.name.lowercase())
                },
                autoStopAtGoal = autoStopAtGoal,
                onAutoStopAtGoalChanged = { enabled ->
                    autoStopAtGoal = enabled
                    displayPreferences.edit().putBoolean("auto_stop_at_goal", enabled).apply()
                    onLaunchConfigurationChanged("auto_stop_at_goal", if (enabled) "enabled" else "disabled")
                },
                onIndoorChanged = { indoor = it; onLaunchConfigurationChanged("environment", if (it) "indoor" else "outdoor") },
                onVoiceGuideChanged = { voiceGuideEnabled = it; audioPreferences.voiceEnabled = it; onLaunchConfigurationChanged("voice_guide", if (it) "enabled" else "disabled") },
                onAICoachChanged = { aiCoachEnabled = it; audioPreferences.aiCoachEnabled = it; onLaunchConfigurationChanged("ai_coach", if (it) "enabled" else "disabled") },
                onCompanionChanged = { enabled ->
                    companionType = if (enabled) com.plainstride.outbound.core.model.activity.ActivityCompanionType.dog else null
                    onLaunchConfigurationChanged("companion", if (enabled) "on" else "off")
                },
                onReturnToSession = onReturnToSession,
                onOpenDetails = { openPlanDetails("today_planned_card") },
                shoes = shoes,
                selectedShoeId = selectedShoeId,
                onSelectShoe = onSelectShoe,
                onAddShoe = onAddShoe,
                onOpenLiveTrack = onOpenLiveTrack,
                onOpenRunTogether = onJoinGroupRun?.let { openGroup ->
                    { onLaunchConfigurationChanged("group_run_entry", "launch_settings"); openGroup() }
                },
                cheerRecipientsSelected = cheerRecipientsSelected,
                onFindRoute = { onLaunchConfigurationChanged("route_entry", "launch_dock"); findRoute() },
                routeSelected = selectedRoute != null,
                groupRouteOption = groupRouteOption,
                onFeatureExposed = onFeatureExposed,
                sportTip = sportTip,
            )
    }

    if (showsPlanDetails && planning != null && activePlan != null) {
        ActivePlanDetailsSheet(
            onOpenCompletedActivity = { showsPlanDetails = false; onOpenCompletedActivity(it) },
            onCachedCompletionCandidates = onCachedCompletionCandidates,
            completedActivities = raceHistory, completedWorkoutIds = completedWorkoutIds, onCompletionChoice = onCompletionChoice,
            onManualCompletion = onManualCompletion,
            onCompletionCandidates = onCompletionCandidates,
            units = unitSystem,
            onRaceGoalOpened = onRaceGoalOpened,
            onEventUnitSelected = onEventUnitSelected,
            onRunningBenchmarkOpened = onRunningBenchmarkOpened,
            onPlanScheduleWeekToggled = onPlanScheduleWeekToggled,
            onUpdateRunningBenchmark = onUpdateRunningBenchmark,
            onUpdateRaceGoal = onUpdateRaceGoal,
            planning = planning,
            suggestion = (state.suggestion as? CachedResource.Available)?.value,
            suggestionStale = (state.suggestion as? CachedResource.Available)?.isStale == true || state.suggestion is CachedResource.Failed,
            busy = state.mutationInFlight,
            stale = (state.planning as? CachedResource.Available)?.isStale == true || state.planning is CachedResource.Failed,
            onDismiss = { showsPlanDetails = false },
            onChangePlan = { showsPlanDetails = false; onChangePlan() },
            onEndPlan = onEndPlan,
            onEndConfirmation = onEndPlanConfirmation,
            onWorkoutDetailsOpened = onScheduledPlanWorkoutOpened,
            onPhaseSummaryShown = onPlanPhaseSummaryShown,
            onRefresh = onRefresh,
            onChangeWorkout = suggestion?.let { { showsPlanDetails = false; onWorkoutChangeOpened(); showsChange = true } },
        )
    }

    if (showsTodayWorkoutDetails) {
        TodayWorkoutDetailsSheet(
            suggestion = suggestion.takeIf { state.completedPlannedWorkoutToday == null },
            workout = state.completedPlannedWorkoutToday ?: planning?.issuedPlanWorkouts()?.firstOrNull { it.id == suggestion?.plannedWorkoutId },
            completed = state.completedPlannedWorkoutToday != null,
            units = unitSystem,
            recoveryChangeRecommended = state.recoveryChangeRecommended,
            calorieEstimate = plannedCalorieEstimate,
            allowsChange = !completionDecision,
            onDismiss = { showsTodayWorkoutDetails = false },
            onChange = { showsTodayWorkoutDetails = false; onWorkoutChangeOpened(); showsChange = true },
        )
    }

    if (showsPlanDetails && activePlan == null && dailyRecommendation != null) {
        DailyRecommendationDetailsSheet(
            recommendation = dailyRecommendation,
            stale = state.isStale || state.suggestion is CachedResource.Failed,
            busy = state.mutationInFlight,
            onDismiss = { showsPlanDetails = false },
            onChangeWorkout = { showsPlanDetails = false; onWorkoutChangeOpened(); showsChange = true },
            onSetUpPlan = { showsPlanDetails = false; onSetUpPlan() },
        )
    }

    if (showsPlanDetails && activePlan == null && dailyRecommendation == null && !confirmedNoPlan) {
        PlanDetailsSyncingSheet(onDismiss = { showsPlanDetails = false }, onRefresh = onRefresh)
    }

    if (planPicker.open) {
        PlanPickerDialog(
            picker = planPicker,
            hasActivePlan = (state.planning as? CachedResource.Available)?.value?.plan != null,
            onDismiss = onDismissPlanPicker,
            onRetry = onRetryPlanPicker,
            onSelect = onSelectPlan,
            onUse = onUsePlan,
            onBuild = { onDismissPlanPicker(); onBuildPlan() },
        )
    }

    val changeSuggestion = suggestion ?: dailyRecommendation?.primary
    if (showsChange && changeSuggestion != null) ChangeWorkoutSheet(
        original = changeSuggestion,
        pending = state.pendingAdjustment,
        busy = state.mutationInFlight,
        onDismiss = { showsChange = false },
        onApply = { reason, note, minutes ->
            showsChange = false
            onSubmitConstraint(reason, changeSuggestion, note, minutes)
        },
        onDecision = { id, accept -> showsChange = false; onDecideAdjustment(id, accept) },
    )
    if (photoPreviewVisible && railPhoto != null) {
        AlertDialog(
            onDismissRequest = { showsPhotoPreview = false },
            title = { Text(stringResource(R.string.today_rail_view_photo)) },
            text = {
                Image(
                    railPhoto.asImageBitmap(),
                    stringResource(R.string.today_rail_photo_preview),
                    Modifier.fillMaxWidth().heightIn(max = 260.dp),
                    contentScale = ContentScale.Fit,
                )
            },
            confirmButton = {
                FlowRow(horizontalArrangement = Arrangement.End) {
                    TextButton(
                        onClick = {
                            onRailPhotoChanged(null)
                            showsPhotoPreview = false
                        },
                        colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                    ) { Text(stringResource(R.string.today_rail_remove_photo)) }
                    TextButton(
                        onClick = { showsPhotoPreview = false },
                        colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
                    ) { Text(stringResource(R.string.today_done)) }
                }
            },
            dismissButton = {
                TextButton(
                    onClick = { capturePhoto(retake = true) },
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
                ) {
                    Text(stringResource(R.string.today_rail_retake_photo))
                }
            },
        )
    }
    if (showsWeather && weather != null) {
        val uriHandler = LocalUriHandler.current
        AlertDialog(
            onDismissRequest = { showsWeather = false },
            title = { Text(weather.headline) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(weather.detail)
                    Text(
                        weather.attribution,
                        modifier = Modifier.clickable(role = Role.Button) {
                            onWeatherAttributionOpened()
                            uriHandler.openUri(weather.attributionUrl)
                        },
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.primary,
                    )
                }
            },
            confirmButton = { TextButton(onClick = { showsWeather = false }) { Text(stringResource(R.string.today_done)) } },
        )
    }
    LaunchedEffect(showsRacePlanner) { if (showsRacePlanner) onRacePlannerOpened() }
    if (showsRacePlanner) RacePlannerDialog(raceHistory, unitSystem, onDismiss = { showsRacePlanner = false }, onUse = {
        racePlan = it
        curatedWorkout = null
        goalChoice = TodayGoalChoice.RACE
        saveManualDraft()
        curatedWorkoutCatalogVersion = null
        showsRacePlanner = false
        onRacePlanApplied(it)
    })
    if (showsCatalog) CuratedWorkoutSheet(
        workouts = (state.catalog as? CachedResource.Available)?.value?.workouts.orEmpty()
            .filter { it.sport.lowercase() in activityChoice.catalogSportNames() },
        onDismiss = { showsCatalog = false },
        onChoose = {
            curatedWorkout = it
            goalChoice = TodayGoalChoice.CURATED
            saveManualDraft()
            curatedWorkoutCatalogVersion = (state.catalog as? CachedResource.Available)?.value?.version
            showsCatalog = false
            onLaunchConfigurationChanged("curated_workout", "selected")
        },
    )
    fun beginManualGoal(choice: TodayGoalChoice) {
        val wasPlanned = activityChoice == TodayActivityChoice.PLANNED
        if (wasPlanned) {
            activityChoice = selectedSport
            restoreManualDraft()
        }
        restorePlannedOnGoalCancel = wasPlanned && choice in setOf(TodayGoalChoice.DISTANCE, TodayGoalChoice.TIME, TodayGoalChoice.CALORIES)
        goalChoice = choice
        curatedWorkout = null
        curatedWorkoutCatalogVersion = null
        saveManualDraft()
        editingGoal = choice != TodayGoalChoice.FREE
    }
    if (choosingGoalMode) GoalModeSheet(selectedSport, goalChoice, { choosingGoalMode = false },
        plannedSelected = activityChoice == TodayActivityChoice.PLANNED,
        hasUsablePlannedRun = hasUsablePlannedRun,
        onSelectPlanned = {
            cancelPendingGoalRequest()
            choosingGoalMode = false
            restorePlannedOnGoalCancel = false
            saveManualDraft(markEdited = false)
            activityChoice = TodayActivityChoice.PLANNED
            onLaunchConfigurationChanged("goal_mode", "planned")
        }) { choice ->
        cancelPendingGoalRequest()
        choosingGoalMode = false
        onLaunchConfigurationChanged("goal_mode", choice.name.lowercase())
        when (choice) {
            TodayGoalChoice.RACE -> showsRacePlanner = true
            TodayGoalChoice.CURATED -> showsCatalog = true
            TodayGoalChoice.CALORIES -> if (!goalProfileBusy) {
                goalProfileBusy = true
                val initiatingSport = activityChoice
                val initiatingAccount = accountKey
                val generation = goalRequestGeneration
                val previouslySelectedCalories = goalChoice == TodayGoalChoice.CALORIES || manualModes[activityChoice] == TodayGoalChoice.CALORIES
                pendingGoalJob = goalScope.launch {
                    try {
                        val profile = readGoalProfile()
                        if (generation != goalRequestGeneration || activityChoice != initiatingSport || AccountConfigurationStore.accountId != initiatingAccount) return@launch
                        if (profile == null && previouslySelectedCalories) {
                            beginManualGoal(choice)
                        } else if (profile == null) Toast.makeText(context, context.getString(R.string.today_goal_profile_failed), Toast.LENGTH_SHORT).show()
                        else if (profile.weightKilograms?.let { it.isFinite() && it in 25.0..350.0 } == true) {
                            beginManualGoal(choice)
                        } else needsGoalWeight = true
                    } finally {
                        if (generation == goalRequestGeneration) goalProfileBusy = false
                    }
                }
            }
            else -> {
                beginManualGoal(choice)
            }
        }
    }
    if (needsGoalWeight) GoalWeightDialog(unitSystem, goalProfileBusy, { cancelPendingGoalRequest() }) { kilograms ->
        goalProfileBusy = true
        val initiatingSport = activityChoice
        val initiatingAccount = accountKey
        val generation = goalRequestGeneration
        pendingGoalJob = goalScope.launch {
            try {
                val saved = saveGoalWeight(kilograms)
                if (generation != goalRequestGeneration || activityChoice != initiatingSport || AccountConfigurationStore.accountId != initiatingAccount) return@launch
                if (saved) {
                    needsGoalWeight = false
                    beginManualGoal(TodayGoalChoice.CALORIES)
                } else Toast.makeText(context, context.getString(R.string.today_goal_profile_failed), Toast.LENGTH_SHORT).show()
            } finally {
                if (generation == goalRequestGeneration) goalProfileBusy = false
            }
        }
    }
    if (editingGoal) GoalValueDialog(goalChoice, unitSystem, distanceMeters, durationSeconds, calories, { calorieEstimate(activityChoice, it) }, raceHistory,
        onDismiss = {
            editingGoal = false
            if (restorePlannedOnGoalCancel && state.hasUsablePlannedWorkout) activityChoice = TodayActivityChoice.PLANNED
            restorePlannedOnGoalCancel = false
        },
        onApply = { value, selection ->
            when (goalChoice) {
                TodayGoalChoice.DISTANCE -> distanceMeters = value
                TodayGoalChoice.TIME -> durationSeconds = value.toLong()
                TodayGoalChoice.CALORIES -> calories = value.toInt()
                else -> Unit
            }
            saveManualDraft()
            restorePlannedOnGoalCancel = false
            editingGoal = false
            onLaunchConfigurationChanged("goal_value", selection)
        })
}

@Composable
internal fun PlanPickerDialog(
    picker: PlanPickerUiState,
    embedded: Boolean = false,
    headerActions: @Composable () -> Unit = {},
    hasActivePlan: Boolean,
    onDismiss: () -> Unit,
    onRetry: () -> Unit,
    onSelect: (com.plainstride.outbound.core.network.PlanRecommendation?) -> Unit,
    onUse: (com.plainstride.outbound.core.network.PlanRecommendation, Boolean) -> Unit,
    onBuild: () -> Unit,
) {
    var confirmingReplacement by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    LaunchedEffect(picker.error, picker.constraintError) {
        if (picker.error) Toast.makeText(context, context.getString(when (picker.constraintError) {
            TodayDataError.CatalogRefreshRequired -> R.string.plan_catalog_refresh_required
            TodayDataError.DailyAvailabilityConflict -> com.plainstride.outbound.core.designsystem.R.string.event_flex_daily_conflict
                        TodayDataError.RunningScheduleConflict -> R.string.planning_running_schedule_conflict
            TodayDataError.ProgrammeTimelineConflict -> R.string.planning_programme_timeline_conflict
            TodayDataError.ProgrammeConstraintsConflict -> R.string.planning_programme_constraints_conflict
            else -> if (picker.loadingError) R.string.plan_picker_load_error else R.string.plan_picker_activation_error
        }), Toast.LENGTH_SHORT).show()
    }
    val selected = picker.selected
    val recommendation = selected
    if (recommendation != null) {
        val template = recommendation.template
        PlanPage(
            asDialog = !embedded,
            headerActions = headerActions,
            showsDismissButton = !embedded,
            title = stringResource(R.string.plan_details_title),
            onDismiss = { if (!picker.replacing) onSelect(null) },
            onDone = onDismiss,
            dismissEnabled = !picker.replacing,
            bottomActions = {
                FlowRow(
                    Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (picker.loadingError) OutlinedButton(onClick = onRetry, enabled = !picker.replacing) { Text(stringResource(R.string.today_retry)) }
                    OutlinedButton(onClick = { onSelect(null) }, enabled = !picker.replacing) { Text(stringResource(R.string.plan_picker_more)) }
                    Button(onClick = { if (hasActivePlan) confirmingReplacement = true else onUse(recommendation, false) }, enabled = !picker.replacing) {
                        if (picker.replacing) {
                            CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                            Spacer(Modifier.width(8.dp))
                        }
                        Text(stringResource(if (picker.replacing) R.string.plan_catalog_activating else R.string.plan_picker_use_this))
                    }
                }
            },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(template["display"]?.jsonObject?.get("title")?.jsonPrimitive?.contentOrNull ?: planRecommendationTitle(template["focus"]?.jsonPrimitive?.contentOrNull), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                Text(template["subtitle"]?.jsonPrimitive?.contentOrNull.orEmpty(), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val singleColumn = maxWidth < 320.dp || LocalDensity.current.fontScale > 1.3f
                FlowRow(
                    maxItemsInEachRow = if (singleColumn) 1 else 2,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    listOf(
                        stringResource(R.string.plan_picker_length) to stringResource(R.string.plan_picker_weeks, recommendation.durationWeeks),
                        stringResource(R.string.plan_picker_rhythm) to stringResource(R.string.plan_picker_weekly_sessions, recommendation.sessionsPerWeek),
                        stringResource(R.string.plan_picker_target_time) to stringResource(R.string.plan_picker_minutes, recommendation.targetWeeklyMinutes),
                        stringResource(R.string.plan_picker_long_day) to stringResource(R.string.plan_picker_minutes, recommendation.longSessionMinutes),
                    ).forEach { (label, value) -> RecommendationStat(Modifier.weight(1f), label, value) }
                }
            }
            val isCurated = template["source"]?.jsonObject?.get("name")?.jsonPrimitive?.contentOrNull == "Plainstride plan standards"
            RecommendationDetailSection(stringResource(R.string.plan_picker_standard), stringResource(if (isCurated) R.string.plan_picker_curated_standard else R.string.plan_picker_standard_detail))
            RecommendationDetailSection(stringResource(R.string.plan_picker_why), recommendation.rationale)
            RecommendationDetailSection(stringResource(R.string.plan_picker_expect), template["summary"]?.jsonPrimitive?.contentOrNull.orEmpty())
            RecommendationDetailSection(stringResource(R.string.plan_picker_tradeoff), recommendation.tradeoff)
            (template["highlights"] as? JsonArray)?.takeIf { it.isNotEmpty() }?.let { highlights ->
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(stringResource(R.string.plan_picker_shape), style = MaterialTheme.typography.titleMedium)
                    highlights.forEach { item ->
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top) {
                            Icon(Icons.Default.CheckCircle, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(item.jsonPrimitive.contentOrNull.orEmpty(), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
            (template["weeks"] as? JsonArray)?.take(2)?.takeIf { it.isNotEmpty() }?.let { weeks ->
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(stringResource(R.string.plan_picker_preview_title), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                    weeks.forEach { week ->
                        Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLowest), shape = RoundedCornerShape(18.dp)) {
                            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(
                                    stringResource(R.string.plan_picker_week_focus, week.jsonObject["index"]?.jsonPrimitive?.contentOrNull.orEmpty(), week.jsonObject["focus"]?.jsonPrimitive?.contentOrNull.orEmpty()),
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.SemiBold,
                                )
                                Text(week.jsonObject["summary"]?.jsonPrimitive?.contentOrNull.orEmpty(), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                (week.jsonObject["workouts"] as? JsonArray)?.filter { (it.jsonObject["durationSeconds"]?.jsonPrimitive?.contentOrNull?.toIntOrNull() ?: 0) > 0 }?.take(3)?.forEach { workout ->
                                    RecommendationWorkoutPreview(workout.jsonObject)
                                }
                            }
                        }
                    }
                }
            }
        }
    } else {
        PlanPage(
            asDialog = !embedded,
            headerActions = headerActions,
            showsDismissButton = !embedded,
            title = stringResource(R.string.plan_picker_title),
            onDismiss = onDismiss,
            dismissEnabled = !picker.replacing,
            contentSpacing = 16.dp,
            refreshingLabel = if (picker.loading && picker.refreshRequestedByUser &&
                picker.catalogAvailability == PlanCatalogAvailability.Available
            ) {
                stringResource(R.string.plan_picker_refreshing)
            } else null,
        ) {
            Card(
                onClick = onBuild,
                enabled = !picker.replacing,
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLowest),
            ) {
                Row(Modifier.fillMaxWidth().padding(18.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.AutoAwesome, null, tint = MaterialTheme.colorScheme.onSurface)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(stringResource(R.string.plan_picker_build), style = MaterialTheme.typography.titleMedium)
                        Text(stringResource(R.string.plan_picker_build_detail), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Icon(Icons.Default.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            if (picker.loading && picker.catalogAvailability == PlanCatalogAvailability.Unavailable) Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(20.dp)); Text(stringResource(R.string.plan_picker_loading), color = MaterialTheme.colorScheme.onSurfaceVariant) }
            if (picker.replacing) Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(Modifier.size(20.dp))
                Text(stringResource(R.string.plan_catalog_activating), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (picker.loadingError) Text(stringResource(if (picker.constraintError == TodayDataError.CatalogRefreshRequired) R.string.plan_catalog_refresh_required else R.string.plan_catalog_load_failed), color = MaterialTheme.colorScheme.error)
            if (picker.loadingError) TextButton(onClick = onRetry) { Text(stringResource(R.string.today_retry)) }
            picker.recommendations.forEach { item ->
                Card(Modifier.fillMaxWidth().clickable(enabled = !picker.replacing) { onSelect(item) }, shape = RoundedCornerShape(20.dp), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLowest)) {
                    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(item.template["display"]?.jsonObject?.get("title")?.jsonPrimitive?.contentOrNull ?: planRecommendationTitle(item.template["focus"]?.jsonPrimitive?.contentOrNull), style = MaterialTheme.typography.titleMedium)
                        Text(item.template["subtitle"]?.jsonPrimitive?.contentOrNull.orEmpty(), style = MaterialTheme.typography.bodyLarge)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            listOf(stringResource(R.string.plan_picker_weeks, item.durationWeeks), stringResource(R.string.plan_picker_sessions, item.sessionsPerWeek), stringResource(R.string.plan_picker_minutes, item.targetWeeklyMinutes)).forEach { stat ->
                                Surface(shape = CircleShape, color = MaterialTheme.colorScheme.surface) { Text(stat, Modifier.padding(horizontal = 12.dp, vertical = 8.dp), style = MaterialTheme.typography.bodySmall) }
                            }
                        }
                        val isCurated = item.template["source"]?.jsonObject?.get("name")?.jsonPrimitive?.contentOrNull == "Plainstride plan standards"
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.Verified, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurface)
                            Text(stringResource(if (isCurated) R.string.plan_picker_curated else R.string.plan_picker_reviewed), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurface)
                        }
                        (item.template["weeks"] as? JsonArray)?.firstOrNull()?.jsonObject?.get("summary")?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }?.let { Text(it, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        Text(item.rationale, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            OutlinedButton(onClick = { onSelect(item) }, enabled = !picker.replacing) { Text(stringResource(R.string.plan_picker_details)) }
                            Button(onClick = { if (hasActivePlan) { onSelect(item); confirmingReplacement = true } else onUse(item, false) }, enabled = !picker.replacing) { Text(stringResource(R.string.plan_picker_use)) }
                        }
                    }
                }
            }
            if (picker.catalogAvailability == PlanCatalogAvailability.Available && picker.recommendations.isEmpty() && !picker.error) {
                Text(stringResource(R.string.plan_picker_empty), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
    if (confirmingReplacement && recommendation != null) AlertDialog(
        onDismissRequest = { confirmingReplacement = false },
        title = { Text(stringResource(R.string.plan_picker_replace_title)) },
        text = { Text(stringResource(R.string.plan_picker_replace_body)) },
        confirmButton = {
            TextButton(onClick = { confirmingReplacement = false; onUse(recommendation, true) }, enabled = !picker.replacing) {
                Text(stringResource(R.string.plan_picker_replace))
            }
        },
        dismissButton = { TextButton(onClick = { confirmingReplacement = false }) { Text(stringResource(R.string.today_cancel)) } },
    )
}

@Composable
private fun planRecommendationTitle(focus: String?): String = stringResource(when (focus) {
    "comeback" -> R.string.plan_picker_focus_comeback
    "fiveK" -> R.string.plan_picker_focus_5k
    "tenK" -> R.string.plan_picker_focus_10k
    "tenMile" -> R.string.plan_picker_focus_10mile
    "halfMarathon" -> R.string.plan_picker_focus_half
    "marathon" -> R.string.plan_picker_focus_marathon
    else -> R.string.plan_picker_focus_base
})

@Composable
private fun RecommendationDetailSection(title: String, detail: String) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        Text(detail, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun RecommendationWorkoutPreview(workout: JsonObject) {
    val day = workout["dayLabel"]?.jsonPrimitive?.contentOrNull.orEmpty()
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        if (maxWidth < 320.dp || LocalDensity.current.fontScale > 1.3f) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(day, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
                RecommendationWorkoutSummary(workout)
            }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Text(day, Modifier.width(36.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
                Column(Modifier.weight(1f)) { RecommendationWorkoutSummary(workout) }
            }
        }
    }
}

@Composable
private fun RecommendationWorkoutSummary(workout: JsonObject) {
    Text(workout["title"]?.jsonPrimitive?.contentOrNull.orEmpty(), style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.SemiBold)
    val minutes = ((workout["durationSeconds"]?.jsonPrimitive?.contentOrNull?.toIntOrNull() ?: 0) + 59) / 60
    val display = workout["display"]?.jsonObject
    val effort = display?.get("intervalEffortLabel")?.jsonPrimitive?.contentOrNull ?: workout["effortLabel"]?.jsonPrimitive?.contentOrNull.orEmpty()
    Text(
        if (display?.get("durationLabel") != null) listOfNotNull(display["durationLabel"]?.jsonPrimitive?.contentOrNull, effort.takeIf { it.isNotBlank() }).joinToString(" • ")
        else if (effort.isBlank()) stringResource(R.string.plan_picker_preview_duration, minutes)
        else stringResource(R.string.plan_picker_preview_duration_effort, minutes, effort),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
private fun RecommendationStat(modifier: Modifier, label: String, value: String) {
    Card(modifier, shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLowest)) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(value, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
@OptIn(ExperimentalMaterial3Api::class)
private fun CuratedWorkoutSheet(workouts: List<StandaloneWorkout>, onDismiss: () -> Unit, onChoose: (StandaloneWorkout) -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().padding(24.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(stringResource(R.string.today_choose_curated), style = MaterialTheme.typography.headlineSmall)
            if (workouts.isEmpty()) Text(stringResource(R.string.today_no_curated), color = MaterialTheme.colorScheme.onSurfaceVariant)
            workouts.forEach { workout -> OutlinedButton(onClick = { onChoose(workout) }, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Text("${workout.title} · ${workout.durationLabel}") } }
            Spacer(Modifier.height(16.dp))
        }
    }
}

private fun Context.openAppLocationSettings() {
    startActivity(
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
    )
}

@Composable
private fun WorkoutRecommendationCard(
    suggestion: ActivitySuggestion?,
    stale: Boolean,
    updatedAtEpochMs: Long?,
    completedToday: Boolean,
    recoveryChangeRecommended: Boolean,
    onRecoveryAdviceShown: () -> Unit,
    onRecoveryAdviceOpened: () -> Unit = {},
    weather: WeatherGuidance?,
    minimized: Boolean,
    onToggleMinimized: () -> Unit,
    onOpen: () -> Unit,
    onChange: () -> Unit,
    plannedWorkout: com.plainstride.outbound.core.model.PlannedWorkout? = null,
    plannedCalorieEstimate: PlannedCalorieEstimate? = null,
    allowsChange: Boolean = true,
    warmupDuration: String? = null,
    onOpenWarmup: () -> Unit = {},
    scheduledRest: Boolean = false,
    completedWorkout: com.plainstride.outbound.core.model.PlannedWorkout? = null,
    completedUnits: com.plainstride.outbound.core.model.activity.MeasurementUnitSystem = com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric,
    completedAction: (@Composable () -> Unit)? = null,
) {
    var showsRecoveryAdvice by rememberSaveable(suggestion?.id, recoveryChangeRecommended) { mutableStateOf(false) }
    val presentation = todayWorkoutPresentation(suggestion, completedWorkout ?: plannedWorkout, completedWorkout != null, completedUnits, plannedCalorieEstimate)
    val toggleDescription = stringResource(if (minimized) R.string.today_expand_card else R.string.today_collapse_card)
    val colors = MaterialTheme.colorScheme
    val theme = LocalPlainstrideThemeColors.current
    val usesActionColors = minimized && !scheduledRest
    val titleColor = if (usesActionColors) theme.actionForeground else colors.onSurface
    val overlineColor = if (usesActionColors) theme.actionForeground else colors.primary
    val detailColor = if (usesActionColors) theme.actionForeground else colors.onSurfaceVariant
    val cardColors = if (usesActionColors) {
        CardDefaults.cardColors(containerColor = theme.action, contentColor = theme.actionForeground)
    } else {
        CardDefaults.cardColors(containerColor = colors.surface.copy(alpha = .96f))
    }
    Card(colors = cardColors) {
        Column(Modifier.then(if (scheduledRest) Modifier else Modifier.clickable(role = Role.Button, onClick = onOpen)).padding(top = 16.dp, start = 16.dp, end = 16.dp, bottom = if (scheduledRest || minimized) 16.dp else 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (completedWorkout != null) {
                        Icon(Icons.Default.CheckCircle, contentDescription = null, tint = overlineColor, modifier = Modifier.size(14.dp))
                        Spacer(Modifier.width(4.dp))
                    }
                    Text(
                        stringResource(if (completedWorkout != null) R.string.today_complete else if (completedToday) R.string.today_up_next else R.string.today_workout).uppercase(java.util.Locale.getDefault()),
                        modifier = Modifier.weight(1f),
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = overlineColor,
                    )
                    if (recoveryChangeRecommended && !scheduledRest) {
                        IconButton(
                            onClick = {
                                showsRecoveryAdvice = true
                                onRecoveryAdviceOpened()
                            },
                            modifier = Modifier.size(48.dp),
                        ) {
                            Icon(
                                Icons.Default.Warning,
                                contentDescription = stringResource(R.string.today_recovery_advice_label),
                                modifier = if (usesActionColors) {
                                    Modifier.background(colors.surface, CircleShape).padding(4.dp)
                                } else Modifier,
                                tint = plainstrideWarningColor(),
                            )
                        }
                        LaunchedEffect(Unit) { onRecoveryAdviceShown() }
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        val titleStyle = if (minimized) MaterialTheme.typography.titleMedium else MaterialTheme.typography.titleLarge
                        BasicText(
                            if (scheduledRest) stringResource(R.string.today_scheduled_rest_body) else presentation.title,
                            style = titleStyle.copy(fontWeight = FontWeight.Bold, color = titleColor),
                            maxLines = if (scheduledRest) Int.MAX_VALUE else 1,
                            overflow = TextOverflow.Ellipsis,
                            autoSize = if (scheduledRest) null else TextAutoSize.StepBased(
                                minFontSize = titleStyle.fontSize * .85f,
                                maxFontSize = titleStyle.fontSize,
                            ),
                        )
                    }
                    if (!scheduledRest) {
                        Spacer(Modifier.width(8.dp))
                        Text(presentation.target, maxLines = 1, style = MaterialTheme.typography.bodyMedium.copy(fontFeatureSettings = "tnum"), fontWeight = FontWeight.SemiBold, color = detailColor)
                    }
                    if (!scheduledRest) {
                        IconButton(
                            onClick = onToggleMinimized,
                            modifier = Modifier.size(48.dp).semantics {
                                contentDescription = toggleDescription
                            },
                        ) {
                            Icon(if (minimized) Icons.Default.ExpandMore else Icons.Default.ExpandLess, contentDescription = null, modifier = Modifier.size(32.dp).background(titleColor.copy(alpha = .06f), CircleShape).padding(7.dp), tint = detailColor)
                        }
                    }
                }
            }
            if (!minimized) {
                if (!scheduledRest) {
                    weather?.let {
                        Text("${it.headline} · ${it.detail}", style = MaterialTheme.typography.bodySmall, color = if (it.unsafe) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    TodayPhasePreview(presentation.phases, bottomPadding = if (warmupDuration != null && suggestion != null) 4.dp else 0.dp)
                    if (stale) Text(
                        stringResource(R.string.today_cached_at, updatedAtEpochMs?.let { DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(it)) }.orEmpty()),
                        style = MaterialTheme.typography.labelMedium,
                        color = MaterialTheme.colorScheme.tertiary,
                    )
                    warmupDuration?.takeIf { suggestion != null }?.let { duration ->
                        val hint = stringResource(R.string.today_planned_warmup_hint)
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = 48.dp)
                                .clickable(role = Role.Button, onClickLabel = hint, onClick = onOpenWarmup),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.Bottom,
                        ) {
                            Text(
                                stringResource(R.string.today_planned_warmup_title),
                                modifier = Modifier.weight(1f),
                                style = MaterialTheme.typography.bodyMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = MaterialTheme.colorScheme.primary,
                            )
                            Text(duration, style = MaterialTheme.typography.labelMedium.copy(fontFeatureSettings = "tnum"))
                            Icon(Icons.Default.ChevronRight, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp))
                        }
                    }
                }
                if (!scheduledRest) {
                    // Match the iOS single scrolling footer; independent actions never stack.
                    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
                        if (completedWorkout == null && allowsChange) {
                            TextButton(onClick = onChange, modifier = Modifier.heightIn(min = 48.dp), colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface)) {
                                Text(stringResource(R.string.today_change), fontWeight = FontWeight.SemiBold)
                            }
                        }
                        completedAction?.invoke()
                    }
                }
            }
        }
    }
    if (showsRecoveryAdvice && recoveryChangeRecommended && !scheduledRest) {
        AlertDialog(
            onDismissRequest = { showsRecoveryAdvice = false },
            title = { Text(stringResource(R.string.today_recovery_advice_title)) },
            text = { Text(stringResource(R.string.today_recovery_caution)) },
            confirmButton = {
                TextButton(onClick = { showsRecoveryAdvice = false }) {
                    Text(stringResource(R.string.today_done))
                }
            },
        )
    }
}

@Composable
private fun ActivityLaunchDock(
    settingsExpanded: Boolean,
    onSettingsExpandedChanged: (Boolean) -> Unit,
    suggestion: ActivitySuggestion?,
    activeSession: Boolean,
    completedToday: Boolean,
    activityChoice: TodayActivityChoice,
    goalChoice: TodayGoalChoice,
    indoor: Boolean,
    voiceGuideEnabled: Boolean,
    aiCoachEnabled: Boolean,
    companionType: com.plainstride.outbound.core.model.activity.ActivityCompanionType?,
    companionEligible: Boolean,
    onActivityChoice: (TodayActivityChoice) -> Unit,
    autoStopAtGoal: Boolean,
    onAutoStopAtGoalChanged: (Boolean) -> Unit,
    onIndoorChanged: (Boolean) -> Unit,
    onVoiceGuideChanged: (Boolean) -> Unit,
    onAICoachChanged: (Boolean) -> Unit,
    onCompanionChanged: (Boolean) -> Unit,
    onReturnToSession: () -> Unit,
    onOpenDetails: () -> Unit,
    shoes: List<TodayShoeOption>,
    selectedShoeId: String?,
    onSelectShoe: (TodayShoeOption) -> Unit,
    onAddShoe: () -> Unit,
    onFindRoute: () -> Unit,
    routeSelected: Boolean,
    groupRouteOption: TodayGroupRouteOption?,
    onFeatureExposed: (String) -> Unit,
    onOpenLiveTrack: () -> Unit,
    onOpenRunTogether: (() -> Unit)?,
    cheerRecipientsSelected: Boolean = false,
    sportTip: TodaySportTipState,
    modifier: Modifier = Modifier,
) {
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(0.dp)) {
        // Match the shell navigation backplate without a tonal-elevation seam.
        Surface(color = MaterialTheme.colorScheme.background) {
        Column(Modifier.fillMaxWidth().padding(top = 12.dp)) {
            var activityExpanded by remember { mutableStateOf(false) }
            BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 6.dp)) {
                val availableWidth = maxWidth
                val sideDiameter = (34f + (availableWidth.value - 308f) * 6f / 110f).coerceIn(34f, 40f).dp
                val supportsCoach = activityChoice == TodayActivityChoice.RUN ||
                    (activityChoice == TodayActivityChoice.PLANNED && (suggestion == null || suggestion.modality == Modality.run))
                val moreControl: @Composable () -> Unit = {
                    IconButton(onClick = { onSettingsExpandedChanged(true); onFeatureExposed("launch_settings") }, modifier = Modifier.size(48.dp)) {
                        Icon(Icons.Default.MoreVert, stringResource(R.string.today_more), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurface)
                    }
                }
                if (settingsExpanded) TodayActivityOptionsSheet(
                    indoor = indoor, onIndoorChanged = onIndoorChanged,
                    autoStopAtGoal = autoStopAtGoal,
                    onAutoStopAtGoalChanged = onAutoStopAtGoalChanged,
                    supportsCoach = supportsCoach, aiCoachEnabled = aiCoachEnabled, onAICoachChanged = onAICoachChanged,
                    companionEligible = companionEligible, withDog = companionType != null, onCompanionChanged = onCompanionChanged,
                    shoes = shoes, selectedShoeId = selectedShoeId, onSelectShoe = onSelectShoe, onAddShoe = onAddShoe,
                    onOpenRunTogether = onOpenRunTogether, onDismiss = { onSettingsExpandedChanged(false) },
                )
                val mainControls: @Composable (androidx.compose.ui.unit.Dp) -> Unit = { width ->
                    Row(Modifier.width(width), verticalAlignment = Alignment.CenterVertically) {
                        if (supportsCoach) CompactDockIcon(stringResource(R.string.today_ai_coach), Icons.Default.AutoAwesome,
                            aiCoachEnabled, { onAICoachChanged(!aiCoachEnabled) }, toggle = true, iconDiameter = sideDiameter)
                        else Spacer(Modifier.size(48.dp))
                        Spacer(Modifier.weight(1f))
                        CompactDockIcon(stringResource(R.string.today_voice), if (voiceGuideEnabled) Icons.Default.VolumeUp else Icons.Default.VolumeOff,
                            voiceGuideEnabled, { onVoiceGuideChanged(!voiceGuideEnabled) }, toggle = true, iconDiameter = sideDiameter)
                        Spacer(Modifier.weight(1f))
                        Box(Modifier.size(48.dp).testTag("today.sport.selector")) {
                            val sport = activityChoice.resolvedSport(suggestion?.modality)
                            ChoiceButton(stringResource(sport.labelResource()), sport.icon(), true) {
                                sportTip.openSelector()
                                activityExpanded = true
                                onFeatureExposed("activity_picker")
                            }
                            TodaySportSelectorTip(sportTip)
                            DropdownMenu(activityExpanded, { activityExpanded = false }) {
                                todaySports.forEach { choice ->
                                    DropdownMenuItem(text = { Text(stringResource(choice.labelResource())) },
                                        leadingIcon = { Icon(choice.icon(), null) },
                                        modifier = Modifier.heightIn(min = 48.dp).semantics { selected = choice == sport },
                                        trailingIcon = if (choice == sport) ({ Icon(Icons.Default.Check, null) }) else null,
                                        onClick = { activityExpanded = false; onActivityChoice(choice) })
                                }
                            }
                        }
                        Spacer(Modifier.weight(1f))
                        var routeMenu by remember { mutableStateOf(false) }
                        val groupLinked = groupRouteOption?.groupLinked == true
                        val routeStatus = when {
                            groupRouteOption?.loading == true -> stringResource(
                                if (groupLinked) R.string.today_group_route_loading else R.string.today_activity_route_loading,
                            )
                            groupRouteOption?.failed == true -> stringResource(
                                if (groupLinked) R.string.today_group_route_failed else R.string.today_activity_route_failed,
                            )
                            else -> ""
                        }
                        Box(Modifier.semantics { stateDescription=routeStatus }) {
                            CompactDockIcon(stringResource(R.string.today_dock_route), PlainstrideIcons.Routes, routeSelected, { if(groupRouteOption!=null)routeMenu=true else onFindRoute() }, iconDiameter=sideDiameter, enabled = activityChoice.resolvedSport(suggestion?.modality) != TodayActivityChoice.BIKE)
                            if(groupRouteOption?.loading==true) CircularProgressIndicator(Modifier.size(12.dp).align(Alignment.TopEnd),strokeWidth=2.dp)
                            DropdownMenu(expanded=routeMenu,onDismissRequest={routeMenu=false}) {
                                if(groupRouteOption?.canUse==true) DropdownMenuItem(text={ Column { Text(stringResource(if (groupLinked) R.string.today_use_group_route else R.string.today_use_activity_route));groupRouteOption.name?.let { Text(it,style=MaterialTheme.typography.bodySmall) } } },onClick={routeMenu=false;groupRouteOption.onUse()})
                                if(groupRouteOption?.failed==true) DropdownMenuItem(text={Text(stringResource(if (groupLinked) R.string.today_group_route_retry else R.string.today_activity_route_retry))},onClick={routeMenu=false;groupRouteOption.onRetry()})
                                DropdownMenuItem(text={Text(stringResource(R.string.today_choose_route))},onClick={routeMenu=false;onFindRoute()})
                            }
                        }
                        Spacer(Modifier.weight(1f))
                        CompactDockIcon(stringResource(R.string.today_cheer), PlainstrideIcons.Cheer, cheerRecipientsSelected, onOpenLiveTrack, iconDiameter = sideDiameter)
                    }
                }
                // Five 48dp targets remain centered. More reflows below on narrow
                // screens instead of shrinking a reservation and shifting the sport.
                if (availableWidth >= 336.dp) Row(verticalAlignment = Alignment.CenterVertically) {
                    Spacer(Modifier.size(48.dp))
                    mainControls(availableWidth - 96.dp)
                    moreControl()
                } else Column {
                    mainControls(availableWidth)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { moreControl() }
                }
            }
            when {
                activeSession -> Unit
                completedToday -> {
                    Text(stringResource(R.string.today_completed_reflection), Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.titleMedium)
                    OutlinedButton(onClick = onOpenDetails, enabled = suggestion != null, modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).heightIn(min = 52.dp)) {
                        Icon(Icons.Default.CalendarMonth, null)
                        Spacer(Modifier.width(8.dp))
                        Text(stringResource(R.string.today_view_next))
                    }
                }
                else -> Unit
            }
        }
    }
    }
}

@Composable
private fun ChoiceButton(label: String, icon: ImageVector, selected: Boolean, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        modifier = Modifier.size(48.dp).semantics {
            contentDescription = label
            role = Role.RadioButton
            this.selected = selected
        },
        shape = CircleShape,
        color = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceVariant,
    ) {
        Box(contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = if (selected) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun CompactDockIcon(label: String, icon: ImageVector, selected: Boolean, onClick: () -> Unit, toggle: Boolean = false, iconDiameter: androidx.compose.ui.unit.Dp = 34.dp, enabled: Boolean = true) {
    val toggleStateLabel = stringResource(if (selected) R.string.today_control_on else R.string.today_control_off)
    Surface(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.size(48.dp).alpha(if (enabled) 1f else .38f).semantics {
            contentDescription = label
            if (toggle) {
                role = Role.Switch
                stateDescription = toggleStateLabel
                toggleableState = androidx.compose.ui.state.ToggleableState(selected)
            } else { this.selected = selected }
        },
        shape = CircleShape,
        color = androidx.compose.ui.graphics.Color.Transparent,
    ) {
        Box(contentAlignment = Alignment.Center) {
            Box(Modifier.size(iconDiameter).background(
                if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHighest,
                CircleShape,
            ), contentAlignment = Alignment.Center) {
                Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp + (iconDiameter - 34.dp) / 3),
                    tint = if (selected) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface)
            }
        }
    }
}

private fun TodayActivityChoice.icon(): ImageVector = when (this) {
    TodayActivityChoice.PLANNED -> PlainstrideIcons.Plan
    TodayActivityChoice.RUN -> Icons.Default.DirectionsRun
    TodayActivityChoice.WALK -> Icons.Default.DirectionsWalk
    TodayActivityChoice.HIKE -> Icons.Default.Hiking
    TodayActivityChoice.BIKE -> Icons.Default.DirectionsBike
}

private fun TodayActivityChoice.catalogSportNames(): Set<String> = when (this) {
    TodayActivityChoice.PLANNED -> emptySet()
    TodayActivityChoice.RUN -> setOf("run", "running")
    TodayActivityChoice.WALK -> setOf("walk", "walking")
    TodayActivityChoice.HIKE -> setOf("hike", "hiking")
    TodayActivityChoice.BIKE -> setOf("bike", "biking", "cycle", "cycling")
}

internal fun TodayActivityChoice.toActivityType(): com.plainstride.outbound.core.model.activity.ActivityType = when (this) {
    // PLANNED resolves its actual sport through the plan before launch.
    TodayActivityChoice.PLANNED, TodayActivityChoice.RUN -> com.plainstride.outbound.core.model.activity.ActivityType.running
    TodayActivityChoice.WALK -> com.plainstride.outbound.core.model.activity.ActivityType.walking
    TodayActivityChoice.HIKE -> com.plainstride.outbound.core.model.activity.ActivityType.hiking
    TodayActivityChoice.BIKE -> com.plainstride.outbound.core.model.activity.ActivityType.cycling
}

private fun TodayActivityChoice.labelResource() = when (this) {
    TodayActivityChoice.PLANNED -> R.string.today_planned
    TodayActivityChoice.RUN -> R.string.today_run
    TodayActivityChoice.WALK -> R.string.today_walk
    TodayActivityChoice.HIKE -> R.string.today_hike
    TodayActivityChoice.BIKE -> R.string.today_bike
}

private fun TodayGoalChoice.labelResource() = when (this) {
    TodayGoalChoice.RACE -> R.string.race_planner_mode
    TodayGoalChoice.CURATED -> R.string.today_curated
    TodayGoalChoice.FREE -> R.string.today_free
    TodayGoalChoice.DISTANCE -> R.string.today_distance
    TodayGoalChoice.TIME -> R.string.today_time
    TodayGoalChoice.CALORIES -> R.string.today_calories
}

private fun TodayGoalChoice.valueResource() = when (this) {
    TodayGoalChoice.RACE -> R.string.race_planner_mode
    TodayGoalChoice.CURATED -> R.string.today_curated_value
    TodayGoalChoice.FREE -> R.string.today_free
    TodayGoalChoice.DISTANCE -> R.string.today_distance_value
    TodayGoalChoice.TIME -> R.string.today_time_value
    TodayGoalChoice.CALORIES -> R.string.today_calories_value
}

@Composable
private fun NoPlanCard(onStartFreestyle: () -> Unit, onSetUpPlan: () -> Unit) {
    OutlinedCard {
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(stringResource(R.string.today_no_plan), style = MaterialTheme.typography.titleLarge)
            Text(stringResource(R.string.today_no_plan_body), color = MaterialTheme.colorScheme.onSurfaceVariant)
            Button(onClick = onStartFreestyle, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text(stringResource(R.string.today_freestyle)) }
            TextButton(onClick = onSetUpPlan) { Text(stringResource(R.string.today_set_up_plan)) }
        }
    }
}

@Composable
private fun TodaySkeleton() {
    Card {
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            repeat(3) { index -> Spacer(Modifier.fillMaxWidth(if (index == 1) .72f else 1f).height(if (index == 0) 24.dp else 18.dp).clip(RoundedCornerShape(8.dp)).background(MaterialTheme.colorScheme.surfaceVariant)) }
        }
    }
}

@Composable
@OptIn(ExperimentalMaterial3Api::class)
private fun ChangeWorkoutSheet(
    original: ActivitySuggestion,
    pending: AdjustmentProposal?,
    busy: Boolean,
    onDismiss: () -> Unit,
    onApply: (TodayConstraint, String?, Int) -> Unit,
    onDecision: (String, Boolean) -> Unit,
) {
    var selectedConstraint by rememberSaveable { mutableStateOf<TodayConstraint?>(null) }
    var note by rememberSaveable { mutableStateOf("") }
    var availableMinutes by rememberSaveable { mutableStateOf(15) }
    val focusManager = LocalFocusManager.current
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        BoxWithConstraints(Modifier.fillMaxWidth().fillMaxHeight(.85f)) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.today_change_title), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                    TextButton(onClick = onDismiss) { Text(stringResource(R.string.today_change_close)) }
                }
                val reason = selectedConstraint
                when {
                    pending != null -> {
                        Text(stringResource(R.string.today_recommendation), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
                        Text(pending.explanation, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                        pending.changes.forEach { change ->
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(change.beforeTitle, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textDecoration = TextDecoration.LineThrough)
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Icon(Icons.Default.Sync, contentDescription = null)
                                    Text(change.afterTitle, style = MaterialTheme.typography.titleSmall)
                                }
                            }
                        }
                        Spacer(Modifier.weight(1f).heightIn(min = 24.dp))
                        Button(onClick = { onDecision(pending.id, true) }, enabled = !busy, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                            Icon(Icons.Default.Check, contentDescription = null)
                            Spacer(Modifier.width(8.dp))
                            Text(stringResource(R.string.today_apply_change))
                        }
                        TextButton(onClick = { onDecision(pending.id, false) }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text(stringResource(R.string.today_change_keep_plan)) }
                    }
                    reason != null -> {
                        Text(stringResource(reason.headingResource()), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
                        Text(stringResource(reason.recommendationResource()), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                        if (reason == TodayConstraint.LimitedTime) {
                            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                                listOf(10, 15, 20).forEachIndexed { index, minutes ->
                                    SegmentedButton(
                                        selected = availableMinutes == minutes,
                                        onClick = { availableMinutes = minutes },
                                        shape = SegmentedButtonDefaults.itemShape(index, 3),
                                        modifier = Modifier.heightIn(min = 48.dp),
                                    ) { Text(stringResource(R.string.today_minutes, minutes)) }
                                }
                            }
                        }
                        OutlinedTextField(note, { note = it }, Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.today_optional_note)) }, minLines = 2, maxLines = 3)
                        Spacer(Modifier.weight(1f).heightIn(min = 24.dp))
                        Button(onClick = {
                            focusManager.clearFocus()
                            onApply(reason, note.trim().takeIf(String::isNotEmpty), if (reason == TodayConstraint.LimitedTime) availableMinutes else 15)
                        }, enabled = !busy, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                            Icon(Icons.Default.Check, contentDescription = null)
                            Spacer(Modifier.width(8.dp))
                            Text(stringResource(R.string.today_change_start_action))
                        }
                        TextButton(onClick = onDismiss, Modifier.fillMaxWidth()) { Text(stringResource(R.string.today_keep_original)) }
                    }
                    else -> {
                        Text(stringResource(R.string.today_change_body), Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
                        Text(stringResource(R.string.today_change_original, original.title, original.durationMinutes), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                        listOf(TodayConstraint.LimitedTime, TodayConstraint.LowEnergy, TodayConstraint.Soreness).forEach { choice ->
                            OutlinedButton(onClick = { selectedConstraint = choice }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                                Icon(when (choice) {
                                    TodayConstraint.LimitedTime -> Icons.Default.AccessTime
                                    TodayConstraint.LowEnergy -> Icons.Default.Battery2Bar
                                    TodayConstraint.Soreness -> Icons.Default.Healing
                                }, contentDescription = null)
                                Spacer(Modifier.width(8.dp))
                                Text(stringResource(choice.labelResource()), Modifier.weight(1f))
                                Icon(Icons.Default.ChevronRight, contentDescription = null)
                            }
                        }
                    }
                }
                Spacer(Modifier.height(20.dp))
            }
        }
    }
}

private fun TodayConstraint.labelResource() = when (this) {
    TodayConstraint.LowEnergy -> R.string.today_low_energy
    TodayConstraint.Soreness -> R.string.today_soreness
    TodayConstraint.LimitedTime -> R.string.today_limited_time
}

private fun TodayConstraint.headingResource() = when (this) {
    TodayConstraint.LowEnergy -> R.string.today_change_energy_heading
    TodayConstraint.Soreness -> R.string.today_change_rest_heading
    TodayConstraint.LimitedTime -> R.string.today_change_time_heading
}

private fun TodayConstraint.recommendationResource() = when (this) {
    TodayConstraint.LowEnergy -> R.string.today_change_energy_body
    TodayConstraint.Soreness -> R.string.today_change_rest_body
    TodayConstraint.LimitedTime -> R.string.today_change_time_body
}
