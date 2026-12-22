package com.plainstride.outbound

import com.plainstride.outbound.core.designsystem.PlainstrideIcons
import androidx.compose.material.icons.outlined.AccountCircle
import com.plainstride.outbound.feature.social.isRoomOpen

import androidx.compose.foundation.selection.selectable
import com.plainstride.outbound.feature.community.planning.*
import com.plainstride.outbound.core.model.activity.resolveTarget

import com.plainstride.outbound.feature.recording.recordingLaunch

import androidx.navigation.navArgument
import androidx.navigation.NavType
import androidx.annotation.StringRes
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.clip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import androidx.compose.material3.Switch
import androidx.compose.material3.ListItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Surface
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material.icons.filled.Groups
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Today
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Group
import androidx.compose.material.icons.filled.Groups2
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.outlined.PeopleAlt
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.LifecycleEventObserver
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.auth.AuthMessage
import com.plainstride.outbound.auth.AuthOperation
import com.plainstride.outbound.auth.AuthUiState
import com.plainstride.outbound.auth.AuthViewModel
import com.plainstride.outbound.connectivity.ConnectivityViewModel
import com.plainstride.outbound.connectivity.ConnectivityUiState
import com.plainstride.outbound.core.auth.SessionState
import com.plainstride.outbound.core.designsystem.MapCameraSnapshot
import com.plainstride.outbound.core.designsystem.MapCameraSnapshotReader
import com.plainstride.outbound.core.designsystem.LocalPlainstrideThemeColors
import com.plainstride.outbound.core.designsystem.PrimaryBottomToolbarClearance
import com.plainstride.outbound.feature.activity.ActivityDetailDestination
import com.plainstride.outbound.feature.activity.ActivityHistoryRoute
import com.plainstride.outbound.feature.activity.ActivityMessage
import com.plainstride.outbound.feature.activity.ActivityViewModel
import com.plainstride.outbound.feature.activity.RecentActivitiesRoute
import com.plainstride.outbound.reminders.ReminderSettingsRow
import com.plainstride.outbound.feature.onboarding.OnboardingEffect
import com.plainstride.outbound.feature.onboarding.OnboardingRoute
import com.plainstride.outbound.feature.onboarding.PlanBuilderSource
import com.plainstride.outbound.feature.onboarding.R as OnboardingR
import com.plainstride.outbound.feature.today.TodayMessage
import com.plainstride.outbound.feature.today.TodayRoute
import com.plainstride.outbound.feature.today.TodayViewModel
import com.plainstride.outbound.feature.today.R as TodayR
import com.plainstride.outbound.feature.settings.MeRoute
import com.plainstride.outbound.feature.settings.SettingsMessage
import com.plainstride.outbound.feature.settings.SettingsViewModel
import com.plainstride.outbound.feature.settings.MeInsight
import com.plainstride.outbound.feature.settings.MeMilestone
import com.plainstride.outbound.feature.settings.SettingsGroupTitle
import com.plainstride.outbound.feature.settings.R as SettingsR
import com.plainstride.outbound.feature.recording.ActivityPhotoAlbumExportResult
import com.plainstride.outbound.feature.recording.RecordedActivityReview
import com.plainstride.outbound.feature.recording.RecordingGoal
import com.plainstride.outbound.feature.recording.RecordingGoalType
import com.plainstride.outbound.feature.recording.RecordingLaunchConfiguration
import com.plainstride.outbound.feature.recording.StretchSessionRoute
import com.plainstride.outbound.feature.recording.StretchLaunchContext
import com.plainstride.outbound.feature.recording.StretchEntryPoint
import com.plainstride.outbound.feature.recording.rememberTodayWarmupDuration
import com.plainstride.outbound.feature.recording.RecordingRoute
import com.plainstride.outbound.feature.recording.ActivityStartWarmup
import com.plainstride.outbound.feature.recording.RecordingViewModel
import com.plainstride.outbound.feature.recording.ActivityKind
import com.plainstride.outbound.feature.recording.ActiveRecordingViewModel
import com.plainstride.outbound.feature.recording.FollowedRouteConfiguration
import com.plainstride.outbound.feature.recording.RecordingRoutePoint
import com.plainstride.outbound.feature.recording.LocationPermissionState
import com.plainstride.outbound.feature.recording.StructuredWorkoutStep
import com.plainstride.outbound.feature.livecoach.LiveCoachRecordingEffect
import com.plainstride.outbound.feature.livecoach.LiveCoachSettingsSection
import com.plainstride.outbound.feature.assistant.AssistantRoute
import com.plainstride.outbound.feature.assistant.MusicRoute
import com.plainstride.outbound.core.assistant.VoiceSport
import com.plainstride.outbound.feature.social.SocialRoute
import com.plainstride.outbound.feature.social.SocialViewModel
import com.plainstride.outbound.feature.social.SocialActivityDetailDestination
import com.plainstride.outbound.feature.social.SocialActivityEventDestination
import com.plainstride.outbound.feature.social.SocialProfileDestination
import com.plainstride.outbound.feature.social.ConnectionsDestination
import com.plainstride.outbound.feature.social.ConnectionScannerDestination
import com.plainstride.outbound.feature.social.SocialGroupDestination
import com.plainstride.outbound.feature.social.SocialInvitationDestination
import com.plainstride.outbound.feature.social.GroupInviteDestination
import com.plainstride.outbound.feature.social.SocialPerson
import com.plainstride.outbound.feature.social.R as SocialR
import com.plainstride.outbound.feature.today.WorkoutLaunchIntent
import com.plainstride.outbound.feature.today.TodayManualLaunch
import com.plainstride.outbound.feature.social.isEligibleForTodayRecording
import com.plainstride.outbound.feature.today.TodayActivityChoice
import com.plainstride.outbound.feature.today.TodayGoalChoice
import com.plainstride.outbound.feature.today.TodayShoeOption
import com.plainstride.outbound.feature.today.TodayRouteSelection
import com.plainstride.outbound.core.designsystem.MapCoordinate
import com.plainstride.outbound.core.model.Modality
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.CommunityRouteDetailDestination
import com.plainstride.outbound.feature.community.FindRoutesContent
import com.plainstride.outbound.feature.community.RouteFindFilter
import com.plainstride.outbound.feature.community.RouteFinderEntry
import com.plainstride.outbound.feature.community.RouteScope
import com.plainstride.outbound.feature.community.guidancePoints
import com.plainstride.outbound.feature.health.*
import com.plainstride.outbound.feature.health.R as HealthR
import com.plainstride.outbound.feature.health.weight.PostWorkoutWeighInRecap
import com.plainstride.outbound.feature.health.weight.TodayWeighInSheet
import com.plainstride.outbound.feature.health.weight.WeightHistoryLink
import com.plainstride.outbound.feature.health.weight.WeightHistoryScreen
import com.plainstride.outbound.feature.health.weight.WeightJournalViewModel
import com.plainstride.outbound.feature.today.TodayLogWeightAction
import com.plainstride.outbound.feature.progress.ProgressRoute
import com.plainstride.outbound.feature.progress.ProgressUnitSystem
import com.plainstride.outbound.feature.progress.AddShoeSheet
import com.plainstride.outbound.feature.progress.GearSettingsSection
import com.plainstride.outbound.feature.progress.NewShoe
import com.plainstride.outbound.feature.progress.R as ProgressR
import com.plainstride.outbound.feature.safety.*
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.compose.rememberLauncherForActivityResult
import android.content.Intent
import android.provider.Settings
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import com.plainstride.outbound.reminders.ReminderViewModel

private enum class TopLevelDestination(
    val route: String,
    @param:StringRes val label: Int,
    @param:StringRes val headline: Int,
    @param:StringRes val body: Int,
) {
    Social("social", R.string.tab_social, R.string.social_headline, R.string.social_body),
    Today("today", R.string.tab_today, R.string.today_headline, R.string.today_body),
    Plan("plan", R.string.tab_plan, R.string.tab_plan, R.string.tab_plan),
    Me("me", R.string.tab_me, R.string.me_headline, R.string.me_body),
}

@Composable
internal fun PlainstrideApp(
    settingsViewModel: SettingsViewModel,
    sharedRoutes: SharedRouteViewModel,
    onStartupReady: (Boolean) -> Unit = {},
    transferCode: String? = null,
    onTransferCodeConsumed: () -> Unit = {},
    navigationUri: android.net.Uri? = null,
    onNavigationUriConsumed: () -> Unit = {},
    connectionCode: String? = null,
    onConnectionCodeConsumed: () -> Unit = {},
    groupInviteToken: String? = null,
    onGroupInviteConsumed: () -> Unit = {},
) {
    val authViewModel: AuthViewModel = hiltViewModel()
    val authState by authViewModel.state.collectAsStateWithLifecycle()
    val launchReadiness: LaunchReadinessViewModel = hiltViewModel()
    val launchState by launchReadiness.state.collectAsStateWithLifecycle()
    val startupSettings by settingsViewModel.state.collectAsStateWithLifecycle()
    val startupAccount = when (val session = authState.session) {
        is SessionState.SignedIn -> session.accountId
        is SessionState.Refreshing -> session.accountId
        else -> null
    }
    val startupReady = authState.session == SessionState.SignedOut ||
        (startupAccount != null && launchState?.accountId == startupAccount && startupSettings.readyAccountId == startupAccount)
    androidx.compose.runtime.SideEffect { onStartupReady(startupReady) }
    val snackbar = remember { SnackbarHostState() }
    val resources = LocalResources.current
    val context = LocalContext.current
    LaunchedEffect(sharedRoutes, context) {
        sharedRoutes.feedback.collect { android.widget.Toast.makeText(context, it, android.widget.Toast.LENGTH_SHORT).show() }
    }
    LaunchedEffect(authViewModel) {
        authViewModel.messages.collect { snackbar.showSnackbar(resources.getString(authMessageResource(it))) }
    }
    when (authState.session) {
        SessionState.Loading -> LaunchLandingArtwork()
        SessionState.SignedOut -> {
            SignInScreen(authState, authViewModel, snackbar, transferCode, onTransferCodeConsumed)
            val token = navigationUri?.toString()?.let { com.plainstride.outbound.feature.social.activityEventInvitationToken(it, allowBareToken = false) }
            var browserDismissed by rememberSaveable(navigationUri?.toString()) { mutableStateOf(false) }
            val browserContext = LocalContext.current
            if (token != null && !browserDismissed) AlertDialog(
                onDismissRequest = { browserDismissed = true },
                title = { Text(stringResource(SocialR.string.activity_share_invitation)) },
                text = { Text(stringResource(SocialR.string.activity_share_signedout)) },
                confirmButton = { TextButton({
                    browserContext.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse("https://plainstride.ai/runs/$token")))
                    browserDismissed = true
                }) { Text(stringResource(SocialR.string.activity_share_open_browser)) } },
                dismissButton = { TextButton({ browserDismissed = true }) { Text(stringResource(SocialR.string.activity_share_signin)) } },
            )
        }
        is SessionState.SignedIn, is SessionState.Refreshing -> if (launchState?.accountId != startupAccount || startupSettings.readyAccountId != startupAccount) {
            LaunchLandingArtwork()
        } else SignedInApp(
            requireNotNull(launchState).today,
            requireNotNull(launchState).gear,
            authState,
            authViewModel,
            settingsViewModel,
            snackbar,
            navigationUri,
            onNavigationUriConsumed,
            connectionCode,
            onConnectionCodeConsumed,
            groupInviteToken,
            onGroupInviteConsumed,
            sharedRoutes,
        )
    }
}

@Composable
private fun LaunchLandingArtwork() {
    androidx.compose.ui.viewinterop.AndroidView(
        factory = { context -> android.view.View(context).apply { setBackgroundResource(R.drawable.plainstride_splash_screen) } },
        modifier = Modifier.fillMaxSize(),
    )
}

@Composable
private fun SignedInApp(
    startupToday: com.plainstride.outbound.feature.today.TodayUiState,
    startupGear: com.plainstride.outbound.feature.progress.GearCollection,
    authState: AuthUiState,
    authViewModel: AuthViewModel,
    settingsViewModel: SettingsViewModel,
    snackbar: SnackbarHostState,
    navigationUri: android.net.Uri?,
    onNavigationUriConsumed: () -> Unit,
    connectionCode: String?,
    onConnectionCodeConsumed: () -> Unit,
    groupInviteToken: String?,
    onGroupInviteConsumed: () -> Unit,
    sharedRoutes: SharedRouteViewModel,
) {
    val settingsState by settingsViewModel.state.collectAsStateWithLifecycle()
    val measurementUnitSystem = if (settingsState.preferences.measurement == com.plainstride.outbound.feature.settings.MeasurementSystem.Imperial) {
        MeasurementUnitSystem.imperial
    } else {
        MeasurementUnitSystem.metric
    }
    var onboardingResolved by remember { mutableStateOf(false) }
    var forceOnboardingReplay by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val resources = LocalResources.current
    val scope = rememberCoroutineScope()
    val voicePreparation: com.plainstride.outbound.feature.livecoach.VoicePreparationViewModel = hiltViewModel()
    val voiceLocale = when (androidx.compose.ui.platform.LocalConfiguration.current.locales[0].language) {
        "zh" -> "zh-Hans"
        "es" -> "es"
        else -> "en"
    }
    DisposableEffect(when (val session = authState.session) {
        is SessionState.SignedIn -> session.accountId
        is SessionState.Refreshing -> session.accountId
        else -> null
    }, voiceLocale) {
        voicePreparation.activate(voiceLocale)
        onDispose { voicePreparation.preparation.stop() }
    }
    if (!onboardingResolved) {
        OnboardingRoute(
            onComplete = { onboardingResolved = true },
            forceReplay = forceOnboardingReplay,
            usesMetric = measurementUnitSystem == MeasurementUnitSystem.metric,
            onMessage = { effect ->
                val message = when (effect) {
                    OnboardingEffect.IdentityUnavailable -> R.string.onboarding_identity_unavailable
                    OnboardingEffect.HealthUnavailable -> R.string.onboarding_health_unavailable
                    OnboardingEffect.ProfileUnavailable -> R.string.onboarding_save_unavailable
                    OnboardingEffect.DailyAvailabilityConflict -> com.plainstride.outbound.core.designsystem.R.string.event_flex_daily_conflict
                    OnboardingEffect.RunningScheduleConflict -> OnboardingR.string.planning_running_schedule_conflict
                    OnboardingEffect.ProgrammeTimelineConflict -> OnboardingR.string.planning_programme_timeline_conflict
                    OnboardingEffect.ProgrammeConstraintsConflict -> OnboardingR.string.planning_programme_constraints_conflict
                    OnboardingEffect.GoalTimelineUnrealistic -> OnboardingR.string.planning_goal_timeline_unrealistic
                    OnboardingEffect.PlanCreationUnavailable -> OnboardingR.string.plan_builder_create_error
                    OnboardingEffect.SkipUnavailable -> OnboardingR.string.plan_builder_skip_error
                    OnboardingEffect.Completed, OnboardingEffect.FailedOpen -> return@OnboardingRoute
                }
                scope.launch { snackbar.showSnackbar(resources.getString(message)) }
            },
        )
        return
    }
    val navController = rememberNavController()
    val backStackEntry by navController.currentBackStackEntryAsState()
    var selectedTab by rememberSaveable { mutableStateOf(TopLevelDestination.Today.route) }
    var appReviewOpportunity by remember { mutableStateOf<Long?>(null) }
    DisposableEffect(navController) {
        val listener = androidx.navigation.NavController.OnDestinationChangedListener { _, destination, _ ->
            if (destination.route != APP_SHELL_ROUTE) appReviewOpportunity = null
        }
        navController.addOnDestinationChangedListener(listener)
        onDispose { navController.removeOnDestinationChangedListener(listener) }
    }
    val tabStateHolder = rememberSaveableStateHolder()
    val currentRoute = if (backStackEntry?.destination?.route == APP_SHELL_ROUTE) selectedTab
        else backStackEntry?.destination?.route

    var recordingLaunch by remember { mutableStateOf(RecordingLaunchConfiguration()) }
    var reminderWorkoutId by remember { mutableStateOf<String?>(null) }
    var todayStartRequest by remember { mutableStateOf(0) }
    var todayRefreshRequest by remember { mutableStateOf(0) }
    var planBuilderSource by remember { mutableStateOf<PlanBuilderSource?>(null) }
    var assistantEntryDestination by remember { mutableStateOf("me") }
    var settingsRequest by remember { mutableStateOf(0) }
    var trackedAssistantExposure by remember { mutableStateOf(false) }
    var cheerPickerVisible by remember { mutableStateOf(false) }
    var addShoeSheetVisible by remember { mutableStateOf(false) }
    val recordingViewModel: RecordingViewModel = hiltViewModel()
    val sharedRouteRecordingBusy by remember(recordingViewModel) {
        combine(recordingViewModel.snapshot, recordingViewModel.state) { snapshot, state ->
            snapshot.status != com.plainstride.outbound.feature.recording.RecordingStatus.IDLE ||
                state.countdown != null || state.startRequested
        }.distinctUntilChanged()
    }.collectAsStateWithLifecycle(initialValue = false)
    var todayStartJob by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    val activeRecordingViewModel:ActiveRecordingViewModel=hiltViewModel()
    val activeRecordingAccountId by activeRecordingViewModel.activeAccountId.collectAsStateWithLifecycle()
    var suppressRecordingRecovery by remember { mutableStateOf(false) }
    val accountId = when (val session = authState.session) {
        is SessionState.SignedIn -> session.accountId
        is SessionState.Refreshing -> session.accountId
        else -> null
    }
    val weightJournalViewModel: WeightJournalViewModel = hiltViewModel()
    val weightAccount by weightJournalViewModel.account.collectAsStateWithLifecycle()
    val weightJournalAvailable = accountId != null && weightAccount.accountId == accountId && weightAccount.journal != null
    var showsTodayWeighIn by remember(accountId, weightAccount.journal) { mutableStateOf(false) }
    var meOverviewClear by remember(accountId) { mutableStateOf(false) }
    val hasActiveSession = accountId != null && activeRecordingAccountId == accountId
    var todayCameraReader by remember(accountId) {
        mutableStateOf<MapCameraSnapshotReader?>(null)
    }
    var recordingLaunchCamera by remember(accountId) {
        mutableStateOf<MapCameraSnapshot?>(null)
    }
    val pendingRecording: PendingRecordingLaunchViewModel = hiltViewModel()
    var pendingRecordingReady by remember(accountId) { mutableStateOf(false) }
    LaunchedEffect(accountId) {
        accountId?.let { pendingRecording.load(it)?.let { saved -> recordingLaunch = saved.launch } }
        pendingRecordingReady = true
    }
    suspend fun persistRecordingLaunch(
        launch: RecordingLaunchConfiguration = recordingLaunch,
        expected: com.plainstride.outbound.core.model.ActivitySuggestion? = null,
        tracksStart: Boolean = false,
        onFailure: (() -> Unit)? = null,
        isCurrent: () -> Boolean = { true },
    ): Boolean {
        appReviewOpportunity = null
        val saved = pendingRecording.prepare(PendingRecordingLaunch(requireNotNull(accountId), launch, expected, tracksStart), isCurrent)
        if (!saved && isCurrent()) {
            if (onFailure != null) onFailure() else snackbar.showSnackbar(resources.getString(R.string.auth_generic_error))
        }
        return saved
    }
    fun allowRecordingAccount(): Boolean = navController.allowRecordingAccount(
        accountId, recordingViewModel.snapshot.value, activeRecordingAccountId,
    ) { scope.launch { snackbar.showSnackbar(resources.getString(R.string.auth_generic_error)) } }
    fun openPreparedRecording(
        canOpen: () -> Boolean = { true },
        onFailure: (() -> Unit)? = null,
        beforeOpen: () -> Unit = {},
        onFinished: (Boolean) -> Unit = {},
    ) {
        if (!allowRecordingAccount()) return
        val owner = navController.currentBackStackEntry
        val launch = recordingLaunch
        val launchAccount = accountId
        val isCurrent = { canOpen() && navController.currentBackStackEntry === owner &&
            when (val session = authViewModel.state.value.session) {
                is SessionState.SignedIn -> session.accountId
                is SessionState.Refreshing -> session.accountId
                else -> null
            } == launchAccount }
        scope.launch(kotlinx.coroutines.Dispatchers.Main.immediate) {
            var opened = false
            try {
                if (isCurrent() && allowRecordingAccount() && (hasActiveSession || persistRecordingLaunch(launch, onFailure = onFailure, isCurrent = isCurrent)) && isCurrent() && allowRecordingAccount()) {
                    beforeOpen()
                    navController.navigateWithAppShell(RECORDING_ROUTE)
                    opened = true
                }
            } finally {
                onFinished(opened)
            }
        }
    }
    remember(accountId) {
        com.plainstride.outbound.core.data.AccountConfigurationStore.activate(context, accountId)
        true
    }
    val cycleViewModel:CycleAwareViewModel=hiltViewModel()
    val cycleState by cycleViewModel.state.collectAsStateWithLifecycle()
    val healthViewModel:HealthIntegrationViewModel=hiltViewModel()
    val healthPermissions by healthViewModel.permissions.collectAsStateWithLifecycle()
    val integrationViewModel: P0IntegrationViewModel = hiltViewModel()
    remember(accountId) { integrationViewModel.prepareLaunchGear(startupGear); true }
    fun selectTab(route: String) {
        if (route != TopLevelDestination.Me.route) appReviewOpportunity = null
        if (selectedTab != route) integrationViewModel.trackPrimaryTabSelected(route)
        selectedTab = route
        // Tabs are state within the one shell, never navigation destinations.
        navController.returnToAppShell()
    }
    val cheerPickerViewModel: SafetySettingsViewModel = hiltViewModel()
    val connectivityViewModel: ConnectivityViewModel = hiltViewModel()
    val connectivityState by connectivityViewModel.state.collectAsStateWithLifecycle()
    val rewardsViewModel: RewardsViewModel = hiltViewModel()
    val rewardsState by rewardsViewModel.state.collectAsStateWithLifecycle()
    DisposableEffect(accountId, rewardsViewModel) {
        rewardsViewModel.configureAccount(accountId)
        onDispose { rewardsViewModel.configureAccount(null) }
    }
    val rewardsCenterEnabled = accountId != null && rewardsState.accountID == accountId && rewardsState.rewardsCenterEnabled
    LaunchedEffect(accountId, currentRoute) {
        if (currentRoute == TopLevelDestination.Me.route) rewardsViewModel.refreshIfNeeded()
    }
    val reminderViewModel: ReminderViewModel = hiltViewModel()
    val integration by integrationViewModel.state.collectAsStateWithLifecycle()
    val reminderEnabled by reminderViewModel.enabled.collectAsStateWithLifecycle()
    val notificationPermissionPreferences = remember(context) {
        context.getSharedPreferences("notification_permission", android.content.Context.MODE_PRIVATE)
    }
    var notificationPermissionRequested by remember {
        mutableStateOf(notificationPermissionPreferences.getBoolean("requested", false))
    }
    var showNotificationPermissionPrimer by rememberSaveable { mutableStateOf(false) }
    var pendingPushPermission by remember { mutableStateOf<Boolean?>(null) }
    var pendingReminderPermission by remember { mutableStateOf<Boolean?>(null) }
    var pushPermissionGranted by remember {
        mutableStateOf(
            notificationAccessAvailable(context),
        )
    }
    val pushPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        val accessAvailable = granted && notificationAccessAvailable(context)
        pushPermissionGranted = accessAvailable
        notificationPermissionRequested = true
        notificationPermissionPreferences.edit().putBoolean("requested", true).apply()
        pendingPushPermission?.let { integrationViewModel.setPushEnabled(accessAvailable && it) }
        pendingPushPermission = null
        pendingReminderPermission?.let { reminderViewModel.setEnabled(accessAvailable && it) }
        pendingReminderPermission = null
        integrationViewModel.trackPushPermissionResult(accessAvailable)
        reminderViewModel.trackPermissionResult(accessAvailable)
    }
    fun requestNotificationPermission(forPush: Boolean, forReminder: Boolean) {
        val permission = android.Manifest.permission.POST_NOTIFICATIONS
        val runtimePermissionGranted = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
        if (runtimePermissionGranted && !NotificationManagerCompat.from(context).areNotificationsEnabled()) {
            notificationPermissionRequested = true
            notificationPermissionPreferences.edit().putBoolean("requested", true).apply()
            openAppNotificationSettings(context)
            return
        }
        val rationaleAvailable = context.findActivity()?.shouldShowRequestPermissionRationale(permission) == true
        if (notificationPermissionRequested && !rationaleAvailable) {
            openAppNotificationSettings(context)
            return
        }
        notificationPermissionRequested = true
        notificationPermissionPreferences.edit().putBoolean("requested", true).apply()
        pendingPushPermission = forPush.takeIf { it }
        pendingReminderPermission = forReminder.takeIf { it }
        pushPermissionLauncher.launch(permission)
    }
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, context, accountId) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) {
                rewardsViewModel.refreshIfNeeded()
                val accessAvailable = notificationAccessAvailable(context)
                if (accessAvailable != pushPermissionGranted) integrationViewModel.trackPushPermissionResult(accessAvailable)
                pushPermissionGranted = accessAvailable
                notificationPermissionRequested = notificationPermissionPreferences.getBoolean("requested", false)
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    val routeSelectionViewModel: TodayRouteSelectionViewModel = hiltViewModel()
    val routeSelection by routeSelectionViewModel.selection.collectAsStateWithLifecycle()
    val currentSelection = routeSelection.takeIf { it.accountId == accountId } ?: TodayRouteSelectionSnapshot()
    val todaySelectedRoute = currentSelection.route
    val todayPlannedRoute = currentSelection.planned
    val todayRouteReversed = currentSelection.reverse
    val currentRouteAccount by rememberUpdatedState(accountId)
    fun commitRouteSelection(route: com.plainstride.outbound.feature.community.CommunityRoute?, planned: AcceptedPlannerRoute?, reverse: Boolean): Boolean {
        val liveAccount = when (val session = authViewModel.state.value.session) {
            is SessionState.SignedIn -> session.accountId
            is SessionState.Refreshing -> session.accountId
            else -> null
        }
        if (currentRouteAccount != accountId || liveAccount != accountId) return false
        return routeSelectionViewModel.commit(accountId, currentSelection.generation, route, planned, reverse)
    }
    var selectedTodayShoeId by remember(accountId) { mutableStateOf<String?>(null) }
    LaunchedEffect(integration.defaultGearId) {
        if (selectedTodayShoeId == null) selectedTodayShoeId = integration.defaultGearId
    }
    val activeShoes = remember(integration.gearShoes) { integration.gearShoes.filterNot { it.isRetired } }
    val selectedTodayShoe = selectedTodayShoeId?.let { id -> activeShoes.firstOrNull { it.id.toString() == id } }
        ?: activeShoes.firstOrNull { it.id.toString() == integration.defaultGearId }
        ?: activeShoes.firstOrNull()
    val selectedTodayShoeIdForLaunch = selectedTodayShoe?.id?.toString()
    fun openRouteSetup(
        route: AcceptedPlannerRoute,
        canOpen: () -> Boolean = { true },
        fromShare: Boolean = false,
        onFinished: (Boolean) -> Unit = {},
    ): Boolean {
        if (route.accountId != accountId || !allowRecordingAccount()) return false
        if (hasActiveSession) {
            android.widget.Toast.makeText(context, com.plainstride.outbound.feature.community.R.string.finder_finish_active, android.widget.Toast.LENGTH_SHORT).show()
            return false
        }
        val sport = when (route.candidate.activity) {
            PlannerActivity.RUNNING -> ActivityKind.RUNNING
            PlannerActivity.WALKING -> ActivityKind.WALKING
            PlannerActivity.HIKING -> ActivityKind.HIKING
            PlannerActivity.CYCLING -> ActivityKind.CYCLING
        }
        recordingLaunchCamera = null
        recordingLaunch = RecordingLaunchConfiguration(
            activityKind = sport, entrySource = "community_route", gearId = selectedTodayShoeIdForLaunch,
        ).withTodayRoute(null, route.reverse, route).copy(startImmediately = false)
        openPreparedRecording(
            canOpen = canOpen,
            onFailure = if (fromShare) ({ android.widget.Toast.makeText(context, R.string.auth_generic_error, android.widget.Toast.LENGTH_SHORT).show() }) else null,
            beforeOpen = { if (fromShare) selectTab(TopLevelDestination.Today.route) },
            onFinished = onFinished,
        )
        return true
    }
    val sharedSocialViewModel: SocialViewModel = hiltViewModel(key = "shared_social_$accountId")
    val groupSocialState by sharedSocialViewModel.state.collectAsStateWithLifecycle()
    val groupLifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    DisposableEffect(groupLifecycleOwner, sharedSocialViewModel) {
        val observer = androidx.lifecycle.LifecycleEventObserver { _, event ->
            if (event == androidx.lifecycle.Lifecycle.Event.ON_RESUME) sharedSocialViewModel.retryGroupParticipation()
        }
        groupLifecycleOwner.lifecycle.addObserver(observer)
        onDispose { groupLifecycleOwner.lifecycle.removeObserver(observer) }
    }

    val groupLocale = resources.configuration.locales[0].toLanguageTag()
    var planTabStatus by remember(accountId) { mutableStateOf(startupToday.planTabStatus) }

    LaunchedEffect(accountId, groupLocale) { accountId?.let { sharedSocialViewModel.start(it, groupLocale, trackOpen = false) } }
    val groupRecordingPreferences = remember(accountId) { context.getSharedPreferences("group_recording_${accountId}", android.content.Context.MODE_PRIVATE) }
    var selectedRecordingEventId by remember(accountId) { mutableStateOf(groupRecordingPreferences.getString("selected_event", null)) }
    val completedGroupEventIds = groupRecordingPreferences.getStringSet("completed_events", emptySet()).orEmpty()
    val eligibleTodayGroupEvents = groupSocialState.home.upcomingRuns.filter { it.isEligibleForTodayRecording(completedGroupEventIds) }
    val scheduledTodayGroupEvent = eligibleTodayGroupEvents.firstOrNull { it.kind != "adhoc" }

    val trustedContacts by cheerPickerViewModel.trustedContacts.collectAsStateWithLifecycle()
    val sharesWithTrustedContactsByDefault by cheerPickerViewModel.sharesWithTrustedContactsByDefault.collectAsStateWithLifecycle()
    val selectedCheerIds by cheerPickerViewModel.selectedRecipientIds.collectAsStateWithLifecycle()
    val acceptedCheerIdSet = remember(integration.connections) {
        integration.connections.asSequence()
            .filter { it.relationship in setOf("accepted", "connected") }
            .map { it.id }
            .toSet()
    }
    val selectedCheerIdSet = remember(selectedCheerIds, acceptedCheerIdSet) {
        selectedCheerIds.toSet().intersect(acceptedCheerIdSet)
    }
    val activeCheerShare by cheerPickerViewModel.activeShare.collectAsStateWithLifecycle()
    val recordingSafetyViewModel: RecordingSafetyViewModel = hiltViewModel()
    val sharedLiveGroupRun by recordingSafetyViewModel.coordinator.group.collectAsStateWithLifecycle()
    val groupRunJoining by recordingSafetyViewModel.coordinator.groupJoining.collectAsStateWithLifecycle()
    var pendingActivityInvite by rememberSaveable(accountId) { mutableStateOf<String?>(null) }
    var presentedActivityInvite by rememberSaveable(accountId) { mutableStateOf<String?>(null) }
    var activityInviteSubmitting by remember { mutableStateOf(false) }
    val chooseGroupEventRoute: com.plainstride.outbound.feature.social.GroupEventRouteChooser = { request, select, cancel ->
        accountId?.let { GroupEventRoutePicker(it, request, measurementUnitSystem, select, cancel) }
    }
    var planningGroupRun by rememberSaveable(accountId) { mutableStateOf(false) }
    val sharedEventRoom by recordingSafetyViewModel.coordinator.eventRoom.collectAsStateWithLifecycle()
    val todayGroupEvent = sharedEventRoom?.takeIf { it.kind == "adhoc" && it.isRoomOpen && it.joined && it.currentUserOutcome == null && !groupRecordingPreferences.getStringSet("completed_events", emptySet()).orEmpty().contains(it.id) } ?: scheduledTodayGroupEvent
    LaunchedEffect(sharedEventRoom?.id, sharedEventRoom?.isRoomOpen, sharedEventRoom?.joined, hasActiveSession) {
        val event=sharedEventRoom?.takeIf { it.kind=="adhoc" } ?: return@LaunchedEffect
        if(!event.isRoomOpen || !event.joined || !groupRecordingPreferences.getBoolean("join_choice_${event.id}",false) || event.currentUserOutcome!=null || groupRecordingPreferences.getStringSet("completed_events",emptySet()).orEmpty().contains(event.id)) {
            if(selectedRecordingEventId==event.id)selectedRecordingEventId=null
            if(!hasActiveSession && recordingLaunch.activityEventId==event.id)recordingLaunch=recordingLaunch.copy(activityEventId=null,activityEventTitle=null)
        } else if (hasActiveSession) recordingViewModel.attachGroupActivity(event.id,event.name)
        else {
            selectedRecordingEventId = event.id
            recordingLaunch = recordingLaunch.copy(activityEventId=event.id,activityEventTitle=event.name)
        }
    }
    val mapConsent by recordingSafetyViewModel.coordinator.mapConsent.collectAsStateWithLifecycle()
    DisposableEffect(currentRoute, accountId, selectedRecordingEventId, hasActiveSession) {
        onDispose { recordingSafetyViewModel.coordinator.dismissMapConsent() }
    }
    mapConsent?.let { notice ->
        com.plainstride.outbound.feature.safety.MapSharingConsentDialog(
            onDismiss = recordingSafetyViewModel.coordinator::dismissMapConsent,
            onConfirm = { rememberNotice ->
                scope.launch {
                    recordingSafetyViewModel.coordinator.confirmMapSharing(notice, rememberNotice)
                        .onFailure { snackbar.showSnackbar(resources.getString(com.plainstride.outbound.feature.safety.R.string.map_sharing_join_error)) }
                }
            },
        )
    }
    val toggleActivityLiveMap: (String) -> Unit = { eventId ->
        if (recordingSafetyViewModel.coordinator.isSharingEvent(eventId)) {
            recordingSafetyViewModel.coordinator.group.value?.let { run ->
                scope.launch {
                    recordingSafetyViewModel.coordinator.leaveGroupRun(run.id, finished = false)
                        .onFailure { snackbar.showSnackbar(resources.getString(R.string.auth_generic_error)) }
                }
            }
        } else {
            scope.launch {
                recordingSafetyViewModel.coordinator.requestActivityMapSharing(eventId)
                    .onFailure { snackbar.showSnackbar(resources.getString(com.plainstride.outbound.feature.safety.R.string.map_sharing_join_error)) }
            }
        }
    }
    LaunchedEffect(accountId, currentRoute, todayGroupEvent?.id, todayGroupEvent?.joined, selectedRecordingEventId, hasActiveSession, groupRunJoining, sharedLiveGroupRun?.id, sharedLiveGroupRun?.status) {
        val event = todayGroupEvent ?: return@LaunchedEffect
        if (accountId == null || hasActiveSession || currentRoute != TopLevelDestination.Today.route) return@LaunchedEffect
        val joinChoiceKey = "join_choice_${event.id}"
        if (event.joined && selectedRecordingEventId == null && !groupRecordingPreferences.contains(joinChoiceKey)) {
            selectedRecordingEventId = event.id
            groupRecordingPreferences.edit().putString("selected_event", event.id).putBoolean(joinChoiceKey, true).apply()
            integrationViewModel.trackGroupRecordingSelection(true, "today_rsvp_default")
        }
    }
    val stopActivityLiveMap: () -> Unit = {
        recordingSafetyViewModel.coordinator.group.value?.let { run ->
            scope.launch {
                recordingSafetyViewModel.coordinator.leaveGroupRun(run.id, finished = false)
                    .onFailure { snackbar.showSnackbar(resources.getString(R.string.auth_generic_error)) }
            }
        }
    }
    LaunchedEffect(currentRoute, pushPermissionGranted) {
        if (currentRoute == TopLevelDestination.Social.route && !pushPermissionGranted) {
            integrationViewModel.trackPushPermissionPromptExposed("social")
        }
    }
    val selectedTodayRecordingEvent = (eligibleTodayGroupEvents + listOfNotNull(sharedEventRoom))
        .firstOrNull { it.id == selectedRecordingEventId && it.isEligibleForTodayRecording(completedGroupEventIds) }
    val latestTodayRecordingEvent by rememberUpdatedState(selectedTodayRecordingEvent)
    val scheduledRouteEvent = selectedTodayRecordingEvent?.takeIf {
        it.kind == "scheduled" && (it.activityType == null || it.activityType == "running")
    }
    LaunchedEffect(accountId, scheduledRouteEvent?.id) {
        routeSelectionViewModel.selectGroupEvent(scheduledRouteEvent?.id)
    }
    fun launchTodayRecording(expected: com.plainstride.outbound.core.model.ActivitySuggestion? = null, todayOwner: TodayViewModel? = null) {
        val launchOwner = navController.currentBackStackEntry
        val allowLaunch = { selectedTab == TopLevelDestination.Today.route && navController.currentBackStackEntry === launchOwner && (expected == null || todayOwner?.canLaunch(expected) == true) }
        val onAccepted = { todayOwner?.trackWorkoutStarted(recordingLaunch.entrySource); Unit }
        if (todayStartJob?.isActive == true) return
        if (!allowLaunch() || !allowRecordingAccount()) return
        val cameraAtStart = todayCameraReader?.invoke()?.takeIf { it.zoom > 0f }
        val requestedConfiguration = recordingLaunch.copy(
            activityEventId = selectedTodayRecordingEvent?.id,
            activityEventTitle = selectedTodayRecordingEvent?.name,
        )
        todayStartJob = scope.launch {
            try {
                if (!allowRecordingAccount()) return@launch
                routeSelectionViewModel.selectGroupEvent(scheduledRouteEvent?.id)
                routeSelectionViewModel.awaitOptionalGroupRoute()
                if(!allowLaunch() || !allowRecordingAccount() || latestTodayRecordingEvent?.id!=requestedConfiguration.activityEventId)return@launch
                val latestRoute=routeSelectionViewModel.selection.value
                val configuration=if(latestRoute.groupEventId!=null) requestedConfiguration.copy(followedRoute=null).withTodayRoute(latestRoute.route,latestRoute.reverse,latestRoute.planned) else requestedConfiguration
                recordingViewModel.configure(configuration, measurementUnitSystem)
                if (!allowLaunch()) return@launch
                val permission = recordingLocationPermission(context)
                val hasPermission = permission == LocationPermissionState.PRECISE || permission == LocationPermissionState.APPROXIMATE
                val needsMotion = configuration.activityKind in setOf(ActivityKind.RUNNING, ActivityKind.WALKING) &&
                    android.os.Build.VERSION.SDK_INT >= 29 &&
                    !context.getSharedPreferences("motion_permission", android.content.Context.MODE_PRIVATE).getBoolean("requested", false) &&
                    context.checkSelfPermission(android.Manifest.permission.ACTIVITY_RECOGNITION) != PackageManager.PERMISSION_GRANTED &&
                    context.getSystemService(android.hardware.SensorManager::class.java)?.getDefaultSensor(android.hardware.Sensor.TYPE_STEP_DETECTOR) != null
                var recordingStarted = false
                if (configuration.startImmediately && !needsMotion && hasPermission && (configuration.indoor || recordingViewModel.hasRecentStartLocation())) {
                    voicePreparation.preparation.activityWillStart(configuration.voiceGuideEnabled)
                    // Resolve recovery before a direct Walk/Hike start so entering
                    // the recording route cannot recover the new session as paused.
                    recordingViewModel.recover(requireNotNull(accountId), permission)
                    if (!allowLaunch() || !allowRecordingAccount()) return@launch
                    if (configuration.activityKind in setOf(ActivityKind.WALKING, ActivityKind.HIKING)) {
                        recordingViewModel.start(requireNotNull(accountId), permission)
                        recordingStarted = true
                    } else {
                        recordingViewModel.beginCountdown()
                    }
                }
                // An issued start command owns a live session; do not abandon it
                // because a planning refresh arrives after that boundary.
                if (!recordingStarted && !allowLaunch()) {
                    recordingViewModel.cancelCountdown()
                    return@launch
                }
                recordingLaunch = configuration
                if (!recordingStarted && !persistRecordingLaunch(configuration, expected, todayOwner != null, isCurrent = allowLaunch)) {
                    recordingViewModel.cancelCountdown()
                    return@launch
                }
                if (recordingStarted) { onAccepted(); pendingRecording.clearPending() }
                if (!recordingStarted && !allowLaunch()) { recordingViewModel.cancelCountdown(); pendingRecording.clearPending(); return@launch }
                recordingLaunchCamera = cameraAtStart
                navController.navigateWithAppShell(RECORDING_ROUTE)
            } finally { todayStartJob = null }
        }
    }
    androidx.activity.compose.BackHandler(enabled = todayStartJob?.isActive == true) {
        todayStartJob?.cancel()
        recordingViewModel.cancelCountdown()
    }
    LaunchedEffect(currentRoute) {
        if (currentRoute != TopLevelDestination.Today.route && currentRoute != RECORDING_ROUTE) {
            todayStartJob?.cancel()
        }
    }
    LaunchedEffect(accountId) { accountId?.let { integrationViewModel.start(it, resources.configuration.locales[0].toLanguageTag(), startupGear);cycleViewModel.start(it);healthViewModel.start(it) } }
    LaunchedEffect(accountId, pushPermissionGranted, notificationPermissionRequested, reminderEnabled) {
        if (
            accountId != null &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            !notificationPermissionRequested
        ) {
            if (pushPermissionGranted) {
                notificationPermissionRequested = true
                notificationPermissionPreferences.edit().putBoolean("requested", true).apply()
            } else {
                if (!notificationPermissionPreferences.getBoolean("primer_shown", false)) {
                    notificationPermissionPreferences.edit().putBoolean("primer_shown", true).apply()
                    showNotificationPermissionPrimer = true
                    integrationViewModel.trackPushPermissionPromptExposed("authenticated_entry")
                }
            }
        }
    }
    LaunchedEffect(accountId) { cheerPickerViewModel.onAccountActivated(accountId) }
    LaunchedEffect(accountId, currentRoute, hasActiveSession, trustedContacts, sharesWithTrustedContactsByDefault) {
        if (!hasActiveSession && currentRoute == TopLevelDestination.Today.route) {
            cheerPickerViewModel.applyTrustedContactDefault(accountId)
        }
    }
    LaunchedEffect(integration.connections) { cheerPickerViewModel.onConnectionsUpdated(integration.connections) }
    LaunchedEffect(accountId) { accountId?.let(connectivityViewModel::start) }
    LaunchedEffect(connectivityState.isOffline) {
        if (!connectivityState.isOffline && !voicePreparation.preparation.state.value.ready) voicePreparation.preparation.retry()
    }
    LaunchedEffect(connectivityState.isOffline, connectivityState.pendingSyncCount > 0, connectivityState.hasRejectedWorkout) {
        if (!connectivityState.isOffline && connectivityState.pendingSyncCount > 0 && !connectivityState.hasRejectedWorkout) {
            snackbar.showSnackbar(resources.getString(R.string.connectivity_pending))
        }
    }
    LaunchedEffect(accountId) {
        accountId?.let { activeRecordingViewModel.recover(it, recordingLocationPermission(context)) }
    }
    RecoverRecordingSession(navController, accountId, activeRecordingAccountId, suppressRecordingRecovery) {
        suppressRecordingRecovery = false
    }
    LaunchedEffect(accountId, lifecycleOwner) {
        if (accountId != null) lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            // Also runs immediately when collection starts after ON_RESUME already happened.
            while (true) {
                integrationViewModel.refreshSocialState("foreground")
                delay(30_000)
            }
        }
    }
    LaunchedEffect(accountId) {
        if (accountId != null) com.plainstride.outbound.notifications.InboxUpdates.changes.collect {
            integrationViewModel.refreshSocialState("push")
        }
    }
    LaunchedEffect(navigationUri, accountId) {
        if (accountId == null) return@LaunchedEffect
        if (navigationUri?.scheme == "https" && navigationUri.host == "plainstride.ai" && navigationUri.pathSegments.take(2) == listOf("invite", "activity") && navigationUri.pathSegments.size == 3) {
            val invitation = navigationUri.toString()
            if (pendingActivityInvite != invitation && presentedActivityInvite != invitation) {
                pendingActivityInvite = invitation
            }
            onNavigationUriConsumed()
            return@LaunchedEffect
        }
        val destination = navigationUri?.pathSegments?.firstOrNull() ?: return@LaunchedEffect
        navigationUri.getQueryParameter("type")?.let { integrationViewModel.trackPushOpened(destination, it) }
        integrationViewModel.refreshInbox()
        val id = navigationUri.getQueryParameter("id").orEmpty()
        val route = when (destination) {
            "today" -> { reminderWorkoutId = navigationUri.getQueryParameter("workout"); TopLevelDestination.Today.route }
            "assistant" -> { assistantEntryDestination = TopLevelDestination.entries.firstOrNull { it.route == currentRoute }?.route ?: "me"; ASSISTANT_ROUTE }
            "connections" -> AppDetailRoutes.connections("notification")
            "activity" -> id.takeIf(String::isNotBlank)?.let { AppDetailRoutes.activity(it, "notification") }
            "post" -> id.takeIf(String::isNotBlank)?.let(AppDetailRoutes::post)
            "event" -> id.takeIf(String::isNotBlank)?.let { AppDetailRoutes.event(it, "notification") }
            "group" -> id.takeIf(String::isNotBlank)?.let { AppDetailRoutes.group(it, "notification") }
            "invitation" -> id.takeIf(String::isNotBlank)?.let(AppDetailRoutes::invitation)
            "live" -> id.takeIf(String::isNotBlank)?.let { AppDetailRoutes.safety("live", it, "notification") }
            "group_run" -> id.takeIf(String::isNotBlank)?.let { AppDetailRoutes.safety("group", it, "notification") }
            else -> NOTIFICATIONS_ROUTE
        }
        if (route == TopLevelDestination.Today.route) selectTab(route)
        else navController.navigateWithAppShell(route ?: NOTIFICATIONS_ROUTE)
        onNavigationUriConsumed()
    }
    LaunchedEffect(connectionCode) {
        val code = connectionCode ?: return@LaunchedEffect
        rewardsViewModel.claimIncomingInvitation(code)
        navController.navigate(AppDetailRoutes.connectionProfile(code)) { launchSingleTop = true }
        onConnectionCodeConsumed()
    }
    LaunchedEffect(groupInviteToken) {
        val token = groupInviteToken ?: return@LaunchedEffect
        navController.navigate(AppDetailRoutes.groupInvite(token)) { launchSingleTop = true }
        onGroupInviteConsumed()
    }

    val connectionsViewModel: ConnectionsViewModel = hiltViewModel()
    LaunchedEffect(accountId, healthPermissions) { connectionsViewModel.healthPermissionsChanged(accountId, healthPermissions) }
    ConnectionsHost(accountId, connectionsViewModel, onOpenHealth = { navController.navigate(HEALTH_ROUTE) { launchSingleTop = true } }) {
    CompositionLocalProvider(com.plainstride.outbound.feature.social.LocalGroupEventRoutePicker provides chooseGroupEventRoute, com.plainstride.outbound.feature.social.LocalMemberProfileDialog provides { person, source, close, leaveSource ->
        accountId?.let { signedInAccount ->
            com.plainstride.outbound.feature.social.MemberProfileDialogContent(
                person, source, signedInAccount, groupLocale, measurementUnitSystem, close,
                onRootHandoff = { close(); leaveSource() },
                eventContent = { eventId, openProfile, back, handoff ->
                    val eventViewModel: SocialViewModel = hiltViewModel(key = "member_event_$eventId")
                    SocialActivityEventDestination(
                        accountId = signedInAccount, localeTag = groupLocale, eventId = eventId,
                        unitSystem = measurementUnitSystem, groupRun = sharedLiveGroupRun?.toSharedLiveRun(),
                        groupRunJoining = groupRunJoining, onToggleActivityLiveMap = { toggleActivityLiveMap(eventId) },
                        onOpenProfile = openProfile, entrySource = "activity_detail", viewModel = eventViewModel, onBack = back,
                        coachContent={ event -> com.plainstride.outbound.feature.safety.GroupCoachEntryAction(event,accountId,{id -> handoff();navController.navigate(groupCoachRoute(id))}) },
                        onStartActivity = { event ->
                            if (!allowRecordingAccount()) return@SocialActivityEventDestination
                            handoff()
                            if (hasActiveSession) {
                                recordingViewModel.attachGroupActivity(event.id, event.name)
                                recordingLaunch = recordingViewModel.state.value.launch
                            } else {
                                recordingLaunch = if (event.kind == "adhoc") recordingLaunch.copy(activityEventId=event.id,activityEventTitle=event.name,startImmediately=true) else event.recordingLaunch()
                                recordingLaunchCamera = null
                            }
                            openPreparedRecording()
                        },
                    )
                },
                onPublishRoute = { id, name -> integrationViewModel.publishSavedActivityRoute(id, name, "social_activity_detail") },
            )
        }
    }) {
    Scaffold(
        containerColor = Color.Transparent,
        contentWindowInsets = WindowInsets.safeDrawing,
        snackbarHost = { SnackbarHost(snackbar) },
        bottomBar = {
            val primaryDestination = TopLevelDestination.entries.firstOrNull { it.route == currentRoute }
            if (primaryDestination != null) {
                val lifecycleOwner = LocalLifecycleOwner.current
                val lifecycleState by lifecycleOwner.lifecycle.currentStateFlow.collectAsStateWithLifecycle(
                    minActiveState = Lifecycle.State.CREATED,
                )
                val windowFocused = LocalWindowInfo.current.isWindowFocused
                val companionEligible = lifecycleState.isAtLeast(Lifecycle.State.RESUMED) && windowFocused &&
                    !hasActiveSession && !showNotificationPermissionPrimer && !cheerPickerVisible &&
                    !addShoeSheetVisible && planBuilderSource == null
                LaunchedEffect(companionEligible) {
                    if (companionEligible && !trackedAssistantExposure) {
                        integrationViewModel.trackAssistantLauncherEligibleExposure(primaryDestination.route)
                        trackedAssistantExposure = true
                    }
                }
                BoxWithConstraints(
                    Modifier.fillMaxWidth()
                        .background(
                            if (primaryDestination == TopLevelDestination.Today) MaterialTheme.colorScheme.background
                            else Color.Transparent,
                        )
                        .navigationBarsPadding()
                        // Keep the capsule and fox at the same height on every tab.
                        .padding(vertical = 6.dp),
                ) {
                    // iOS positions the second of four 52dp slots at the absolute
                    // screen center. Material NavigationBar's internal padding would
                    // move that target, so each tab owns its explicit slot here.
                    val slotWidth = 52.dp
                    val pillInset = 5.dp
                    val pillLeading = maxWidth / 2 - slotWidth * 1.5f - pillInset
                    val contextualStart = primaryDestination == TopLevelDestination.Today && !hasActiveSession
                    Box(Modifier.fillMaxWidth().height(64.dp)) {
                        Box(Modifier.align(Alignment.CenterStart).offset(x = pillLeading - 66.dp)) {
                            key(accountId) {
                                FoxCompanionLauncher(
                                    eligible = companionEligible,
                                    notifications = integration.notifications.takeIf { integration.notificationAccountId == accountId }.orEmpty(),
                                    claimDelivery = integrationViewModel::claimCompanionDelivery,
                                    onPresence = integrationViewModel::trackCompanionPresence,
                                    onAction = integrationViewModel::trackCompanionAction,
                                    onOpenAssistant = {
                                        assistantEntryDestination = primaryDestination.route
                                        integrationViewModel.trackAssistantOpened(primaryDestination.route)
                                        navController.navigateWithAppShell(ASSISTANT_ROUTE)
                                    },
                                    onOpenInbox = { navController.navigate(NOTIFICATIONS_ROUTE) { launchSingleTop = true } },
                                    onOpenNotification = { item ->
                                        integrationViewModel.openNotification(item)
                                        navController.navigate(notificationRoute(item)) { launchSingleTop = true }
                                    },
                                )
                            }
                        }
                        Row(
                            Modifier.offset(x = pillLeading).width(slotWidth * 4 + pillInset * 2).height(64.dp)
                                .clip(RoundedCornerShape(32.dp))
                                .background(MaterialTheme.colorScheme.surfaceVariant.copy(alpha = .78f))
                                .padding(horizontal = pillInset),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            TopLevelDestination.entries.forEach { destination ->
                                val isStart = destination == TopLevelDestination.Today && contextualStart
                                val selected = destination == primaryDestination
                                Box(
                                    Modifier.width(slotWidth).height(64.dp).selectable(
                                        selected = selected, role = androidx.compose.ui.semantics.Role.Tab,
                                        onClick = { if (isStart) todayStartRequest += 1 else selectTab(destination.route) },
                                    ), contentAlignment = Alignment.Center,
                                ) {
                                    Box(Modifier.size(46.dp).clip(CircleShape).background(
                                        if (selected) MaterialTheme.colorScheme.onSurface.copy(alpha = .10f) else Color.Transparent,
                                    ), contentAlignment = Alignment.Center) {
                                        Icon(
                                            imageVector = if (isStart) Icons.Default.PlayArrow else when(destination) {
                                                TopLevelDestination.Social -> Icons.Outlined.PeopleAlt
                                                TopLevelDestination.Today -> Icons.Default.AutoAwesome
                                                TopLevelDestination.Plan -> PlainstrideIcons.Plan
                                                TopLevelDestination.Me -> Icons.Outlined.AccountCircle
                                            },
                                            contentDescription = if (isStart && selectedTodayRecordingEvent != null)
                                                stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_start_with, selectedTodayRecordingEvent.name)
                                            else stringResource(when {
                                                isStart -> TodayR.string.today_start
                                                destination == TopLevelDestination.Plan && planTabStatus == com.plainstride.outbound.feature.today.PlanTabStatus.Paused -> R.string.tab_plan_paused
                                                destination == TopLevelDestination.Plan && planTabStatus == com.plainstride.outbound.feature.today.PlanTabStatus.RestDay -> R.string.tab_plan_rest_day
                                                else -> destination.label
                                            }),
                                            tint = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                                            modifier = Modifier.size(if (isStart) 23.dp else if (destination == TopLevelDestination.Me) 27.dp else 24.dp),
                                        )
                                    }
                                    if (destination == TopLevelDestination.Plan && planTabStatus != com.plainstride.outbound.feature.today.PlanTabStatus.None) {
                                        Icon(
                                            imageVector = if (planTabStatus == com.plainstride.outbound.feature.today.PlanTabStatus.Paused)
                                                androidx.compose.material.icons.Icons.Filled.Pause else androidx.compose.material.icons.Icons.Filled.Bedtime,
                                            contentDescription = null,
                                            tint = MaterialTheme.colorScheme.surface,
                                            modifier = Modifier.align(Alignment.TopEnd).offset(x = (-4).dp, y = 5.dp)
                                                .size(18.dp).clip(CircleShape).background(MaterialTheme.colorScheme.onSurface).padding(2.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        },
    ) { contentPadding ->
        val layoutDirection = LocalLayoutDirection.current
        // The standalone finder owns map-edge safe areas; keep the existing safe
        // shell when connectivity feedback needs space above the destination.
        val routeLibraryOwnsInsets = currentRoute == AppDetailRoutes.RouteLibrary &&
            !connectivityState.isOffline && !connectivityState.hasRejectedWorkout
        val contentInsets = if (routeLibraryOwnsInsets) PaddingValues(0.dp) else PaddingValues(
            start = contentPadding.calculateStartPadding(layoutDirection),
            top = contentPadding.calculateTopPadding(),
            end = contentPadding.calculateEndPadding(layoutDirection),
            // Plan is a bounded, scrolling page. Reserve the measured dock height;
            // map-led tabs retain their intentional edge-to-edge floating overlay.
            bottom = if (TopLevelDestination.entries.any { it.route == currentRoute } &&
                currentRoute != TopLevelDestination.Plan.route
            ) {
                WindowInsets.safeDrawing.asPaddingValues().calculateBottomPadding()
            } else {
                contentPadding.calculateBottomPadding()
            },
        )
        Column(Modifier.fillMaxSize().padding(contentInsets).consumeWindowInsets(contentInsets)) {
        if (currentRoute != RECORDING_ROUTE && (connectivityState.isOffline || connectivityState.hasRejectedWorkout)) {
            ConnectivityBanner(
                connectivityState,
                onRetry = connectivityViewModel::retryRejected,
                modifier = Modifier.align(Alignment.CenterHorizontally).padding(top = 8.dp),
            )
        }
        NavHost(
            navController = navController,
            startDestination = APP_SHELL_ROUTE,
            modifier = Modifier.fillMaxWidth().weight(1f),
        ) {
            composable(APP_SHELL_ROUTE) { entry ->
                val todayViewModel: TodayViewModel = hiltViewModel()
                remember(todayViewModel, accountId, groupLocale) {
                    accountId?.let { todayViewModel.configure(it, groupLocale, startupToday) }
                    true
                }
                val todayState by todayViewModel.state.collectAsStateWithLifecycle()
                androidx.compose.runtime.SideEffect { planTabStatus = todayState.planTabStatus }
                val dockVisible = TopLevelDestination.entries.any { it.route == currentRoute }
                LaunchedEffect(todayState.planTabStatus, dockVisible) {
                    if (dockVisible) when (todayState.planTabStatus) {
                        com.plainstride.outbound.feature.today.PlanTabStatus.Paused -> todayViewModel.trackLaunchFeatureExposed("plan_paused_tab_badge")
                        com.plainstride.outbound.feature.today.PlanTabStatus.RestDay -> todayViewModel.trackLaunchFeatureExposed("plan_rest_day_tab_badge")
                        else -> Unit
                    }
                }

                val mePlanSummary = todayState.planningSnapshot?.let { planning ->
                    val recommendation = (todayState.suggestion as? com.plainstride.outbound.feature.today.CachedResource.Available)
                        ?.takeUnless { it.isStale }?.value
                        ?.takeIf { it.validForDate == java.time.LocalDate.now().toString() && planning.plan == null }
                        ?.primary
                    com.plainstride.outbound.feature.settings.MePlanSummary(
                        phase = planning.plan?.currentPhase,
                        consistencyPercent = planning.athleteState?.consistencyScore?.times(100)?.toInt()?.coerceIn(0, 100),
                        runGoalTarget = planning.goal
                            ?.takeIf { it.activities == listOf(com.plainstride.outbound.core.model.Modality.run) }
                            ?.daysPerWeekTarget
                            ?.takeIf { it > 0 },
                        hasConfirmedNoPlan = todayState.hasConfirmedNoPlan,
                        dailyRecommendationTitle = recommendation?.title,
                        hasActivePlan = planning.plan != null,
                        weekIndex = planning.calendar?.planWeekIndex ?: planning.currentVersion?.engineDecision?.programme?.weekIndex ?: 1,
                        durationWeeks = planning.currentVersion?.engineDecision?.nominalSourceWeeks ?: planning.goal?.reviewHorizonWeeks,
                        sessionsPerWeek = planning.goal?.daysPerWeekTarget,
                        goalType = planning.goal?.type,
                        targetDistanceMeters = planning.goal?.targetDistanceMeters,
                    )
                }
                val destination = TopLevelDestination.entries.first { it.route == selectedTab }
                tabStateHolder.SaveableStateProvider("${destination.route}:$accountId") {
                    if (destination == TopLevelDestination.Today) {
                        ActivityStartWarmup(recordingViewModel)
                        val startLocation by recordingViewModel.startLocationUpdates.collectAsStateWithLifecycle()
                        TodayRoute(
                            onOpenCompletedActivity = { navController.navigate(AppDetailRoutes.activity(it, "today_plan")) },
                            plannedWorkoutWarmupDuration = rememberTodayWarmupDuration(),
                            onOpenStretch = { navController.navigate(AppDetailRoutes.stretch("today")) { launchSingleTop = true } },
                            onOpenRunTogether = { navController.navigate(TODAY_RUN_TOGETHER_ROUTE) { launchSingleTop = true } },
                            onJoinGroupRun = { navController.navigate(TODAY_JOIN_GROUP_ROUTE) { launchSingleTop=true } },
                            logWeightAction = if (weightJournalAvailable) TodayLogWeightAction(
                                stringResource(HealthR.string.weight_log),
                                onClick = { showsTodayWeighIn = true },
                            ) else null,
                            externalRailObscured = showsTodayWeighIn || showNotificationPermissionPrimer || cheerPickerVisible ||
                                addShoeSheetVisible || planBuilderSource != null || presentedActivityInvite != null,
                            mapLocation = startLocation,
                            onMapCameraSnapshotReader = { todayCameraReader = it },
                            accountId = requireNotNull(accountId),
                            localeTag = resources.configuration.locales[0].toLanguageTag(),
                            viewModel = todayViewModel,
                            activeSession = hasActiveSession,
                            groupActivityContent = todayGroupEvent?.takeIf { !hasActiveSession }?.let { event ->
                                { compact -> com.plainstride.outbound.feature.social.TodayGroupActivity(event,
                                    recordingSafetyViewModel.coordinator.isSharingEvent(event.id), groupRunJoining || recordingSafetyViewModel.coordinator.hasDifferentActiveGroup(event.id),
                                    { if(event.kind=="adhoc") navController.navigate(TODAY_RUN_TOGETHER_ROUTE) { launchSingleTop=true } else navController.navigate(AppDetailRoutes.event(event.id, "today_group_activity")) },
                                    { toggleActivityLiveMap(event.id) },
                                    compact = compact,
                                    onControlsOpened = { integrationViewModel.trackGroupControlsOpened() },
                                    onMinimizedChanged = sharedSocialViewModel::trackGroupCardMinimized,
                                    joined = selectedRecordingEventId == event.id,
                                    onJoinChanged = { joined ->
                                        if (!hasActiveSession) {
                                            selectedRecordingEventId = event.id.takeIf { joined }
                                            groupRecordingPreferences.edit().putString("selected_event", selectedRecordingEventId).putBoolean("join_choice_${event.id}", joined).apply()
                                            integrationViewModel.trackGroupRecordingSelection(joined)
                                            if (!joined) {
                                                // An explicit opt-out consumes the default before any request or later rejoin.
                                                groupRecordingPreferences.edit().putBoolean("share_default_applied_${event.id}", true).apply()
                                                if (recordingSafetyViewModel.coordinator.isSharingEvent(event.id)) toggleActivityLiveMap(event.id)
                                            }
                                        }
                                    }) }
                            },
                            completedToday = integration.completedToday,
                            onStartWorkout = { intent, options, expected ->
                                val launch = intent.toRecordingLaunch().copy(gearId = selectedTodayShoeIdForLaunch,privateTrainingSignal=cycleState.currentSignal.takeIf{cycleState.enabled&&it!=CycleTrainingSignal.NO_ADJUSTMENT}?.wireValue,startImmediately=true,autoStopAtGoal=options.autoStopAtGoal,indoor=options.indoor,voiceGuideEnabled=options.voiceGuideEnabled,aiCoachEnabled=options.aiCoachEnabled,companionType=options.companionType)
                                recordingLaunch = if (intent.source == "today_changed_run") launch.copy(startImmediately = false) else launch.withTodayRoute(todaySelectedRoute, todayRouteReversed, todayPlannedRoute)
                                launchTodayRecording(expected, todayViewModel)
                            },
                            onStartFreestyle = { options ->
                                recordingLaunch = RecordingLaunchConfiguration(
                                    gearId = selectedTodayShoeIdForLaunch,
                                    entrySource = "today_freestyle",
                                    startImmediately = true,
                                    indoor = options.indoor,
                                    voiceGuideEnabled = options.voiceGuideEnabled,
                                    aiCoachEnabled = options.aiCoachEnabled,
                                    companionType = options.companionType,
                                ).withTodayRoute(todaySelectedRoute, todayRouteReversed, todayPlannedRoute)
                                launchTodayRecording()
                            },
                            onReturnToSession = { if (allowRecordingAccount()) navController.navigateWithAppShell(RECORDING_ROUTE) },
                            onSetUpPlan = { planBuilderSource = PlanBuilderSource.PlannedButton },
                            onBuildPlan = { planBuilderSource = PlanBuilderSource.AllPlans },
                            unitSystem = measurementUnitSystem,
                            onStartManual = { setup ->
                                if (setup.curatedWorkout?.let { workout ->
                                    workout.coachingTarget?.pace?.reference == "athlete_reference" ||
                                        workout.steps.any { it.coachingTarget?.pace?.reference == "athlete_reference" }
                                } == true) integrationViewModel.trackCoachingReference(integration.coachingReferencePace != null)
                                recordingLaunch = setup.toRecordingLaunch(selectedTodayShoeIdForLaunch, integration.coachingReferencePace).withTodayRoute(todaySelectedRoute, todayRouteReversed, todayPlannedRoute)
                                launchTodayRecording()
                            },
                            shoes = activeShoes.map { com.plainstride.outbound.feature.today.TodayShoeOption(it.id.toString(), it.displayName) },
                            selectedShoeId = selectedTodayShoeIdForLaunch,
                            onSelectShoe = { shoe -> selectedTodayShoeId = shoe.id; integrationViewModel.trackShoeSelected("active_shoe") },
                            onAddShoe = { integrationViewModel.trackShoeSelected("add_new"); addShoeSheetVisible = true },
                            onOpenPlan = { selectTab(TopLevelDestination.Plan.route) },
                            onOpenLiveTrack = { cheerPickerVisible = true },
                            cheerRecipientsSelected = selectedCheerIdSet.isNotEmpty(),
                            onOpenInbox = { navController.navigate(NOTIFICATIONS_ROUTE) },
                            onFindRoute = { sport, explicitDistance ->
                                val plannerActivity = when(sport) {
                                    TodayActivityChoice.WALK -> PlannerActivity.WALKING
                                    TodayActivityChoice.HIKE -> PlannerActivity.HIKING
                                    TodayActivityChoice.BIKE -> PlannerActivity.CYCLING
                                    else -> PlannerActivity.RUNNING
                                }
                                integrationViewModel.trackTodayRouteLibraryOpened()
                                navController.navigate(AppDetailRoutes.routeLibrary(true, plannerActivity.name, explicitDistance))
                            },
                            groupRouteOption = currentSelection.groupEventId?.let { eventId ->
                                val groupLinked = scheduledRouteEvent?.takeIf { it.id == eventId }?.group != null
                                val attached=currentSelection.availableGroupRoute?.asAcceptedPlannerRoute(requireNotNull(accountId))
                                com.plainstride.outbound.feature.today.TodayGroupRouteOption(currentSelection.availableGroupRoute?.name,currentSelection.groupRouteLoading,currentSelection.groupRouteFailed,
                                    attached!=null && (todayPlannedRoute?.candidate?.id!=attached.candidate.id || todayPlannedRoute?.candidate?.source!=attached.candidate.source || todayPlannedRoute?.candidate?.points!=attached.candidate.points || todayRouteReversed!=attached.reverse),
                                    routeSelectionViewModel::useGroupRoute,
                                    { routeSelectionViewModel.selectGroupEvent(eventId, force = true) },
                                    groupLinked = groupLinked)
                            },
                            selectedRoute = todayPlannedRoute?.candidate?.let { route ->
                                val distance = com.plainstride.outbound.core.model.activity.SessionFormatting.distance(route.distanceM, measurementUnitSystem)
                                val label = resources.getString(TodayR.string.today_route_distance_format, distance.value, if(measurementUnitSystem == MeasurementUnitSystem.metric) "km" else "mi")
                                val routeName = if (currentSelection.groupRouteSelected) {
                                    val groupLinked = scheduledRouteEvent?.takeIf { it.id == currentSelection.groupEventId }?.group != null
                                    resources.getString(
                                        if (groupLinked) TodayR.string.today_group_route_name else TodayR.string.today_activity_route_name,
                                        route.name.orEmpty(),
                                    )
                                } else route.name ?: resources.getString(com.plainstride.outbound.feature.community.R.string.planner_generated)
                                TodayRouteSelection(route.id, routeName, label, route.points.map { MapCoordinate(it.latitude,it.longitude) }, todayRouteReversed, route.distanceM)
                            } ?: todaySelectedRoute?.let { route ->
                                val points = route.guidancePoints().map { MapCoordinate(it.latitude, it.longitude) }
                                val distance = com.plainstride.outbound.core.model.activity.SessionFormatting.distance(route.distanceM, measurementUnitSystem)
                                val unit = if (measurementUnitSystem == MeasurementUnitSystem.metric) "km" else "mi"
                                val label = resources.getString(TodayR.string.today_route_distance_format, distance.value, unit)
                                TodayRouteSelection(route.id, route.name, label, points, todayRouteReversed, route.distanceM)
                            },
                            onRemoveRoute = {
                                val removed = todaySelectedRoute
                                if (commitRouteSelection(null, null, false)) {
                                    integrationViewModel.trackTodayRouteRemoved(removed)
                                    integrationViewModel.clearCommunityRoute()
                                }
                            },
                            onRouteDirectionChanged = { reverse ->
                                if (todayRouteReversed != reverse && commitRouteSelection(todaySelectedRoute, todayPlannedRoute, reverse)) integrationViewModel.trackTodayRouteDirection(reverse)
                            },
                            useFahrenheit = settingsState.preferences.temperature == com.plainstride.outbound.feature.settings.TemperatureUnit.Fahrenheit,
                            inboxCount = NotificationPresentationPolicy.attentionCount(integration.notifications),
                            startRequest = todayStartRequest,
                            refreshRequest = todayRefreshRequest,
                            onMessage = { message ->
                                snackbar.showSnackbar(resources.getString(todayMessageResource(message)))
                            },
                            guidanceContent = { CycleTodayGuidance(cycleState,onKeep={},{ todayViewModel.state.value.primarySuggestion?.let{suggestion->cycleViewModel.requestGentler(suggestion.plannedWorkoutId?:suggestion.id)} }) },
                            initialWorkoutId = reminderWorkoutId,
                        )
                    } else if (destination == TopLevelDestination.Plan) {
                        com.plainstride.outbound.feature.today.PlanTabRoute(
                            accountId = requireNotNull(accountId), localeTag = groupLocale,
                            unitSystem = measurementUnitSystem, viewModel = todayViewModel,
                            onBuildPlan = { planBuilderSource = PlanBuilderSource.AllPlans },
                            onOpenCompletedActivity = { navController.navigate(AppDetailRoutes.activity(it, "plan")) },
                            onMessage = { snackbar.showSnackbar(resources.getString(todayMessageResource(it))) },
                        )
                    } else if (destination == TopLevelDestination.Me) {
                        MeRoute(
                            viewModel = settingsViewModel,
                            settingsRequest = settingsRequest,
                            onOverviewChanged = { clear ->
                                meOverviewClear = clear
                                if (!clear) appReviewOpportunity = null
                            },
                            appVersion = BuildConfig.VERSION_NAME,
                            debugToolsEnabled = BuildConfig.DEBUG,
                            onLinkGoogle = { authViewModel.linkGoogle(context) },
                            onSignOut = authViewModel::signOut,
                            onDeleteAccount = authViewModel::requestDeletion,
                            onReplayOnboarding = {
                                forceOnboardingReplay = true
                                onboardingResolved = false
                            },
                            inboxCount = NotificationPresentationPolicy.attentionCount(integration.notifications),
                            onNotifications = { navController.navigate(NOTIFICATIONS_ROUTE) { launchSingleTop = true } },
                            insights = integration.insights.map { MeInsight(it.id, it.label, it.value, it.confidence.replaceFirstChar(Char::uppercase)) },
                            milestones = buildList {
                                addAll(integration.recognitions.map { MeMilestone("${it.badgeId}:${it.awardedAt}", it.badgeId.replace('_', ' ').replaceFirstChar(Char::uppercase)) })
                                val stats = integration.progress.stats
                                if (stats.eligibleActivityCount >= 1) add(MeMilestone("local:first_activity", resources.getString(SettingsR.string.milestone_first_activity)))
                                if (stats.eligibleActivityCount >= 10) add(MeMilestone("local:ten_activities", resources.getString(SettingsR.string.milestone_ten_activities)))
                                if (stats.weeklyBuckets.sumOf { it.distanceMeters } >= 100_000) add(MeMilestone("local:hundred_km", resources.getString(SettingsR.string.milestone_hundred_km)))
                            }.distinctBy(MeMilestone::id),
                            accountWeeklyMinutes = (integration.progress.accountWeek?.durationSeconds ?: 0) / 60,
                            accountWeeklyDistanceMeters = integration.progress.accountWeek?.distanceMeters ?: 0.0,
                            weeklyRunGoal = integration.weeklyRunGoal,
                            planSummary = mePlanSummary,
                            statisticsAvailable = integration.progress.isAvailable
                                && integration.statisticsWeekStart?.let { !java.time.Instant.now().isBefore(it) } == true
                                && integration.statisticsWeekEnd?.let { java.time.Instant.now().isBefore(it) } == true,
                            onRefreshStatistics = integrationViewModel::refreshStatistics,
                            onRefreshToday = todayViewModel::refresh,
                            statisticsCached = integration.progress.isCached,
                            includesGarminActivities = integration.progress.stats.includesGarminActivities,
                            onMyQrCode = { navController.navigate(MY_QR_ROUTE) { launchSingleTop = true } },
                            onMyRoutes = {
                                integrationViewModel.scope(com.plainstride.outbound.feature.community.RouteScope.MINE)
                                navController.navigate(COMMUNITY_ROUTES_ROUTE) { launchSingleTop = true }
                            },
                            onOpenPlan = { selectTab(TopLevelDestination.Plan.route) },
                            onOpenProgressInsights = {
                                navController.navigate(PROGRESS_ROUTE) { launchSingleTop = true }
                            },
                            onMeDestination = settingsViewModel::trackMeDestination,
                            benefitsContent = {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (rewardsState.status?.featureControls?.paywallEnabled == true) {
                                        MeBenefitDestinationCard(
                                            title = R.string.rewards_plus,
                                            body = R.string.rewards_plus_settings_body,
                                            icon = Icons.Filled.AutoAwesome,
                                        ) {
                                            settingsViewModel.trackMeDestination("plus")
                                            navController.navigate(PLUS_ROUTE)
                                        }
                                    }
                                    if (rewardsCenterEnabled) {
                                        LaunchedEffect(Unit) { rewardsViewModel.rewardsEntryExposed() }
                                        MeBenefitDestinationCard(
                                            title = R.string.rewards_settings_title,
                                            body = R.string.rewards_settings_body,
                                            icon = Icons.Filled.EmojiEvents,
                                        ) {
                                            settingsViewModel.trackMeDestination("rewards_center")
                                            navController.navigate(REWARDS_ROUTE)
                                        }
                                    }
                                    MeBenefitDestinationCard(
                                        title = R.string.rewards_my_invitation_code,
                                        body = R.string.rewards_invitation_code_body,
                                        icon = Icons.Filled.Person,
                                    ) {
                                        settingsViewModel.trackMeDestination("invitation_code")
                                        navController.navigate(INVITATION_CODE_ROUTE)
                                    }
                                }
                            },
                            activityContent = {
                                accountId?.let { id ->
                                    RecentActivitiesRoute(
                                        accountId = id,
                                        unitSystem = measurementUnitSystem,
                                        weightKilograms = integration.weightKilograms,
                                        onOpenActivity = { selectedId ->
                                            navController.navigate(AppDetailRoutes.activity(selectedId, "me_recent")) { launchSingleTop = true }
                                        },
                                        onOpenAll = {
                                            navController.navigate(ACTIVITY_HISTORY_ROUTE) { launchSingleTop = true }
                                        },
                                        onImportHealth = { navController.navigate(HEALTH_ROUTE) { launchSingleTop = true } },
                                        onMessage = { message -> snackbar.showSnackbar(resources.getString(activityMessageResource(message))) },
                                    )
                                }
                            },
                            settingsContent = {
                                LaunchedEffect(pushPermissionGranted) {
                                    if (!pushPermissionGranted) {
                                        integrationViewModel.trackPushPermissionPromptExposed("settings")
                                    }
                                }
                                SettingsGroupTitle(stringResource(SettingsR.string.settings_planned_workouts))
                                ReminderSettingsRow(
                                    viewModel = reminderViewModel,
                                    debugToolsEnabled = BuildConfig.DEBUG,
                                    notificationsAllowed = pushPermissionGranted,
                                    onRequestNotificationPermission = {
                                        requestNotificationPermission(forPush = false, forReminder = true)
                                    },
                                )
                                SettingsGroupTitle(stringResource(SettingsR.string.settings_safety))
                                ListItem(
                                    headlineContent = { Text(stringResource(com.plainstride.outbound.feature.safety.R.string.trusted_contacts_title)) },
                                    supportingContent = { Text(stringResource(com.plainstride.outbound.feature.safety.R.string.trusted_contacts_settings_body)) },
                                    modifier = Modifier.clickable {
                                        settingsViewModel.trackMeDestination("trusted_contacts")
                                        navController.navigate(TRUSTED_CONTACTS_ROUTE)
                                    },
                                )
                                ListItem(headlineContent = { Text(stringResource(R.string.safety_destination)) }, supportingContent = { Text(stringResource(SettingsR.string.settings_safety_body)) }, modifier = Modifier.clickable { navController.navigate(SAFETY_ROUTE) })
                                SettingsGroupTitle(stringResource(SettingsR.string.settings_live_guidance))
                                LiveCoachSettingsSection(onPlus = { navController.navigate(PLUS_ROUTE) })
                                SettingsGroupTitle(stringResource(SettingsR.string.settings_health_and_body))
                                accountId?.let { CycleAwareSection(it,cycleViewModel) }
                                SettingsGroupTitle(stringResource(ProgressR.string.progress_gear))
                                if (integration.progress.stats.includesGarminActivities) Text(stringResource(ProgressR.string.progress_garmin_attribution), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                GearSettingsSection(
                                    summaries = integration.gearMileage,
                                    statisticsAvailable = integration.progress.isAvailable,
                                    defaultShoeId = integration.defaultGearId,
                                    units = if (measurementUnitSystem == MeasurementUnitSystem.metric) ProgressUnitSystem.METRIC else ProgressUnitSystem.IMPERIAL,
                                    onAdd = { addShoeSheetVisible = true },
                                    onMakeDefault = integrationViewModel::setDefaultGearShoe,
                                    onRetire = integrationViewModel::retireGearShoe,
                                )
                                SettingsGroupTitle(stringResource(SettingsR.string.settings_integrations))
                                ListItem(headlineContent = { Text(stringResource(R.string.music_settings_title)) }, supportingContent = { Text(stringResource(R.string.music_settings_body)) }, modifier = Modifier.clickable { navController.navigate(MUSIC_ROUTE) })
                                ListItem(headlineContent = { Text(stringResource(R.string.progress_destination)) }, modifier = Modifier.clickable { navController.navigate(PROGRESS_ROUTE) })
                                ListItem(headlineContent = { Text(stringResource(R.string.routes_destination)) }, modifier = Modifier.clickable { navController.navigate(COMMUNITY_ROUTES_ROUTE) })
                                ListItem(headlineContent = { Text(stringResource(R.string.health_destination)) }, modifier = Modifier.clickable { navController.navigate(HEALTH_ROUTE) })
                                ListItem(headlineContent = { Text(stringResource(R.string.notifications_destination)) }, modifier = Modifier.clickable { navController.navigate(NOTIFICATIONS_ROUTE) })
                                ListItem(
                                    headlineContent = { Text(stringResource(R.string.push_notifications_setting)) },
                                    supportingContent = {
                                        Column {
                                            Text(stringResource(R.string.push_notifications_body))
                                            if (!pushPermissionGranted) {
                                                TextButton(onClick = {
                                                    integrationViewModel.trackPushPermissionPromptAction("settings", "enable")
                                                    requestNotificationPermission(forPush = true, forReminder = reminderEnabled)
                                                }) {
                                                    Text(stringResource(SocialR.string.social_notifications_permission_enable))
                                                }
                                            }
                                        }
                                    },
                                    trailingContent = {
                                        Switch(
                                            checked = integration.pushEnabled && pushPermissionGranted,
                                            onCheckedChange = { enabled ->
                                                if (!enabled) {
                                                    integrationViewModel.setPushEnabled(false)
                                                } else if (!pushPermissionGranted) {
                                                    requestNotificationPermission(forPush = true, forReminder = reminderEnabled)
                                                } else {
                                                    integrationViewModel.setPushEnabled(true)
                                                }
                                            },
                                        )
                                    },
                                )
                            },
                            onMessage = { message -> snackbar.showSnackbar(resources.getString(settingsMessageResource(message))) },
                        )
                    } else if (destination == TopLevelDestination.Social && accountId != null) {
                        SocialRoute(
                            accountId = accountId, localeTag = groupLocale,
                            inboxCount = NotificationPresentationPolicy.attentionCount(integration.notifications),
                            unitSystem = measurementUnitSystem,
                            onConditions = { selectTab(TopLevelDestination.Today.route) },
                            onCommunity = { navController.navigate(COMMUNITY_ROUTES_ROUTE) },
                            onNotifications = { navController.navigate(NOTIFICATIONS_ROUTE) { launchSingleTop = true } },
                            onOpenConnections = { source, adding -> navController.navigate(AppDetailRoutes.connections(source, adding)) },
                            onOpenGroup = { id, source, invitation -> navController.navigate(AppDetailRoutes.group(id, source, invitation)) },
                            onOpenInvitation = { navController.navigate(AppDetailRoutes.invitation(it)) },
                            onRoutesTabSelected = {},
                            onOpenSharedActivity = { navController.navigate(AppDetailRoutes.post(it)) },
                            onOpenSharedEvent = { id, source -> navController.navigate(AppDetailRoutes.event(id, source)) },
                            onOpenSharedProfile = { navController.navigate(AppDetailRoutes.profile(it.id)) },
                            onOpenLiveCheer = { navController.navigate(AppDetailRoutes.safety("live", it, "social_active_now")) },
                            communityRoutesContent = { routeImportRequest ->
                                RouteFinderHost(
                                    accountId, PlannerActivity.RUNNING, null, measurementUnitSystem, RouteFinderEntry.SOCIAL,
                                    onAccepted = { openRouteSetup(it) },
                                    onCancel = {}, embedded = true,
                                    bottomContentPadding = PrimaryBottomToolbarClearance,
                                    viewModel = hiltViewModel(key = "social_route_planner"), importRequest = routeImportRequest,
                                )
                            },
                            notificationAccessAvailable = pushPermissionGranted,
                            onEnableNotifications = { integrationViewModel.trackPushPermissionPromptAction("social", "enable"); requestNotificationPermission(forPush = true, forReminder = reminderEnabled) },
                            viewModel = sharedSocialViewModel,
                        )
                    } else {
                        FoundationScreen(destination, authState, authViewModel)
                    }
                }
            }
            composable(AppDetailRoutes.Connections) { entry ->
                ConnectionsDestination(
                    accountId = requireNotNull(accountId), localeTag = groupLocale,
                    entrySource = entry.arguments?.getString("source") ?: "deep_link",
                    startsAdding = entry.arguments?.getString("adding") == "true",
                    onOpenProfile = { navController.navigate(AppDetailRoutes.profile(it.id, "connections")) },
                    onOpenInvitation = { navController.navigate(AppDetailRoutes.invitation(it)) },
                    onOpenGroupInvitation = { id, invitation -> navController.navigate(AppDetailRoutes.group(id, "invitation", invitation)) },
                    onScanQr = { navController.navigate(CONNECTION_SCANNER_ROUTE) },
                    onMyQr = { navController.navigate(MY_QR_ROUTE) }, onBack = { navController.popAppDetail(entry) },
                )
            }
            composable(CONNECTION_SCANNER_ROUTE) { entry ->
                ConnectionScannerDestination(onCode = { code ->
                    navController.replaceAppDetail(entry, AppDetailRoutes.connectionProfile(code))
                }, onBack = { navController.popAppDetail(entry) })
            }
            composable(AppDetailRoutes.Post) { entry ->
                val socialViewModel = sharedSocialViewModel
                val activityViewModel: ActivityViewModel = hiltViewModel()
                SocialActivityDetailDestination(
                    accountId = requireNotNull(accountId), localeTag = groupLocale,
                    postId = entry.arguments?.getString("postId").orEmpty(),
                    onOpenGroupActivity = { navController.navigate(AppDetailRoutes.event(it, "activity_detail")) },
                    unitSystem = measurementUnitSystem, viewModel = socialViewModel, activityViewModel = activityViewModel,
                    onPublishRoute = { id, name -> integrationViewModel.publishSavedActivityRoute(id, name, "social_activity_detail") },
                    onOpenSharedProfile = { navController.navigate(AppDetailRoutes.profile(it.id, "activity_detail")) },
                    onBack = { navController.popAppDetail(entry) },
                )
            }
            composable(AppDetailRoutes.Event) { entry ->
                val socialViewModel: SocialViewModel = hiltViewModel()
                val eventId = entry.arguments?.getString("eventId").orEmpty()
                SocialActivityEventDestination(
                    accountId = requireNotNull(accountId), localeTag = groupLocale,
                    eventId = eventId, entrySource = entry.arguments?.getString("source") ?: "social_upcoming",
                    unitSystem = measurementUnitSystem, groupRun = sharedLiveGroupRun?.toSharedLiveRun(),
                    onOpenProfile = { person -> navController.navigate(AppDetailRoutes.profile(person.id, "group_activity_participants")) },
                    groupRunJoining = groupRunJoining, onToggleActivityLiveMap = { toggleActivityLiveMap(eventId) },
                    onStartActivity = { event ->
                        if (navController.currentBackStackEntry !== entry || !allowRecordingAccount()) return@SocialActivityEventDestination
                        if (hasActiveSession) {
                            recordingViewModel.attachGroupActivity(event.id, event.name)
                            recordingLaunch = recordingViewModel.state.value.launch
                        } else {
                            recordingLaunch = if (event.kind == "adhoc") recordingLaunch.copy(activityEventId=event.id,activityEventTitle=event.name,startImmediately=true) else event.recordingLaunch()
                            recordingLaunchCamera = null
                        }
                        openPreparedRecording()
                    },
                    viewModel = socialViewModel, onBack = { navController.popAppDetail(entry) },
                    coachContent={event -> com.plainstride.outbound.feature.safety.GroupCoachEntryAction(event,accountId,{id -> navController.navigate(groupCoachRoute(id))})},
                )
            }
            listOf(AppDetailRoutes.Profile, AppDetailRoutes.ConnectionProfile).forEach { route ->
                composable(route) { entry ->
                    val socialViewModel: SocialViewModel = hiltViewModel()
                    SocialProfileDestination(
                        accountId = requireNotNull(accountId), localeTag = groupLocale,
                        personId = entry.arguments?.getString("personId"), connectionCode = entry.arguments?.getString("code"),
                        entrySource = entry.arguments?.getString("source") ?: "connection_qr_code", viewModel = socialViewModel,
                        onOpenSharedActivity = { navController.navigate(AppDetailRoutes.post(it.id)) },
                        onBack = { navController.popAppDetail(entry) },
                    )
                }
            }
            composable(AppDetailRoutes.Group) { entry ->
                SocialGroupDestination(
                    photoViewModel = sharedSocialViewModel,
                    accountId = requireNotNull(accountId), localeTag = groupLocale,
                    groupId = entry.arguments?.getString("groupId").orEmpty(),
                    invitationId = entry.arguments?.getString("invitation")?.takeIf(String::isNotBlank),
                    entrySource = entry.arguments?.getString("source") ?: "deep_link", unitSystem = measurementUnitSystem,
                    onOpenEvent = { id, source -> navController.navigate(AppDetailRoutes.event(id, source)) },
                    onOpenProfile = { person, source -> navController.navigate(AppDetailRoutes.profile(person.id, source)) },
                    onBack = { navController.popAppDetail(entry) },
                )
            }
            composable(AppDetailRoutes.Invitation) { entry ->
                val socialViewModel: SocialViewModel = hiltViewModel()
                SocialInvitationDestination(
                    accountId = requireNotNull(accountId), localeTag = groupLocale,
                    invitationId = entry.arguments?.getString("id").orEmpty(), viewModel = socialViewModel,
                    onOpenGroup = { id, invitation -> navController.replaceAppDetail(entry, AppDetailRoutes.group(id, "invitation", invitation)) }, onBack = { navController.popAppDetail(entry) },
                )
            }
            composable(AppDetailRoutes.GroupInvite) { entry ->
                val socialViewModel: SocialViewModel = hiltViewModel()
                GroupInviteDestination(entry.arguments?.getString("token").orEmpty(), socialViewModel,
                    onResolved = { id -> navController.replaceAppDetail(entry, AppDetailRoutes.group(id, "group_invite")) }, onBack = { navController.popAppDetail(entry) })
            }
            composable(ASSISTANT_ROUTE) { entry ->
                // Reuse Today's shell-owned model, including its usable cached suggestion.
                val shellEntry = remember(entry) { navController.appShellEntryOrNull() }
                if (shellEntry == null) {
                    LaunchedEffect(entry) {
                        if (navController.currentBackStackEntry === entry) navController.navigateWithAppShell(ASSISTANT_ROUTE)
                    }
                    return@composable
                }
                val todayViewModel: TodayViewModel = hiltViewModel(shellEntry)
                remember(todayViewModel, accountId, groupLocale) {
                    accountId?.let { todayViewModel.configure(it, groupLocale, startupToday) }; true
                }
                val todayState by todayViewModel.state.collectAsStateWithLifecycle()
                AssistantRoute(
                    requireNotNull(accountId),
                    screen = assistantEntryDestination,
                    hasFocusedWorkout = todayState.primarySuggestion != null,
                    onClose = { navController.popAppDetail(entry) },
                    onNavigate = navigate@{ route ->
                        // Dismiss and route in one host-owned handoff. Ignore repeated
                        // taps from the outgoing assistant composition.
                        if (!navController.popAppDetail(entry)) return@navigate
                        val target = when (route) {
                            "today", "social", "me", "plan", MUSIC_ROUTE, ACTIVITY_HISTORY_ROUTE, HEALTH_ROUTE -> route
                            else -> TopLevelDestination.Me.route
                        }
                        integrationViewModel.trackAssistantDestinationOpened(target)
                        if (route == "settings") settingsRequest += 1
                        if (TopLevelDestination.entries.any { it.route == target }) {
                            selectTab(target)
                        } else {
                            navController.navigate(target) { launchSingleTop = true }
                        }
                    },
                    onPrepareActivity = prepare@{ sport, distanceMeters, durationSeconds ->
                        if (navController.currentBackStackEntry !== entry || !allowRecordingAccount()) return@prepare
                        if (!navController.popAppDetail(entry)) return@prepare
                        recordingLaunchCamera = null
                        val isBike = sport == VoiceSport.Bike
                        val goal = when {
                            distanceMeters != null -> RecordingGoal(RecordingGoalType.DISTANCE, targetDistanceMeters = distanceMeters)
                            durationSeconds != null -> RecordingGoal(RecordingGoalType.TIME, targetDurationSeconds = durationSeconds.toLong())
                            else -> RecordingGoal()
                        }
                        recordingLaunch = RecordingLaunchConfiguration(
                            activityKind = if (isBike) ActivityKind.CYCLING else ActivityKind.RUNNING,
                            goal = goal,
                            entrySource = "assistant",
                            gearId = integration.defaultGearId,
                        )
                        openPreparedRecording()
                    },
                    onActionApplied = { todayRefreshRequest += 1 },
                )
            }
            composable(MY_QR_ROUTE) { entry ->
                InvitationCodeRoute(
                    onBack = { navController.popAppDetail(entry) },
                    entrySource = "me_profile_card",
                    viewModel = rewardsViewModel,
                )
            }
            composable(
                AppDetailRoutes.Stretch,
                arguments = listOf(navArgument("source") { type = NavType.StringType; defaultValue = "standalone" }),
            ) { entry ->
                val stretchCoach: com.plainstride.outbound.feature.livecoach.LiveCoachViewModel = hiltViewModel()
                val stretchVoice by stretchCoach.selectedVoiceProfileId.collectAsStateWithLifecycle(initialValue = null)
                val source = if (entry.arguments?.getString("source") == "today") StretchEntryPoint.TODAY else StretchEntryPoint.STANDALONE
                StretchSessionRoute(
                    launch = StretchLaunchContext(entryPoint = source),
                    voiceProfileId = stretchVoice,
                    sessionKey = entry.id,
                    onDone = { navController.popAppDetail(entry) },
                    onEvent = { recordingViewModel.trackStretchEvent(it) },
                    fetchAudio = recordingViewModel::fetchStretchAudio,
                )
            }
            composable(RECORDING_ROUTE) { entry ->
                val sessionSnapshot by recordingViewModel.snapshot.collectAsStateWithLifecycle()
                if (!recordingAccountMatches(accountId, sessionSnapshot, activeRecordingAccountId)) {
                    LaunchedEffect(entry, sessionSnapshot.accountId, sessionSnapshot.status, accountId) {
                        if (navController.currentBackStackEntry === entry) {
                            allowRecordingAccount()
                            pendingRecording.clearPending()
                        }
                    }
                    return@composable
                }
                if (!pendingRecordingReady) return@composable
                val shellEntry = remember(entry) { navController.appShellEntryOrNull() }
                if (shellEntry == null) {
                    LaunchedEffect(entry) {
                        if (navController.currentBackStackEntry === entry) navController.navigateWithAppShell(RECORDING_ROUTE)
                    }
                    return@composable
                }
                val todayViewModel: TodayViewModel = hiltViewModel(shellEntry)
                remember(todayViewModel, accountId, groupLocale) {
                    accountId?.let { todayViewModel.configure(it, groupLocale, startupToday) }; true
                }
                if (pendingRecording.pending == null && !hasActiveSession && !recordingViewModel.state.value.startRequested) {
                    LaunchedEffect(entry) {
                        if (navController.popAppDetail(entry)) {
                            android.util.Log.w("PlainstrideNavigation", "restore_pending_recording missing_snapshot")
                            snackbar.showSnackbar(resources.getString(R.string.auth_generic_error))
                        }
                    }
                    return@composable
                }
                val recordingState by recordingViewModel.state.collectAsStateWithLifecycle()
                LaunchedEffect(todayViewModel, recordingState.startRequested) {
                    // Keep exact canonical validation live while waiting for permission/GPS.
                    if (!recordingState.startRequested) todayViewModel.state.collect { }
                }
                val groupVoiceModel: com.plainstride.outbound.feature.safety.LiveVoiceViewModel = hiltViewModel()
                val feedbackCoach: com.plainstride.outbound.feature.livecoach.LiveCoachViewModel = hiltViewModel()
                val coachFeedback by feedbackCoach.feedback.collectAsStateWithLifecycle()
                val coachAdvice by feedbackCoach.advice.collectAsStateWithLifecycle()
                val stretchVoice by feedbackCoach.selectedVoiceProfileId.collectAsStateWithLifecycle(initialValue = null)
                var groupCoachOverlay by rememberSaveable { mutableStateOf<String?>(null) }
                val recordingGroupEvent=sharedEventRoom?.takeIf { it.id==recordingState.launch.activityEventId } ?: groupSocialState.selectedEvent?.takeIf { it.id==recordingState.launch.activityEventId }
                RecordingRoute(
                    stretchVoiceProfileId = stretchVoice,
                    guidanceReport = coachFeedback.report,
                    coachingAdvice = coachAdvice,
                    selectedGuidanceFeedback = coachFeedback.selection,
                    onGuidanceFeedbackSelect = feedbackCoach::selectFeedback,
                    onGuidanceFeedbackSubmit = feedbackCoach::submitFeedback,
                    routeGuidanceContent = { snapshot, route, units, onDirectionsResult ->
                        LaunchedEffect(snapshot.sessionId, route.id) { recordingViewModel.trackRouteGuidanceDisplayed() }
                        com.plainstride.outbound.feature.community.LiveRouteGuidanceCard(snapshot, route, units, onDirectionsResult)
                    },
                    viewModel = recordingViewModel,
                    accountId = requireNotNull(accountId) { "Authenticated session is missing its account identifier." },
                    launch = recordingLaunch,
                    initialMapCamera = recordingLaunchCamera,
                    onPrepareActivityStart = {
                        voicePreparation.preparation.activityWillStart(recordingViewModel.state.value.launch.voiceGuideEnabled)
                    },
                    allowActivityStart = {
                        val pending = pendingRecording.pending
                        when {
                            hasActiveSession || recordingState.startRequested -> true
                            pending == null -> false
                            pending.expectedSuggestion != null -> todayViewModel.canLaunch(pending.expectedSuggestion)
                            pending.launch.entrySource == "today_planned" -> false
                            else -> true
                        }
                    },
                    onIdleLaunchChanged = pendingRecording::update,
                    onActivityStarted = {
                        pendingRecording.takeWorkoutStartSource()?.let(todayViewModel::trackWorkoutStarted)
                        scope.launch { pendingRecording.clearPending() }
                    },
                    isOffline = connectivityState.isOffline,
                    unitSystem = measurementUnitSystem,
                    weightKilograms = integration.weightKilograms,
                    onSavedSideEffects = { review -> suppressRecordingRecovery = true; healthViewModel.export(review) },
                    onOpenAssistant = {
                        if (navController.currentBackStackEntry !== entry) return@RecordingRoute
                        assistantEntryDestination = "recording"
                        integrationViewModel.trackAssistantOpened("today", "live_session")
                        navController.navigateWithAppShell(ASSISTANT_ROUTE)
                    },
                    onCheerMeOn = { cheerPickerVisible = true },
                    cheerSelectedName = integration.connections.firstOrNull { it.id in selectedCheerIdSet }?.displayName,
                    cheerSelectedCount = selectedCheerIdSet.size,
                    liveSharingEnabled = activeCheerShare?.status == "active",
                    onSaved = { review: RecordedActivityReview, photoAlbumExport: ActivityPhotoAlbumExportResult? ->
                        if (navController.currentBackStackEntry !== entry) return@RecordingRoute
                        recordingLaunchCamera = null
                        scope.launch { pendingRecording.clearPending() }
                        val photoMessage = when (photoAlbumExport) {
                            ActivityPhotoAlbumExportResult.SAVED -> R.string.photo_album_saved
                            ActivityPhotoAlbumExportResult.PERMISSION_DENIED -> R.string.photo_album_permission_denied
                            ActivityPhotoAlbumExportResult.FAILED -> R.string.photo_album_save_failed
                            ActivityPhotoAlbumExportResult.ALREADY_SAVED, null -> null
                        }
                        photoMessage?.let { message ->
                            scope.launch { snackbar.showSnackbar(resources.getString(message)) }
                        }
                        selectTab(TopLevelDestination.Me.route)
                        appReviewOpportunity = android.os.SystemClock.elapsedRealtimeNanos()
                    },
                    onExit = {
                        if (navController.currentBackStackEntry !== entry) return@RecordingRoute
                        recordingLaunchCamera = null
                        scope.launch { pendingRecording.clearPending() }
                        suppressRecordingRecovery = true
                        selectTab(TopLevelDestination.Today.route)
                    },
                    groupRun=sharedLiveGroupRun?.toSharedLiveRun(),
                    groupRunJoining=groupRunJoining,
                    voiceParticipants=groupVoiceModel.rooms.values.flatMap { it.participants }.distinctBy { it.id }.map { com.plainstride.outbound.core.model.activity.GroupActivityPerson(it.id,it.displayName,it.avatarUrl) },
                    speakingParticipantId=groupVoiceModel.speaking?.sender?.id,
                    selectedVoiceParticipantId=groupVoiceModel.selectedParticipant?.id,
                    voiceBusy=groupVoiceModel.busy,
                    onParticipantSelected={ groupVoiceModel.selectParticipant(com.plainstride.outbound.feature.safety.VoicePerson(it.id,it.displayName,avatarUrl=it.avatarUrl)) },
                    onSpeakingPromoted=groupVoiceModel::trackSpeakingPromotion,
                    cameraVoiceContent={ com.plainstride.outbound.feature.safety.LiveVoiceControls(groupVoiceModel,sessionSnapshot.liveVoiceGuideEnabled ?: recordingState.launch.voiceGuideEnabled,showActions=false) },
                    cameraVoiceActions={ com.plainstride.outbound.feature.safety.LiveVoiceControls(groupVoiceModel,showCard=false,floatingActions=true) },
                    participantVoiceActions={ onFocus -> Column {
                        com.plainstride.outbound.feature.safety.GroupVoiceActions(groupVoiceModel,voiceEnabled=sessionSnapshot.liveVoiceGuideEnabled ?: recordingState.launch.voiceGuideEnabled,onParticipantChosen={ onFocus(com.plainstride.outbound.core.model.activity.GroupActivityPerson(it.id,it.displayName,it.avatarUrl)) })
                        GroupCoachAppEntry(recordingState.launch.activityEventId,recordingGroupEvent,accountId,{groupCoachOverlay=it})
                    } },
                    postSaveRecap = { activity, shareVisible, content ->
                        PostWorkoutWeighInRecap(
                            activity = activity,
                            viewModel = weightJournalViewModel,
                            metric = measurementUnitSystem == MeasurementUnitSystem.metric,
                            obscured = shareVisible || groupCoachOverlay != null,
                            readMotivation = todayViewModel::readCurrentPrimaryMotivation,
                            content = content,
                        )
                    },
                    postSaveGroupCoachContent={ GroupCoachAppEntry(recordingState.launch.activityEventId,recordingGroupEvent,accountId,{id ->
                        groupCoachOverlay=null
                        recordingLaunchCamera=null
                        suppressRecordingRecovery=true
                        scope.launch {pendingRecording.clearPending()}
                        navController.replaceAppDetail(entry,groupCoachRoute(id))
                    },continueCoaching=true) },
                    participantVoiceContent={
                        com.plainstride.outbound.feature.safety.LiveVoiceControls(groupVoiceModel,sessionSnapshot.liveVoiceGuideEnabled ?: recordingState.launch.voiceGuideEnabled,showActions=false,useParticipantCards=true) { person ->
                            com.plainstride.outbound.feature.safety.ParticipantLocationDetails(person.id,sharedLiveGroupRun?.takeIf { it.activityEventId==recordingState.launch.activityEventId })
                        }
                    },
                    onToggleActivityLiveMap={recordingViewModel.state.value.launch.activityEventId?.let(toggleActivityLiveMap)},
                    onStopActivityLiveMap=stopActivityLiveMap,
                    sessionEffect = { snapshot, liveLaunch ->
                        LiveCoachRecordingEffect(liveLaunch, measurementUnitSystem, feedbackCoach)
                        RecordingSafetyEffect(
                            snapshot,
                            liveLaunch.activityEventId,
                            voiceEnabled = snapshot.liveVoiceGuideEnabled ?: liveLaunch.voiceGuideEnabled,
                            cheerRecipientRoster = integration.cheerRecipientRoster,
                            voiceModel = groupVoiceModel,
                            renderVoiceContent = false,
                            coachMode = groupCoachOverlay != null,
                        )
                    },
                    saveActivityPhotosToAlbum = settingsState.preferences.saveActivityPhotosToAlbum,
                    onPhotoAlbumPermissionDenied = {
                        settingsViewModel.setSaveActivityPhotosToAlbum(false, showMessage = false)
                    },
                )
                groupCoachOverlay?.takeIf { it==recordingState.launch.activityEventId }?.let { eventId ->
                    androidx.compose.ui.window.Dialog(onDismissRequest={groupCoachOverlay=null},properties=androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth=false)) {
                        com.plainstride.outbound.feature.safety.GroupCoachScreen(eventId,accountId,{groupCoachOverlay=null},onBackToWorkout={groupCoachOverlay=null},entrySource="recording",
                            voiceModel=groupVoiceModel,manageVoiceLifecycle=false,voiceEnabled=sessionSnapshot.liveVoiceGuideEnabled ?: recordingState.launch.voiceGuideEnabled)
                    }
                }
            }
            composable(ACTIVITY_HISTORY_ROUTE) { entry ->
                ActivityHistoryRoute(
                    accountId = requireNotNull(accountId), unitSystem = measurementUnitSystem,
                    onOpenActivity = { navController.navigate(AppDetailRoutes.activity(it, "history")) },
                    onBack = { navController.popAppDetail(entry) },
                    onMessage = { message -> scope.launch { snackbar.showSnackbar(resources.getString(activityMessageResource(message))) }; Unit },
                )
            }
            composable(AppDetailRoutes.Activity) { entry ->
                ActivityDetailDestination(
                    accountId = requireNotNull(accountId), activityId = entry.arguments?.getString("id").orEmpty(),
                    entrySource = entry.arguments?.getString("source") ?: "deep_link", unitSystem = measurementUnitSystem,
                    weightKilograms = integration.weightKilograms, onBack = { navController.popAppDetail(entry) },
                    onMessage = { message -> scope.launch { snackbar.showSnackbar(resources.getString(activityMessageResource(message))) }; Unit },
                    onPublishRoute = { id, name -> integrationViewModel.publishSavedActivityRoute(id, name) },
                    onOpenGroupActivity = { navController.navigate(AppDetailRoutes.event(it, "activity_detail")) },
                )
            }
            composable(MUSIC_ROUTE) { entry -> MusicRoute(onClose = { navController.popAppDetail(entry) }) }
            composable(PROGRESS_ROUTE) {
                val progress = integration.progress.copy(
                    unitSystem = if (measurementUnitSystem == MeasurementUnitSystem.metric) ProgressUnitSystem.METRIC else ProgressUnitSystem.IMPERIAL,
                )
                ProgressRoute(
                    progress,
                    onAnalyticsEvent = integrationViewModel::trackProgressEvent,
                    onRefresh = integrationViewModel::refreshStatistics,
                    weightHistoryLink = if (weightJournalAvailable) ({
                        WeightHistoryLink { navController.navigate(WEIGHT_HISTORY_ROUTE) { launchSingleTop = true } }
                    }) else null,
                )
            }
            composable(WEIGHT_HISTORY_ROUTE) { entry ->
                if (weightAccount.accountId == accountId) {
                    WeightHistoryScreen(
                        viewModel = weightJournalViewModel,
                        metric = measurementUnitSystem == MeasurementUnitSystem.metric,
                        onBack = { navController.popAppDetail(entry) },
                    )
                }
            }
            composable(AppDetailRoutes.RouteLibrary, arguments = listOf(
                navArgument("selection") { type = NavType.BoolType; defaultValue = false },
                navArgument("activity") { type = NavType.StringType; defaultValue = PlannerActivity.RUNNING.name },
                navArgument("distance") { type = NavType.StringType; defaultValue = "0" },
            )) { entry ->
                val selectingRouteForToday = entry.arguments?.getBoolean("selection") == true
                val plannerActivityContext = entry.arguments?.getString("activity") ?: PlannerActivity.RUNNING.name
                val plannerDistanceContext = entry.arguments?.getString("distance")?.toDoubleOrNull()?.takeIf { it.isFinite() && it > 0 }
                val owner = requireNotNull(accountId)
                val sport = PlannerActivity.entries.firstOrNull { it.name == plannerActivityContext } ?: PlannerActivity.RUNNING
                val closeRouteSelection = {
                    if (navController.popAppDetail(entry)) integrationViewModel.clearCommunityRoute()
                }
                val initial = todayPlannedRoute?.copy(reverse = todayRouteReversed) ?: todaySelectedRoute?.let { route ->
                    com.plainstride.outbound.feature.community.planning.asPlannerCandidateForHost(route)?.let {
                        AcceptedPlannerRoute(owner, it, todayRouteReversed)
                    }
                }
                var exploring by rememberSaveable { mutableStateOf(false) }
                Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    if (selectingRouteForToday || exploring) {
                        RouteFinderHost(
                            owner, sport, plannerDistanceContext, measurementUnitSystem,
                            entry = if (selectingRouteForToday) RouteFinderEntry.TODAY else RouteFinderEntry.SAVED_LIBRARY,
                            initialAccepted = initial.takeIf { selectingRouteForToday },
                            onAccepted = { accepted ->
                                if (navController.currentBackStackEntry !== entry || accepted.accountId != owner) false
                                else if (!selectingRouteForToday) openRouteSetup(accepted)
                                else commitRouteSelection(null, accepted, accepted.reverse).also {
                                    if (it) closeRouteSelection()
                                }
                            },
                            onCancel = { if (exploring) exploring = false else closeRouteSelection() },
                        )
                    } else {
                        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
                            FindRoutesContent(
                                owner, null, measurementUnitSystem, RouteFinderEntry.SAVED_LIBRARY,
                                onClose = closeRouteSelection, initialFilter = RouteFindFilter.SAVED, onExplore = { exploring = true },
                                onUse = { accepted ->
                                    navController.currentBackStackEntry === entry && openRouteSetup(accepted)
                                },
                            )
                        }
                    }
                }
            }
            composable(AppDetailRoutes.Route, arguments = listOf(
                navArgument("selection") { type = NavType.BoolType; defaultValue = false },
            )) { entry ->
                val selectingRouteForToday = entry.arguments?.getBoolean("selection") == true
                CommunityRouteDetailDestination(
                    accountId = requireNotNull(accountId), routeId = entry.arguments?.getString("routeId").orEmpty(),
                    unitSystem = measurementUnitSystem,
                    selectionMode = selectingRouteForToday,
                    initialReverse = todayRouteReversed && (todaySelectedRoute?.id == entry.arguments?.getString("routeId") || todayPlannedRoute?.candidate?.id == entry.arguments?.getString("routeId")),
                    onFollow = { route, reverse ->
                        if (navController.currentBackStackEntry !== entry) return@CommunityRouteDetailDestination
                        if (!commitRouteSelection(route, null, reverse)) return@CommunityRouteDetailDestination
                        integrationViewModel.clearCommunityRoute()
                        integrationViewModel.trackTodayRouteSelected(route)
                        if (reverse) integrationViewModel.trackTodayRouteDirection(true)
                        selectTab(TopLevelDestination.Today.route)
                    },
                    onBack = { navController.popAppDetail(entry) }, onChanged = { integrationViewModel.refreshRoutes() },
                    onImportedDelete = integrationViewModel::trackImportedRouteDeleted,
                )
            }
            composable(SAFETY_ROUTE) { entry -> SafetyRoute(connections = integration.connections, accountId = accountId, unitSystem = measurementUnitSystem) }
            composable(GROUP_COACH_ROUTE) { entry ->
                com.plainstride.outbound.feature.safety.GroupCoachScreen(entry.arguments?.getString("eventId").orEmpty(),accountId,{navController.popAppDetail(entry)})
            }
            composable(TODAY_JOIN_GROUP_ROUTE) { entry ->
                com.plainstride.outbound.feature.safety.JoinGroupRunScreen(
                    onBack={navController.popAppDetail(entry)},onInvite={pendingActivityInvite=it},
                    onScannerOpened={ sharedSocialViewModel.trackGroupRunScannerOpened() })
            }
            composable(TODAY_RUN_TOGETHER_ROUTE) { entry ->
                RunTogetherDirectInviteRoute(
                    accountId = accountId,
                    onBack = { navController.popAppDetail(entry) },
                    preferredEventId = selectedTodayRecordingEvent?.takeIf { it.kind != "adhoc" }?.id,
                    onPlanLater = { planningGroupRun = true },
                    onOpenParticipants = { id -> navController.navigate(AppDetailRoutes.event(id, "run_together_setup")) },
                    coachContent={event -> com.plainstride.outbound.feature.safety.GroupCoachEntryAction(event,accountId,{id -> navController.navigate(groupCoachRoute(id))})},
                )
            }
            composable(AppDetailRoutes.Safety) { entry ->
                SafetyRoute(targetId = entry.arguments?.getString("id"), targetKind = entry.arguments?.getString("kind") ?: "live",
                    connections = integration.connections, accountId = accountId, unitSystem = measurementUnitSystem,
                    liveCheerEntrySource = entry.arguments?.getString("source") ?: "notification", onBack = { navController.popAppDetail(entry) })
            }
            composable(TRUSTED_CONTACTS_ROUTE) { entry ->
                TrustedContactsSettingsScreen(
                    connections = integration.connections,
                    trustedContacts = trustedContacts,
                    sharesWithTrustedContactsByDefault = sharesWithTrustedContactsByDefault,
                    onTrustedChange = cheerPickerViewModel::setTrusted,
                    onDefaultSharingChange = cheerPickerViewModel::setSharesWithTrustedContactsByDefault,
                    onBack = { navController.popAppDetail(entry) },
                    onOpenConnections = {
                        navController.navigate(AppDetailRoutes.connections("trusted_contacts")) { launchSingleTop = true }
                    },
                )
            }
            composable(HEALTH_ROUTE) { entry -> HealthDestination(healthPermissions, healthViewModel::refresh, { navController.popAppDetail(entry) }, healthViewModel::recordEducationEvent) }
            composable(NOTIFICATIONS_ROUTE) { entry ->
                LaunchedEffect(Unit) { integrationViewModel.openInbox() }
                NotificationInbox(integration.notifications, onBack = { navController.popAppDetail(entry) }) { item ->
                    integrationViewModel.openNotification(item)
                    val route = notificationRoute(item)
                    navController.navigate(route) { launchSingleTop = true }
                }
            }
            composable(AppDetailRoutes.Notification) { entry ->
                NotificationDestination(requireNotNull(accountId), requireNotNull(entry.arguments?.getString("id")), onBack = { navController.popAppDetail(entry) })
            }
            composable(REWARDS_ROUTE) { entry ->
                if (rewardsCenterEnabled) {
                    RewardsRoute(onBack = { navController.popAppDetail(entry) }, onRedeem = { navController.navigate(REWARD_REDEMPTION_ROUTE) }, viewModel = rewardsViewModel)
                } else {
                    LaunchedEffect(Unit) { navController.popAppDetail(entry) }
                }
            }
            composable(REWARD_REDEMPTION_ROUTE) { entry ->
                if (rewardsCenterEnabled) {
                    RewardRedemptionRoute(onBack = { navController.popAppDetail(entry) }, viewModel = rewardsViewModel)
                } else {
                    LaunchedEffect(Unit) { navController.popAppDetail(entry) }
                }
            }
            composable(INVITATION_CODE_ROUTE) { entry ->
                InvitationCodeRoute(
                    onBack = { navController.popAppDetail(entry) },
                    entrySource = "me_invitation_code",
                    viewModel = rewardsViewModel,
                )
            }
            composable(PLUS_ROUTE) { entry -> PlusRoute(onBack = { navController.popAppDetail(entry) }, viewModel = rewardsViewModel) }
        }
        }
        if (cheerPickerVisible) {
            CheerInvitationPickerDialog(
                connections = integration.connections,
                trustedContacts = trustedContacts,
                currentSelection = selectedCheerIds.toSet(),
                onDismiss = { cheerPickerVisible = false },
                onSetUpTrustedContacts = {
                    cheerPickerVisible = false
                    navController.navigate(TRUSTED_CONTACTS_ROUTE)
                },
                onDone = { ids ->
                    scope.launch {
                        if (cheerPickerViewModel.configureCheerRecipients(ids)) cheerPickerVisible = false
                        else {
                            cheerPickerVisible = false
                            snackbar.showSnackbar(resources.getString(com.plainstride.outbound.feature.safety.R.string.live_cheer_invitation_failed))
                        }
                    }
                },
            )
        }
        planBuilderSource?.let { source ->
        Dialog(
            onDismissRequest = {},
            properties = DialogProperties(
                usePlatformDefaultWidth = false,
                dismissOnBackPress = false,
                dismissOnClickOutside = false,
            ),
        ) {
            Surface(Modifier.fillMaxSize()) {
                OnboardingRoute(
                    source = source,
                    usesMetric = measurementUnitSystem == MeasurementUnitSystem.metric,
                    onComplete = {
                        planBuilderSource = null
                        todayRefreshRequest += 1
                    },
                    onMessage = { effect ->
                        val message = when (effect) {
                            OnboardingEffect.IdentityUnavailable -> R.string.onboarding_identity_unavailable
                            OnboardingEffect.HealthUnavailable -> R.string.onboarding_health_unavailable
                            OnboardingEffect.ProfileUnavailable -> R.string.onboarding_save_unavailable
                            OnboardingEffect.DailyAvailabilityConflict -> com.plainstride.outbound.core.designsystem.R.string.event_flex_daily_conflict
                            OnboardingEffect.RunningScheduleConflict -> OnboardingR.string.planning_running_schedule_conflict
                            OnboardingEffect.ProgrammeTimelineConflict -> OnboardingR.string.planning_programme_timeline_conflict
                            OnboardingEffect.ProgrammeConstraintsConflict -> OnboardingR.string.planning_programme_constraints_conflict
                            OnboardingEffect.GoalTimelineUnrealistic -> OnboardingR.string.planning_goal_timeline_unrealistic
                    OnboardingEffect.PlanCreationUnavailable -> OnboardingR.string.plan_builder_create_error
                            OnboardingEffect.SkipUnavailable -> OnboardingR.string.plan_builder_skip_error
                            OnboardingEffect.Completed, OnboardingEffect.FailedOpen -> return@OnboardingRoute
                        }
                        android.widget.Toast.makeText(
                            context,
                            resources.getString(message),
                            android.widget.Toast.LENGTH_SHORT,
                        ).show()
                    },
                )
            }
        }
        }
    }
    if (planningGroupRun) {
        com.plainstride.outbound.feature.social.GroupActivityComposer(
            close = { planningGroupRun = false },
            routePicker = chooseGroupEventRoute,
            unitSystem = measurementUnitSystem,
            routeSaved = { sharedSocialViewModel.trackGroupEventRouteSaved(it, linkedGroup = false) },
            locationSelected = sharedSocialViewModel::trackGroupActivityLocation,
            mapOpened = sharedSocialViewModel::trackGroupActivityMapOpened,
            create = { body, completed -> sharedSocialViewModel.createPlannedActivity(body, completed) { event ->
                planningGroupRun=false
                navController.navigate(AppDetailRoutes.event(event.id,"run_together_planned"))
            } },
        )
    }
    if (showsTodayWeighIn && currentRoute == TopLevelDestination.Today.route && weightJournalAvailable) {
        TodayWeighInSheet(
            viewModel = weightJournalViewModel,
            metric = measurementUnitSystem == MeasurementUnitSystem.metric,
            onDismiss = { showsTodayWeighIn = false },
        )
    }
    if (addShoeSheetVisible) {
        AddShoeSheet(
            units = if (measurementUnitSystem == MeasurementUnitSystem.metric) ProgressUnitSystem.METRIC else ProgressUnitSystem.IMPERIAL,
            onDismiss = { addShoeSheetVisible = false },
            onAdd = { shoe: NewShoe -> integrationViewModel.addGearShoe(shoe); addShoeSheetVisible = false },
        )
    }
    // One fixed invitation per dialog; a later link waits until this review ends.
    LaunchedEffect(pendingActivityInvite, presentedActivityInvite) {
        if (presentedActivityInvite == null) presentedActivityInvite = pendingActivityInvite
    }
    presentedActivityInvite?.let { reviewedInvite ->
        var invitationContext by remember(reviewedInvite, accountId) { mutableStateOf<com.plainstride.outbound.feature.social.EventInvitationContext?>(null) }
        var invitationLoading by remember(reviewedInvite, accountId) { mutableStateOf(true) }
        var invitationFailed by remember(reviewedInvite, accountId) { mutableStateOf(false) }
        LaunchedEffect(reviewedInvite, accountId) {
            integrationViewModel.trackRunInvitationReviewOpened()
            invitationLoading = true
            val result = recordingSafetyViewModel.coordinator.invitationContext(reviewedInvite)
            invitationContext = result.getOrNull()
            invitationFailed = result.isFailure
            invitationLoading = false
        }
        AlertDialog(
            onDismissRequest={
                if(!activityInviteSubmitting) {
                    if(pendingActivityInvite==reviewedInvite)pendingActivityInvite=null
                    presentedActivityInvite=null
                }
            },
            title={Text(stringResource(com.plainstride.outbound.feature.safety.R.string.run_together_invited))},
            text={Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                invitationContext?.review?.let { review ->
                    Text(review.title, style = MaterialTheme.typography.titleMedium)
                    val date = runCatching { java.time.Instant.parse(review.startsAt) }.getOrNull()
                    Text(date?.let { java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM, java.text.DateFormat.SHORT).format(java.util.Date.from(it)) } ?: review.startsAt)
                    review.groupName?.let { Text(it) }
                }
                if (invitationLoading) CircularProgressIndicator()
                if (invitationFailed) Text(stringResource(com.plainstride.outbound.feature.safety.R.string.run_together_join_error))
                Text(stringResource(if (invitationContext?.scope == "series") SocialR.string.activity_share_series_consent else com.plainstride.outbound.feature.safety.R.string.run_together_consent))
                com.plainstride.outbound.feature.social.activityEventInvitationToken(reviewedInvite)?.let { token ->
                    TextButton({
                        context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("https://plainstride.ai/runs/$token")))
                        if (pendingActivityInvite == reviewedInvite) pendingActivityInvite = null
                        presentedActivityInvite = null
                    }, enabled = !activityInviteSubmitting) { Text(stringResource(if (invitationContext?.scope == "series") SocialR.string.activity_share_browser else SocialR.string.activity_share_open_browser)) }
                }
            }},
            confirmButton={TextButton(enabled=!invitationLoading&&!invitationFailed&&!activityInviteSubmitting&&!groupRunJoining,onClick={
                activityInviteSubmitting=true
                val invitationOwner = navController.currentBackStackEntry
                val invitationAccount = accountId
                // UI ownership survives the suspending network adapter, including
                // test frame interceptors that can resume on a callback thread.
                scope.launch(kotlinx.coroutines.Dispatchers.Main.immediate) {
                    try {
                        val result=recordingSafetyViewModel.coordinator.acceptEventInvite(reviewedInvite, invitationContext?.review, rsvpOnly = invitationContext?.scope == "series")
                        if(result.isSuccess) {
                            if(pendingActivityInvite==reviewedInvite)pendingActivityInvite=null
                            presentedActivityInvite=null
                            val joinedEvent = recordingSafetyViewModel.coordinator.eventRoom.value
                            if (joinedEvent?.kind == "scheduled" && navController.currentBackStackEntry === invitationOwner && currentRouteAccount == invitationAccount) {
                                val liveAccount = when (val session = authViewModel.state.value.session) {
                                    is SessionState.SignedIn -> session.accountId
                                    is SessionState.Refreshing -> session.accountId
                                    else -> null
                                }
                                if (liveAccount == invitationAccount) {
                                    navController.navigate(AppDetailRoutes.event(joinedEvent.id, "activity_invitation")) { launchSingleTop = true }
                                }
                            } else if (recordingViewModel.snapshot.value.status == com.plainstride.outbound.feature.recording.RecordingStatus.IDLE && joinedEvent?.kind == "adhoc") {
                                selectTab(TopLevelDestination.Today.route)
                            }
                            integrationViewModel.refreshSocialState("foreground")
                        } else snackbar.showSnackbar(resources.getString(com.plainstride.outbound.feature.safety.R.string.run_together_join_error))
                    } finally {activityInviteSubmitting=false}
                }
            }){Text(stringResource(if(activityInviteSubmitting)com.plainstride.outbound.feature.safety.R.string.run_together_joining else if(invitationContext?.scope == "series") SocialR.string.social_join else com.plainstride.outbound.feature.safety.R.string.run_together_join_and_share))}},
            dismissButton={TextButton(enabled=!activityInviteSubmitting,onClick={
                if(pendingActivityInvite==reviewedInvite)pendingActivityInvite=null
                presentedActivityInvite=null
            }){Text(stringResource(com.plainstride.outbound.feature.safety.R.string.run_together_decline))}},
        )
    }
    if (showNotificationPermissionPrimer) AlertDialog(
        onDismissRequest = {
            integrationViewModel.trackPushPermissionPromptAction("authenticated_entry", "not_now")
            showNotificationPermissionPrimer = false
        },
        title = { Text(stringResource(SocialR.string.social_notifications_permission_primer_title)) },
        text = { Text(stringResource(SocialR.string.social_notifications_permission_body)) },
        confirmButton = {
            TextButton(onClick = {
                integrationViewModel.trackPushPermissionPromptAction("authenticated_entry", "enable")
                showNotificationPermissionPrimer = false
                requestNotificationPermission(forPush = true, forReminder = reminderEnabled)
            }) { Text(stringResource(SocialR.string.social_notifications_permission_enable)) }
        },
        dismissButton = {
            TextButton(onClick = {
                integrationViewModel.trackPushPermissionPromptAction("authenticated_entry", "not_now")
                showNotificationPermissionPrimer = false
            }) { Text(stringResource(SocialR.string.social_notifications_permission_not_now)) }
        },
    )
    AppReviewRequestHost(
        opportunity = appReviewOpportunity,
        safe = { token -> appReviewOpportunity == token && accountId != null &&
            navController.currentBackStackEntry?.destination?.route == APP_SHELL_ROUTE &&
            selectedTab == TopLevelDestination.Me.route && meOverviewClear && activeRecordingViewModel.activeAccountId.value == null &&
            recordingViewModel.snapshot.value.status == com.plainstride.outbound.feature.recording.RecordingStatus.IDLE &&
            !recordingViewModel.state.value.startRequested && pendingRecording.pending == null &&
            todayStartJob?.isActive != true && !cheerPickerVisible && !addShoeSheetVisible &&
            !showNotificationPermissionPrimer && !authState.confirmDeletion &&
            pendingActivityInvite == null && presentedActivityInvite == null &&
            !planningGroupRun && recordingSafetyViewModel.coordinator.mapConsent.value == null },
        onFinished = { token -> if (appReviewOpportunity == token) appReviewOpportunity = null },
    )
    if (authState.confirmDeletion) AlertDialog(
        onDismissRequest = authViewModel::cancelDeletion,
        title = { Text(stringResource(R.string.delete_account_title)) },
        text = { Text(stringResource(R.string.delete_account_body)) },
        confirmButton = { TextButton(onClick = { authViewModel.deleteAccount(context) }) { Text(stringResource(R.string.delete_account_confirm)) } },
        dismissButton = { TextButton(onClick = authViewModel::cancelDeletion) { Text(stringResource(R.string.cancel)) } },
    )
    val foreground by lifecycleOwner.lifecycle.currentStateFlow.collectAsState()
    val destinationLifecycle = backStackEntry?.lifecycle?.currentStateFlow?.collectAsState()?.value
    val groupInviteEntry = backStackEntry?.takeIf {
        it.destination.route == AppDetailRoutes.Group && !it.arguments?.getString("invitation").isNullOrBlank()
    }
    val reviewingGroupInvite = if (groupInviteEntry != null) {
        val groupOwner: SocialViewModel = hiltViewModel(groupInviteEntry)
        val groupState by groupOwner.state.collectAsStateWithLifecycle()
        groupState.selectedGroupDetail?.invitationPreview != false || groupState.groupInvitationResponding
    } else false
    val protectedDestination = when (backStackEntry?.destination?.route) {
        CONNECTION_SCANNER_ROUTE, TODAY_JOIN_GROUP_ROUTE, TODAY_RUN_TOGETHER_ROUTE,
        AppDetailRoutes.Invitation, AppDetailRoutes.GroupInvite, RECORDING_ROUTE -> true
        AppDetailRoutes.Event -> backStackEntry?.arguments?.getString("source") == "activity_invitation"
        AppDetailRoutes.Group -> reviewingGroupInvite
        else -> false
    }
    val showingAcceptedRun = currentRoute == TopLevelDestination.Today.route && todayGroupEvent?.kind == "adhoc"
    val canPresentSharedRoute = foreground == Lifecycle.State.RESUMED && destinationLifecycle == Lifecycle.State.RESUMED &&
        !protectedDestination && !showingAcceptedRun && navigationUri == null && connectionCode == null && groupInviteToken == null &&
        pendingActivityInvite == null && presentedActivityInvite == null && !activityInviteSubmitting &&
        !groupRunJoining && mapConsent == null && !showNotificationPermissionPrimer && !authState.confirmDeletion &&
        !cheerPickerVisible && !planningGroupRun && !addShoeSheetVisible && planBuilderSource == null &&
        pendingRecordingReady && activeRecordingAccountId == null &&
        !sharedRouteRecordingBusy && todayStartJob?.isActive != true
    val preview by sharedRoutes.preview.collectAsStateWithLifecycle()
    val canPresentLatest by rememberUpdatedState(canPresentSharedRoute)
    preview?.takeIf { canPresentSharedRoute && it.owner.accountId == accountId && sharedRoutes.owns(it) }?.let { arrival ->
        key(arrival.id) {
            var opening by remember { mutableStateOf(false) }
            SharedRouteDialog(
                preview = arrival,
                openingWorkout = opening,
                units = measurementUnitSystem,
                onShown = { sharedRoutes.shown(arrival) },
                onClose = { sharedRoutes.close(arrival) },
                onSave = { if (canPresentLatest) sharedRoutes.save(arrival) },
                onStartChanged = { sharedRoutes.updateStart(arrival, it) },
                onChooseStart = { if (canPresentLatest) sharedRoutes.chooseStart(arrival) },
                onRetry = { if (canPresentLatest) sharedRoutes.retry(arrival) },
                onPinTipShown = { sharedRoutes.pinTipShown(arrival) },
                onDismissPinTip = { sharedRoutes.dismissPinTip(arrival) },
                onUse = use@{
                    val canUse = {
                        canPresentLatest && sharedRoutes.owns(arrival) &&
                            activeRecordingViewModel.activeAccountId.value == null &&
                            recordingViewModel.snapshot.value.status == com.plainstride.outbound.feature.recording.RecordingStatus.IDLE &&
                            recordingViewModel.state.value.countdown == null && !recordingViewModel.state.value.startRequested
                    }
                    if (opening || !arrival.saved || !canUse()) return@use
                    val ready = arrival.content as? SharedRouteContent.Ready ?: return@use
                    val candidate = asPlannerCandidateForHost(ready.route) ?: return@use
                    opening = true
                    if (!openRouteSetup(AcceptedPlannerRoute(arrival.owner.accountId, candidate, false), canUse, fromShare = true) { opened ->
                            opening = false
                            if (opened) {
                                sharedRoutes.used(arrival)
                                sharedRoutes.close(arrival)
                            }
                        }) {
                        opening = false
                    }
                },
            )
        }
    }
    }
    }
}

@Composable
internal fun ConnectivityBanner(state: ConnectivityUiState, modifier: Modifier = Modifier, onRetry: () -> Unit = {}) {
    if (!state.isOffline && !state.hasRejectedWorkout) return
    val message = stringResource(if (state.hasRejectedWorkout) R.string.connectivity_workout_conflict else R.string.connectivity_offline)
    val accessibilityLabel = stringResource(if (state.hasRejectedWorkout) R.string.connectivity_workout_conflict else R.string.connectivity_offline_accessibility)
    Surface(
        modifier = modifier.semantics(mergeDescendants = true) { contentDescription = accessibilityLabel },
        shape = if (state.hasRejectedWorkout) RoundedCornerShape(20.dp) else RoundedCornerShape(50),
        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.94f),
        shadowElevation = 6.dp,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.tertiary.copy(alpha = 0.28f)),
    ) {
        Row(
            Modifier.padding(horizontal = 14.dp, vertical = if (state.hasRejectedWorkout) 8.dp else 0.dp).heightIn(min = 48.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Icon(Icons.Default.CloudOff, null, tint = MaterialTheme.colorScheme.tertiary, modifier = Modifier.size(16.dp))
            Text(message, modifier = Modifier.weight(1f, fill = false), style = MaterialTheme.typography.labelMedium, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
            if (state.hasRejectedWorkout) TextButton(onClick = onRetry, enabled = !state.isOffline) { Text(stringResource(R.string.connectivity_retry)) }
        }
    }
}

@Composable
private fun MeBenefitDestinationCard(
    @StringRes title: Int,
    @StringRes body: Int,
    icon: ImageVector,
    onClick: () -> Unit,
) {
    OutlinedCard(Modifier.fillMaxWidth().clickable(onClick = onClick)) {
        ListItem(
            headlineContent = { Text(stringResource(title)) },
            supportingContent = { Text(stringResource(body)) },
            leadingContent = { Icon(icon, null, tint = MaterialTheme.colorScheme.primary) },
        )
    }
}

private const val RECORDING_ROUTE = "recording"
internal const val APP_SHELL_ROUTE = "app_shell"
private const val ASSISTANT_ROUTE = "assistant"
private const val MY_QR_ROUTE = "my_qr"
private const val MUSIC_ROUTE = "music"
private const val ACTIVITY_HISTORY_ROUTE = "activity_history"
private const val CONNECTION_SCANNER_ROUTE = "connection_scanner"
private const val PROGRESS_ROUTE = "progress"
private const val WEIGHT_HISTORY_ROUTE = "weight_history"
private const val COMMUNITY_ROUTES_ROUTE = "community_routes"
private const val SAFETY_ROUTE = "safety"
private const val GROUP_COACH_ROUTE = "group_coach/{eventId}"
private fun groupCoachRoute(eventId:String) = "group_coach/${android.net.Uri.encode(eventId)}"
private const val TODAY_JOIN_GROUP_ROUTE = "today_join_group"
private const val TODAY_RUN_TOGETHER_ROUTE = "today_run_together"
private const val TRUSTED_CONTACTS_ROUTE = "trusted_contacts"
private const val HEALTH_ROUTE = "health"
private const val NOTIFICATIONS_ROUTE = "notifications"
private const val REWARDS_ROUTE = "rewards"
private const val REWARD_REDEMPTION_ROUTE = "reward-redemption"
private const val INVITATION_CODE_ROUTE = "invitation-code"
private const val PLUS_ROUTE = "plus"

private fun recordingLocationPermission(context: android.content.Context): LocationPermissionState = when {
    context.checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED -> LocationPermissionState.PRECISE
    context.checkSelfPermission(android.Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED -> LocationPermissionState.APPROXIMATE
    else -> LocationPermissionState.DENIED
}

private fun notificationAccessAvailable(context: android.content.Context): Boolean =
    (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
        context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
        NotificationManagerCompat.from(context).areNotificationsEnabled()

private fun openAppNotificationSettings(context: android.content.Context) {
    val notificationSettings = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    runCatching { context.startActivity(notificationSettings) }
        .getOrElse {
            context.startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:${context.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
}

@Composable
private fun HealthDestination(
    snapshot: HealthPermissionSnapshot?,
    refresh: () -> Unit,
    dismiss: () -> Unit,
    onAnalyticsEvent: (com.plainstride.outbound.feature.health.HealthEducationAnalyticsEvent) -> Unit,
) {
    val context = LocalContext.current
    val lifecycleOwner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    val currentRefresh by androidx.compose.runtime.rememberUpdatedState(refresh)
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    fun launchFailed(operation: String, category: String) {
        android.util.Log.w("HealthPermissions", "$operation failed category=$category")
        onAnalyticsEvent(com.plainstride.outbound.feature.health.HealthEducationAnalyticsEvent("health_connect_permission_launch", "failed"))
        scope.launch { snackbar.showSnackbar(context.getString(R.string.health_permission_open_failed)) }
    }
    val launcher = rememberLauncherForActivityResult(
        androidx.health.connect.client.PermissionController.createRequestPermissionResultContract(),
    ) { granted ->
        currentRefresh()
        onAnalyticsEvent(com.plainstride.outbound.feature.health.HealthEducationAnalyticsEvent(
            "health_connect_permission_result", if (granted.isEmpty()) "none_granted" else "granted",
        ))
        if (granted.isEmpty()) scope.launch {
            snackbar.showSnackbar(context.getString(R.string.health_permission_none_granted))
        }
    }
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) currentRefresh()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    Scaffold(snackbarHost = { SnackbarHost(snackbar) }) { padding ->
        if (snapshot == null) {
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        } else HealthConnectEducation(
            permissions = snapshot,
            onRequestPermissions = { requested ->
                try {
                    launcher.launch(requested)
                } catch (error: android.content.ActivityNotFoundException) {
                    launchFailed("request_permissions", "activity_not_found")
                } catch (error: SecurityException) {
                    launchFailed("request_permissions", "security")
                }
            },
            onOpenHealthConnect = {
                try {
                    context.startActivity(Intent(androidx.health.connect.client.HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS))
                } catch (error: android.content.ActivityNotFoundException) {
                    launchFailed("open_settings", "activity_not_found")
                } catch (error: SecurityException) {
                    launchFailed("open_settings", "security")
                }
            },
            onContinueWithoutHealthConnect = dismiss,
            modifier = Modifier.padding(padding),
            onAnalyticsEvent = onAnalyticsEvent,
        )
    }
}

@StringRes
private fun activityMessageResource(message: ActivityMessage): Int = when (message) {
    ActivityMessage.SAVED -> com.plainstride.outbound.feature.activity.R.string.activity_saved
    ActivityMessage.UPDATED -> com.plainstride.outbound.feature.activity.R.string.activity_updated
    ActivityMessage.DELETED -> com.plainstride.outbound.feature.activity.R.string.activity_deleted
    ActivityMessage.FAILED -> com.plainstride.outbound.feature.activity.R.string.activity_failed
    ActivityMessage.EXPORT_UNAVAILABLE -> com.plainstride.outbound.feature.activity.R.string.activity_export_unavailable
}

private fun RecordingLaunchConfiguration.withTodayRoute(
    route: com.plainstride.outbound.feature.community.CommunityRoute?,
    reverse: Boolean,
    planned: AcceptedPlannerRoute? = null,
): RecordingLaunchConfiguration {
    planned?.candidate?.let { candidate ->
        return copy(followedRoute=FollowedRouteConfiguration(
            id=candidate.id,name=candidate.name.orEmpty(),source=com.plainstride.outbound.feature.recording.FollowedRouteSource.valueOf(candidate.source.name),
            attribution=candidate.attribution,shape=candidate.shape,quality=candidate.quality,provenance=candidate.provenance,distanceMeters=candidate.distanceM,elevationGainMeters=if(reverse)candidate.elevationLossM else candidate.elevationGainM,elevationLossMeters=if(reverse)candidate.elevationGainM else candidate.elevationLossM,reverse=reverse,
            points=candidate.points.map { com.plainstride.outbound.feature.recording.RecordingRoutePoint(it.latitude,it.longitude,it.altitude) },
        ),startImmediately=true)
    }
    if (route == null) return this
    val routeLaunch = com.plainstride.outbound.feature.community.CommunityRecordingCoordinator.launch(route, reverse)
    return copy(
        followedRoute = routeLaunch.followedRoute,
        startImmediately = true,
    )
}

private fun TodayManualLaunch.toRecordingLaunch(defaultGearId: String?, athleteReferencePace: Double?): RecordingLaunchConfiguration {
    val workout = curatedWorkout.takeIf { goal == TodayGoalChoice.CURATED }
    val recordingGoal = when (goal) {
        TodayGoalChoice.RACE -> RecordingGoal(RecordingGoalType.DISTANCE, targetDistanceMeters = requireNotNull(racePlan).distanceMeters)
        TodayGoalChoice.DISTANCE -> RecordingGoal(RecordingGoalType.DISTANCE, targetDistanceMeters = distanceMeters)
        TodayGoalChoice.TIME -> RecordingGoal(RecordingGoalType.TIME, targetDurationSeconds = durationSeconds)
        TodayGoalChoice.CALORIES -> RecordingGoal(RecordingGoalType.CALORIES, targetCalories = calories)
        TodayGoalChoice.CURATED -> workout?.targetDistanceMeters?.takeIf { it.isFinite() && it > 0 }
            ?.let { RecordingGoal(RecordingGoalType.DISTANCE, targetDistanceMeters = it) }
            ?: RecordingGoal(RecordingGoalType.WORKOUT, targetDurationSeconds = workout?.targetDurationSeconds?.toLong() ?: durationSeconds)
        TodayGoalChoice.FREE -> RecordingGoal()
    }
    return RecordingLaunchConfiguration(
        activityKind = when (activity) {
            TodayActivityChoice.WALK -> ActivityKind.WALKING
            TodayActivityChoice.HIKE -> ActivityKind.HIKING
            TodayActivityChoice.BIKE -> ActivityKind.CYCLING
            else -> ActivityKind.RUNNING
        },
        title = raceTitle ?: workout?.title,
        raceIntent = racePlan.takeIf { goal == TodayGoalChoice.RACE }?.let {
            com.plainstride.outbound.feature.recording.RecordingRaceIntent(it.distanceMeters, "target_time", it.goalTimeSeconds, it.targetPaceSecondsPerKilometer, it.pacingStrategy, it.recommendationSource)
        },
        goal = recordingGoal,
        manualGoalMode = when (goal) {
            TodayGoalChoice.DISTANCE, TodayGoalChoice.TIME, TodayGoalChoice.CALORIES -> recordingGoal.type
            TodayGoalChoice.CURATED -> RecordingGoalType.WORKOUT
            else -> RecordingGoalType.FREESTYLE
        },
        workoutGuideline = raceGuideline.takeIf { goal == TodayGoalChoice.RACE },
        workoutSteps = workout?.steps?.map {
            StructuredWorkoutStep(
                title = it.label,
                detail = it.detail,
                durationSeconds = it.durationSeconds,
                phase = it.coachingTarget?.phase,
                targetPaceSecondsPerKilometer = it.coachingTarget?.pace?.resolveTarget(athleteReferencePace),
                fasterToleranceSeconds = it.coachingTarget?.pace?.fasterToleranceSeconds,
                slowerToleranceSeconds = it.coachingTarget?.pace?.slowerToleranceSeconds,
                recognizesTargetLock = it.coachingTarget?.recognizesTargetLock == true,
            )
        }.orEmpty(),
        guideInstructions = workout?.guideInstructions.takeIf { goal == TodayGoalChoice.CURATED },
        workoutDetail = workout?.detail,
        entrySource = "today_manual",
        standaloneWorkoutId = workout?.id,
        standaloneWorkoutCatalogVersion = curatedWorkoutCatalogVersion,
        autoStopAtGoal = autoStopAtGoal,
        workoutPhase = if (goal == TodayGoalChoice.RACE) "work" else workout?.coachingTarget?.phase,
        workoutTargetPaceSecondsPerKilometer = racePlan.takeIf { goal == TodayGoalChoice.RACE }?.targetPaceSecondsPerKilometer ?: workout?.coachingTarget?.pace?.resolveTarget(athleteReferencePace),
        workoutFasterToleranceSeconds = if (goal == TodayGoalChoice.RACE && racePlan?.targetPaceSecondsPerKilometer != null) 15.0 else workout?.coachingTarget?.pace?.fasterToleranceSeconds,
        workoutSlowerToleranceSeconds = if (goal == TodayGoalChoice.RACE && racePlan?.targetPaceSecondsPerKilometer != null) 20.0 else workout?.coachingTarget?.pace?.slowerToleranceSeconds,
        workoutRecognizesTargetLock = if (goal == TodayGoalChoice.RACE) racePlan?.targetPaceSecondsPerKilometer != null else workout?.coachingTarget?.recognizesTargetLock == true,
        gearId = defaultGearId,
        indoor = indoor,
        voiceGuideEnabled = voiceGuideEnabled,
        aiCoachEnabled = aiCoachEnabled,
        startImmediately = true,
        companionType = companionType,
    )
}

@Composable
private fun FoundationScreen(destination: TopLevelDestination, authState: AuthUiState, authViewModel: AuthViewModel) {
    val context = LocalContext.current
    Box(
        modifier = Modifier.fillMaxSize().padding(horizontal = 32.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = stringResource(destination.headline),
                style = MaterialTheme.typography.headlineMedium,
                textAlign = TextAlign.Center,
            )
            Text(
                text = stringResource(destination.body),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodyLarge,
                textAlign = TextAlign.Center,
            )
            if (destination == TopLevelDestination.Me) {
                Button(onClick = { authViewModel.linkGoogle(context) }, enabled = authState.operation == null) {
                    Text(stringResource(R.string.link_google))
                }
                TextButton(onClick = authViewModel::signOut, enabled = authState.operation == null) {
                    Text(stringResource(R.string.sign_out))
                }
                TextButton(onClick = authViewModel::requestDeletion, enabled = authState.operation == null) {
                    Text(stringResource(R.string.delete_account))
                }
            }
        }
    }
}

@Composable
private fun SignInScreen(
    state: AuthUiState,
    viewModel: AuthViewModel,
    snackbar: SnackbarHostState,
    initialTransferCode: String?,
    onTransferCodeConsumed: () -> Unit,
) {
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    var showsTransfer by remember { mutableStateOf(initialTransferCode != null) }
    var transferCode by remember { mutableStateOf(initialTransferCode.orEmpty()) }
    LaunchedEffect(initialTransferCode) {
        if (initialTransferCode != null) {
            showsTransfer = true
            transferCode = initialTransferCode
        }
    }
    Scaffold(snackbarHost = { SnackbarHost(snackbar) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).padding(horizontal = 20.dp, vertical = 18.dp)) {
            Text(stringResource(R.string.auth_wordmark), style = MaterialTheme.typography.labelLarge)
            Spacer(Modifier.weight(0.35f))
            WelcomeOrbit(Modifier.fillMaxWidth().padding(bottom = 24.dp))
            Text(stringResource(R.string.auth_companion_eyebrow), Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.labelMedium, textAlign = TextAlign.Center)
            Text(stringResource(R.string.auth_companion_headline), Modifier.fillMaxWidth().padding(top = 10.dp), style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
            Spacer(Modifier.weight(0.65f))
            OutlinedButton(
                onClick = { viewModel.signIn(context) },
                enabled = state.operation == null,
                modifier = Modifier.fillMaxWidth().height(52.dp),
                shape = RoundedCornerShape(14.dp),
            ) { Text(stringResource(if (state.operation == AuthOperation.SignIn) R.string.signing_in else R.string.continue_with_google)) }
            TextButton(onClick = { showsTransfer = !showsTransfer }, enabled = state.operation == null) {
                Text(stringResource(R.string.transfer_existing_account))
            }
            if (showsTransfer) {
                Text(
                    stringResource(R.string.transfer_explanation),
                    modifier = Modifier.padding(top = 12.dp),
                    style = MaterialTheme.typography.bodyMedium,
                    textAlign = TextAlign.Center,
                )
                OutlinedTextField(
                    value = transferCode,
                    onValueChange = { transferCode = it.take(32) },
                    label = { Text(stringResource(R.string.transfer_code_label)) },
                    singleLine = true,
                    enabled = state.operation == null,
                    modifier = Modifier.padding(top = 8.dp),
                )
                Button(
                    onClick = {
                        viewModel.redeemTransfer(context, transferCode)
                        onTransferCodeConsumed()
                    },
                    enabled = state.operation == null && transferCode.isNotBlank(),
                    modifier = Modifier.padding(top = 8.dp),
                ) {
                    Text(stringResource(if (state.operation == AuthOperation.Redeem) R.string.transfer_connecting else R.string.transfer_connect))
                }
            }
            val termsLabel = stringResource(R.string.auth_terms_link)
            val privacyLabel = stringResource(R.string.auth_privacy_link)
            val legalNotice = stringResource(R.string.auth_terms_notice, termsLabel, privacyLabel)
            val linkStyles = TextLinkStyles(SpanStyle(
                color = MaterialTheme.colorScheme.primary,
                textDecoration = TextDecoration.Underline,
            ))
            Text(
                text = buildAnnotatedString {
                    append(legalNotice)
                    listOf(
                        Triple(termsLabel, "terms", "https://plainstride.ai/terms"),
                        Triple(privacyLabel, "privacy", "https://plainstride.ai/privacy"),
                    ).forEach { (label, document, url) ->
                        val start = legalNotice.indexOf(label)
                        if (start >= 0) {
                            addLink(LinkAnnotation.Url(url, linkStyles) {
                                viewModel.trackLegal(document)
                                uriHandler.openUri(url)
                            }, start, start + label.length)
                        }
                    }
                },
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun WelcomeOrbit(modifier: Modifier = Modifier) {
    BoxWithConstraints(modifier.height(220.dp)) {
        val centerX = maxWidth / 2
        val orbitColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.16f)

        Canvas(Modifier.fillMaxSize()) {
            val orbitWidth = minOf(size.width - 34.dp.toPx(), 272.dp.toPx())
            val orbitHeight = 132.dp.toPx()
            rotate(-8f, pivot = Offset(size.width / 2, 104.dp.toPx())) {
                drawOval(
                    color = orbitColor,
                    topLeft = Offset((size.width - orbitWidth) / 2, 104.dp.toPx() - orbitHeight / 2),
                    size = Size(orbitWidth, orbitHeight),
                    style = Stroke(width = 2.dp.toPx()),
                )
            }
        }

        OrbitPerson(R.string.auth_orbit_family, Icons.Default.Favorite, Modifier.offset(x = centerX - 140.dp, y = 19.dp))
        OrbitPerson(R.string.auth_orbit_friends, Icons.Default.Group, Modifier.offset(x = centerX + 76.dp, y = 34.dp))
        OrbitPerson(R.string.auth_orbit_groups, Icons.Default.Groups2, Modifier.offset(x = centerX - 131.dp, y = 110.dp))

        Box(Modifier.offset(x = centerX - 38.dp, y = 67.dp).size(76.dp)) {
            Surface(
                shape = CircleShape,
                color = MaterialTheme.colorScheme.secondaryContainer,
                modifier = Modifier.fillMaxSize().border(4.dp, MaterialTheme.colorScheme.background, CircleShape),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(Icons.Default.Person, stringResource(R.string.auth_orbit_you), Modifier.size(34.dp))
                }
            }
            Surface(
                shape = CircleShape,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.align(Alignment.TopEnd).offset(x = 4.dp, y = (-4).dp)
                    .size(27.dp).border(3.dp, MaterialTheme.colorScheme.background, CircleShape),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(Icons.Default.AutoAwesome, null, Modifier.size(13.dp), tint = MaterialTheme.colorScheme.onPrimary)
                }
            }
        }

        Surface(
            shape = RoundedCornerShape(20.dp),
            color = MaterialTheme.colorScheme.primary.copy(alpha = 0.1f),
            modifier = Modifier.align(Alignment.TopCenter).offset(y = 184.dp),
        ) {
            Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Default.AutoAwesome, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.auth_better_together), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
            }
        }
    }
}

@Composable
private fun OrbitPerson(label: Int, icon: androidx.compose.ui.graphics.vector.ImageVector, modifier: Modifier) {
    Surface(
        shape = CircleShape,
        color = MaterialTheme.colorScheme.surfaceVariant,
        modifier = modifier.size(64.dp).border(4.dp, MaterialTheme.colorScheme.background, CircleShape),
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(icon, null, Modifier.size(19.dp), tint = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.72f))
            Text(stringResource(label), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.72f))
        }
    }
}

@StringRes
private fun authMessageResource(message: AuthMessage) = when (message) {
    AuthMessage.Cancelled -> R.string.auth_cancelled
    AuthMessage.Configuration -> R.string.auth_configuration_error
    AuthMessage.InvalidCredential -> R.string.auth_invalid_credential
    AuthMessage.InvalidTransfer -> R.string.transfer_invalid
    AuthMessage.Conflict -> R.string.auth_identity_conflict
    AuthMessage.Offline -> R.string.auth_offline
    AuthMessage.Unavailable -> R.string.auth_unavailable
    AuthMessage.Generic -> R.string.auth_generic_error
    AuthMessage.Linked -> R.string.auth_linked
    AuthMessage.Transferred -> R.string.transfer_complete
    AuthMessage.SignedOut -> R.string.auth_signed_out
    AuthMessage.Deleted -> R.string.auth_deleted
}

@StringRes
private fun todayMessageResource(message: TodayMessage) = when (message) {
    TodayMessage.CouldNotRefresh -> com.plainstride.outbound.feature.today.R.string.today_refresh_failed
    TodayMessage.ReadinessSavedOffline -> com.plainstride.outbound.feature.today.R.string.today_readiness_saved_offline
    TodayMessage.CouldNotAdjust -> com.plainstride.outbound.feature.today.R.string.today_adjust_failed
    TodayMessage.AdjustmentApplied -> com.plainstride.outbound.feature.today.R.string.today_adjust_applied
    TodayMessage.OriginalKept -> com.plainstride.outbound.feature.today.R.string.today_original_kept
    TodayMessage.PlanEnded -> com.plainstride.outbound.feature.today.R.string.plan_details_ended
    TodayMessage.CouldNotEndPlan -> com.plainstride.outbound.feature.today.R.string.plan_details_end_failed
}

@StringRes
private fun settingsMessageResource(message: SettingsMessage) = when (message) {
    SettingsMessage.Refreshed -> com.plainstride.outbound.feature.settings.R.string.settings_refreshed
    SettingsMessage.Saved -> com.plainstride.outbound.feature.settings.R.string.settings_saved
    SettingsMessage.SaveFailed -> com.plainstride.outbound.feature.settings.R.string.settings_save_failed
    SettingsMessage.RefreshFailed -> com.plainstride.outbound.feature.settings.R.string.settings_refresh_failed
}

private tailrec fun android.content.Context.findActivity(): android.app.Activity? = when (this) {
    is android.app.Activity -> this
    is android.content.ContextWrapper -> baseContext.findActivity()
    else -> null
}

private fun notificationRoute(item: NotificationCenterItem): String = when (val destination = item.presentation.destination) {
    NotificationDestination.Connections -> AppDetailRoutes.connections("notification")
    is NotificationDestination.Activity -> AppDetailRoutes.activity(destination.id, "notification")
    is NotificationDestination.Post -> AppDetailRoutes.post(destination.id)
    is NotificationDestination.Event -> AppDetailRoutes.event(destination.id, "notification")
    is NotificationDestination.Invitation -> AppDetailRoutes.invitation(destination.id)
    is NotificationDestination.Group -> AppDetailRoutes.group(destination.id, "notification")
    is NotificationDestination.GroupRun -> AppDetailRoutes.safety("group", destination.id, "notification")
    is NotificationDestination.Live -> AppDetailRoutes.safety("live", destination.id, "notification")
    NotificationDestination.Inbox -> AppDetailRoutes.notification(item.primary.id)
}
