package com.plainstride.outbound.feature.settings

import androidx.compose.material3.TopAppBar

import androidx.activity.compose.BackHandler
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.DirectionsWalk
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ExitToApp
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.EmojiEvents
import androidx.compose.material.icons.filled.EventAvailable
import androidx.compose.material.icons.filled.MilitaryTech
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.TrackChanges
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.DeleteForever
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.HelpOutline
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Map
import androidx.compose.material.icons.outlined.Policy
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.QrCode
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.designsystem.NotificationCenterIcon
import com.plainstride.outbound.core.designsystem.PlainstrideThemeId
import com.plainstride.outbound.core.designsystem.PrimaryBottomToolbarClearance
import com.plainstride.outbound.core.designsystem.plainstrideThemeColors
import com.plainstride.outbound.feature.social.SocialAvatar
import com.plainstride.outbound.feature.social.SocialPerson
import com.plainstride.outbound.feature.social.R as SocialR
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

private enum class MePage { Overview, Settings, Milestones }

data class MeInsight(val id: String, val label: String, val value: String, val confidence: String)
data class MeMilestone(val id: String, val label: String)

private enum class PersonalMilestoneFamily(@param:StringRes val title: Int) {
    Beginnings(R.string.recognition_family_beginnings),
    Progress(R.string.recognition_family_progress),
}

private enum class PersonalMilestoneBadge(
    val wireValue: String,
    val family: PersonalMilestoneFamily,
    @param:StringRes val title: Int,
    @param:StringRes val detail: Int,
    val priority: Int,
    val icon: ImageVector? = null,
    val iconText: String? = null,
) {
    FirstStep("firstStep", PersonalMilestoneFamily.Beginnings, R.string.recognition_first_step_title, R.string.recognition_first_step_detail, 70, Icons.AutoMirrored.Filled.DirectionsWalk),
    BackInMotion("backInMotion", PersonalMilestoneFamily.Beginnings, R.string.recognition_back_in_motion_title, R.string.recognition_back_in_motion_detail, 100, Icons.Default.Replay),
    WeeklyFocusComplete("weeklyFocusComplete", PersonalMilestoneFamily.Progress, R.string.recognition_weekly_focus_complete_title, R.string.recognition_weekly_focus_complete_detail, 90, Icons.Default.TrackChanges),
    FourWeekRhythm("fourWeekRhythm", PersonalMilestoneFamily.Progress, R.string.recognition_four_week_rhythm_title, R.string.recognition_four_week_rhythm_detail, 85, Icons.Default.EventAvailable),
    First5K("first5K", PersonalMilestoneFamily.Progress, R.string.recognition_first_5k_title, R.string.recognition_first_5k_detail, 82, iconText = "5"),
    First10K("first10K", PersonalMilestoneFamily.Progress, R.string.recognition_first_10k_title, R.string.recognition_first_10k_detail, 84, iconText = "10"),
    FirstHalfMarathon("firstHalfMarathon", PersonalMilestoneFamily.Progress, R.string.recognition_first_half_marathon_title, R.string.recognition_first_half_marathon_detail, 92, Icons.Default.MilitaryTech),
    FirstMarathon("firstMarathon", PersonalMilestoneFamily.Progress, R.string.recognition_first_marathon_title, R.string.recognition_first_marathon_detail, 95, Icons.Default.EmojiEvents);

    companion object {
        fun fromWireValue(value: String): PersonalMilestoneBadge? = entries.firstOrNull { it.wireValue == value }
    }
}

private data class PersonalMilestone(
    val id: String,
    val badge: PersonalMilestoneBadge,
    val earnedAt: Instant?,
)

private fun MeMilestone.asPersonalMilestone(): PersonalMilestone? {
    val separator = id.indexOf(':')
    if (separator <= 0) return null
    val badge = PersonalMilestoneBadge.fromWireValue(id.substring(0, separator)) ?: return null
    val earnedAt = runCatching { Instant.parse(id.substring(separator + 1)) }.getOrNull()
    return PersonalMilestone(id, badge, earnedAt)
}

@Composable
fun MeRoute(
    viewModel: SettingsViewModel,
    appVersion: String,
    debugToolsEnabled: Boolean,
    onLinkGoogle: () -> Unit,
    onSignOut: () -> Unit,
    onDeleteAccount: () -> Unit,
    onReplayOnboarding: () -> Unit,
    inboxCount: Int = 0,
    onNotifications: () -> Unit = {},
    insights: List<MeInsight> = emptyList(),
    milestones: List<MeMilestone> = emptyList(),
    accountWeeklyMinutes: Int = 0,
    accountWeeklyDistanceMeters: Double = 0.0,
    weeklyRunGoal: com.plainstride.outbound.core.model.WeeklyRunGoal? = null,
    planSummary: MePlanSummary? = null,
    onRefreshStatistics: () -> Unit = {},
    onRefreshToday: () -> Unit = {},
    statisticsAvailable: Boolean = false,
    statisticsCached: Boolean = false,
    includesGarminActivities: Boolean = false,
    onMyQrCode: () -> Unit = {},
    onMyRoutes: () -> Unit = {},
    onOpenPlan: () -> Unit = {},
    onOpenProgressInsights: () -> Unit = {},
    onMeDestination: (String) -> Unit = {},
    onOverviewChanged: (Boolean) -> Unit = {},
    benefitsContent: @Composable () -> Unit = {},
    activityContent: @Composable () -> Unit = {},
    settingsContent: @Composable () -> Unit = {},
    settingsRequest: Int = 0,
    onMessage: suspend (SettingsMessage) -> Unit,
    modifier: Modifier = Modifier,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val personalMilestones = remember(milestones) {
        milestones
            .mapNotNull(MeMilestone::asPersonalMilestone)
            .distinctBy(PersonalMilestone::badge)
            .sortedByDescending { it.earnedAt ?: Instant.EPOCH }
    }
    var page by rememberSaveable { mutableStateOf(MePage.Overview) }
    // Report restored internal destinations too; the app shell cannot observe this page state.
    SideEffect { onOverviewChanged(page == MePage.Overview) }
    DisposableEffect(Unit) { onDispose { onOverviewChanged(false) } }
    fun showPage(next: MePage) {
        // Invalidate a pending native review in the same event, before recomposition.
        if (next != MePage.Overview) onOverviewChanged(false)
        page = next
    }
    LaunchedEffect(viewModel) { viewModel.messages.collect(onMessage) }
    LaunchedEffect(page) {
        if (page == MePage.Overview) {
            onRefreshStatistics()
            onRefreshToday()
            viewModel.trackWeeklyRunGoal()
        }
    }
    LaunchedEffect(page, planSummary?.dailyRecommendationTitle != null) {
        if (page == MePage.Overview && planSummary?.dailyRecommendationTitle != null) {
            viewModel.trackDailyRecommendationFocus()
        }
    }
    LaunchedEffect(settingsRequest) { if (settingsRequest > 0) showPage(MePage.Settings) }
    when (page) {
        MePage.Overview -> MeOverview(
            state, onSettings = { showPage(MePage.Settings) }, onRefresh = { viewModel.refresh(); onRefreshStatistics(); onRefreshToday() },
            insights, personalMilestones, planSummary,
            accountWeeklyMinutes, accountWeeklyDistanceMeters, weeklyRunGoal, statisticsAvailable, statisticsCached, includesGarminActivities,
            onMyQrCode = onMyQrCode,
            onMyRoutes = { onMeDestination("my_routes"); onMyRoutes() },
            onOpenPlan = { onMeDestination("plan"); onOpenPlan() },
            onOpenProgressInsights = onOpenProgressInsights,
            inboxCount = inboxCount,
            onNotifications = onNotifications,
            onMilestones = { onMeDestination("milestones"); showPage(MePage.Milestones) },
            benefitsContent = benefitsContent,
            activityContent = activityContent,
            modifier = modifier,
        )
        MePage.Settings -> SettingsScreen(
            state = state,
            appVersion = appVersion,
            debugToolsEnabled = debugToolsEnabled,
            onBack = { showPage(MePage.Overview) },
            onUpdateProfile = viewModel::updateProfile,
            onMeasurement = viewModel::setMeasurement,
            onTemperature = viewModel::setTemperature,
            onAppearance = viewModel::setAppearance,
            onTheme = viewModel::setTheme,
            onSaveActivityPhotos = { viewModel.setSaveActivityPhotosToAlbum(it) },
            onLinkGoogle = onLinkGoogle,
            onSignOut = onSignOut,
            onDeleteAccount = onDeleteAccount,
            onReplayOnboarding = { viewModel.trackOnboardingReplay(); onReplayOnboarding() },
            onLegal = viewModel::trackLegal,
            settingsContent = settingsContent,
            modifier = modifier,
        )
        MePage.Milestones -> MilestonesScreen(personalMilestones, onBack = { showPage(MePage.Overview) }, modifier)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MeOverview(
    state: SettingsUiState,
    onSettings: () -> Unit,
    onRefresh: () -> Unit,
    insights: List<MeInsight>,
    milestones: List<PersonalMilestone>,
    planSummary: MePlanSummary?,
    accountWeeklyMinutes: Int,
    accountWeeklyDistanceMeters: Double,
    weeklyRunGoal: com.plainstride.outbound.core.model.WeeklyRunGoal?,
    statisticsAvailable: Boolean,
    statisticsCached: Boolean,
    includesGarminActivities: Boolean,
    onMyQrCode: () -> Unit,
    onMyRoutes: () -> Unit,
    onOpenPlan: () -> Unit,
    onOpenProgressInsights: () -> Unit,
    inboxCount: Int,
    onNotifications: () -> Unit,
    onMilestones: () -> Unit,
    benefitsContent: @Composable () -> Unit,
    activityContent: @Composable () -> Unit,
    modifier: Modifier,
) {
    Scaffold(
        modifier = modifier,
        containerColor = Color.Transparent,
        contentWindowInsets = WindowInsets(0),
        topBar = { TopAppBar(title = { Text(stringResource(R.string.me_title), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) }, actions = {
            com.plainstride.outbound.core.designsystem.ConnectionsAction()
            IconButton(onClick = onRefresh) { Icon(Icons.Outlined.Refresh, stringResource(R.string.refresh)) }
            IconButton(onClick = onNotifications) {
                NotificationCenterIcon(
                    badgeLabel = inboxCount.takeIf { it > 0 }?.let { if (it > 9) "9+" else it.toString() },
                    contentDescription = stringResource(SocialR.string.social_notifications),
                )
            }
            IconButton(onClick = onSettings) { Icon(Icons.Outlined.Settings, stringResource(R.string.settings_title)) }
        }) },
    ) { padding ->
        LazyColumn(Modifier.fillMaxSize().padding(padding).padding(horizontal = 20.dp), contentPadding = PaddingValues(bottom = PrimaryBottomToolbarClearance), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item { OutlinedCard(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onSettings)) {
                Row(Modifier.padding(18.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    SocialAvatar(
                        person = SocialPerson(
                            id = state.account?.id.orEmpty(),
                            displayName = state.account?.displayName ?: stringResource(R.string.runner),
                            avatarUrl = state.account?.avatarUrl,
                        ),
                        size = 58.dp,
                    )
                    Column(Modifier.weight(1f)) {
                        Text(state.account?.displayName ?: stringResource(R.string.runner), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                        state.account?.username?.let { Text("@$it", color = MaterialTheme.colorScheme.onSurfaceVariant) }
                    }
                    IconButton(onClick = onMyQrCode) {
                        Icon(Icons.Outlined.QrCode, stringResource(SocialR.string.social_show_my_qr_code))
                    }
                    Icon(Icons.Filled.ChevronRight, stringResource(R.string.edit_profile))
                }
            } }
            item { benefitsContent() }
            item {
                Row(
                    Modifier.fillMaxWidth().padding(start = 20.dp, top = 10.dp, end = 20.dp, bottom = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(
                        stringResource(R.string.this_week),
                        Modifier.weight(1f).semantics { heading() },
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                    )
                    TextButton(onClick = onOpenProgressInsights, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 4.dp)) {
                        Icon(Icons.Filled.AutoAwesome, contentDescription = null, modifier = Modifier.size(16.dp))
                        Text(stringResource(R.string.view_insights), modifier = Modifier.padding(horizontal = 4.dp))
                        Icon(Icons.Filled.ChevronRight, contentDescription = null, modifier = Modifier.size(18.dp))
                    }
                }
            }
            item {
                OutlinedCard(Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        if (!statisticsAvailable) {
                            Text(stringResource(R.string.me_week_statistics_unavailable))
                        } else {
                        if (includesGarminActivities) Text(stringResource(R.string.me_garmin_attribution), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        if (statisticsCached) Text(stringResource(R.string.statistics_cached), style = MaterialTheme.typography.bodySmall)
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            SummaryStat(accountWeeklyMinutes.toString(), stringResource(R.string.minutes), Modifier.weight(1f))
                            SummaryStat(stringResource(if (state.preferences.measurement == MeasurementSystem.Metric) R.string.me_week_distance_value_km else R.string.me_week_distance_value_mi, formatWeeklyDistance(state, accountWeeklyDistanceMeters)), stringResource(R.string.me_week_total_distance), Modifier.weight(1f))
                            planSummary?.consistencyPercent?.let { percent ->
                                SummaryStat("$percent%", stringResource(R.string.consistency), Modifier.weight(1f))
                            }
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                Text(stringResource(R.string.me_week_run_goal), Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                                weeklyRunGoal?.let { progress ->
                                    val goalTarget = progress.targetRuns
                                    Text(if (goalTarget != null) stringResource(R.string.me_week_run_progress, progress.completedRuns, goalTarget)
                                         else stringResource(R.string.me_week_runs_logged, progress.completedRuns), style = MaterialTheme.typography.titleSmall)
                                }
                            }
                            val target = weeklyRunGoal?.targetRuns
                            if (weeklyRunGoal != null && target != null && target > 0) {
                                LinearProgressIndicator(
                                    progress = { (weeklyRunGoal.completedRuns.toFloat() / target).coerceIn(0f, 1f) },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                                val scheduled = weeklyRunGoal.scheduledRunsByToday
                                val detail = when {
                                    statisticsCached -> stringResource(R.string.me_week_all_runs_count)
                                    weeklyRunGoal.completedRuns > target -> stringResource(R.string.me_week_above_goal, weeklyRunGoal.completedRuns - target)
                                    weeklyRunGoal.completedRuns == target -> stringResource(R.string.me_week_goal_reached)
                                    scheduled != null && weeklyRunGoal.completedRuns > scheduled -> stringResource(R.string.me_week_schedule_ahead, weeklyRunGoal.completedRuns - scheduled)
                                    scheduled != null && weeklyRunGoal.completedRuns == scheduled -> stringResource(R.string.me_week_schedule_on_track)
                                    scheduled != null -> stringResource(R.string.me_week_schedule_remaining, scheduled - weeklyRunGoal.completedRuns)
                                    else -> stringResource(R.string.me_week_runs_remaining, target - weeklyRunGoal.completedRuns)
                                }
                                Text(detail, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            } else {
                                val knownRunTarget = weeklyRunGoal?.targetRuns ?: planSummary?.runGoalTarget
                                if (weeklyRunGoal == null && knownRunTarget != null) {
                                    Text(stringResource(R.string.me_week_run_target_only, knownRunTarget), style = MaterialTheme.typography.bodyMedium)
                                    Text(stringResource(R.string.me_week_run_count_unavailable), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                } else {
                                    Text(stringResource(if (weeklyRunGoal == null) R.string.me_week_run_goal_unavailable else R.string.me_week_no_run_goal), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                        }
                    }
                }
            }
            item { MilestonesOverviewCard(milestones, onMilestones) }
            item { SectionTitle(stringResource(R.string.current_focus)) }
            item {
                OutlinedCard(onClick = onOpenPlan, modifier = Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            when {
                                planSummary?.hasActivePlan == true -> stringResource(
                                    R.string.me_plan_title_week,
                                    stringResource(planTitleResource(planSummary.goalType, planSummary.targetDistanceMeters)),
                                    if (planSummary.durationWeeks != null && planSummary.weekIndex <= planSummary.durationWeeks)
                                        stringResource(R.string.me_plan_week_of, planSummary.weekIndex, planSummary.durationWeeks)
                                    else planSummary.weekIndex.toString(),
                                )
                                planSummary == null -> stringResource(R.string.me_plan_status_unavailable)
                                planSummary.phase == null && !planSummary.hasConfirmedNoPlan && planSummary.dailyRecommendationTitle == null -> stringResource(R.string.me_plan_status_unavailable)
                                planSummary.phase == null && planSummary.dailyRecommendationTitle != null -> planSummary.dailyRecommendationTitle
                                planSummary.phase == null && planSummary.hasConfirmedNoPlan -> stringResource(R.string.building_running_rhythm)
                                planSummary.phase == null -> stringResource(R.string.me_plan_status_unavailable)
                                else -> planSummary.phase
                            },
                            style = MaterialTheme.typography.titleMedium,
                        )
                        Text(
                            if (planSummary?.hasActivePlan == true) {
                                planSummary.sessionsPerWeek?.let { stringResource(R.string.me_plan_weekly_sessions, it) }
                                    ?: stringResource(R.string.plan_synced)
                            } else stringResource(when {
                                planSummary == null -> R.string.me_plan_status_unavailable_body
                                planSummary.phase == null && planSummary.dailyRecommendationTitle != null -> R.string.me_daily_recommendation_body
                                planSummary.phase == null && !planSummary.hasConfirmedNoPlan -> R.string.me_plan_status_unavailable_body
                                planSummary.phase == null && planSummary.hasConfirmedNoPlan -> R.string.choose_a_plan
                                planSummary.phase == null -> R.string.me_plan_status_unavailable_body
                                else -> R.string.plan_synced
                            }),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
            }
            if (insights.isNotEmpty()) item {
                OutlinedCard(Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(stringResource(R.string.me_learned), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        insights.take(3).forEach { insight ->
                            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                Text(insight.label, fontWeight = FontWeight.SemiBold)
                                Text(insight.confidence, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            Text(insight.value, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
            item { NavigationCard(R.string.me_my_routes, R.string.me_my_routes_body, Icons.Outlined.Map, onMyRoutes) }
            item { activityContent() }
            if (state.loading) item { Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } }
        }
    }
}

private fun planTitleResource(goalType: String?, targetDistanceMeters: Double?): Int = when (goalType?.lowercase(Locale.ROOT)) {
    "consistency" -> R.string.me_plan_title_consistency
    "comeback" -> R.string.me_plan_title_comeback
    "fivek" -> R.string.me_plan_title_5k
    "tenk" -> R.string.me_plan_title_10k
    "tenmile" -> R.string.me_plan_title_10mile
    "halfmarathon" -> R.string.me_plan_title_half
    "marathon" -> R.string.me_plan_title_marathon
    else -> when {
        targetDistanceMeters != null && targetDistanceMeters >= 40_000 -> R.string.me_plan_title_marathon
        targetDistanceMeters != null && targetDistanceMeters >= 20_000 -> R.string.me_plan_title_half
        targetDistanceMeters != null && targetDistanceMeters >= 15_000 -> R.string.me_plan_title_10mile
        targetDistanceMeters != null && targetDistanceMeters >= 9_000 -> R.string.me_plan_title_10k
        targetDistanceMeters != null && targetDistanceMeters >= 4_000 -> R.string.me_plan_title_5k
        else -> R.string.me_plan_title_generic
    }
}

@Composable
private fun NavigationCard(label: Int, body: Int, icon: androidx.compose.ui.graphics.vector.ImageVector, onClick: () -> Unit, extra: @Composable (() -> Unit)? = null) {
    OutlinedCard(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)) {
        ListItem(
            headlineContent = { Text(stringResource(label), fontWeight = FontWeight.SemiBold) },
            supportingContent = { Column { Text(stringResource(body)); extra?.invoke() } },
            leadingContent = { Icon(icon, null, tint = MaterialTheme.colorScheme.primary) },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MilestonesScreen(milestones: List<PersonalMilestone>, onBack: () -> Unit, modifier: Modifier) {
    Scaffold(modifier = modifier, containerColor = Color.Transparent, contentWindowInsets = WindowInsets(0), topBar = { TopAppBar(
        title = { Text(stringResource(R.string.me_milestones), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
        navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.back)) } },
    ) }) { padding ->
        LazyColumn(Modifier.fillMaxSize().padding(padding).padding(horizontal = 20.dp), contentPadding = PaddingValues(bottom = PrimaryBottomToolbarClearance), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            item {
                Text(
                    stringResource(R.string.recognition_history_intro),
                    Modifier.padding(horizontal = 4.dp),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (milestones.isEmpty()) {
                item { MilestoneEmptyCard() }
            } else {
                PersonalMilestoneFamily.entries.forEach { family ->
                    val familyMilestones = milestones
                        .filter { it.badge.family == family }
                        .sortedWith(
                            compareByDescending<PersonalMilestone> { it.earnedAt ?: Instant.EPOCH }
                                .thenBy { it.badge.priority },
                        )
                    if (familyMilestones.isNotEmpty()) {
                        item(key = family.name) { MilestoneFamilyCard(family, familyMilestones) }
                    }
                }
            }
        }
    }
}

@Composable
private fun MilestonesOverviewCard(milestones: List<PersonalMilestone>, onClick: () -> Unit) {
    OutlinedCard(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick)) {
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(stringResource(R.string.me_milestones), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                if (milestones.isEmpty()) {
                    Box(
                        Modifier.size(40.dp).background(RecognitionOrange.copy(alpha = 0.12f), CircleShape),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(Icons.Default.AutoAwesome, stringResource(R.string.me_milestones_empty), tint = RecognitionOrange)
                    }
                } else {
                    milestones.take(4).forEach { milestone -> MilestoneOrb(milestone, 40.dp) }
                }
                Box(Modifier.weight(1f))
                Box(
                    Modifier.size(40.dp).background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f), CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Default.ChevronRight, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

@Composable
private fun MilestoneFamilyCard(family: PersonalMilestoneFamily, milestones: List<PersonalMilestone>) {
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(
                stringResource(family.title).uppercase(),
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            milestones.forEachIndexed { index, milestone ->
                if (index > 0) HorizontalDivider()
                MilestoneAwardRow(milestone)
            }
        }
    }
}

@Composable
private fun MilestoneAwardRow(milestone: PersonalMilestone) {
    val locale = LocalConfiguration.current.locales[0]
    val formatter = remember(locale) { DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale) }
    val earnedDate = milestone.earnedAt?.atZone(ZoneId.systemDefault())?.toLocalDate()?.format(formatter)
    Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        MilestoneOrb(milestone, 42.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(stringResource(milestone.badge.title), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            earnedDate?.let {
                Text(stringResource(R.string.recognition_earned_on, it), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(stringResource(milestone.badge.detail), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun MilestoneOrb(milestone: PersonalMilestone, size: androidx.compose.ui.unit.Dp) {
    Box(
        Modifier
            .size(size)
            .shadow(6.dp, CircleShape)
            .background(Brush.linearGradient(listOf(RecognitionOrange, RecognitionYellow)), CircleShape)
            .border(2.dp, Color.White.copy(alpha = 0.95f), CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        milestone.badge.icon?.let {
            Icon(it, stringResource(milestone.badge.title), Modifier.size(size * 0.46f), tint = Color.White)
        } ?: Text(
            milestone.badge.iconText.orEmpty(),
            color = Color.White,
            fontSize = (size.value * 0.31f).sp,
            fontWeight = FontWeight.Bold,
        )
    }
}

@Composable
private fun MilestoneEmptyCard() {
    OutlinedCard(Modifier.fillMaxWidth()) {
        Row(Modifier.padding(18.dp), verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(
                Modifier.size(46.dp).background(RecognitionOrange.copy(alpha = 0.12f), CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Default.AutoAwesome, null, tint = RecognitionOrange)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(stringResource(R.string.recognition_empty_title), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                Text(stringResource(R.string.recognition_empty_detail), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

private val RecognitionOrange = Color(0xFFFF9500)
private val RecognitionYellow = Color(0xFFFFCC00)

private fun formatWeeklyDistance(state: SettingsUiState, localMeters: Double): String = localMeters.let { meters ->
    if (state.preferences.measurement == MeasurementSystem.Metric) "%.1f".format(meters / 1_000)
    else "%.1f".format(meters / 1_609.344)
}

@Composable private fun SummaryStat(value: String, label: String, modifier: Modifier = Modifier) = Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
    Text(value, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
    Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SettingsScreen(
    state: SettingsUiState,
    appVersion: String,
    debugToolsEnabled: Boolean,
    onBack: () -> Unit,
    onUpdateProfile: (String, String?, String?) -> Unit,
    onMeasurement: (MeasurementSystem) -> Unit,
    onTemperature: (TemperatureUnit) -> Unit,
    onAppearance: (AppearanceMode) -> Unit,
    onTheme: (PlainstrideThemeId) -> Unit,
    onSaveActivityPhotos: (Boolean) -> Unit,
    onLinkGoogle: () -> Unit,
    onSignOut: () -> Unit,
    onDeleteAccount: () -> Unit,
    onReplayOnboarding: () -> Unit,
    onLegal: (String) -> Unit,
    settingsContent: @Composable () -> Unit,
    modifier: Modifier,
) {
    var editProfile by rememberSaveable { mutableStateOf(false) }
    var confirmSignOut by rememberSaveable { mutableStateOf(false) }
    var showAppearanceChooser by rememberSaveable { mutableStateOf(false) }
    val uriHandler = LocalUriHandler.current
    if (showAppearanceChooser) {
        AppearanceChooserScreen(
            appearance = state.preferences.appearance,
            selectedTheme = state.preferences.theme,
            onAppearance = onAppearance,
            onTheme = onTheme,
            onBack = { showAppearanceChooser = false },
        )
        return
    }
    Scaffold(modifier = modifier, containerColor = Color.Transparent, contentWindowInsets = WindowInsets(0), topBar = { TopAppBar(
        title = { Text(stringResource(R.string.settings_title), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
        navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.back)) } },
    ) }) { padding ->
        LazyColumn(Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(bottom = PrimaryBottomToolbarClearance), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            item { SectionTitle(stringResource(R.string.account)) }
            item { ListItem(
                headlineContent = { Text(state.account?.displayName ?: stringResource(R.string.runner)) },
                supportingContent = { Text(state.account?.contactEmail ?: state.account?.normalizedEmail ?: stringResource(R.string.account_connected)) },
                leadingContent = { Icon(Icons.Outlined.AccountCircle, null) },
                trailingContent = { Icon(Icons.Outlined.Edit, null) },
                modifier = Modifier.clickable(role = Role.Button) { editProfile = true },
            ) }
            item { SettingsAction(R.string.link_google, Icons.Outlined.Link, onLinkGoogle) }
            item { SettingsAction(R.string.sign_out, Icons.AutoMirrored.Outlined.ExitToApp) { confirmSignOut = true } }
            item { HorizontalDivider() }
            item { SectionTitle(stringResource(R.string.units)) }
            item { ChoiceRow(stringResource(R.string.measurement), MeasurementSystem.entries, state.preferences.measurement, { stringResource(if (it == MeasurementSystem.Metric) R.string.metric else R.string.imperial) }, onMeasurement) }
            item { ChoiceRow(stringResource(R.string.temperature), TemperatureUnit.entries, state.preferences.temperature, { stringResource(if (it == TemperatureUnit.Celsius) R.string.celsius else R.string.fahrenheit) }, onTemperature) }
            item { HorizontalDivider() }
            item { SectionTitle(stringResource(R.string.photos_section)) }
            item { ListItem(
                headlineContent = { Text(stringResource(R.string.photos_save_activity)) },
                supportingContent = { Text(stringResource(R.string.photos_save_activity_detail)) },
                leadingContent = { Icon(Icons.Outlined.PhotoLibrary, null) },
                trailingContent = { Switch(state.preferences.saveActivityPhotosToAlbum, null) },
                modifier = Modifier
                    .clickable(role = Role.Switch) {
                        onSaveActivityPhotos(!state.preferences.saveActivityPhotosToAlbum)
                    }
                    .heightIn(min = 64.dp),
            ) }
            item { HorizontalDivider() }
            item { SectionTitle(stringResource(R.string.appearance)) }
            item { ChoiceRow(stringResource(R.string.mode), AppearanceMode.entries, state.preferences.appearance, { stringResource(when (it) { AppearanceMode.System -> R.string.system_mode; AppearanceMode.Light -> R.string.light_mode; AppearanceMode.Dark -> R.string.dark_mode }) }, onAppearance) }
            item { ThemeSettingsRow(state.preferences.theme) { showAppearanceChooser = true } }
            item { HorizontalDivider() }
            item { settingsContent() }
            item { HorizontalDivider() }
            item { SectionTitle(stringResource(R.string.help_and_legal)) }
            item { LegalAction(R.string.terms, "terms", "https://plainstride.ai/terms", onLegal, uriHandler::openUri) }
            item { LegalAction(R.string.privacy, "privacy", "https://plainstride.ai/privacy", onLegal, uriHandler::openUri) }
            item { LegalAction(R.string.support, "support", "https://plainstride.ai/support", onLegal, uriHandler::openUri) }
            if (debugToolsEnabled) item { SettingsAction(R.string.replay_onboarding, Icons.Outlined.Refresh, onReplayOnboarding) }
            item { ListItem(headlineContent = { Text(stringResource(R.string.version)) }, supportingContent = { Text(appVersion) }) }
            item { Text(stringResource(R.string.privacy_note), Modifier.padding(20.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            item { TextButton(onClick = onDeleteAccount, Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Icon(Icons.Outlined.DeleteForever, null); Text(stringResource(R.string.delete_account), Modifier.padding(start = 8.dp), color = MaterialTheme.colorScheme.error) } }
        }
    }
    if (editProfile) ProfileDialog(state.account, { editProfile = false }, { name, username, email -> onUpdateProfile(name, username, email); editProfile = false })
    if (confirmSignOut) AlertDialog(
        onDismissRequest = { confirmSignOut = false },
        title = { Text(stringResource(R.string.sign_out_question)) },
        confirmButton = { TextButton(onClick = { confirmSignOut = false; onSignOut() }) { Text(stringResource(R.string.sign_out)) } },
        dismissButton = { TextButton(onClick = { confirmSignOut = false }) { Text(stringResource(R.string.cancel)) } },
    )
}

@Composable private fun SectionTitle(text: String) = Text(text, Modifier.padding(start = 20.dp, end = 20.dp, top = 10.dp, bottom = 2.dp).semantics { heading() }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)

@Composable fun SettingsGroupTitle(text: String) = SectionTitle(text)

@Composable private fun SettingsAction(label: Int, icon: androidx.compose.ui.graphics.vector.ImageVector, action: () -> Unit) = ListItem(
    headlineContent = { Text(stringResource(label)) }, leadingContent = { Icon(icon, null) },
    modifier = Modifier.clickable(role = Role.Button, onClick = action).heightIn(min = 56.dp),
)

@Composable private fun LegalAction(label: Int, kind: String, url: String, track: (String) -> Unit, open: (String) -> Unit) = ListItem(
    headlineContent = { Text(stringResource(label)) }, leadingContent = { Icon(if (kind == "support") Icons.Outlined.HelpOutline else Icons.Outlined.Policy, null) },
    modifier = Modifier.clickable(role = Role.Button) { track(kind); open(url) }.heightIn(min = 56.dp),
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun <T> ChoiceRow(title: String, choices: List<T>, selected: T, label: @Composable (T) -> String, onSelect: (T) -> Unit) {
    Column(Modifier.padding(horizontal = 20.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, style = MaterialTheme.typography.titleSmall)
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            choices.forEachIndexed { index, choice -> SegmentedButton(
                selected = choice == selected,
                onClick = { onSelect(choice) },
                shape = SegmentedButtonDefaults.itemShape(index, choices.size),
                label = { Text(label(choice), maxLines = 1, overflow = TextOverflow.Ellipsis) },
            ) }
        }
    }
}

@Composable private fun ThemeSettingsRow(theme: PlainstrideThemeId, onClick: () -> Unit) {
    val colors = plainstrideThemeColors(theme, MaterialTheme.colorScheme.background.luminance() < 0.5f)
    ListItem(
        headlineContent = { Text(stringResource(R.string.theme)) },
        supportingContent = { Text(stringResource(themeName(theme)), color = MaterialTheme.colorScheme.onSurfaceVariant) },
        leadingContent = {
            Box(Modifier.size(width = 40.dp, height = 28.dp).background(Brush.horizontalGradient(colors.heroGradient), RoundedCornerShape(8.dp)))
        },
        trailingContent = { Icon(Icons.Default.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) },
        modifier = Modifier.clickable(role = Role.Button, onClick = onClick).heightIn(min = 64.dp),
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun AppearanceChooserScreen(
    appearance: AppearanceMode,
    selectedTheme: PlainstrideThemeId,
    onAppearance: (AppearanceMode) -> Unit,
    onTheme: (PlainstrideThemeId) -> Unit,
    onBack: () -> Unit,
) {
    BackHandler(onBack = onBack)
    Scaffold(containerColor = Color.Transparent, contentWindowInsets = WindowInsets(0), topBar = {
        TopAppBar(
            title = { Text(stringResource(R.string.appearance), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
            navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.back)) } },
        )
    }) { padding ->
        LazyColumn(Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(bottom = PrimaryBottomToolbarClearance)) {
            item { ChoiceRow(stringResource(R.string.mode), AppearanceMode.entries, appearance, { stringResource(when (it) { AppearanceMode.System -> R.string.system_mode; AppearanceMode.Light -> R.string.light_mode; AppearanceMode.Dark -> R.string.dark_mode }) }, onAppearance) }
            item { SectionTitle(stringResource(R.string.theme)) }
            items(PlainstrideThemeId.entries) { theme ->
                ThemeChoice(theme, theme == selectedTheme, onClick = { onTheme(theme) })
            }
        }
    }
}

@Composable private fun ThemeChoice(theme: PlainstrideThemeId, selected: Boolean, onClick: () -> Unit) {
    val dark = MaterialTheme.colorScheme.background.luminance() < 0.5f
    val colors = plainstrideThemeColors(theme, dark)
    ListItem(
        headlineContent = { Text(stringResource(themeName(theme))) },
        leadingContent = {
            Box(Modifier.size(width = 52.dp, height = 34.dp).shadow(6.dp, RoundedCornerShape(10.dp)).background(Brush.horizontalGradient(colors.heroGradient), RoundedCornerShape(10.dp)))
        },
        trailingContent = { if (selected) Icon(Icons.Default.CheckCircle, null, tint = MaterialTheme.colorScheme.primary) },
        modifier = Modifier
            .clickable(role = Role.RadioButton, onClick = onClick)
            .semantics { this.selected = selected },
    )
}

@Composable private fun ProfileDialog(account: com.plainstride.outbound.core.network.AccountDto?, dismiss: () -> Unit, save: (String, String?, String?) -> Unit) {
    var name by remember(account) { mutableStateOf(account?.displayName.orEmpty()) }
    var username by remember(account) { mutableStateOf(account?.username.orEmpty()) }
    var email by remember(account) { mutableStateOf(account?.contactEmail.orEmpty()) }
    val cleanedUsername = username.trim().lowercase()
    val usernameValid = cleanedUsername.isEmpty() || (cleanedUsername.length in 3..30 && cleanedUsername.all { it.isLetterOrDigit() || it == '_' || it == '-' })
    val usernameChanged = cleanedUsername != account?.username.orEmpty().lowercase()
    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text(stringResource(R.string.edit_profile)) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedTextField(name, { name = it.take(50) }, label = { Text(stringResource(R.string.display_name)) }, singleLine = true)
            OutlinedTextField(username, { username = it.lowercase().filter { character -> character.isLetterOrDigit() || character == '_' || character == '-' }.take(30) }, label = { Text(stringResource(R.string.username)) }, supportingText = { Text(stringResource(if (usernameValid) R.string.username_cooldown else R.string.username_invalid)) }, isError = !usernameValid, singleLine = true)
            OutlinedTextField(email, { email = it.take(254) }, label = { Text(stringResource(R.string.contact_email)) }, singleLine = true)
        } },
        confirmButton = { TextButton(onClick = { save(name.trim(), cleanedUsername.takeIf { it.isNotEmpty() }, email) }, enabled = name.isNotBlank() && usernameValid && (!usernameChanged || cleanedUsername.isNotEmpty())) { Text(stringResource(R.string.save)) } },
        dismissButton = { TextButton(onClick = dismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

private fun themeName(theme: PlainstrideThemeId) = when (theme) {
    PlainstrideThemeId.VictoryGold -> R.string.theme_victory_gold
    PlainstrideThemeId.Indigo -> R.string.theme_indigo
    PlainstrideThemeId.Ocean -> R.string.theme_ocean
    PlainstrideThemeId.Forest -> R.string.theme_forest
    PlainstrideThemeId.Rose -> R.string.theme_rose
    PlainstrideThemeId.Aurora -> R.string.theme_aurora
    PlainstrideThemeId.ElectricLime -> R.string.theme_electric_lime
    PlainstrideThemeId.NeonPulse -> R.string.theme_neon_pulse
}
