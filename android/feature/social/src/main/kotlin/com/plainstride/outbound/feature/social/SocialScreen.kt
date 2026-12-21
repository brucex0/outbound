package com.plainstride.outbound.feature.social

import android.graphics.BitmapFactory
import android.content.Intent
import android.text.format.DateUtils
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.border
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.DirectionsRun
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.serialization.json.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import java.time.Duration
import java.time.Instant
import com.plainstride.outbound.core.designsystem.*
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.core.model.activity.SharedLiveRun
import com.plainstride.outbound.core.model.activity.ActivityTrackPoint
import com.plainstride.outbound.core.model.activity.ActivityType
import com.plainstride.outbound.core.model.activity.GroupActivityParticipant
import com.plainstride.outbound.core.model.activity.GroupActivityPerson
import com.plainstride.outbound.core.model.activity.SavedActivity
import com.plainstride.outbound.feature.activity.ActivityRoutePublishDialog
import com.plainstride.outbound.feature.activity.ActivitySplitChart
import com.plainstride.outbound.feature.activity.ActivitySplitDisplay
import com.plainstride.outbound.feature.activity.ActivityExport
import com.plainstride.outbound.feature.activity.shareExport
import com.plainstride.outbound.feature.activity.ActivitySharePreview
import com.plainstride.outbound.feature.activity.ActivitySharePreparation
import com.plainstride.outbound.feature.activity.ActivityShareAssets
import com.plainstride.outbound.feature.activity.ActivityMapPhoto
import com.plainstride.outbound.feature.activity.rememberActivityPhotoMarkers
import com.plainstride.outbound.feature.activity.ActivityViewModel
import com.plainstride.outbound.feature.activity.decodeActivityPhoto
import com.plainstride.outbound.feature.activity.R as ActivityR

@Composable
fun SocialRoute(
    accountId: String, localeTag: String, inboxCount: Int = 0,
    unitSystem: MeasurementUnitSystem = MeasurementUnitSystem.metric,
    onConditions: () -> Unit = {}, onCommunity: () -> Unit = {}, onNotifications: () -> Unit = {},
    onOpenConnections: (String, Boolean) -> Unit,
    onOpenGroup: (String, String, String?) -> Unit,
    onOpenInvitation: (String) -> Unit,
    onRoutesTabSelected: () -> Unit = {}, onOpenSharedActivity: (String) -> Unit,
    onOpenSharedEvent: (String, String) -> Unit, onOpenSharedProfile: (SocialPerson) -> Unit,
    onOpenLiveCheer: (String) -> Unit = {}, communityRoutesContent: @Composable (Int) -> Unit = {},
    modifier: Modifier = Modifier, viewModel: SocialViewModel = hiltViewModel(),
    notificationAccessAvailable: Boolean = true, onEnableNotifications: () -> Unit = {},
) {
    var selectedTab by rememberSaveable { mutableStateOf(SocialFeatureTab.FEED) }
    var hasSelectedSocialTab by rememberSaveable { mutableStateOf(false) }
    var routeImportRequest by rememberSaveable { mutableStateOf(0) }
    var createGroup by rememberSaveable { mutableStateOf(false) }
    val feedListState = rememberLazyListState()
    LaunchedEffect(accountId, localeTag) { viewModel.start(accountId, localeTag) }
    SocialForegroundRefresh(viewModel)
    val state by viewModel.state.collectAsStateWithLifecycle()
    SocialFeedback(viewModel)
    LaunchedEffect(state.loading, state.home.connections.size) {
        if (!state.loading && !hasSelectedSocialTab) {
            selectedTab = if (state.home.connections.none { it.relationship in setOf("accepted", "connected") }) SocialFeatureTab.PEOPLE else SocialFeatureTab.FEED
        }
    }
    SocialScreen(state, selectedTab, { tab ->
        hasSelectedSocialTab = true
        selectedTab = tab
        if (tab == SocialFeatureTab.FEED) viewModel.refresh()
        if (tab == SocialFeatureTab.ROUTES) onRoutesTabSelected()
        if (tab == SocialFeatureTab.GROUPS) { viewModel.refresh(); viewModel.refreshGroupDirectory() }
        viewModel.trackSocialTabSelected(tab.analyticsValue)
    }, inboxCount, unitSystem, viewModel::refreshFeed, viewModel::search,
        { person -> viewModel.prepareProfile(person) { onOpenSharedProfile(person) } },
        { onOpenConnections("social_home_preview", false) },
        { onOpenConnections("social_create_menu", true) },
        { onOpenGroup(it.id, "groups", null) }, viewModel::openComments,
        { onOpenSharedActivity(it.id) },
        { type, id -> when (type) {
            "event" -> onOpenSharedEvent(id, "social_upcoming")
            "group" -> onOpenGroup(id, "groups", null)
            "invitation" -> onOpenInvitation(id)
        } }, onConditions, onCommunity, onNotifications, { routeImportRequest += 1 },
        viewModel::toggleCheer, viewModel::joinGroup, viewModel::loadMore, viewModel::report,
        viewModel::block, viewModel::deletePost,
        { it.connectionId?.let(viewModel::acceptConnection) },
        { it.connectionId?.let(viewModel::removeConnection) }, { createGroup = true },
        communityRoutesContent, modifier, viewModel, feedListState, routeImportRequest,
        notificationAccessAvailable, onEnableNotifications, onOpenLiveCheer,
        onOpenGroupInvitation = { id, invitation -> onOpenGroup(id, "invitation", invitation) },
    )
    if (createGroup) GroupCreateScreen(state.home.connections.filter { it.relationship in setOf("accepted", "connected") },
        { createGroup = false }, viewModel::trackGroupTemplateSelected,
        createCommunity = { body, runClub, photo, complete -> viewModel.setupCommunity(body,photo) { group ->
            complete(group)
            if(group!=null) { createGroup=false; onOpenGroup(group.id,if(runClub) "creation_run_club" else "creation_community",null) }
        } }) { template, name, city, people, interests, key, complete ->
        viewModel.createGroup(template, name, city, people, java.util.TimeZone.getDefault().id, key, activityInterests = interests) { success ->
            complete(success)
            if (success) {
                createGroup = false
                viewModel.state.value.selectedGroupDetail?.let { onOpenGroup(it.id, "creation", null) }
            }
        }
    }
    SocialComments(state, viewModel)
}

@Composable
private fun SocialForegroundRefresh(viewModel: SocialViewModel) {
    val lifecycleOwner = LocalLifecycleOwner.current
    LaunchedEffect(viewModel, lifecycleOwner) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) { viewModel.refreshActiveNow(); delay(30_000) }
        }
    }
}

/** Feature feedback is collected by the visible destination's own ViewModel. */
@Composable
private fun SocialFeedback(viewModel: SocialViewModel) {
    val context = LocalContext.current
    val resources = LocalResources.current
    LaunchedEffect(viewModel) {
        viewModel.connectionEffects.collect { effect ->
            when (effect) {
                is ConnectionEffect.ShareInvitation -> context.startActivity(Intent.createChooser(
                    Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT,
                        resources.getString(R.string.social_invitation_share_message, effect.url)), null))
                is ConnectionEffect.Feedback -> Toast.makeText(context,
                    connectionFeedbackResource(effect.value), Toast.LENGTH_SHORT).show()
            }
        }
    }
    LaunchedEffect(viewModel) {
        viewModel.messages.collect { message ->
            val resource = when (message) {
                SocialMessage.EVENT_CANCELLATION_FAILED -> R.string.group_event_cancel_failed
                SocialMessage.GROUP_JOINED -> R.string.group_toast_joined
                SocialMessage.GROUP_MEMBERSHIP_PENDING -> R.string.group_membership_pending
                SocialMessage.GROUP_DECLINED -> R.string.group_toast_declined
                SocialMessage.GROUP_INVITATION_FAILED -> R.string.group_invitation_action_failed
                SocialMessage.GROUP_PHOTO_FAILED -> R.string.community_photo_upload_failed
                SocialMessage.GROUP_CREATED -> R.string.group_toast_created
                SocialMessage.GROUP_CREATION_FAILED -> R.string.group_creation_failed
                SocialMessage.GROUP_SETTINGS_SAVED -> R.string.group_toast_saved
                SocialMessage.GROUP_SETTINGS_FAILED -> R.string.group_toast_save_failed
                SocialMessage.FEED_REFRESH_FAILED -> R.string.social_feed_refresh_failed
                SocialMessage.MAP_VISIBILITY_SAVED -> R.string.social_post_map_visibility_saved
                SocialMessage.MAP_VISIBILITY_FAILED -> R.string.social_post_map_visibility_failed
                SocialMessage.ACTION_FAILED -> R.string.social_profile_action_failed
                else -> null
            }
            resource?.let { Toast.makeText(context, it, Toast.LENGTH_SHORT).show() }
        }
    }
}

@Composable
private fun SocialComments(state: SocialUiState, viewModel: SocialViewModel) {
    state.selectedPost?.let { CommentsDialog(it, state.comments, state.commentsLoading, viewModel::addComment, viewModel::deleteComment, viewModel::reportComment) {
        viewModel.closeComments()
    } }
}

@Composable
fun ConnectionsDestination(
    accountId: String, localeTag: String, entrySource: String, startsAdding: Boolean,
    onOpenProfile: (SocialPerson) -> Unit, onOpenInvitation: (String) -> Unit,
    onOpenGroupInvitation: (String, String) -> Unit, onScanQr: () -> Unit, onMyQr: () -> Unit,
    onBack: () -> Unit, viewModel: SocialViewModel = hiltViewModel(),
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    var tracked by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(accountId, localeTag) { viewModel.start(accountId, localeTag, trackOpen = false) }
    LaunchedEffect(entrySource) {
        if (!tracked) { tracked = true; viewModel.trackConnectionsOpened(entrySource) }
    }
    SocialForegroundRefresh(viewModel)
    SocialFeedback(viewModel)
    ConnectionsScreen(state, startsAdding, viewModel::search,
        { person -> viewModel.prepareProfile(person) { onOpenProfile(person) } },
        { onOpenInvitation(it.id) }, onOpenGroupInvitation, onScanQr, onMyQr,
        viewModel::inviteByLink, { it.connectionId?.let(viewModel::acceptConnection) },
        { it.connectionId?.let(viewModel::removeConnection) },
        { it.connectionId?.let(viewModel::removeConnection) }, viewModel::loadMoreConnections, onBack)
}

@Composable
fun ConnectionScannerDestination(onCode: (String) -> Unit, onBack: () -> Unit, viewModel: SocialViewModel = hiltViewModel()) {
    ConnectionQrScannerScreen(false, null, viewModel::scannerOpened,
        { payload -> connectionCodeFromPayload(payload)?.let(onCode) }, onBack)
}

@Composable
fun SocialGroupDestination(
    accountId: String, localeTag: String, groupId: String, invitationId: String?, entrySource: String,
    unitSystem: MeasurementUnitSystem, onOpenEvent: (String, String) -> Unit,
    onOpenProfile: (SocialPerson, String) -> Unit,
    onBack: () -> Unit, viewModel: SocialViewModel = hiltViewModel(),
    photoViewModel: SocialViewModel = viewModel,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val photoState by photoViewModel.state.collectAsStateWithLifecycle()
    var showSetupNext by rememberSaveable(groupId) { mutableStateOf(entrySource in setOf("creation_run_club","creation_community")) }
    var shareGroup by remember { mutableStateOf<GroupSummary?>(null) }
    var inviteGroup by remember { mutableStateOf<GroupSummary?>(null) }
    var planningGroupActivity by rememberSaveable(groupId) { mutableStateOf(false) }
    var opened by remember { mutableStateOf(false) }
    LaunchedEffect(accountId, localeTag, groupId, invitationId) {
        viewModel.start(accountId, localeTag, trackOpen = false)
        if (viewModel.state.value.selectedGroupId != groupId) viewModel.loadGroup(groupId, entrySource, invitationId)
    }
    val lifecycleOwner = LocalLifecycleOwner.current
    var hasResumed by rememberSaveable(accountId, groupId) { mutableStateOf(false) }
    LaunchedEffect(viewModel, lifecycleOwner, groupId) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            if (hasResumed) viewModel.refreshSelectedGroup() else hasResumed = true
            kotlinx.coroutines.awaitCancellation()
        }
    }
    LaunchedEffect(state.selectedGroupId) {
        if (state.selectedGroupId != null) opened = true else if (opened) onBack()
    }
    SocialForegroundRefresh(viewModel)
    SocialFeedback(viewModel)
    if (photoViewModel !== viewModel) SocialFeedback(photoViewModel)
    if (state.selectedGroupDetail == null) {
        BackHandler { onBack() }
        GroupLoadingScreen(state.groupLoading, state.groupUnavailable, viewModel::retryGroup, onBack)
    } else if (state.selectedGroupDetail?.invitationPreview == true) {
        BackHandler { onBack() }
        GroupInvitationPreviewScreen(state.selectedGroupDetail!!, state.groupInvitationResponding, onBack) { accept ->
            viewModel.respondToGroupPreview(state.selectedGroupDetail!!, accept)
        }
    } else if (state.selectedGroupDetail != null) {
        val group = state.selectedGroupDetail!!
        BackHandler { onBack() }
        GroupDetailScreen(
            group = group,
            close = onBack,
            saveTheme = { draft, completed -> viewModel.saveGroupTheme(group, draft, completed) },
            archive = { viewModel.setGroupArchived(group, group.lifecycle != "archived") },
            invite = { viewModel.trackGroupInvitePickerOpened(); inviteGroup = group },
            shareGroup = { shareGroup=group },
            retryPhoto = if(group.id in photoState.pendingGroupPhotoIds) ({
                photoViewModel.retryGroupPhoto(group) { success -> if(success) viewModel.refreshSelectedGroup() }
                Unit
            }) else null,
            photoRetrying = photoState.groupPhotoRetrying,
            saveSettings = { name, city, day, zone, apply, muted, applyChanged, allowMembersToPlan -> viewModel.saveGroupSettings(group, name, city, day, zone, apply, muted, applyChanged, allowMembersToPlan) },
            leave = { viewModel.leaveGroup(group) },
            remove = { userId -> viewModel.removeGroupMember(group, userId) },
            cancelInvitation = { invitationId -> viewModel.cancelGroupInvitation(group, invitationId) },
            changeRole = { userId, role -> viewModel.updateGroupMemberRole(group, userId, role) },
            transferOwnership = { userId -> viewModel.transferGroupOwnership(group, userId) },
            trackMembersOpened = viewModel::trackGroupMembersOpened,
            openProfile = { person, source -> viewModel.prepareProfile(person) { onOpenProfile(person, source) } },
            unitSystem = unitSystem,
            trackMomentOpened = viewModel::trackGroupMomentOpened,
            loadMomentResults = viewModel::loadGroupMomentResults,
            loadMomentPhoto = viewModel::loadGroupMomentPhoto,
            planActivity = { planningGroupActivity = true },
            requestJoin = { viewModel.joinGroup(group) },
            openActivity = { eventId -> onOpenEvent(eventId, "group_up_next") },
            publishNotice = { title, body, pinned -> viewModel.createGroupNotice(group, title, body, pinned) },
            markNoticesRead = { viewModel.markGroupNoticesRead(group) },
            saveMembershipPolicy = { policy, required, allowed, completed -> viewModel.saveMembershipPolicy(group, policy, required, allowed, completed) },
            reviewMembership = { requestId, approve, completed -> viewModel.reviewMembership(group, requestId, approve, completed) },
        )

    }
    inviteGroup?.let { group ->
        val currentGroup = state.selectedGroupDetail?.takeIf { it.id == group.id } ?: group
        val excludedIds = currentGroup.members.map { it.person.id }.toSet() +
            currentGroup.invitations.filter { it.status in setOf("pending", "awaiting_approval") }.mapNotNull { it.recipient?.id }
        val eligibleConnections = state.home.connections.filterNot { it.id in excludedIds }
        PersonPickerDialog(stringResource(R.string.social_invite), eligibleConnections, { inviteGroup = null }) { person ->
            viewModel.inviteToGroup(currentGroup, listOf(person), java.util.UUID.randomUUID().toString())
            inviteGroup = null
        }
    }
    if (showSetupNext && state.selectedGroupDetail != null) {
        val runClub = entrySource == "creation_run_club"
        AlertDialog(
            onDismissRequest = { showSetupNext = false },
            title = { Text(stringResource(R.string.community_created)) },
            text = { Text(stringResource(if (runClub) R.string.community_next_step else R.string.community_next_activity_step)) },
            confirmButton = {
                TextButton({ showSetupNext = false; planningGroupActivity = true }) {
                    Text(stringResource(if (runClub) R.string.community_plan_first else R.string.group_plan_activity))
                }
            },
            dismissButton = {
                TextButton({ showSetupNext = false; shareGroup = state.selectedGroupDetail }) {
                    Text(stringResource(R.string.community_share))
                }
            },
        )
    }
    shareGroup?.let{CommunityShareSheet(it,viewModel){shareGroup=null}}
    state.selectedGroupDetail?.takeIf { planningGroupActivity && it.id == groupId }?.let { group -> GroupActivityComposer(close = { planningGroupActivity = false }, runClubPreset=entrySource=="creation_run_club", sourceGroupId=group.id, routeSaved={ viewModel.trackGroupEventRouteSaved(it) }, unitSystem=unitSystem, locationSelected = viewModel::trackGroupActivityLocation, mapOpened = viewModel::trackGroupActivityMapOpened) { body, completed -> viewModel.createGroupActivity(group, body, completed) } }

}

@Composable
@OptIn(ExperimentalMaterial3Api::class)
fun SocialActivityDetailDestination(
    accountId: String, localeTag: String,
    postId: String,
    onOpenGroupActivity: (String) -> Unit,
    unitSystem: MeasurementUnitSystem,
    viewModel: SocialViewModel,
    activityViewModel: ActivityViewModel,
    onPublishRoute: suspend (String, String) -> Boolean,
    onOpenSharedProfile: (SocialPerson) -> Unit,
    onBack: () -> Unit,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    var loading by remember(postId) { mutableStateOf(true) }
    var failed by remember(postId) { mutableStateOf(false) }
    var attempt by remember(postId) { mutableStateOf(0) }
    SocialFeedback(viewModel)
    LaunchedEffect(accountId, localeTag, postId, attempt) {
        viewModel.start(accountId, localeTag, trackOpen = false)
        loading = true
        failed = !viewModel.ensureActivityDetail(postId)
        loading = false
    }
    DisposableEffect(postId, viewModel) {
        onDispose {
            viewModel.closeComments()
            viewModel.closeActivityDetail()
        }
    }
    val post = state.selectedActivityPost?.takeIf { it.id == postId }
    if (post == null) {
        SocialDestinationStatus(!loading && failed, onBack) { attempt += 1 }
        return
    }
    SocialActivityDetail(
        post = post,
        onOpenGroupActivity = onOpenGroupActivity,
        unitSystem = unitSystem,
        photos = state.activityDetailPhotos,
        photosLoading = state.activityDetailPhotosLoading,
        photoBytes = state.activityDetailPhotoBytes,
        onBack = onBack,
        openProfile = { person -> viewModel.prepareProfile(person) { onOpenSharedProfile(person) } },
        cheer = { viewModel.toggleCheer(post) },
        comments = { viewModel.openComments(post) },
        trackSplitsViewed = viewModel::trackActivitySplitsViewed,
        loadShareAssets = { selected -> activityViewModel.loadShareAssets(requireNotNull(selected.activity).toSavedActivity(selected, state.activityDetailPhotos)) },
        createShareCard = { selected, bitmap -> selected.activity?.toSavedActivity(selected, state.activityDetailPhotos)?.let { activityViewModel.shareCard(it, bitmap, "social_feed") } },
        trackShareAction = activityViewModel::trackSocialShareAction,
        loadPhotoContent = viewModel::loadActivityPhotoContent,
        trackPhotoPreview = viewModel::trackActivityPhotoPreviewed,
        onPublishRoute = onPublishRoute,
        trackSaveRouteExposed = viewModel::trackSaveRouteExposed,
    )
    SocialComments(state, viewModel)
}

@Composable
@OptIn(ExperimentalMaterial3Api::class)
fun SocialActivityEventDestination(
    accountId: String, localeTag: String,
    eventId: String,
    unitSystem: MeasurementUnitSystem,
    groupRun: SharedLiveRun?,
    groupRunJoining: Boolean,
    onToggleActivityLiveMap: () -> Unit,
    onStartActivity: (SocialEvent) -> Unit,
    onOpenProfile: (SocialPerson) -> Unit,
    entrySource: String,
    viewModel: SocialViewModel,
    onBack: () -> Unit,
    coachContent: (@Composable (SocialEvent) -> Unit)? = null,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    SocialFeedback(viewModel)
    LaunchedEffect(accountId, localeTag, eventId, entrySource) {
        viewModel.start(accountId, localeTag, trackOpen = false)
        viewModel.loadEvent(eventId, entrySource)
    }
    val event = state.selectedEvent?.takeIf { it.id == eventId }
    if (event == null) {
        SocialDestinationStatus(
            state.destinationFailed,
            onBack,
            unavailableLabel = if (state.eventUnavailable) R.string.group_event_attendance_unavailable
                else R.string.social_destination_unavailable,
        ) { viewModel.loadEvent(eventId, entrySource) }
        return
    }
    var inviting by remember(event.id) { mutableStateOf(false) }
    var editing by rememberSaveable(event.id) { mutableStateOf(false) }
    val attendanceSnackbar = remember(accountId, event.id) { SnackbarHostState() }
    val rsvpSnackbar = remember(accountId, event.id) { SnackbarHostState() }
    val lifecycleOwner = LocalLifecycleOwner.current
    val resources = LocalResources.current
    LaunchedEffect(viewModel, attendanceSnackbar, rsvpSnackbar, lifecycleOwner, resources) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            viewModel.eventAttendanceFeedback.collectLatest { feedback ->
                val (host, message) = when (feedback) {
                    EventAttendanceFeedback.UPDATE_FAILED -> attendanceSnackbar to R.string.group_event_attendance_update_failed
                    EventAttendanceFeedback.REFRESH_FAILED -> attendanceSnackbar to R.string.group_event_attendance_refresh_failed
                    EventAttendanceFeedback.RSVP_JOINED -> rsvpSnackbar to com.plainstride.outbound.core.designsystem.R.string.group_activity_joined
                    EventAttendanceFeedback.RSVP_LEFT -> rsvpSnackbar to com.plainstride.outbound.core.designsystem.R.string.group_activity_left
                    EventAttendanceFeedback.RSVP_FAILED -> rsvpSnackbar to com.plainstride.outbound.core.designsystem.R.string.group_activity_rsvp_error
                    null -> return@collectLatest
                }
                host.showSnackbar(resources.getString(message))
            }
        }
    }
    SocialEventDetailScreen(event, accountId, unitSystem, { viewModel.closeEvent(); onBack() },
        { going, mode -> viewModel.setEventRsvp(event.id, going, mode) }, { inviting = true },
        { viewModel.refreshEvent(event.id) }, groupRun, groupRunJoining, onToggleActivityLiveMap, { onStartActivity(event) }, { editing = true }, state.eventCancelling,
        { person -> viewModel.prepareProfile(person) { onOpenProfile(person) } },
        { scope -> viewModel.cancelPlannedEvent(event, scope) { success -> if (success) { viewModel.closeEvent(); onBack() } } },
        participationUpdating = state.destinationLoading || state.eventParticipationUpdating ||
            state.eventAttendanceNeedsRefresh || state.destinationFailed,
        rsvpNeedsRefresh = state.eventRsvpNeedsRefresh,
        attendanceSnackbar = attendanceSnackbar,
        rsvpSnackbar = rsvpSnackbar,
        onAttendanceAction = { viewModel.changeEventAttendance(event.id, it) },
        onGuestLink = { enabled, completed -> viewModel.setGuestLink(event.id, enabled, completed) },
        onShareActivity = { weekly, completed -> viewModel.shareActivity(event, weekly, completed) },
        coachContent = { coachContent?.invoke(event) },
    )
    if (editing) GroupActivityComposer(close = { editing = false }, routeSaved={ viewModel.trackGroupEventRouteSaved(it, event.group != null) }, unitSystem=unitSystem, locationSelected = viewModel::trackGroupActivityLocation, mapOpened = viewModel::trackGroupActivityMapOpened, editingEvent = event) { body, completed -> viewModel.updatePlannedEvent(event, body, completed) }
    if (inviting) PersonPickerDialog(stringResource(R.string.social_invite), state.home.connections, { inviting = false }) { person ->
        viewModel.inviteToEvent(event, person); inviting = false
    }

}

@Composable
fun SocialProfileDestination(
    accountId: String, localeTag: String,
    personId: String? = null, connectionCode: String? = null, entrySource: String,
    initialPerson: SocialPerson? = null,
    viewModel: SocialViewModel, onOpenSharedActivity: (SocialPost) -> Unit, onBack: () -> Unit,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    val load = { if (connectionCode != null) viewModel.openConnectionCodeProfile(connectionCode)
        else personId?.let { viewModel.loadProfile(it, entrySource) }; Unit }
    LaunchedEffect(accountId, localeTag, personId, connectionCode) {
        viewModel.start(accountId, localeTag, trackOpen = false)
        if (initialPerson != null) viewModel.prepareProfile(initialPerson) {}.join()
        load()
    }
    SocialFeedback(viewModel)
    val person = state.selectedProfile
    if (person == null) {
        SocialDestinationStatus(state.destinationFailed, onBack, retry = load)
        return
    }
    val resolvedPerson = person
    val feedback = profileActionFeedback()
    ProfileScreen(
        person = resolvedPerson, report = { viewModel.reportPerson(resolvedPerson, it, feedback) },
        posts = state.home.posts.filter { it.author.id == person.id }, close = onBack,
        connect = { if (connectionCode != null) viewModel.connectFromConnectionCode() else viewModel.connect(person) },
        accept = { resolvedPerson.connectionId?.let(viewModel::acceptConnection) },
        remove = { resolvedPerson.connectionId?.let { viewModel.disconnectProfile(it, onBack, feedback) } },
        isCurrentUser = person.id == accountId || state.connectionProfileIsSelf, isProcessing = state.connectionRequestLoading,
        useDialog = false, openActivity = onOpenSharedActivity,
    )
}

@Composable
fun SocialInvitationDestination(
    accountId: String, localeTag: String,
    invitationId: String, viewModel: SocialViewModel,
    onOpenGroup: (String, String) -> Unit, onBack: () -> Unit,
) {
    val state by viewModel.state.collectAsStateWithLifecycle()
    var responding by remember { mutableStateOf(false) }
    LaunchedEffect(accountId, localeTag, invitationId) {
        viewModel.start(accountId, localeTag, trackOpen = false)
        viewModel.loadInvitation(invitationId)
    }
    SocialFeedback(viewModel)
    val invitation = state.selectedInvitation
    if (invitation == null) {
        SocialDestinationStatus(state.destinationFailed, onBack) { viewModel.loadInvitation(invitationId) }
        return
    }
    if (invitation.kind == "group" && invitation.objectId != null) {
        LaunchedEffect(invitation.id) { onOpenGroup(invitation.objectId, invitation.id) }
        return
    }
    Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.social_back)) }
            Spacer(Modifier.weight(1f))
        }
        Text(invitation.title, style = MaterialTheme.typography.headlineSmall)
        listOf(true, false).forEach { accept ->
            Button(onClick = {
                responding = true
                viewModel.respondToInvitation(invitation, accept) { success ->
                    responding = false
                    if (success) onBack()
                }
            }, enabled = !responding) { Text(stringResource(if (accept) R.string.social_accept else R.string.social_decline)) }
        }
    }
}

@Composable
fun GroupInviteDestination(token: String, viewModel: SocialViewModel, onResolved: (String) -> Unit, onBack: () -> Unit) {
    if(token.startsWith("community:")) { CommunityInviteDestination(token.removePrefix("community:"),viewModel,onResolved,onBack); return }
    val state by viewModel.state.collectAsStateWithLifecycle()
    LaunchedEffect(token) { viewModel.resolveGroupInvite(token, onResolved) }
    SocialFeedback(viewModel)
    SocialDestinationStatus(state.destinationFailed, onBack) { viewModel.resolveGroupInvite(token, onResolved) }
}

@Composable
@OptIn(ExperimentalMaterial3Api::class)
private fun SocialDestinationStatus(
    failed: Boolean,
    onBack: () -> Unit,
    unavailableLabel: Int = R.string.social_destination_unavailable,
    retry: () -> Unit,
) {
    Scaffold(topBar = { TopAppBar(title = {}, navigationIcon = {
        IconButton(onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.social_back)) }
    }) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).padding(horizontal = 24.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
            if (failed) {
                Text(stringResource(unavailableLabel), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                TextButton(retry) { Text(stringResource(R.string.social_destination_retry)) }
            } else CircularProgressIndicator()
        }
    }
}

private enum class SocialFeatureTab(val analyticsValue: String, val label: Int) {
    FEED("feed", R.string.social_tab_feed),
    PEOPLE("people", R.string.social_tab_people),
    GROUPS("groups", R.string.social_tab_groups),
    ROUTES("routes", R.string.social_tab_routes),
}

private fun connectionFeedbackResource(value: ConnectionFeedback) = when (value) {
    ConnectionFeedback.REQUESTED -> R.string.social_connection_request_sent
    ConnectionFeedback.ALREADY_PENDING -> R.string.social_connection_request_already_sent
    ConnectionFeedback.INCOMING_PENDING -> R.string.social_connection_request_incoming
    ConnectionFeedback.ALREADY_CONNECTED -> R.string.social_already_connected
    ConnectionFeedback.SELF -> R.string.social_self_qr_code
    ConnectionFeedback.UPDATED -> R.string.social_connection_request_updated
    ConnectionFeedback.REQUEST_FAILED -> R.string.social_connection_request_failed
    ConnectionFeedback.PROFILE_LOAD_FAILED -> R.string.social_qr_load_failure
    ConnectionFeedback.INVITE_LINK_FAILED -> R.string.social_invite_link_failed
}
@Composable private fun ActionDialog(title:String,action:String,onAction:()->Unit,onClose:()->Unit)=AlertDialog(onDismissRequest=onClose,title={Text(title)},confirmButton={TextButton(onAction){Text(action)}},dismissButton={TextButton(onClose){Text(stringResource(R.string.social_done))}})

@Composable private fun ConnectionProfileLoadingScreen() = Dialog(onDismissRequest = {}, properties = DialogProperties(usePlatformDefaultWidth = false)) {
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                CircularProgressIndicator()
                Text(stringResource(R.string.social_checking_qr_code), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun SocialScreen(state: SocialUiState, selectedTab: SocialFeatureTab, selectTab: (SocialFeatureTab) -> Unit, inboxCount: Int, unitSystem: MeasurementUnitSystem, refresh: () -> Unit, search: (String) -> Unit, openProfile: (SocialPerson) -> Unit, openConnections: () -> Unit, addConnection: () -> Unit, openGroup: (GroupSummary) -> Unit, comments: (SocialPost) -> Unit, openActivity:(SocialPost)->Unit, openTarget:(String,String)->Unit, conditions:()->Unit, community:()->Unit, notifications:()->Unit, requestRouteImport:()->Unit, cheer: (SocialPost) -> Unit, group: (GroupSummary) -> Unit, loadMore: () -> Unit, report: (SocialPost, String) -> Unit, block: (SocialPost) -> Unit, deletePost: (SocialPost) -> Unit, acceptRequest: (SocialPerson) -> Unit, declineRequest: (SocialPerson) -> Unit, createGroup:()->Unit, communityRoutesContent: @Composable (Int) -> Unit, modifier: Modifier, viewModel: SocialViewModel, feedListState: LazyListState, routeImportRequest:Int, notificationAccessAvailable: Boolean, onEnableNotifications: () -> Unit, onOpenLiveCheer: (String) -> Unit, onOpenGroupInvitation: (String, String) -> Unit) {
    var safetyPost by remember { mutableStateOf<SocialPost?>(null) }
    var blockConfirmationPost by remember { mutableStateOf<SocialPost?>(null) }
    var deletionConfirmationPost by remember { mutableStateOf<SocialPost?>(null) }
    var mapVisibilityPost by remember { mutableStateOf<SocialPost?>(null) }
    val context = LocalContext.current
    val deletionPreferences = remember { context.getSharedPreferences("social_preferences", android.content.Context.MODE_PRIVATE) }
    var skipDeletionConfirmation by rememberSaveable { mutableStateOf(deletionPreferences.getBoolean("skip_post_deletion_confirmation", false)) }
    var skipFutureDeletionConfirmations by rememberSaveable { mutableStateOf(false) }
    var trackedActiveNowExposure by rememberSaveable { mutableStateOf(false) }
    var trackedUpcomingExposure by rememberSaveable { mutableStateOf(false) }
    var trackedFirstFeedCard by rememberSaveable { mutableStateOf(false) }
    var createMenuExpanded by remember { mutableStateOf(false) }
    val acceptedConnections = state.home.connections.filter { it.relationship in setOf("accepted", "connected") }.sortedWith(compareByDescending<SocialPerson> { it.isActive }.thenBy { it.displayName.substringBefore(' ').lowercase() })
    val activeConnections = acceptedConnections.filter(SocialPerson::isActive)
    val incomingRequests = state.home.connections.filter { it.relationship == "pending" && it.connectionDirection == "incoming" }
    val groupInvitations = state.home.invitations.filter { it.kind == "group" }
    val groupAttention = groupInvitations.count { it.status == "pending" } + state.home.groups.sumOf { it.unreadNoticeCount + it.pendingRequestCount }
    LaunchedEffect(selectedTab, activeConnections.size) {
        if (selectedTab == SocialFeatureTab.FEED && activeConnections.isNotEmpty() && !trackedActiveNowExposure) {
            trackedActiveNowExposure = true
            viewModel.trackActiveNowExposed(activeConnections.size)
        }
    }
    LaunchedEffect(selectedTab, state.home.upcomingRuns.size) {
        if (selectedTab == SocialFeatureTab.FEED && state.home.upcomingRuns.isNotEmpty() && !trackedUpcomingExposure) {
            trackedUpcomingExposure = true
            viewModel.trackUpcomingExposed(state.home.upcomingRuns)
        }
    }
    LaunchedEffect(selectedTab, state.home.posts.firstOrNull()?.id) {
        if (selectedTab == SocialFeatureTab.FEED && state.home.posts.isNotEmpty() && !trackedFirstFeedCard) {
            trackedFirstFeedCard = true
            viewModel.trackFirstFeedCardVisible(state.home.posts.first())
        }
    }
    Column(modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 2.dp), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) {
            com.plainstride.outbound.core.designsystem.ConnectionsAction()
            SocialIconButton(conditions, stringResource(R.string.social_conditions)) { Icon(Icons.Outlined.WbSunny, null) }
            Box {
                SocialIconButton({ createMenuExpanded = true }, stringResource(R.string.social_more)) { Icon(Icons.Outlined.AddCircle, null) }
                DropdownMenu(expanded = createMenuExpanded, onDismissRequest = { createMenuExpanded = false }) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.social_add_connection)) },
                        leadingIcon = { Icon(Icons.Outlined.PersonAdd, null) },
                        onClick = { createMenuExpanded = false; addConnection() },
                    )
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.social_group_create)) },
                        leadingIcon = { Icon(Icons.Outlined.GroupAdd, null) },
                        onClick = { createMenuExpanded = false; createGroup() },
                    )
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.social_tab_routes)) },
                        leadingIcon = { Icon(Icons.Outlined.FileDownload, null) },
                        onClick = { createMenuExpanded = false; selectTab(SocialFeatureTab.ROUTES); requestRouteImport() },
                    )
                }
            }
            SocialIconButton(notifications, stringResource(R.string.social_notifications)) {
                NotificationCenterIcon(
                    badgeLabel = inboxCount.takeIf { it > 0 }?.let { if (it > 9) "9+" else it.toString() },
                    contentDescription = null,
                )
            }
        }
        Row(
            Modifier.fillMaxWidth()
                .background(MaterialTheme.colorScheme.surface)
                .padding(horizontal = 6.dp, vertical = 3.dp),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            SocialFeatureTab.entries.forEach { tab ->
                val count = when (tab) {
                    SocialFeatureTab.PEOPLE -> incomingRequests.size
                    SocialFeatureTab.GROUPS -> groupAttention
                    else -> 0
                }
                TextButton(
                    onClick = { selectTab(tab) },
                    modifier = Modifier.weight(1f).heightIn(min = 48.dp),
                    contentPadding = PaddingValues(horizontal = 2.dp, vertical = 2.dp),
                ) {
                    BadgedBox({ if (count > 0) Badge { Text(if (count > 9) "9+" else count.toString()) } }) {
                        Text(
                            stringResource(tab.label),
                            style = if (selectedTab == tab) MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Bold) else MaterialTheme.typography.labelLarge,
                            color = if (selectedTab == tab) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
        if (!notificationAccessAvailable) SocialNotificationPermissionPrompt(onEnableNotifications)
        when (selectedTab) {
            SocialFeatureTab.FEED -> PullToRefreshBox(
                isRefreshing = state.refreshing,
                onRefresh = refresh,
                modifier = Modifier.weight(1f),
            ) {
            LazyColumn(Modifier.fillMaxSize(), state = feedListState, contentPadding = PaddingValues(top = 16.dp, bottom = 16.dp + PrimaryBottomToolbarClearance), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (activeConnections.isNotEmpty()) item {
                    Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        SectionHeader(stringResource(R.string.social_active_now_title))
                        LazyRow(Modifier.height(96.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), contentPadding = PaddingValues(horizontal = 1.dp)) {
                            items(activeConnections, key = SocialPerson::id) { person ->
                                val session = state.liveSessions.firstOrNull { it.runner.id == person.id && it.status == "active" }
                                val activePersonLabel = stringResource(R.string.social_active_now_person, person.displayName)
                                val actionHint = stringResource(if (session != null) R.string.social_active_now_cheer_hint else R.string.social_active_now_profile_hint)
                                val selectPerson: () -> Unit = {
                                    viewModel.trackActiveNowSelected(if (session != null) "cheer" else "profile")
                                    if (session != null) onOpenLiveCheer(session.id) else openProfile(person)
                                }
                                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                    SocialProfileAvatar(person, { member -> viewModel.trackActiveNowSelected("profile"); openProfile(member) }, size = 40.dp)
                                    Row(Modifier.width(72.dp).heightIn(min = 48.dp).clickable(onClickLabel = actionHint, onClick = selectPerson)
                                        .clearAndSetSemantics {
                                            contentDescription = activePersonLabel
                                            role = Role.Button
                                            onClick(actionHint) { selectPerson(); true }
                                        }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center) {
                                        Text(person.displayName.substringBefore(' '), maxLines = 1, style = MaterialTheme.typography.labelSmall)
                                        if (session != null) Icon(Icons.Outlined.GraphicEq, null, Modifier.size(12.dp))
                                    }
                                }
                            }
                        }
                    }
                }
                if (state.home.upcomingRuns.isNotEmpty()) {
                    item { Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) { SectionHeader(stringResource(R.string.social_upcoming), action = stringResource(R.string.social_discover), onAction = community) } }
                    item {
                        LazyRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(horizontal = 1.dp)) {
                            items(prioritizeUpcomingEvents(state.home.upcomingRuns).take(3), key = SocialEvent::id) { event -> UpcomingEventCard(event) { viewModel.trackUpcomingSelected("card"); openTarget("event", event.id) } }
                        }
                    }
                }
                item { Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) { SectionHeader(stringResource(R.string.social_activity_feed)) } }
                items(state.home.posts, key = SocialPost::id) { post ->
                    LaunchedEffect(post.id, post.activity?.isIndoor, post.activity?.indoorArea) {
                        post.activity?.let { viewModel.trackIndoorExposed(it) }
                    }
                    PostCard(
                        post, unitSystem, viewModel::loadFeedPhotoThumbnail, { openProfile(post.author) },
                        { if (post.activity != null) openActivity(post) }, { cheer(post) }, { comments(post) }, openProfile,
                        safety = {
                            if (post.isCurrentUser) {
                                if (skipDeletionConfirmation) deletePost(post) else deletionConfirmationPost = post
                            } else safetyPost = post
                        },
                        openEvent = { id -> openTarget("event", id) },
                        mapVisibility = { mapVisibilityPost = post },
                        isMapVisibilityPending = post.id in state.pendingMapVisibilityPosts,
                    )
                }
                if (!state.loading && state.home.posts.isEmpty()) item {
                    Box(Modifier.padding(horizontal = 16.dp)) { SocialCard {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.AutoMirrored.Outlined.DirectionsRun, null, Modifier.size(28.dp), tint = MaterialTheme.colorScheme.primary)
                            Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(stringResource(R.string.social_feed_empty_title), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                                Text(stringResource(R.string.social_feed_empty), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    } }
                }
                if (state.loading) item { Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } }
                if (state.home.nextCursor != null) item(key = "feed-page-${state.home.nextCursor}") {
                    when {
                        state.feedLoadFailed -> TextButton(loadMore, Modifier.fillMaxWidth().padding(horizontal = 16.dp)) { Text(stringResource(R.string.social_feed_load_more_failed)) }
                        state.feedLoading -> Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) }
                        else -> LaunchedEffect(state.home.nextCursor) { loadMore() }
                    }
                }
            }
            }
            SocialFeatureTab.PEOPLE -> LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(start = 16.dp, top = 16.dp, end = 16.dp, bottom = 16.dp + PrimaryBottomToolbarClearance), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                item { OutlinedTextField(state.search, search, Modifier.fillMaxWidth(), singleLine = true, label = { Text(stringResource(R.string.social_search_people)) }, leadingIcon = { Icon(Icons.Outlined.Search, null) }) }
                if (state.searchResults.isNotEmpty()) { item { SectionHeader(stringResource(R.string.social_search_people)) }; items(state.searchResults, key = SocialPerson::id) { person -> PersonRow(person) { openProfile(person) } } }
                if (incomingRequests.isNotEmpty()) { item { SectionHeader(stringResource(R.string.social_requests)) }; items(incomingRequests, key = SocialPerson::id) { person -> RequesterCard(person, { openProfile(person) }, { acceptRequest(person) }, { declineRequest(person) }) } }
                val showAllConnections = acceptedConnections.size > 8 || state.home.connectionNextCursor != null
                item { SectionHeader(stringResource(R.string.social_connections), action = if (showAllConnections) stringResource(R.string.social_all) else null, onAction = openConnections) }
                if (acceptedConnections.isEmpty()) item { EmptyCard(stringResource(R.string.social_connections_empty), Icons.Outlined.PersonAdd) }
                items(acceptedConnections.take(8), key = SocialPerson::id) { person -> PersonRow(person) { openProfile(person) } }
            }
            SocialFeatureTab.GROUPS -> LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(start = 16.dp, top = 16.dp, end = 16.dp, bottom = 16.dp + PrimaryBottomToolbarClearance), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (groupInvitations.isNotEmpty()) { item { SectionHeader(stringResource(R.string.social_invite)) }; items(groupInvitations, key = SocialInvitation::id) { invitation -> InvitationCard(invitation, { openTarget("invitation", invitation.id) }) { invitation.objectId?.let { onOpenGroupInvitation(it, invitation.id) } } } }
                item { SectionHeader(stringResource(R.string.social_groups), action = stringResource(R.string.social_group_create), onAction = createGroup) }
                if (state.home.groups.isEmpty() && !state.loading) item { CompanionCard(onClick = createGroup) { Text(stringResource(R.string.social_group_empty), fontWeight = FontWeight.SemiBold); Spacer(Modifier.height(10.dp)); Text(stringResource(R.string.social_group_create), fontWeight = FontWeight.Bold) } }
                items(state.home.groups, key = GroupSummary::id) { item -> GroupCard(item, groupDisplayName(item, state.home.groups), { openGroup(item) }) { group(item) } }
                item { SectionHeader(stringResource(R.string.group_discover_title)) }
                item {
                    OutlinedTextField(
                        value = state.groupDirectoryQuery,
                        onValueChange = viewModel::searchGroupDirectory,
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text(stringResource(R.string.group_discover_search)) },
                        leadingIcon = { Icon(Icons.Outlined.Search, null) },
                    )
                }
                if (state.groupDirectoryLoading) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
                val discoverGroups = state.groupDirectory.filter { it.currentUserRole == null }
                if (!state.groupDirectoryLoading && discoverGroups.isEmpty()) {
                    item {
                        SocialCard {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(Icons.Outlined.TravelExplore, null, tint = MaterialTheme.colorScheme.primary)
                                Column {
                                    Text(stringResource(R.string.group_discover_empty_title), fontWeight = FontWeight.SemiBold)
                                    Text(stringResource(R.string.group_discover_empty_detail), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                } else {
                    items(discoverGroups, key = GroupSummary::id) { item -> GroupCard(item, groupDisplayName(item, discoverGroups), { openGroup(item) }) { group(item) } }
                }
                if (state.groupDirectoryNextCursor != null && !state.groupDirectoryLoading) {
                    item { TextButton(viewModel::loadMoreGroupDirectory, Modifier.fillMaxWidth()) { Text(stringResource(R.string.group_discover_load_more)) } }
                }
                if (state.groupDirectoryFailed) item { TextButton(viewModel::refreshGroupDirectory, Modifier.fillMaxWidth()) { Text(stringResource(R.string.social_feed_load_more_failed)) } }
                if (state.loading) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
            }
            SocialFeatureTab.ROUTES -> Box(Modifier.weight(1f)) { communityRoutesContent(routeImportRequest) }
        }
    }
    safetyPost?.takeUnless(SocialPost::isCurrentUser)?.let { post -> var reason by remember { mutableStateOf(ReportReason.OTHER) }; AlertDialog(onDismissRequest = { safetyPost = null }, title = { Text(stringResource(R.string.social_safety_title)) }, text = { Column { Text(stringResource(R.string.social_safety_body)); ReportReason.entries.forEach { option -> Row(verticalAlignment=Alignment.CenterVertically){RadioButton(reason==option,{reason=option});Text(reportReasonLabel(option))} } } }, confirmButton = { TextButton({ report(post, reason.wireValue); safetyPost = null }) { Text(stringResource(R.string.social_report)) } }, dismissButton = { TextButton({ blockConfirmationPost = post; safetyPost = null }) { Text(stringResource(R.string.social_block)) } }) }
    blockConfirmationPost?.let { post -> AlertDialog(onDismissRequest = { blockConfirmationPost = null }, title = { Text(stringResource(R.string.social_block_confirmation_title)) }, text = { Text(stringResource(R.string.social_block_confirmation_message)) }, confirmButton = { TextButton({ block(post); blockConfirmationPost = null }, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.social_block)) } }, dismissButton = { TextButton({ blockConfirmationPost = null }) { Text(stringResource(R.string.social_cancel)) } }) }
    mapVisibilityPost?.let { post ->
        val isHidden = post.hideRouteEndpoints == true
        AlertDialog(
            onDismissRequest = { mapVisibilityPost = null },
            title = { Text(stringResource(R.string.social_post_map_visibility)) },
            text = {
                Text(stringResource(if (isHidden) R.string.social_post_route_ends_hidden else R.string.social_post_route_ends_visible))
            },
            confirmButton = {
                Button(onClick = {
                    viewModel.setPostMapVisibility(post, hideRouteEndpoints = !isHidden)
                    mapVisibilityPost = null
                }) {
                    Text(stringResource(if (isHidden) R.string.social_post_show_full_route else R.string.social_post_hide_route_ends))
                }
            },
            dismissButton = {
                TextButton(
                    onClick = { mapVisibilityPost = null },
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
                ) { Text(stringResource(R.string.social_cancel)) }
            },
        )
    }
    deletionConfirmationPost?.let { post -> AlertDialog(onDismissRequest = { deletionConfirmationPost = null; skipFutureDeletionConfirmations = false }, title = { Text(stringResource(R.string.social_delete_post_confirmation_title)) }, text = { Column { Text(stringResource(R.string.social_delete_post_confirmation_message)); Row(verticalAlignment = Alignment.CenterVertically) { Checkbox(skipFutureDeletionConfirmations, { skipFutureDeletionConfirmations = it }); Text(stringResource(R.string.social_dont_ask_again)) } } }, confirmButton = { TextButton({ if (skipFutureDeletionConfirmations) { skipDeletionConfirmation = true; deletionPreferences.edit().putBoolean("skip_post_deletion_confirmation", true).apply() }; deletePost(post); deletionConfirmationPost = null }, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.social_delete_post)) } }, dismissButton = { TextButton({ deletionConfirmationPost = null; skipFutureDeletionConfirmations = false }) { Text(stringResource(R.string.social_cancel)) } }) }
}

@Composable
private fun SocialNotificationPermissionPrompt(onEnable: () -> Unit) {
    ElevatedCard(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = stringResource(R.string.social_notifications_permission_primer_title),
                style = MaterialTheme.typography.titleSmall,
            )
            Text(
                text = stringResource(R.string.social_notifications_permission_body),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(onClick = onEnable, modifier = Modifier.fillMaxWidth()) {
                Text(stringResource(R.string.social_notifications_permission_enable))
            }
        }
    }
}

@Composable private fun SectionHeader(text: String, action: String? = null, onAction: () -> Unit = {}) = Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) { Text(text.uppercase(), Modifier.weight(1f), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant); action?.let { TextButton(onAction) { Text(it, fontWeight = FontWeight.SemiBold) } } }
@Composable private fun SocialCard(onClick: (() -> Unit)? = null, containerColor: androidx.compose.ui.graphics.Color = MaterialTheme.colorScheme.surface, content: @Composable ColumnScope.() -> Unit) { val shape = RoundedCornerShape(18.dp); if (onClick == null) Card(Modifier.fillMaxWidth(), shape = shape, colors = CardDefaults.cardColors(containerColor = containerColor), elevation = CardDefaults.cardElevation(2.dp)) { Column(Modifier.padding(16.dp), content = content) } else Card(onClick, Modifier.fillMaxWidth(), shape = shape, colors = CardDefaults.cardColors(containerColor = containerColor), elevation = CardDefaults.cardElevation(2.dp)) { Column(Modifier.padding(16.dp), content = content) } }
@Composable private fun CompanionCard(onClick: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val theme = LocalPlainstrideThemeColors.current
    Card(
        onClick,
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        colors = CardDefaults.cardColors(containerColor = androidx.compose.ui.graphics.Color.Transparent),
        elevation = CardDefaults.cardElevation(2.dp),
    ) {
        CompositionLocalProvider(LocalContentColor provides theme.heroForeground) {
            Column(
                Modifier.fillMaxWidth().background(Brush.linearGradient(theme.heroGradient)).padding(22.dp),
                content = content,
            )
        }
    }
}
@Composable private fun EmptyCard(text: String, icon: androidx.compose.ui.graphics.vector.ImageVector) = SocialCard { Row(verticalAlignment = Alignment.CenterVertically) { Icon(icon, null, Modifier.size(28.dp), tint = MaterialTheme.colorScheme.primary); Spacer(Modifier.width(12.dp)); Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) } }
@Composable private fun ConnectionsPlaceholder() = SocialCard { Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) { repeat(4) { Column(horizontalAlignment = Alignment.CenterHorizontally) { Surface(Modifier.size(40.dp), shape = CircleShape, color = MaterialTheme.colorScheme.primaryContainer) {}; Spacer(Modifier.height(6.dp)); LinearProgressIndicator(Modifier.width(48.dp)) } } } }
@Composable private fun PersonPreview(person: SocialPerson, click: () -> Unit) = TextButton(click, contentPadding = PaddingValues(horizontal = 3.dp)) { Column(Modifier.width(64.dp),horizontalAlignment = Alignment.CenterHorizontally) { Box { SocialAvatar(person, 40.dp); if (person.isActive) Surface(Modifier.size(12.dp).align(Alignment.BottomEnd), shape = CircleShape, color = androidx.compose.ui.graphics.Color(0xFF34C759), border = androidx.compose.foundation.BorderStroke(2.dp, MaterialTheme.colorScheme.surface)) {} }; Spacer(Modifier.height(6.dp)); Text(person.displayName.substringBefore(' '), Modifier.fillMaxWidth(), maxLines = 1, textAlign=androidx.compose.ui.text.style.TextAlign.Center, style = MaterialTheme.typography.labelSmall) } }

/** Shared Connections element used by both Social and Me. */
@Composable
fun SocialConnectionsPreview(
    connections: List<SocialPerson>,
    loading: Boolean = false,
    onOpenAll: () -> Unit,
    onOpenProfile: (SocialPerson) -> Unit,
) = when {
    loading -> ConnectionsPlaceholder()
    connections.isEmpty() -> EmptyCard(stringResource(R.string.social_connections_empty), Icons.Outlined.PersonAdd)
    else -> SocialCard(onClick = onOpenAll) {
        LazyRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            items(connections.take(8), key = SocialPerson::id) { person ->
                PersonPreview(person) { onOpenProfile(person) }
            }
        }
    }
}
@Composable private fun SocialIconButton(onClick: () -> Unit, label: String, content: @Composable () -> Unit) = IconButton(onClick, Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp).semantics { contentDescription = label }) { Surface(shape = CircleShape, color = MaterialTheme.colorScheme.primary.copy(alpha = .10f)) { Box(Modifier.size(36.dp), contentAlignment = Alignment.Center) { content() } } }
@Composable private fun PersonRow(person: SocialPerson, click: () -> Unit) = TextButton(click, Modifier.fillMaxWidth()) { SocialAvatar(person); Spacer(Modifier.width(12.dp)); Column(Modifier.weight(1f), horizontalAlignment = Alignment.Start) { Text(person.displayName); person.username?.let { Text("@$it", style = MaterialTheme.typography.bodySmall) } } }
@Composable private fun RequesterCard(person: SocialPerson, openProfile: () -> Unit, accept: () -> Unit, decline: () -> Unit) = SocialCard(onClick = openProfile) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        SocialAvatar(person)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(person.displayName, fontWeight = FontWeight.SemiBold)
            person.username?.let { Text("@$it", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
        SocialIconButton(accept, stringResource(R.string.social_accept)) {
            Icon(Icons.Outlined.Check, null)
        }
        SocialIconButton(decline, stringResource(R.string.social_decline)) {
            Icon(Icons.Outlined.Close, null, tint = MaterialTheme.colorScheme.error)
        }
    }
}
@Composable
private fun ConnectionsScreen(
    state: SocialUiState,
    startsAdding: Boolean,
    search: (String) -> Unit,
    openProfile: (SocialPerson) -> Unit,
    reviewInvitation: (SocialInvitation) -> Unit,
    openGroupInvitation: (String, String) -> Unit,
    scanQr: () -> Unit,
    showQr: () -> Unit,
    inviteByLink: () -> Unit,
    acceptRequest: (SocialPerson) -> Unit,
    declineRequest: (SocialPerson) -> Unit,
    cancelRequest: (SocialPerson) -> Unit,
    loadMoreConnections: () -> Unit,
    close: () -> Unit,
) {
    var addMenuExpanded by remember { mutableStateOf(false) }
    val focusRequester = remember { FocusRequester() }
    var focusedAdding by rememberSaveable { mutableStateOf(false) }
    val keyboardController = LocalSoftwareKeyboardController.current
    LaunchedEffect(startsAdding) {
        if (startsAdding && !focusedAdding) {
            focusedAdding = true
            withFrameNanos { }
            focusRequester.requestFocus()
            keyboardController?.show()
        }
    }
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Column(Modifier.padding(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(if (startsAdding) R.string.social_add_connection else R.string.social_connections), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                Box {
                    IconButton({ addMenuExpanded = true }, Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)) {
                        Icon(Icons.Outlined.Add, stringResource(R.string.social_add_connection))
                    }
                    DropdownMenu(addMenuExpanded, { addMenuExpanded = false }) {
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.social_scan_qr_code)) },
                            leadingIcon = { Icon(Icons.Outlined.QrCodeScanner, null) },
                            onClick = { addMenuExpanded = false; scanQr() },
                        )
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.social_show_my_qr_code)) },
                            leadingIcon = { Icon(Icons.Outlined.QrCode, null) },
                            onClick = { addMenuExpanded = false; showQr() },
                        )
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.social_invite_by_link)) },
                            leadingIcon = { Icon(Icons.Outlined.Share, null) },
                            onClick = { addMenuExpanded = false; inviteByLink() },
                        )
                    }
                }
                TextButton(close) { Text(stringResource(R.string.social_done)) }
            }
            OutlinedTextField(state.search, search, Modifier.fillMaxWidth().focusRequester(focusRequester), singleLine = true, label = { Text(stringResource(R.string.social_search_people)) }, leadingIcon = { Icon(Icons.Outlined.Search, null) })
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (state.searchResults.isNotEmpty()) { item { SectionHeader(stringResource(R.string.social_search_people)) }; items(state.searchResults, key = SocialPerson::id) { PersonRow(it) { openProfile(it) } } }
                val incoming = state.home.connections.filter { it.relationship == "pending" && it.connectionDirection == "incoming" }
                if (incoming.isNotEmpty()) { item { SectionHeader(stringResource(R.string.social_requests)) }; items(incoming, key = SocialPerson::id) { person -> RequesterCard(person, { openProfile(person) }, { acceptRequest(person) }, { declineRequest(person) }) } }
                if (state.home.invitations.isNotEmpty()) { item { SectionHeader(stringResource(R.string.social_invite)) }; items(state.home.invitations, key = SocialInvitation::id) { invitation -> InvitationCard(invitation, { reviewInvitation(invitation) }) { if (invitation.kind == "group" && invitation.objectId != null) openGroupInvitation(invitation.objectId, invitation.id) else reviewInvitation(invitation) } } }
                val accepted = state.home.connections.filter { it.relationship in setOf("accepted", "connected") }
                if (accepted.isNotEmpty()) { item { SectionHeader(stringResource(R.string.social_connections)) }; items(accepted, key = SocialPerson::id) { PersonRow(it) { openProfile(it) } } }
                val outgoing = state.home.connections.filter { it.relationship == "pending" && it.connectionDirection == "outgoing" }
                if (outgoing.isNotEmpty()) {
                    item { SectionHeader(stringResource(R.string.social_connections_sent)) }
                    items(outgoing, key = SocialPerson::id) { person ->
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            PersonRow(person) { openProfile(person) }
                            IconButton(onClick = { cancelRequest(person) }, enabled = !state.connectionRequestLoading) {
                                Icon(Icons.Outlined.Close, stringResource(R.string.social_cancel), tint = MaterialTheme.colorScheme.error)
                            }
                        }
                    }
                }
                if (state.home.connectionNextCursor != null || state.connectionsLoadingMore || state.connectionsLoadFailed) {
                    item {
                        when {
                            state.connectionsLoadingMore -> Box(Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) }
                            state.connectionsLoadFailed -> TextButton(loadMoreConnections, Modifier.fillMaxWidth()) { Text(stringResource(R.string.social_feed_load_more_failed)) }
                            else -> TextButton(loadMoreConnections, Modifier.fillMaxWidth()) { Text(stringResource(R.string.social_load_more)) }
                        }
                    }
                }
            }
        }
    }
}
@Composable private fun InvitationCard(invitation: SocialInvitation, review:(SocialInvitation)->Unit, open:()->Unit) = ElevatedCard(onClick = open) {
    Column(Modifier.fillMaxWidth().padding(14.dp)) {
        Text(invitation.title, fontWeight = FontWeight.SemiBold)
        Text(stringResource(R.string.social_invited_by, invitation.sender.displayName), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Button({ review(invitation) }, Modifier.padding(top = 8.dp)) { Text(stringResource(R.string.social_review)) }
    }
}
private fun prioritizeUpcomingEvents(events: List<SocialEvent>): List<SocialEvent> = events.sortedWith(
    compareBy<SocialEvent> {
        when {
            it.source?.kind == "directInvitation" && !it.joined -> 0
            runCatching { java.time.OffsetDateTime.parse(it.startsAt).toInstant() }.getOrNull()
                ?.isBefore(java.time.Instant.now().plusSeconds(72 * 60 * 60)) == true -> 1
            else -> 2
        }
    }.thenBy { it.startsAt },
)

@Composable
private fun UpcomingEventCard(event: SocialEvent, open: () -> Unit) {
    val startsAt = runCatching { java.time.OffsetDateTime.parse(event.startsAt).toInstant().toEpochMilli() }.getOrNull()
    Card(
        onClick = open,
        modifier = Modifier.width(226.dp).heightIn(min = 112.dp),
        shape = RoundedCornerShape(15.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
    ) {
        Column(Modifier.fillMaxWidth().padding(12.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(
                startsAt?.let { DateUtils.formatDateTime(LocalContext.current, it, DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_ABBREV_MONTH or DateUtils.FORMAT_SHOW_WEEKDAY or DateUtils.FORMAT_SHOW_TIME) }.orEmpty(),
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.primary,
                maxLines = 1,
            )
            Text(event.name, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, maxLines = 1)
            Text(
                event.locationName?.takeIf(String::isNotBlank) ?: stringResource(R.string.social_upcoming_meetup),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
            )
            Text(stringResource(R.string.social_upcoming_attendees, event.attendeeCount), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
private fun groupDisplayName(group: GroupSummary, all: List<GroupSummary>): String {
    val normalized = group.name.trim().lowercase()
    val duplicates = all.count { it.name.trim().lowercase() == normalized }
    return if (duplicates > 1 && !group.city.isNullOrBlank()) "${group.name} · ${group.city}" else group.name
}
@Composable private fun GroupCard(group: GroupSummary, displayName: String, openGroup: () -> Unit, joinGroup: () -> Unit) = SocialCard(onClick = openGroup) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        GroupTypeIcon(group.trustPolicy == "community", Modifier.size(24.dp), MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(displayName, fontWeight = FontWeight.SemiBold)
            if (group.trustPolicy == "community" && !group.city.isNullOrBlank()) {
                Text(group.city, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(stringResource(R.string.social_members, group.memberCount), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (group.currentUserRole == null && group.trustPolicy == "community" && group.joinPolicy != "invite_only") {
            TextButton(joinGroup) { Text(stringResource(if (group.joinPolicy == "request") R.string.group_request_to_join else R.string.social_join)) }
        }
    }
}
@Composable
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
private fun PostCard(post: SocialPost, unitSystem: MeasurementUnitSystem, loadPhotoThumbnail: suspend (String) -> ByteArray?, profile: () -> Unit, openActivity:()->Unit, cheer: () -> Unit, comments:()->Unit, openProfile: (SocialPerson) -> Unit, safety: () -> Unit, openEvent: (String) -> Unit, mapVisibility: () -> Unit, isMapVisibilityPending: Boolean) {
    var cheerersOpen by rememberSaveable(post.id) { mutableStateOf(false) }
    Card(
        Modifier
            .fillMaxWidth()
            .clickable(
                enabled = post.activity != null,
                role = androidx.compose.ui.semantics.Role.Button,
                onClick = openActivity,
            ),
        shape = RoundedCornerShape(0.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        elevation = CardDefaults.cardElevation(0.dp),
    ) {
        val cheerLabel = stringResource(if (post.viewerHasCheered) R.string.social_remove_cheer else R.string.social_add_cheer)
        val commentsLabel = stringResource(R.string.social_comments)
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton(profile, Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 8.dp, vertical = 8.dp)) {
                    SocialAvatar(post.author, 36.dp)
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.Start) {
                        Text(post.author.displayName, fontWeight = FontWeight.SemiBold)
                        post.activityTimestamp?.let { RelativeActivityTime(it) }
                    }
                }
                if (post.isCurrentUser && post.hideRouteEndpoints != null) {
                    Box {
                        var actionsOpen by remember { mutableStateOf(false) }
                        IconButton({ actionsOpen = true }) {
                            Icon(Icons.Outlined.MoreVert, stringResource(R.string.social_post_actions))
                        }
                        DropdownMenu(actionsOpen, { actionsOpen = false }) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.social_post_map_visibility)) },
                                enabled = !isMapVisibilityPending,
                                onClick = { actionsOpen = false; mapVisibility() },
                            )
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.social_delete_post)) },
                                onClick = { actionsOpen = false; safety() },
                            )
                        }
                    }
                } else {
                    IconButton(safety) { Icon(Icons.Outlined.MoreVert, stringResource(R.string.social_post_actions)) }
                }
            }
            post.activity?.let { activity ->
                val isRun = activity.type.lowercase() in setOf("running", "trail_running")
                Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(activity.title, fontWeight = FontWeight.SemiBold)
                    if (isRun) activity.eventAttribution?.let {
                        com.plainstride.outbound.core.designsystem.GroupActivityAttributionRow(it, activity.type, onOpen = openEvent)
                    }
                }
                if (activity.isIndoor) Text(stringResource(R.string.social_indoor_workout),
                    Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (!isRun) activity.eventAttribution?.let { com.plainstride.outbound.core.designsystem.GroupActivityAttributionRow(it, activity.type, Modifier.padding(horizontal = 16.dp), openEvent) }
                Box(Modifier.fillMaxWidth().aspectRatio(1f)) {
                    SocialRoutePreview(
                        activity = activity,
                        loadPhotoThumbnail = loadPhotoThumbnail,
                    )
                    Surface(
                        Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                        color = MaterialTheme.colorScheme.surface.copy(alpha = .5f),
                    ) {
                        Row(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), horizontalArrangement = Arrangement.SpaceEvenly) {
                            ActivityStat(formatDistance(activity.distanceM, unitSystem), stringResource(R.string.social_distance))
                            ActivityStat(formatDuration(activity.durationSecs), stringResource(ActivityR.string.activity_metric_moving_time))
                            ActivityStat(formatPace(activity.averagePaceSecsPerKm, unitSystem), stringResource(R.string.social_pace))
                        }
                    }
                    if (activity.recognitions.isNotEmpty()) {
                        Surface(Modifier.align(Alignment.TopStart).padding(10.dp), shape = RoundedCornerShape(12.dp), color = MaterialTheme.colorScheme.surface.copy(alpha = .92f)) {
                            Row(Modifier.padding(horizontal = 9.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Outlined.EmojiEvents, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(16.dp))
                                Text(badgeLabel(activity.recognitions.first().badgeId), style = MaterialTheme.typography.labelSmall, maxLines = 1)
                                if (activity.recognitions.size > 1) Text("+${activity.recognitions.size - 1}", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                    if (activity.totalPhotoCount > 0) {
                        Surface(Modifier.align(Alignment.TopEnd).padding(10.dp), shape = CircleShape, color = MaterialTheme.colorScheme.scrim.copy(alpha = .60f)) {
                            Text(stringResource(R.string.social_feed_photo_count, activity.totalPhotoCount), Modifier.padding(horizontal = 10.dp, vertical = 7.dp), color = androidx.compose.ui.graphics.Color.White, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
            post.caption?.takeIf { it.isNotEmpty() }?.let { Text(it, Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodyMedium) }
            FlowRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Surface(
                    Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp).clip(CircleShape).clickable(onClick = cheer)
                        .semantics { contentDescription = "$cheerLabel, ${post.cheerCount}" },
                    shape = CircleShape,
                    color = (if (post.viewerHasCheered) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.tertiary).copy(alpha = .08f),
                ) {
                    Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(if (post.viewerHasCheered) Icons.Outlined.Favorite else Icons.Outlined.FavoriteBorder, null, tint = if (post.viewerHasCheered) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.tertiary)
                    }
                }
                if (post.cheerCount > 0) SocialCheerAvatarsButton(post) { cheerersOpen = true }
                Surface(
                    Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp).clip(CircleShape).clickable(onClick = comments)
                        .semantics { contentDescription = "$commentsLabel, ${post.commentCount}" },
                    shape = CircleShape,
                    color = MaterialTheme.colorScheme.tertiary.copy(alpha = .08f),
                ) {
                    Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.ChatBubbleOutline, null, tint = MaterialTheme.colorScheme.tertiary)
                        Spacer(Modifier.width(6.dp))
                        Text(post.commentCount.toString(), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.tertiary)
                    }
                }
            }
        }
    }
    if (cheerersOpen) {
        ModalBottomSheet(onDismissRequest = { cheerersOpen = false }) {
            Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(bottom = 16.dp)) {
                Text(stringResource(ActivityR.string.activity_social_cheer_count), Modifier.padding(horizontal = 24.dp, vertical = 8.dp), style = MaterialTheme.typography.titleLarge)
                if (post.cheers.isEmpty()) {
                    Text(stringResource(ActivityR.string.activity_social_cheers_empty), Modifier.fillMaxWidth().padding(24.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else {
                    LazyColumn(Modifier.heightIn(max = 520.dp)) {
                        items(post.cheers, key = SocialPerson::id) { person ->
                            Row(Modifier.fillMaxWidth().clickable { cheerersOpen = false; openProfile(person) }.heightIn(min = 56.dp).padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                SocialAvatar(person)
                                Column(Modifier.weight(1f)) {
                                    Text(person.displayName, fontWeight = FontWeight.SemiBold)
                                    person.username?.takeIf(String::isNotBlank)?.let { Text("@$it", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                                }
                                Icon(Icons.Outlined.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
            }
        }
    }
    }

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun SocialActivityDetail(
    post: SocialPost,
    unitSystem: MeasurementUnitSystem,
    photos: List<ActivityPhoto>,
    photosLoading: Boolean,
    photoBytes: Map<String, ByteArray>,
    onBack: () -> Unit,
    openProfile: (SocialPerson) -> Unit,
    cheer: () -> Unit,
    comments: () -> Unit,
    trackSplitsViewed: (Int) -> Unit,
    loadShareAssets: suspend (SocialPost) -> ActivityShareAssets,
    createShareCard: (SocialPost, android.graphics.Bitmap) -> ActivityExport?,
    trackShareAction: (String) -> Unit,
    loadPhotoContent: (String) -> Unit,
    trackPhotoPreview: () -> Unit,
    onPublishRoute: suspend (String, String) -> Boolean,
    trackSaveRouteExposed: () -> Unit,
    onOpenGroupActivity: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val activity = post.activity ?: return
    val route = remember(activity.route, activity.isIndoor) { if (activity.isIndoor) emptyList() else activity.route.routeCoordinates() }
    val splits = remember(activity.route, unitSystem) { activity.route.recordedSocialSplits(unitSystem) }
    var selectedPhotoIndex by rememberSaveable(post.id) {
        mutableIntStateOf(photos.indexOfFirst { it.latitude != null && it.longitude != null })
    }
    var lightboxPhotoIndex by rememberSaveable(post.id) { mutableIntStateOf(-1) }
    var cheerersOpen by rememberSaveable(post.id) { mutableStateOf(false) }
    var shareExport by remember { mutableStateOf<ActivityExport?>(null) }
    var preparingShare by remember { mutableStateOf(false) }
    var mapLoaded by remember(post.id) { mutableStateOf(false) }
    var publishRoute by rememberSaveable(post.id) { mutableStateOf(false) }
    var routeName by rememberSaveable(post.id) { mutableStateOf(activity.title) }
    val canPublishRoute = post.isCurrentUser && route.size > 1
    LaunchedEffect(post.id, canPublishRoute) { if (canPublishRoute) trackSaveRouteExposed() }
    if (publishRoute && canPublishRoute) ActivityRoutePublishDialog(
        activityId = activity.id,
        routeName = routeName,
        onRouteNameChange = { routeName = it },
        onPublishRoute = onPublishRoute,
        onDismiss = { publishRoute = false },
    )
    val context = LocalContext.current
    val mapPhotos = remember(photos, photoBytes, post.hideRouteEndpoints) {
        if (post.hideRouteEndpoints == true) emptyList() else photos.map { photo -> ActivityMapPhoto(photo.id, photo.latitude, photo.longitude, activity.title, photoBytes[photo.id]) }
    }
    val markers = rememberActivityPhotoMarkers(mapPhotos, photos.getOrNull(selectedPhotoIndex)?.id, mapLoaded)
    LaunchedEffect(photos) {
        if (selectedPhotoIndex < 0) selectedPhotoIndex = photos.indexOfFirst { it.latitude != null && it.longitude != null }
    }
    var sheetLevel by rememberSaveable(post.id) { mutableStateOf(SocialActivitySheetLevel.Split) }
    val density = androidx.compose.ui.platform.LocalDensity.current
    val sheetScope = rememberCoroutineScope()
    val cheerLabel = stringResource(if (post.viewerHasCheered) R.string.social_remove_cheer else R.string.social_add_cheer)
    val commentLabel = stringResource(R.string.social_comments)
    val sheetLabel = stringResource(if (sheetLevel == SocialActivitySheetLevel.Expanded) ActivityR.string.activity_sheet_collapse else ActivityR.string.activity_sheet_expand)
    BoxWithConstraints(modifier.fillMaxSize()) {
        val collapsedHeight = 132.dp
        val splitHeight = maxHeight * .48f
        val expandedHeight = (maxHeight - 56.dp).coerceAtLeast(splitHeight)
        val targetHeight = when (sheetLevel) {
            SocialActivitySheetLevel.Collapsed -> collapsedHeight
            SocialActivitySheetLevel.Split -> splitHeight
            SocialActivitySheetLevel.Expanded -> expandedHeight
        }
        val collapsedHeightPx = with(density) { collapsedHeight.toPx() }
        val expandedHeightPx = with(density) { expandedHeight.toPx() }
        val splitHeightPx = with(density) { splitHeight.toPx() }
        val heightForLevelPx = { level: SocialActivitySheetLevel ->
            when (level) {
                SocialActivitySheetLevel.Collapsed -> collapsedHeightPx
                SocialActivitySheetLevel.Split -> splitHeightPx
                SocialActivitySheetLevel.Expanded -> expandedHeightPx
            }
        }
        val sheetHeightAnimation = remember(maxHeight, density, post.id) { Animatable(splitHeightPx) }
        var dragHeightPx by remember(post.id) { mutableFloatStateOf(Float.NaN) }
        LaunchedEffect(targetHeight, maxHeight) {
            if (dragHeightPx.isNaN()) {
                sheetHeightAnimation.animateTo(
                    with(density) { targetHeight.toPx() },
                    animationSpec = spring(dampingRatio = Spring.DampingRatioNoBouncy, stiffness = Spring.StiffnessMediumLow),
                )
            }
        }
        val currentSheetHeightPx = if (dragHeightPx.isNaN()) sheetHeightAnimation.value else dragHeightPx
        val sheetHeight = with(density) { currentSheetHeightPx.toDp().coerceIn(collapsedHeight, expandedHeight) }

        if (route.size > 1) {
            PlainstrideRouteMap(
                points = route,
                modifier = Modifier.fillMaxSize(),
                showEndpointMarkers = false,
                showPointsOfInterest = false,
                onMapLoadedCallback = { mapLoaded = true },
                markers = markers,
                onMarkerClick = { markerId ->
                    val index = photos.indexOfFirst { it.id == markerId }
                    if (index >= 0) {
                        selectedPhotoIndex = index
                        lightboxPhotoIndex = index
                        trackPhotoPreview()
                        loadPhotoContent(photos[index].id)
                    }
                },
                bottomContentPadding = sheetHeight,
                fitRoutePadding = 64.dp,
            )
        } else if (activity.isIndoor && activity.indoorArea?.isValid == true) {
            SocialIndoorAreaPreview(
                requireNotNull(activity.indoorArea),
                Modifier.fillMaxSize(),
                captionInsets = Modifier.statusBarsPadding().padding(top = TopAppBarDefaults.TopAppBarExpandedHeight),
            )
        } else {
            Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceVariant)
                .then(if (activity.isIndoor) Modifier.padding(bottom = sheetHeight) else Modifier), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(if (activity.isIndoor) Icons.Outlined.Home else Icons.Outlined.Route, null, Modifier.size(48.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(stringResource(if (activity.isIndoor) R.string.social_indoor_workout else ActivityR.string.activity_map_no_route), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        TopAppBar(
            title = { Text(activity.title, maxLines = 1) },
            navigationIcon = { IconButton(onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.social_back)) } },
            actions = {
                if (post.isCurrentUser) IconButton(onClick = {
                    preparingShare = true
                }) {
                    Icon(Icons.Outlined.Share, stringResource(ActivityR.string.activity_share))
                }
                if (canPublishRoute) IconButton(onClick = { publishRoute = true }) {
                    Icon(Icons.Outlined.AddLocationAlt, stringResource(ActivityR.string.activity_route_publish_action))
                }
            },
            modifier = Modifier.align(Alignment.TopCenter),
        )
        Surface(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(sheetHeight),
            shape = RoundedCornerShape(topStart = if (sheetLevel == SocialActivitySheetLevel.Expanded) 0.dp else 22.dp, topEnd = if (sheetLevel == SocialActivitySheetLevel.Expanded) 0.dp else 22.dp),
            color = MaterialTheme.colorScheme.surface,
            shadowElevation = 16.dp,
        ) {
            LazyColumn(
                Modifier.fillMaxSize(),
                userScrollEnabled = sheetLevel == SocialActivitySheetLevel.Expanded,
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                stickyHeader {
                    Box(
                        Modifier.fillMaxWidth().height(32.dp)
                            .background(MaterialTheme.colorScheme.surface)
                            .pointerInput(collapsedHeightPx, expandedHeightPx) {
                                fun settle() {
                                    val actual = dragHeightPx.takeUnless(Float::isNaN) ?: sheetHeightAnimation.value
                                    val targetLevel = listOf(
                                        SocialActivitySheetLevel.Collapsed to collapsedHeightPx,
                                        SocialActivitySheetLevel.Split to splitHeightPx,
                                        SocialActivitySheetLevel.Expanded to expandedHeightPx,
                                    ).minBy { kotlin.math.abs(it.second - actual) }.first
                                    sheetScope.launch {
                                        sheetHeightAnimation.snapTo(actual)
                                        dragHeightPx = Float.NaN
                                        if (targetLevel != sheetLevel) sheetLevel = targetLevel
                                        else sheetHeightAnimation.animateTo(
                                            heightForLevelPx(targetLevel),
                                            animationSpec = spring(dampingRatio = Spring.DampingRatioNoBouncy, stiffness = Spring.StiffnessMediumLow),
                                        )
                                    }
                                }
                                detectVerticalDragGestures(
                                    onDragStart = { dragHeightPx = sheetHeightAnimation.value },
                                    onVerticalDrag = { change, amount ->
                                        change.consume()
                                        val current = dragHeightPx.takeUnless(Float::isNaN) ?: sheetHeightAnimation.value
                                        dragHeightPx = (current - amount).coerceIn(collapsedHeightPx, expandedHeightPx)
                                    },
                                    onDragEnd = ::settle,
                                    onDragCancel = ::settle,
                                )
                            }
                            .clickable {
                                sheetLevel = if (sheetLevel == SocialActivitySheetLevel.Expanded) SocialActivitySheetLevel.Split else SocialActivitySheetLevel.Expanded
                            }
                            .semantics { contentDescription = sheetLabel },
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.width(42.dp).height(5.dp).clip(CircleShape).background(MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = .35f)))
                    }
                }
                if (sheetLevel == SocialActivitySheetLevel.Collapsed) {
                    item {
                        Row(Modifier.fillMaxWidth().clickable { sheetLevel = SocialActivitySheetLevel.Split }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Column(Modifier.weight(1f)) {
                                Text(formatDistance(activity.distanceM, unitSystem), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                                Text(activity.title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                            }
                            Column(horizontalAlignment = Alignment.End) {
                                Text(formatPace(activity.averagePaceSecsPerKm, unitSystem), fontWeight = FontWeight.Bold)
                                Text(stringResource(R.string.social_pace), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            Column(horizontalAlignment = Alignment.End) {
                                Text(formatDuration(activity.durationSecs), fontWeight = FontWeight.Bold)
                                Text(stringResource(ActivityR.string.activity_metric_moving_time), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                } else {
                if (activity.recognitions.isNotEmpty()) item {
                    SocialCard {
                        Text(stringResource(R.string.social_profile_milestones), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        activity.recognitions.take(3).forEach { recognition ->
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Outlined.EmojiEvents, null, tint = MaterialTheme.colorScheme.primary)
                                Spacer(Modifier.width(8.dp))
                                Text(badgeLabel(recognition.badgeId), style = MaterialTheme.typography.bodyMedium)
                            }
                        }
                        if (activity.recognitions.size > 3) Text("+${activity.recognitions.size - 3}", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                item {
                    SocialCard(onClick = { openProfile(post.author) }) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            SocialAvatar(post.author)
                            Spacer(Modifier.width(12.dp))
                            Column(Modifier.weight(1f)) {
                                Text(post.author.displayName, fontWeight = FontWeight.SemiBold)
                                post.activityTimestamp?.let { RelativeActivityTime(it) }
                            }
                            Icon(Icons.Outlined.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
                post.caption?.takeIf(String::isNotEmpty)?.let { caption -> item { Text(caption, style = MaterialTheme.typography.bodyMedium) } }
                item {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Surface(
                            Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp).clip(CircleShape).clickable(onClick = cheer)
                                .semantics { contentDescription = cheerLabel },
                            shape = CircleShape,
                            color = (if (post.viewerHasCheered) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.tertiary).copy(alpha = .08f),
                        ) {
                            Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(
                                    if (post.viewerHasCheered) Icons.Outlined.Favorite else Icons.Outlined.FavoriteBorder,
                                    null,
                                    tint = if (post.viewerHasCheered) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.tertiary,
                                )
                            }
                        }
                        if (post.cheerCount > 0) SocialCheerAvatarsButton(post, { cheerersOpen = true })
                        Surface(
                            Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp).clip(CircleShape).clickable(onClick = comments)
                                .semantics { contentDescription = "$commentLabel, ${post.commentCount}" },
                            shape = CircleShape,
                            color = MaterialTheme.colorScheme.tertiary.copy(alpha = .08f),
                        ) {
                            Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Outlined.ChatBubbleOutline, null, tint = MaterialTheme.colorScheme.tertiary)
                                Spacer(Modifier.width(6.dp))
                                Text(post.commentCount.toString(), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.tertiary)
                            }
                        }
                    }
                }
                item {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(activity.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                            activity.eventAttribution?.let { com.plainstride.outbound.core.designsystem.GroupActivityAttributionRow(it, activity.type, onOpen = onOpenGroupActivity) }
                        }
                    }
                }
                if (photos.isNotEmpty() || photosLoading) item {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text(stringResource(R.string.social_activity_photos), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            itemsIndexed(photos, key = { _, photo -> photo.id }) { index, photo ->
                                SocialActivityPhotoTile(
                                    photo = photo,
                                    index = index,
                                    count = activity.totalPhotoCount,
                                    bytes = photoBytes[photo.id],
                                    selected = selectedPhotoIndex == index,
                                    unitSystem = unitSystem,
                                    onClick = {
                                        if (selectedPhotoIndex == index) lightboxPhotoIndex = index else selectedPhotoIndex = index
                                        trackPhotoPreview()
                                        loadPhotoContent(photo.id)
                                    },
                                )
                            }
                            if (photosLoading) items((activity.totalPhotoCount - photos.size).coerceAtLeast(0)) {
                                PhotoLoadingTile()
                            }
                        }
                    }
                }
                item {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        val stats = buildList {
                            add(stringResource(R.string.social_distance) to formatDistance(activity.distanceM, unitSystem))
                            add(stringResource(R.string.social_pace) to formatPace(activity.averagePaceSecsPerKm, unitSystem))
                            add(stringResource(ActivityR.string.activity_metric_moving_time) to formatDuration(activity.durationSecs))
                            activity.energyKilocalories?.let { add(stringResource(ActivityR.string.activity_metric_calories) to "$it") }
                            add(stringResource(ActivityR.string.activity_metric_elevation_gain) to activity.elevationM?.let { formatElevation(it, unitSystem) }.orEmpty().ifBlank { "—" })
                        }
                        Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                            stats.chunked(2).forEach { row ->
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                                    row.forEach { (label, value) ->
                                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                            Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                            Text(value, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 1)
                                        }
                                    }
                                    if (row.size == 1) Spacer(Modifier.weight(1f))
                                }
                            }
                        }
                    }
                }
                if (splits.isNotEmpty()) item {
                    ActivitySplitChart(
                        splits = splits.map { ActivitySplitDisplay(it.number, it.paceSecondsPerKm, it.elevationChangeM) },
                        unitSystem = unitSystem,
                        horizontalPadding = 0.dp,
                        onViewed = trackSplitsViewed,
                    )
                }
                item {
                    Surface(shape = RoundedCornerShape(16.dp), color = MaterialTheme.colorScheme.tertiaryContainer.copy(alpha = .55f)) {
                        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                            Text(stringResource(ActivityR.string.activity_social_companion_title), fontWeight = FontWeight.SemiBold)
                            Text(stringResource(ActivityR.string.activity_social_companion_body, post.author.displayName), style = MaterialTheme.typography.bodySmall)
                        }
                    }
                }
                }
            }
        }
    }
    if (cheerersOpen) {
        ModalBottomSheet(onDismissRequest = { cheerersOpen = false }) {
            Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(bottom = 16.dp)) {
                Text(stringResource(ActivityR.string.activity_social_cheer_count), Modifier.padding(horizontal = 24.dp, vertical = 8.dp), style = MaterialTheme.typography.titleLarge)
                if (post.cheers.isEmpty()) {
                    Text(stringResource(ActivityR.string.activity_social_cheers_empty), Modifier.fillMaxWidth().padding(24.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else {
                    LazyColumn(Modifier.heightIn(max = 520.dp)) {
                        items(post.cheers, key = SocialPerson::id) { cheerer ->
                            Row(
                                Modifier.fillMaxWidth().clickable {
                                    cheerersOpen = false
                                    openProfile(cheerer)
                                }.heightIn(min = 56.dp).padding(horizontal = 20.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                SocialAvatar(cheerer)
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(cheerer.displayName, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                                    cheerer.username?.takeIf(String::isNotBlank)?.let { Text("@$it", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                                }
                                Icon(Icons.Outlined.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
            }
        }
    }
    if (lightboxPhotoIndex >= 0 && photos.isNotEmpty()) {
        val pagerState = rememberPagerState(initialPage = lightboxPhotoIndex.coerceIn(photos.indices)) { photos.size }
        Dialog(onDismissRequest = { lightboxPhotoIndex = -1 }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            LaunchedEffect(pagerState.currentPage) {
                photos.getOrNull(pagerState.currentPage)?.let { loadPhotoContent(it.id) }
            }
            Surface(Modifier.fillMaxSize(), color = androidx.compose.ui.graphics.Color.Black) {
                Column(Modifier.fillMaxSize()) {
                    Row(Modifier.fillMaxWidth().statusBarsPadding(), verticalAlignment = Alignment.CenterVertically) {
                        IconButton({ lightboxPhotoIndex = -1 }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.social_back), tint = androidx.compose.ui.graphics.Color.White) }
                        Text("${pagerState.currentPage + 1} / ${photos.size}", Modifier.weight(1f), color = androidx.compose.ui.graphics.Color.White, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                        Spacer(Modifier.width(48.dp))
                    }
                    HorizontalPager(state = pagerState, modifier = Modifier.weight(1f)) { page ->
                        val photo = photos[page]
                        val bytes = photoBytes["content:${photo.id}"] ?: photoBytes[photo.id]
                        val bitmap = remember(bytes) { bytes?.let(::decodeActivityPhoto) }
                        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            if (bitmap != null) Image(bitmap.asImageBitmap(), stringResource(R.string.social_activity_photo), Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
                            else CircularProgressIndicator(color = androidx.compose.ui.graphics.Color.White)
                        }
                    }
                }
            }
        }
    }
    if (preparingShare) ActivitySharePreparation(
        activity = activity.toSavedActivity(post, photos),
        unitSystem = unitSystem,
        loadAssets = { loadShareAssets(post) },
        export = { bitmap -> kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { createShareCard(post, bitmap) } },
        onComplete = { result ->
            preparingShare = false
            shareExport = result
            if (result == null) Toast.makeText(context, context.getString(ActivityR.string.activity_share_prepare_failed), Toast.LENGTH_SHORT).show()
        },
        onCancel = { preparingShare = false },
    )
    shareExport?.let { export ->
        ActivitySharePreview(
            export = export,
            close = { shareExport = null; trackShareAction("cancelled") },
            save = {
                val saved = saveShareCardToGallery(context, export)
                trackShareAction(if (saved) "saved" else "failure")
                Toast.makeText(context, context.getString(if (saved) ActivityR.string.activity_share_image_saved else ActivityR.string.activity_share_save_failed), Toast.LENGTH_SHORT).show()
            },
            share = {
                try {
                    context.shareExport(export)
                    trackShareAction("shared")
                } catch (error: Exception) {
                    android.util.Log.e("ActivityShare", "Open social share sheet failed type=${error.javaClass.simpleName}")
                    trackShareAction("failure")
                    Toast.makeText(context, ActivityR.string.activity_share_prepare_failed, Toast.LENGTH_SHORT).show()
                }
            },
        )
    }
}

private fun saveShareCardToGallery(context: android.content.Context, export: ActivityExport): Boolean = runCatching {
    val values = android.content.ContentValues().apply {
        put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, export.fileName)
        put(android.provider.MediaStore.Images.Media.MIME_TYPE, export.mimeType)
        put(android.provider.MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Plainstride")
        put(android.provider.MediaStore.Images.Media.IS_PENDING, 1)
    }
    val resolver = context.contentResolver
    val target = resolver.insert(android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: error("Image destination unavailable")
    try {
        resolver.openOutputStream(target)?.use { output ->
            resolver.openInputStream(export.uri)?.use { input -> input.copyTo(output) } ?: error("Image unavailable")
        } ?: error("Image destination unavailable")
        resolver.update(target, android.content.ContentValues().apply { put(android.provider.MediaStore.Images.Media.IS_PENDING, 0) }, null, null)
    } catch (error: Throwable) {
        resolver.delete(target, null, null)
        throw error
    }
    true
}.getOrDefault(false)

private enum class SocialActivitySheetLevel { Collapsed, Split, Expanded }

@Composable
@OptIn(ExperimentalLayoutApi::class)
private fun SocialCheerAvatarsButton(post: SocialPost, onClick: () -> Unit) {
    val cheersLabel = stringResource(ActivityR.string.activity_social_cheer_count)
    FlowRow {
        post.cheers.take(3).forEach { person ->
            SocialProfileAvatar(person, entrySource = "social_cheer_preview", size = 24.dp)
        }
        TextButton(onClick, Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)
            .semantics { contentDescription = "$cheersLabel, ${post.cheerCount}" }) {
            if (post.cheerCount > post.cheers.size.coerceAtMost(3)) {
                Text("+${post.cheerCount - post.cheers.size.coerceAtMost(3)}", style = MaterialTheme.typography.labelSmall)
                Spacer(Modifier.width(6.dp))
            }
            Text(post.cheerCount.toString(), style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun SocialActivityPhotoTile(photo: ActivityPhoto, index: Int, count: Int, bytes: ByteArray?, selected: Boolean, unitSystem: MeasurementUnitSystem, onClick: () -> Unit) {
    val bitmap = remember(bytes) { bytes?.let(::decodeActivityPhoto) }
    Box(
        Modifier.size(width = 116.dp, height = 104.dp).clip(RoundedCornerShape(12.dp))
            .border(if (selected) 3.dp else 0.dp, if (selected) MaterialTheme.colorScheme.tertiary else androidx.compose.ui.graphics.Color.Transparent, RoundedCornerShape(12.dp))
            .background(MaterialTheme.colorScheme.surfaceVariant).clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        if (bitmap != null) Image(bitmap.asImageBitmap(), stringResource(R.string.social_activity_photo), Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Icon(Icons.Outlined.CameraAlt, stringResource(R.string.social_activity_photo), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(42.dp).background(Brush.verticalGradient(listOf(androidx.compose.ui.graphics.Color.Transparent, androidx.compose.ui.graphics.Color.Black.copy(alpha = .72f)))))
        Text(
            if (index == 0 || index == count - 1) photoTileLabel(index, count) else photo.distAtShot?.let { formatDistance(it, unitSystem) } ?: stringResource(R.string.social_activity_photo),
            Modifier.align(Alignment.BottomStart).padding(horizontal = 8.dp, vertical = 7.dp),
            color = androidx.compose.ui.graphics.Color.White,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.SemiBold,
        )
    }
}

@Composable
private fun PhotoLoadingTile() {
    Box(
        Modifier.size(width = 116.dp, height = 104.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceVariant),
        contentAlignment = Alignment.Center,
    ) {
        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
    }
}

@Composable
private fun photoTileLabel(index: Int, count: Int): String = when (index) {
    0 -> stringResource(R.string.social_photo_start)
    count - 1 -> stringResource(R.string.social_photo_finish)
    else -> stringResource(R.string.social_activity_photo)
}

@Composable private fun ActivityStat(value:String,label:String)=Column(Modifier.widthIn(min=72.dp),horizontalAlignment=Alignment.CenterHorizontally){Text(value,fontWeight=FontWeight.Bold);Text(label,color=MaterialTheme.colorScheme.onSurfaceVariant,style=MaterialTheme.typography.labelSmall)}

private fun FeedActivity.toSavedActivity(post: SocialPost, photoMetadata: List<ActivityPhoto> = photos): SavedActivity {
    val duration = durationSecs?.coerceAtLeast(0) ?: 0
    val started = runCatching { java.time.OffsetDateTime.parse(startedAt).toInstant() }.getOrDefault(java.time.Instant.EPOCH)
    val ended = endedAt?.let { runCatching { java.time.OffsetDateTime.parse(it).toInstant() }.getOrNull() }
        ?: started.plusSeconds(duration.toLong())
    val activityType = when (this.type.lowercase()) {
        "cycling", "bike", "biking" -> ActivityType.cycling
        "hiking", "hike" -> ActivityType.hiking
        "walking", "walk" -> ActivityType.walking
        "swimming", "swim" -> ActivityType.swimming
        else -> ActivityType.running
    }
    val routePoints = if (isIndoor) emptyList() else route.routeCoordinates()
    val track = routePoints.mapIndexed { index, coordinate ->
        val fraction = if (routePoints.size <= 1) 0.0 else index.toDouble() / (routePoints.size - 1)
        ActivityTrackPoint(
            timestamp = started.plusMillis((duration * 1_000.0 * fraction).toLong()).toString(),
            latitude = coordinate.latitude,
            longitude = coordinate.longitude,
        )
    }
    return SavedActivity(
        id = id,
        accountId = post.author.id,
        serverActivityId = id,
        type = activityType,
        title = title,
        createdAt = post.createdAt ?: started.toString(),
        startedAt = started.toString(),
        endedAt = ended.toString(),
        durationSecs = duration,
        distanceM = distanceM ?: 0.0,
        averagePaceSecsPerKm = averagePaceSecsPerKm,
        elevationGainM = elevationM,
        energyKilocalories = energyKilocalories,
        track = track,
        indoorJson = if (isIndoor) "{\"isIndoor\":true}" else null,
        socialIndoorArea = indoorArea?.takeIf { isIndoor && it.isValid },
        photos = photoMetadata.map { photo -> com.plainstride.outbound.core.model.activity.ActivityPhoto(
            id = photo.id, takenAt = photo.takenAt,
            latitude = photo.latitude.takeUnless { post.hideRouteEndpoints == true },
            longitude = photo.longitude.takeUnless { post.hideRouteEndpoints == true },
            paceAtShot = photo.paceAtShot, heartRateAtShot = photo.hrAtShot, distanceAtShotM = photo.distAtShot,
            captureContext = photo.captureContext, remotePhotoId = photo.id,
        ) },
        localUpdatedAt = post.createdAt ?: ended.toString(),
    )
}

private fun formatDistance(value: Double?, unitSystem: MeasurementUnitSystem): String = value?.let {
    val distance = if (unitSystem == MeasurementUnitSystem.metric) it / 1000.0 else it / 1609.344
    val unit = if (unitSystem == MeasurementUnitSystem.metric) "km" else "mi"
    String.format(java.util.Locale.getDefault(), "%.1f %s", distance, unit)
} ?: "—"
private fun formatDuration(value: Int?): String = value?.let {
    if (it >= 3600) "%d:%02d:%02d".format(it / 3600, (it % 3600) / 60, it % 60) else "%d:%02d".format(it / 60, it % 60)
} ?: "—"
private fun formatPace(value: Double?, unitSystem: MeasurementUnitSystem): String = value?.let {
    val seconds = if (unitSystem == MeasurementUnitSystem.metric) it else it * 1.609344
    val unit = if (unitSystem == MeasurementUnitSystem.metric) "/km" else "/mi"
    "%d:%02d %s".format((seconds / 60).toInt(), seconds.toInt() % 60, unit)
} ?: "—"
private fun formatElevation(value: Double, unitSystem: MeasurementUnitSystem): String = if (unitSystem == MeasurementUnitSystem.metric) "%dm".format(value.toInt()) else "%d ft".format((value * 3.28084).toInt())
private fun formatSocialDate(value: String) = runCatching { java.time.OffsetDateTime.parse(value).format(java.time.format.DateTimeFormatter.ofLocalizedDateTime(java.time.format.FormatStyle.MEDIUM, java.time.format.FormatStyle.SHORT)) }.getOrDefault("")

@Composable
private fun RelativeActivityTime(value: String) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(value) {
        while (true) {
            delay(60_000)
            now = System.currentTimeMillis()
        }
    }
    val timestamp = runCatching { java.time.OffsetDateTime.parse(value).toInstant().toEpochMilli() }.getOrNull()
    val label = timestamp?.let {
        DateUtils.getRelativeTimeSpanString(
            it,
            now,
            DateUtils.MINUTE_IN_MILLIS,
            DateUtils.FORMAT_ABBREV_RELATIVE,
        ).toString()
    }.orEmpty()
    if (label.isNotEmpty()) {
        Text(label, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun String.plusDuration(durationSecs: Int?): String = runCatching {
    java.time.OffsetDateTime.parse(this)
        .plusSeconds((durationSecs ?: 0).toLong())
        .toString()
}.getOrDefault(this)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CommentsDialog(
    post: SocialPost,
    comments: List<SocialComment>,
    loading: Boolean,
    add: (String, (Boolean) -> Unit) -> Unit,
    delete: (SocialComment) -> Unit,
    report: (SocialComment) -> Unit,
    close: () -> Unit,
) {
    var draft by rememberSaveable(post.id) { mutableStateOf("") }
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val failedMessage = stringResource(R.string.social_comment_failed_retry)
    val retryLabel = stringResource(R.string.social_comment_restore)
    val density = androidx.compose.ui.platform.LocalDensity.current
    val windowHeight = with(density) { LocalWindowInfo.current.containerSize.height.toDp() }
    val bottomInset = with(density) { maxOf(WindowInsets.ime.getBottom(this), WindowInsets.navigationBars.getBottom(this)).toDp() }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = false)
    ModalBottomSheet(
        onDismissRequest = close,
        sheetState = sheetState,
        contentWindowInsets = { WindowInsets(0, 0, 0, 0) },
    ) {
        // The outer height owns the anchors. Only measure the inner viewport as the sheet moves;
        // publishing window coordinates to composition causes an inset/anchor feedback loop.
        Box(Modifier.fillMaxWidth().fillMaxHeight(.92f)) {
            Scaffold(
                modifier = Modifier.fillMaxWidth().layout { measurable, constraints ->
                    // Offset is unavailable during the very first measure, before anchors exist.
                    val offset = try { sheetState.requireOffset() } catch (_: IllegalStateException) { 0f }
                    val available = (windowHeight - bottomInset - 48.dp).roundToPx() - offset.toInt()
                    val height = available.coerceIn(0, constraints.maxHeight)
                    val placeable = measurable.measure(constraints.copy(minHeight = height, maxHeight = height))
                    layout(placeable.width, placeable.height) { placeable.placeRelative(0, 0) }
                },
                contentWindowInsets = WindowInsets(0, 0, 0, 0),
                topBar = { TopAppBar(
                    title = { Text(stringResource(R.string.social_comments_count, comments.size), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
                    windowInsets = WindowInsets(0, 0, 0, 0),
                    actions = { IconButton(close) { Icon(Icons.Outlined.Close, stringResource(R.string.social_close_comments)) } },
                ) },
                snackbarHost = { SnackbarHost(snackbar) },
                bottomBar = { Surface(tonalElevation = 3.dp) {
                    Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(draft, { draft = it.take(500) }, Modifier.weight(1f), placeholder = { Text(stringResource(R.string.social_add_comment)) }, maxLines = 4)
                        IconButton(onClick = {
                            val body = draft
                            draft = ""
                            add(body) { succeeded ->
                                if (!succeeded) scope.launch {
                                    if (snackbar.showSnackbar(failedMessage, retryLabel, duration = SnackbarDuration.Long) == SnackbarResult.ActionPerformed) draft = body
                                }
                            }
                        }, enabled = draft.isNotBlank() && !loading) {
                            Icon(Icons.AutoMirrored.Outlined.Send, stringResource(R.string.social_post_comment))
                        }
                    }
                } },
            ) { padding ->
                LazyColumn(Modifier.fillMaxSize().padding(padding), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                    if (loading) item { Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } }
                    if (!loading && comments.isEmpty()) item {
                        Column(Modifier.fillMaxWidth().padding(vertical = 32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(Icons.Outlined.ChatBubbleOutline, null, Modifier.size(40.dp))
                            Text(stringResource(R.string.social_comments_empty_title), style = MaterialTheme.typography.titleMedium)
                            Text(stringResource(R.string.social_comments_empty_body), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    items(comments, key = SocialComment::id) { comment ->
                        var menu by remember { mutableStateOf(false) }
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                            SocialProfileAvatar(comment.author, entrySource = "social_comment", onLeaveSource = close)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(comment.author.displayName, fontWeight = FontWeight.SemiBold)
                                RelativeActivityTime(comment.createdAt)
                                Text(comment.body)
                            }
                            Box {
                                IconButton({ menu = true }) { Icon(Icons.Outlined.MoreHoriz, stringResource(R.string.social_comment_actions)) }
                                DropdownMenu(menu, { menu = false }) {
                                    DropdownMenuItem(text = { Text(stringResource(R.string.social_report_comment)) }, onClick = { menu = false; report(comment) })
                                    if (comment.canDelete) DropdownMenuItem(text = { Text(stringResource(R.string.social_delete_comment)) }, onClick = { menu = false; delete(comment) })
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

internal fun JsonElement?.routeCoordinates(): List<MapCoordinate> {
    val root = this as? JsonObject ?: return emptyList()
    if ((root["format"] as? JsonPrimitive)?.contentOrNull != "polyline5") return emptyList()
    val encoded = (root["encodedPolyline"] as? JsonPrimitive)?.contentOrNull ?: return emptyList()
    val pointCount = (root["pointCount"] as? JsonPrimitive)?.intOrNull ?: return emptyList()
    if (pointCount !in 2..120) return emptyList()
    var index = 0
    var latitude = 0
    var longitude = 0
    fun nextDelta(): Int? {
        var result = 0
        var shift = 0
        while (index < encoded.length && shift <= 30) {
            val value = encoded[index++].code - 63
            if (value !in 0..63) return null
            result = result or ((value and 0x1f) shl shift)
            if (value < 0x20) return if ((result and 1) == 0) result shr 1 else (result shr 1).inv()
            shift += 5
        }
        return null
    }
    val coordinates = mutableListOf<MapCoordinate>()
    while (index < encoded.length) {
        val latitudeDelta = nextDelta() ?: return emptyList()
        val longitudeDelta = nextDelta() ?: return emptyList()
        latitude += latitudeDelta
        longitude += longitudeDelta
        coordinates += MapCoordinate(latitude / 100_000.0, longitude / 100_000.0)
    }
    return coordinates.takeIf { it.size == pointCount } ?: emptyList()
}
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ProfileScreen(
    person: SocialPerson,
    report: (ReportReason) -> Unit,
    posts: List<SocialPost>,
    close: () -> Unit,
    connect: () -> Unit,
    accept: () -> Unit,
    remove: () -> Unit,
    isCurrentUser: Boolean = false,
    isProcessing: Boolean = false,
    useDialog: Boolean = true,
    openActivity: (SocialPost) -> Unit,
) {
    val canSeeActivities = isCurrentUser || person.relationship in setOf("accepted", "connected")
    var confirmsRemoval by remember(person.id) { mutableStateOf(false) }
    var showsReport by remember(person.id) { mutableStateOf(false) }
    var reportReason by remember(person.id) { mutableStateOf(ReportReason.OTHER) }
    val profileContent: @Composable () -> Unit = {
        Scaffold(
            contentWindowInsets = WindowInsets.safeDrawing,
            topBar = {
                TopAppBar(
                    title = { Text(stringResource(R.string.social_profile), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
                    navigationIcon = {
                        IconButton(close) {
                            Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.social_back))
                        }
                    },
                    actions = {
                        when {
                            isCurrentUser -> Unit
                            person.relationship == "none" -> TextButton(connect, enabled = !isProcessing) { Text(stringResource(R.string.social_connect)) }
                            person.relationship == "pending" && person.connectionDirection == "outgoing" -> {
                                Text(
                                    stringResource(R.string.social_profile_request_sent),
                                    modifier = Modifier.padding(horizontal = 16.dp),
                                    style = MaterialTheme.typography.labelLarge,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            person.relationship == "pending" && person.connectionDirection == "incoming" -> {
                                TextButton(remove, enabled = !isProcessing) { Text(stringResource(R.string.social_decline)) }
                                TextButton(accept, enabled = !isProcessing) { Text(stringResource(R.string.social_accept)) }
                            }
                            person.relationship in setOf("accepted", "connected") -> {
                                TextButton({ confirmsRemoval = true }, enabled = !isProcessing) { Text(stringResource(R.string.social_disconnect)) }
                                TextButton({ showsReport = true }, enabled = !isProcessing) { Text(stringResource(R.string.social_report_person)) }
                            }
                        }
                    },
                )
            },
        ) { padding ->
            LazyColumn(
                Modifier.fillMaxSize().padding(padding),
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                item {
                    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        SocialAvatar(person, 80.dp)
                        Spacer(Modifier.height(12.dp))
                        Text(person.displayName, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
                        person.username?.let { Text("@$it", color = MaterialTheme.colorScheme.onSurfaceVariant) }
                    }
                }
                if (canSeeActivities && person.recognitions.isNotEmpty()) {
                    item { SectionHeader(stringResource(R.string.social_profile_milestones)) }
                    item {
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            items(person.recognitions, key = { "${it.badgeId}-${it.awardedAt}" }) { award ->
                                Column(Modifier.width(86.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                    Surface(shape = CircleShape, color = MaterialTheme.colorScheme.primaryContainer) {
                                        Icon(Icons.Outlined.EmojiEvents, null, Modifier.padding(11.dp), tint = MaterialTheme.colorScheme.primary)
                                    }
                                    Spacer(Modifier.height(6.dp))
                                    Text(badgeLabel(award.badgeId), style = MaterialTheme.typography.labelSmall, maxLines = 2)
                                }
                            }
                        }
                    }
                }
                item { SectionHeader(stringResource(R.string.social_recent_activities)) }
                if (!canSeeActivities) {
                    item { SocialCard { Text(stringResource(R.string.social_profile_activities_restricted), color = MaterialTheme.colorScheme.onSurfaceVariant) } }
                } else if (posts.isEmpty()) {
                    item { SocialCard { Text(stringResource(R.string.social_no_shared_activities), color = MaterialTheme.colorScheme.onSurfaceVariant) } }
                } else {
                    items(posts, key = SocialPost::id) { post ->
                        post.activity?.let { activity ->
                            SocialCard(onClick = { openActivity(post) }) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f)) {
                                        Text(activity.title, fontWeight = FontWeight.SemiBold)
                                        Text(formatSocialDate(activity.startedAt), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                    Icon(Icons.Outlined.ChevronRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (useDialog) {
        Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            profileContent()
        }
    } else {
        profileContent()
    }
    if (showsReport) AlertDialog(
        onDismissRequest = { showsReport = false },
        title = { Text(stringResource(R.string.social_report_person)) },
        text = { Column { ReportReason.entries.forEach { option ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                RadioButton(reportReason == option, { reportReason = option })
                Text(reportReasonLabel(option))
            }
        } } },
        confirmButton = { TextButton({ report(reportReason); showsReport = false }) { Text(stringResource(R.string.social_report_person)) } },
        dismissButton = { TextButton({ showsReport = false }) { Text(stringResource(R.string.social_cancel)) } },
    )
    if (confirmsRemoval) AlertDialog(
        onDismissRequest = { confirmsRemoval = false },
        title = { Text(stringResource(R.string.social_remove_connection_confirmation_title)) },
        text = { Text(stringResource(R.string.social_remove_connection_confirmation_message, person.displayName)) },
        confirmButton = { TextButton({ remove(); confirmsRemoval = false }, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.social_remove_connection)) } },
        dismissButton = { TextButton({ confirmsRemoval = false }) { Text(stringResource(R.string.social_cancel)) } },
    )
}
@Composable private fun reportReasonLabel(reason:ReportReason)=stringResource(when(reason){ReportReason.HARASSMENT->R.string.social_reason_harassment;ReportReason.HATE->R.string.social_reason_hate;ReportReason.SPAM->R.string.social_reason_spam;ReportReason.SEXUAL->R.string.social_reason_sexual;ReportReason.VIOLENCE->R.string.social_reason_violence;ReportReason.PRIVACY->R.string.social_reason_privacy;ReportReason.OTHER->R.string.social_reason_other})
@Composable private fun relationshipLabel(value:String)=when(value){"accepted","connected"->stringResource(R.string.social_relationship_connected);"pending"->stringResource(R.string.social_relationship_pending);else->stringResource(R.string.social_relationship_none)}
@Composable private fun badgeLabel(value:String)=stringResource(R.string.social_award_badge)
@Composable private fun GroupDialog(group: GroupSummary, close: () -> Unit, cheer: (String, String) -> Unit,focus:()->Unit,archive:()->Unit,invite:()->Unit) = AlertDialog(onDismissRequest = close, title = { Text(group.name) }, text = { LazyColumn { item { Text(stringResource(R.string.social_group_progress, group.completed, group.target ?: 0)) }; items(group.members, key = { it.person.id }) { member -> Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) { Text(member.person.displayName, Modifier.weight(1f)); IconButton({ cheer(member.person.id, "encouragement") }) { Icon(Icons.Outlined.FavoriteBorder, stringResource(R.string.social_cheer)) } } };item{TextButton(invite){Text(stringResource(R.string.social_invite))};Row{TextButton(focus){Text(stringResource(R.string.social_group_set_focus))};TextButton(archive){Text(stringResource(if(group.lifecycle=="archived")R.string.social_group_reactivate else R.string.social_group_archive))}}} } }, confirmButton = { TextButton(close) { Text(stringResource(R.string.social_done)) } })
@Composable
private fun SocialEventDetailScreen(
    event: SocialEvent,
    viewerId: String,
    unitSystem: MeasurementUnitSystem,
    close: () -> Unit,
    rsvp: (Boolean, String) -> Unit,
    invite: () -> Unit,
    refreshEvent: () -> Unit,
    groupRun: SharedLiveRun?,
    groupRunJoining: Boolean,
    onToggleActivityLiveMap: () -> Unit,
    onStartActivity: () -> Unit,
    onEdit: () -> Unit,
    cancelling: Boolean,
    openProfile: (SocialPerson) -> Unit,
    onCancel: (String) -> Unit,
    participationUpdating: Boolean,
    rsvpNeedsRefresh: Boolean,
    attendanceSnackbar: SnackbarHostState,
    rsvpSnackbar: SnackbarHostState,
    onAttendanceAction: (EventAttendanceAction) -> Unit,
    onGuestLink: (Boolean, () -> Unit) -> Unit = { _, completed -> completed() },
    onShareActivity: (Boolean, () -> Unit) -> Unit = { _, completed -> completed() },
    coachContent: @Composable () -> Unit = {},
) {
    var shareActivityDialog by rememberSaveable(event.id) { mutableStateOf(false) }
    var guestLinkUpdating by remember(event.id) { mutableStateOf(false) }
    var cancelConfirmation by rememberSaveable(event.id) { mutableStateOf(false) }
    var attendanceChoice by rememberSaveable(viewerId, event.id) { mutableStateOf(false) }
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    LaunchedEffect(event.id, event.status, lifecycleOwner) {
        if (event.status in setOf("scheduled", "active")) {
            lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) {
                    refreshEvent()
                    delay(15_000)
                }
            }
        }
    }
    val start = remember(event.startsAt) { runCatching { java.time.OffsetDateTime.parse(event.startsAt).toInstant() }.getOrNull() }
    val end = remember(event.endsAt) { event.endsAt?.let { runCatching { java.time.OffsetDateTime.parse(it).toInstant() }.getOrNull() } }
    val canStartActivity = (event.canParticipate ?: (event.currentUserRole == "owner" || event.joined)) && event.status in setOf("scheduled", "active") &&
        (event.status == "active" || start?.atZone(java.time.ZoneId.systemDefault())?.toLocalDate() == java.time.LocalDate.now())
    val canManageFutureActivity = event.status == "scheduled" && event.startedCount == 0 && start?.isAfter(java.time.Instant.now()) == true
    val dateTime = remember(start) {
        start?.let { java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM, java.text.DateFormat.SHORT).format(java.util.Date.from(it)) }
            ?: event.startsAt
    }
    val canShareOccurrence = event.currentUserRole == "owner" && event.status == "scheduled"
    val weeklyShare = event.weeklyGuests?.takeIf(WeeklyRunGuests::seriesEligible)
    if (shareActivityDialog) AlertDialog(
        onDismissRequest = { if (!guestLinkUpdating) shareActivityDialog = false },
        title = { Text(stringResource(R.string.activity_share_title)) },
        text = { Column {
            if (canShareOccurrence) TextButton({ guestLinkUpdating = true; onShareActivity(false) { guestLinkUpdating = false; shareActivityDialog = false } }, enabled = !guestLinkUpdating) { Text(stringResource(R.string.activity_share_this)) }
            weeklyShare?.let { guests ->
                Text(stringResource(R.string.weekly_guests_explanation))
                TextButton({ guestLinkUpdating = true; onShareActivity(true) { guestLinkUpdating = false; shareActivityDialog = false } }, enabled = !guestLinkUpdating) {
                    Text(stringResource(if (guests.invitationURL == null) R.string.activity_share_enable else R.string.activity_share_weekly))
                }
                if (guests.invitationURL != null) TextButton({ guestLinkUpdating = true; onGuestLink(false) { guestLinkUpdating = false; shareActivityDialog = false } }, enabled = !guestLinkUpdating) { Text(stringResource(R.string.weekly_guests_stop)) }
            }
            if (guestLinkUpdating) CircularProgressIndicator()
        } },
        confirmButton = {},
        dismissButton = { TextButton({ shareActivityDialog = false }, enabled = !guestLinkUpdating) { Text(stringResource(R.string.social_cancel)) } },
    )
    if (cancelConfirmation) AlertDialog(
        onDismissRequest = { cancelConfirmation = false },
        title = { Text(stringResource(R.string.group_repeat_cancel_title)) },
        text = { Text(stringResource(R.string.group_repeat_cancel_help)) },
        confirmButton = {
            Column {
                TextButton({ cancelConfirmation = false; onCancel("this") }, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.group_repeat_cancel_this)) }
                if (event.seriesId != null) {
                    TextButton({ cancelConfirmation = false; onCancel("following") }, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.group_repeat_cancel_following)) }
                    TextButton({ cancelConfirmation = false; onCancel("series") }, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.group_repeat_cancel_series)) }
                }
            }
        },
        dismissButton = { TextButton({ cancelConfirmation = false }) { Text(stringResource(R.string.social_cancel)) } },
    )
    Box(Modifier.fillMaxSize()) {
        Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
            Scaffold(
                snackbarHost = { SnackbarHost(attendanceSnackbar) },
                topBar = {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        IconButton(close) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.social_back)) }
                        Text(event.name, Modifier.weight(1f), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                        if (event.currentUserRole == "owner" && canManageFutureActivity) {
                            IconButton(onEdit, enabled = !cancelling) { Icon(Icons.Outlined.Edit, stringResource(R.string.group_repeat_edit)) }
                        }
                    }
                },
                bottomBar = {
                    if (canStartActivity) {
                        Surface(tonalElevation = 3.dp) {
                            Button(
                                onClick = onStartActivity,
                                enabled = !cancelling && !groupRunJoining && !rsvpNeedsRefresh,
                                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
                            ) {
                                Icon(Icons.AutoMirrored.Outlined.DirectionsRun, null)
                                Spacer(Modifier.width(8.dp))
                                Text(stringResource(R.string.group_event_live_map_start))
                            }
                        }
                    }
                },
            ) { insets ->
                Column(
                    Modifier.fillMaxSize().padding(insets).verticalScroll(rememberScrollState()).padding(20.dp),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                    coachContent()
                    event.route?.takeIf { it.usable }?.let { GroupEventRoutePreview(it,unitSystem) }
                    if (event.status == "cancelled") ElevatedCard {
                        Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(stringResource(R.string.group_event_cancelled), style = MaterialTheme.typography.titleMedium)
                            Text(stringResource(R.string.group_event_cancelled_detail), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    ElevatedCard {
                        Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            event.group?.name?.let { Text(stringResource(R.string.group_event_from, it), color = MaterialTheme.colorScheme.primary) }
                            EventDetailRow(stringResource(R.string.group_event_created_by), event.creator?.displayName ?: stringResource(R.string.group_event_organizer))
                            EventDetailRow(stringResource(R.string.group_event_when), dateTime)
                            event.recurrence?.let { rule ->
                                val cadence = stringResource(when(rule.intervalWeeks) { 2 -> R.string.group_repeat_every_2_weeks; 3 -> R.string.group_repeat_every_3_weeks; 4 -> R.string.group_repeat_every_4_weeks; else -> R.string.group_repeat_every_week })
                                val days = rule.weekdays.filter { it in 1..7 }.joinToString(", ") { java.time.DayOfWeek.of(it).getDisplayName(java.time.format.TextStyle.SHORT, java.util.Locale.getDefault()) }
                                EventDetailRow(stringResource(R.string.group_repeat_title), "$cadence · $days · ${rule.timeZone}")
                            }
                            end?.let {
                                EventDetailRow(stringResource(R.string.group_event_duration), durationText(start, it, context.resources))
                                EventDetailRow(stringResource(R.string.group_event_scheduled_end), java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM, java.text.DateFormat.SHORT).format(java.util.Date.from(it)))
                                EventDetailRow(stringResource(R.string.group_event_results_close), java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM, java.text.DateFormat.SHORT).format(java.util.Date.from(it.plusSeconds(4 * 60 * 60L))))
                            }
                            event.paceNote?.takeIf(String::isNotBlank)?.let { EventDetailRow(stringResource(R.string.group_event_pace_note), it) }
                        }
                    }
                    event.locationName?.takeIf(String::isNotBlank)?.let { location ->
                        ElevatedCard {
                            Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(stringResource(R.string.group_event_location), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                                Text(stringResource(if (event.participationMode == "hybrid") R.string.group_event_hybrid_location else R.string.group_event_meet_location), style = MaterialTheme.typography.bodyMedium)
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Icon(if (event.latitude != null && event.longitude != null) Icons.Outlined.LocationOn else Icons.Outlined.Place, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                    Text(location, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                    }
                    if (event.locationName.isNullOrBlank() && event.participationMode == "hybrid") ElevatedCard {
                        Row(Modifier.fillMaxWidth().padding(18.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Icon(Icons.Outlined.Wifi, null)
                            Text(stringResource(R.string.group_event_virtual), style = MaterialTheme.typography.titleMedium)
                        }
                    }
                    event.compatibility?.let { fit ->
                        ElevatedCard {
                            Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(stringResource(R.string.group_event_fit), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                                Text(fit.explanation, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                    if (event.options.isNotEmpty()) ElevatedCard {
                        Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(stringResource(R.string.group_event_options), style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                            event.options.forEach { option ->
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    Text(option.label, Modifier.weight(1f), fontWeight = FontWeight.Medium)
                                    option.distanceMeters?.let { Text(formatDistance(it, unitSystem), color = MaterialTheme.colorScheme.onSurfaceVariant) }
                                }
                            }
                        }
                    }
                    if ((event.canParticipate ?: (event.currentUserRole == "owner" || event.joined)) && event.status in setOf("scheduled", "active")) {
                        val sharing = groupRun?.activityEventId == event.id && groupRun.participants.any {
                            it.userId == groupRun.currentUserId && it.status in setOf("active", "stale")
                        } == true
                        val sharingAnotherEvent = groupRun?.let { run ->
                            run.status == "active" && run.activityEventId != event.id && run.participants.any {
                                it.userId == run.currentUserId && it.status in setOf("active", "stale")
                            }
                        } == true
                        ElevatedCard {
                            Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                groupRun?.takeIf { it.activityEventId == event.id }?.let { run ->
                                    Text(stringResource(R.string.group_event_live_map_runners, run.participants.count { it.status in setOf("active", "stale") }))
                                }
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                    val sharingLabel = stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_share_location)
                                    Text(sharingLabel, Modifier.weight(1f))
                                    Switch(checked = sharing,
                                        onCheckedChange = { if (it != sharing) onToggleActivityLiveMap() },
                                        modifier = Modifier.semantics { contentDescription = sharingLabel },
                                        enabled = !cancelling && !groupRunJoining && !sharingAnotherEvent && (sharing || !rsvpNeedsRefresh))
                                }
                                if (groupRunJoining) LinearProgressIndicator(Modifier.fillMaxWidth())
                            }
                        }
                    }
                    EventAttendanceCard(
                        event = event,
                        viewerId = viewerId,
                        start = start,
                        end = end,
                        updating = cancelling || participationUpdating || rsvpNeedsRefresh,
                        onAttendanceAction = onAttendanceAction,
                        openProfile = openProfile,
                    )
                    if (canShareOccurrence || weeklyShare != null) ElevatedCard {
                        TextButton({ shareActivityDialog = true }, Modifier.fillMaxWidth().padding(8.dp), enabled = !guestLinkUpdating) {
                            Icon(Icons.Outlined.Share, null)
                            Spacer(Modifier.width(8.dp))
                            Text(stringResource(R.string.activity_share_title))
                        }
                    }
                    if (event.status in setOf("scheduled", "active") && (event.currentUserRole != "owner" || event.status == "scheduled")) ElevatedCard {
                        Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp)) {
                            if (event.currentUserRole != "owner") TextButton(
                                onClick = { if (event.joined) rsvp(false, "in_person") else attendanceChoice = true },
                                enabled = !cancelling && !participationUpdating && !rsvpNeedsRefresh,
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                if (rsvpNeedsRefresh) {
                                    Text(
                                        stringResource(R.string.group_event_attendance_checking),
                                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                } else {
                                    Icon(if (event.joined) Icons.Outlined.EventBusy else Icons.Outlined.EventAvailable, null)
                                    Spacer(Modifier.width(8.dp))
                                    Text(stringResource(if (event.joined) R.string.social_leave else R.string.social_join))
                                }
                            }
                            if (event.currentUserRole == "owner" && event.status == "scheduled") TextButton(invite, Modifier.fillMaxWidth(), enabled = !cancelling) {
                                Icon(Icons.Outlined.PersonAddAlt, null)
                                Spacer(Modifier.width(8.dp))
                                Text(stringResource(R.string.group_event_invite_connections))
                            }
                        }
                    }
                    if (event.currentUserCanCancel && canManageFutureActivity) ElevatedCard {
                        TextButton({ cancelConfirmation = true }, Modifier.fillMaxWidth().padding(8.dp), enabled = !cancelling,
                            colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) {
                            if (cancelling) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp) else Icon(Icons.Outlined.EventBusy, null)
                            Spacer(Modifier.width(8.dp))
                            Text(stringResource(R.string.group_repeat_cancel))
                        }
                    }
                }
                // RSVP sits just above Start. Keep its transient result clear of both actions.
                SnackbarHost(rsvpSnackbar, Modifier.padding(insets))
            }
        }
    }
    if (attendanceChoice) {
        AlertDialog(
            onDismissRequest = { attendanceChoice = false },
            title = { Text(stringResource(R.string.group_event_attendance_title)) },
            text = { Text(stringResource(R.string.group_event_attendance_prompt)) },
            confirmButton = {
            TextButton({ attendanceChoice = false; rsvp(true, "in_person") }) { Text(stringResource(R.string.group_event_attend_in_person)) }
        },
            dismissButton = {
                Row {
                    if (event.participationMode == "hybrid") TextButton({ attendanceChoice = false; rsvp(true, "virtual") }) { Text(stringResource(R.string.group_event_attend_virtual)) }
                    TextButton({ attendanceChoice = false }) { Text(stringResource(R.string.social_cancel)) }
                }
            },
        )
    }
}

@Composable
private fun EventAttendanceCard(
    event: SocialEvent,
    viewerId: String,
    start: Instant?,
    end: Instant?,
    updating: Boolean,
    onAttendanceAction: (EventAttendanceAction) -> Unit,
    openProfile: (SocialPerson) -> Unit,
) {
    val lifecycleOwner = LocalLifecycleOwner.current
    val now by produceState(Instant.now(), start, end, lifecycleOwner) {
        lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            value = Instant.now()
            for (boundary in listOfNotNull(start?.minusSeconds(EVENT_CHECK_IN_LEAD_SECONDS), end)) {
                val remaining = Duration.between(Instant.now(), boundary).toMillis()
                if (remaining >= 0) {
                    delay(remaining + 1)
                    value = Instant.now()
                }
            }
        }
    }
    val action = event.attendanceAction(now)
    var expanded by rememberSaveable(viewerId, event.id) { mutableStateOf(false) }
    val roster = event.rosterEntries()
    val visibleRoster = if (expanded) roster else roster.rosterPreview(viewerId)
    ElevatedCard {
        Column(Modifier.fillMaxWidth().padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(
                if (event.kind == "scheduled") {
                    stringResource(R.string.group_event_attendance_counts, event.attendeeCount, event.arrivedCount, event.finishedCount)
                } else {
                    stringResource(
                        com.plainstride.outbound.core.designsystem.R.string.group_activity_counts,
                        event.attendeeCount, event.startedCount,
                        event.participants.count { it.outcome in setOf("completed", "no_recording") },
                    )
                },
                style = if (event.kind == "scheduled") MaterialTheme.typography.titleSmall else MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
            )
            if (action != null) {
                EventAttendanceButton(action, updating) { onAttendanceAction(action) }
            } else if (event.kind == "scheduled" && event.joined && event.currentUserFinishedAt != null) {
                Text(
                    stringResource(R.string.group_event_attendance_finished),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            visibleRoster.forEach { entry ->
                when (entry) {
                    is EventRosterEntry.Participant -> EventRosterRow(entry.person, entry.attendance, event.kind == "scheduled", openProfile)
                    is EventRosterEntry.WeeklyGuest -> Text(
                        stringResource(R.string.activity_share_guest, entry.guest.name),
                        style = MaterialTheme.typography.bodyMedium,
                    )
                }
            }
            if (roster.size > EVENT_ROSTER_PREVIEW_LIMIT) TextButton({ expanded = !expanded }) {
                Text(stringResource(if (expanded) R.string.group_event_less else R.string.group_event_more))
            }
            if (roster.isEmpty() && event.attendeeCount == 0) {
                Text(stringResource(R.string.group_event_no_participants), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun EventAttendanceButton(action: EventAttendanceAction, updating: Boolean, onClick: () -> Unit) {
    val label = stringResource(when (action) {
        EventAttendanceAction.CHECK_IN -> R.string.group_event_attendance_check_in
        EventAttendanceAction.FINISH -> R.string.group_event_attendance_finish
    })
    FilledTonalButton(
        onClick = onClick, enabled = !updating,
        modifier = PlainstrideButtonDefaults.CompactModifier,
        contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
    ) { Text(label) }
}

@Composable
private fun EventRosterRow(person: SocialPerson, participant: SocialEventParticipant?, scheduled: Boolean, openProfile: (SocialPerson) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (person.isGuest) SocialAvatar(person, modifier = Modifier.clearAndSetSemantics {})
        else SocialProfileAvatar(person, openProfile)
        Column(Modifier.weight(1f)) {
            Text(person.displayName, style = MaterialTheme.typography.bodyMedium)
            val attendance = when {
                participant?.finishedAt != null -> stringResource(R.string.group_event_attendance_finished)
                participant?.arrivedAt != null -> stringResource(R.string.group_event_attendance_arrived)
                else -> null
            }
            val recording = if (!person.isGuest && participant != null &&
                (attendance == null || participant.startedAt != null || participant.outcome != null)
            ) {
                when {
                    scheduled && participant.outcome == "completed" -> stringResource(R.string.group_event_attendance_recorded)
                    scheduled && participant.outcome == "no_recording" -> stringResource(R.string.group_event_attendance_no_activity_saved)
                    else -> groupParticipantStatus(GroupActivityParticipant(
                        GroupActivityPerson(person.id, person.displayName, person.avatarUrl),
                        participant.status, participant.outcome, participant.attendanceMode, participant.startedAt, participant.isRecording,
                    ))
                }
            } else null
            val guest = if (person.isGuest) stringResource(R.string.group_event_attendance_guest) else null
            val status = listOfNotNull(guest, attendance, recording).distinct()
            if (status.isNotEmpty()) Text(
                status.joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable private fun EventDetailRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(label, Modifier.weight(.8f), color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, Modifier.weight(1.2f), fontWeight = FontWeight.Medium)
    }
}

private fun durationText(start: java.time.Instant?, end: java.time.Instant, resources: android.content.res.Resources): String {
    if (start == null) return ""
    val totalMinutes = java.time.Duration.between(start, end).toMinutes().coerceAtLeast(0)
    val hours = totalMinutes / 60
    val minutes = totalMinutes % 60
    return when {
        hours == 0L -> resources.getString(R.string.group_event_duration_minutes, minutes.toInt())
        minutes == 0L -> resources.getString(R.string.group_event_duration_hours, hours.toInt())
        else -> resources.getString(R.string.group_event_duration_hours_minutes, hours.toInt(), minutes.toInt())
    }
}
@Composable private fun PersonPickerDialog(title:String,people:List<SocialPerson>,close:()->Unit,confirm:(SocialPerson)->Unit){var selected by remember{mutableStateOf<SocialPerson?>(null)};AlertDialog(onDismissRequest=close,title={Text(title)},text={if(people.isEmpty())Text(stringResource(R.string.social_connections_empty))else LazyColumn{items(people,key=SocialPerson::id){person->Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){RadioButton(selected?.id==person.id,{selected=person});Text(person.displayName)}}}},confirmButton={TextButton({selected?.let(confirm)},enabled=selected!=null){Text(stringResource(R.string.social_invite))}},dismissButton={TextButton(close){Text(stringResource(R.string.social_done))}})}

@Composable
private fun profileActionFeedback(): (Boolean) -> Unit {
    val context = LocalContext.current
    return { success ->
        Toast.makeText(context, if (success) R.string.social_profile_action_complete else R.string.social_profile_action_failed, Toast.LENGTH_SHORT).show()
    }
}


/** Personal goals stay in Today; this surface owns only participation controls. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TodayGroupActivity(
    event: SocialEvent,
    sharing: Boolean,
    busy: Boolean,
    onOpen: () -> Unit,
    onToggleLiveMap: () -> Unit,
    joined: Boolean,
    onJoinChanged: (Boolean) -> Unit,
    compact: Boolean,
    onControlsOpened: () -> Unit = {},
    onMinimizedChanged: (Boolean) -> Unit = {},
) {
    var showingControls by rememberSaveable(event.id) { mutableStateOf(false) }
    var minimized by rememberSaveable(event.id) { mutableStateOf(false) }
    if (minimized || compact) {
        val theme = LocalPlainstrideThemeColors.current
        val label = if (compact) stringResource(
            if (joined) com.plainstride.outbound.core.designsystem.R.string.group_activity_joined_chip
            else com.plainstride.outbound.core.designsystem.R.string.group_activity_available_chip, event.name
        ) else stringResource(R.string.group_run_restore)
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Surface(
                onClick = {
                    if (compact) showingControls = true
                    else {
                        minimized = false
                        onMinimizedChanged(false)
                    }
                    onControlsOpened()
                },
                modifier = Modifier.semantics { contentDescription = label },
                shape = RoundedCornerShape(24.dp),
                color = theme.heroGradient.first(),
                contentColor = theme.heroForeground,
                shadowElevation = 4.dp,
            ) {
                Row(
                    Modifier.background(Brush.linearGradient(theme.heroGradient)).heightIn(min = 48.dp)
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Icon(Icons.Outlined.People, contentDescription = null)
                    Text(label, Modifier.weight(1f, fill = false).clearAndSetSemantics {}, style = MaterialTheme.typography.labelLarge,
                        fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                    Icon(Icons.Outlined.ExpandMore, contentDescription = null)
                }
            }
        }
    } else TodayGroupActivityCard(event, sharing, busy, onOpen, onToggleLiveMap, joined, onJoinChanged, onMinimize = { minimized=true; onMinimizedChanged(true) })
    if (showingControls) {
        ModalBottomSheet(onDismissRequest = { showingControls = false }) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
                TodayGroupActivityCard(event, sharing, busy,
                    onOpen = { showingControls = false; onOpen() },
                    onToggleLiveMap = onToggleLiveMap, joined = joined, onJoinChanged = onJoinChanged, explicitParticipationAction = true)
            }
        }
    }
}

@Composable
fun TodayGroupActivityCard(
    event: SocialEvent,
    sharing: Boolean,
    busy: Boolean,
    onOpen: () -> Unit,
    onToggleLiveMap: () -> Unit,
    joined: Boolean,
    onJoinChanged: (Boolean) -> Unit,
    planLabel: String? = null,
    onOpenPlan: (() -> Unit)? = null,
    explicitParticipationAction: Boolean = false,
    onMinimize: (() -> Unit)? = null,
) {
    val theme = LocalPlainstrideThemeColors.current
    val foreground = theme.heroForeground
    val secondary = foreground.copy(alpha = 0.65f)
    val context = LocalContext.current
    val locale = LocalResources.current.configuration.locales[0]
    val start = remember(event.startsAt) {
        runCatching { java.time.Instant.parse(event.startsAt).atZone(java.time.ZoneId.systemDefault()) }
            .onFailure { android.util.Log.w("PlainstrideGroups", "today_card_date_parse type=${it.javaClass.simpleName}") }.getOrNull()
    }
    val joinLabel = stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_join_accessibility)
    val locationLabel = stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_share_location)
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(24.dp),
        color = androidx.compose.ui.graphics.Color.Transparent,
        contentColor = foreground,
        shadowElevation = 6.dp,
    ) {
        Column(Modifier.background(Brush.linearGradient(theme.heroGradient)).padding(horizontal = 18.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f).heightIn(min=48.dp).clickable(onClick=onOpen), verticalAlignment=Alignment.CenterVertically) {
                        Text(stringResource(if(event.kind=="adhoc") R.string.group_run_running_together else com.plainstride.outbound.core.designsystem.R.string.group_activity_today),
                            Modifier.weight(1f), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = secondary)
                        Icon(Icons.Outlined.ChevronRight, null, Modifier.size(16.dp), tint = foreground.copy(alpha = 0.4f))
                    }
                    if(onMinimize!=null) FilledTonalIconButton(onClick=onMinimize, colors=IconButtonDefaults.filledTonalIconButtonColors(containerColor=MaterialTheme.colorScheme.surface,contentColor=MaterialTheme.colorScheme.onSurface)) { Icon(Icons.Outlined.ExpandLess,stringResource(R.string.group_run_minimize)) }
                }
            Column(Modifier.fillMaxWidth().clickable(onClick = onOpen), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                    if (start != null && event.kind!="adhoc") Column(Modifier.width(44.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(start.format(java.time.format.DateTimeFormatter.ofPattern("EEE", locale)).uppercase(locale),
                            style = MaterialTheme.typography.labelSmall)
                        Text(start.format(java.time.format.DateTimeFormatter.ofPattern("d", locale)),
                            style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                    }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        if(event.kind!="adhoc" || event.name.lowercase() !in setOf("run", "run together", "run together now", "跑步", "一起跑")) Text(event.name, style = MaterialTheme.typography.titleMedium.copy(fontSize = 17.sp), fontWeight = FontWeight.SemiBold)
                        val time = start?.takeIf { event.kind!="adhoc" }?.let { DateUtils.formatDateTime(context, it.toInstant().toEpochMilli(), DateUtils.FORMAT_SHOW_TIME) }
                        val whenAndWhere = listOfNotNull(time, event.locationName?.takeIf(String::isNotBlank)).joinToString(" · ")
                        if (whenAndWhere.isNotEmpty()) Text(whenAndWhere, style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp), color = secondary)
                        event.group?.name?.takeIf(String::isNotBlank)?.let {
                            Text(it, style = MaterialTheme.typography.bodySmall, color = secondary)
                        }
                        event.paceNote?.takeIf(String::isNotBlank)?.let {
                            Text(it, style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp), color = secondary)
                        }
                        FlowRow(horizontalArrangement=Arrangement.spacedBy(6.dp),verticalArrangement=Arrangement.spacedBy(4.dp)) {
                            event.attendeePreview.take(3).forEach { person -> SocialAvatar(person,28.dp) }
                            Text(stringResource(R.string.social_upcoming_attendees,event.attendeeCount),style=MaterialTheme.typography.bodySmall,color=secondary)
                        }
                    }
                }
            }
            if (event.kind == "adhoc" && event.capabilities.canInvite) {
                TextButton(onClick = onOpen, colors = ButtonDefaults.textButtonColors(contentColor = foreground)) {
                    Icon(Icons.Outlined.PersonAdd, null)
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(R.string.social_invite))
                }
            } else if (event.kind != "adhoc") FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                if (explicitParticipationAction) {
                    TextButton(onClick = { onJoinChanged(!joined) },
                        colors = ButtonDefaults.textButtonColors(contentColor = foreground)) {
                        Text(stringResource(if (joined) R.string.social_leave else com.plainstride.outbound.core.designsystem.R.string.group_activity_join_short))
                    }
                } else Row(Modifier.width(IntrinsicSize.Max).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(checked = joined, onCheckedChange = onJoinChanged,
                        colors = CheckboxDefaults.colors(checkedColor = foreground, uncheckedColor = foreground, checkmarkColor = theme.heroGradient.first()),
                        modifier = Modifier.semantics { contentDescription = joinLabel })
                    Text(stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_join_short), Modifier.weight(1f, fill = false), style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp))
                }
                Row(Modifier.width(IntrinsicSize.Max).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(stringResource(com.plainstride.outbound.core.designsystem.R.string.group_activity_share_location_short), Modifier.weight(1f, fill = false), style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp))
                    Switch(checked = sharing, onCheckedChange = { if (it != sharing) onToggleLiveMap() }, enabled = joined && !busy,
                        colors = SwitchDefaults.colors(
                            checkedThumbColor = androidx.compose.ui.graphics.Color.White,
                            checkedTrackColor = theme.accent,
                            uncheckedThumbColor = androidx.compose.ui.graphics.Color.White,
                            uncheckedTrackColor = foreground.copy(alpha = 0.16f),
                            uncheckedBorderColor = androidx.compose.ui.graphics.Color.Transparent,
                            disabledUncheckedThumbColor = androidx.compose.ui.graphics.Color.White.copy(alpha = 0.45f),
                            disabledUncheckedTrackColor = foreground.copy(alpha = 0.1f),
                            disabledUncheckedBorderColor = androidx.compose.ui.graphics.Color.Transparent,
                        ),
                        modifier = Modifier.semantics { contentDescription = locationLabel })
                }
            }
            if (planLabel != null && onOpenPlan != null) {
                TextButton(
                    onClick = onOpenPlan,
                    modifier = Modifier.heightIn(min = 48.dp),
                    colors = ButtonDefaults.textButtonColors(contentColor = foreground),
                ) {
                    Icon(Icons.Default.CalendarMonth, contentDescription = null)
                    Spacer(Modifier.width(6.dp))
                    Text(planLabel)
                }
            }
        }
    }
}


private data class MemberProfilePage(val id: String, val source: String, val isActivity: Boolean = false, val isEvent: Boolean = false, val person: SocialPerson? = null, val key: String = java.util.UUID.randomUUID().toString())

/** Owns nested destinations above a retained picker/comment dialog, with independent ViewModels. */
@Composable
fun MemberProfileDialogContent(
    person: SocialPerson, entrySource: String, accountId: String, localeTag: String,
    unitSystem: MeasurementUnitSystem, close: () -> Unit,
    onRootHandoff: () -> Unit,
    eventContent: @Composable (String, (SocialPerson) -> Unit, () -> Unit, () -> Unit) -> Unit,
    onPublishRoute: suspend (String, String) -> Boolean,
) {
    var pages by remember(person.id) { mutableStateOf(listOf(MemberProfilePage(person.id, entrySource, person = person))) }
    val back = { if (pages.size > 1) pages = pages.dropLast(1) else close() }
    BackHandler(onBack = back)
    val openProfile: (SocialPerson, String) -> Unit = { member, source -> pages = pages + MemberProfilePage(member.id, source, person = member) }
    val parentOwner = checkNotNull(androidx.lifecycle.viewmodel.compose.LocalViewModelStoreOwner.current)
    val owner = remember { MemberProfileViewModelOwner(parentOwner) }
    DisposableEffect(owner) { onDispose { owner.viewModelStore.clear() } }
    CompositionLocalProvider(androidx.lifecycle.viewmodel.compose.LocalViewModelStoreOwner provides owner) {
        val page = pages.last()
        key(page.key) {
            val socialViewModel: SocialViewModel = hiltViewModel(key = "member_profile_${page.key}")
            if (page.isEvent) {
                eventContent(page.id, { openProfile(it, "group_activity_participants") }, back, onRootHandoff)
            } else if (page.isActivity) {
                val activityViewModel: ActivityViewModel = hiltViewModel(key = "member_activity_${page.key}")
                SocialActivityDetailDestination(
                    accountId, localeTag, page.id,
                    onOpenGroupActivity = { pages = pages + MemberProfilePage(it, "activity_detail", isEvent = true) },
                    unitSystem, socialViewModel, activityViewModel, onPublishRoute,
                    onOpenSharedProfile = { openProfile(it, "social_activity_detail") }, onBack = back,
                )
            } else {
                SocialProfileDestination(
                    accountId, localeTag, personId = page.id, entrySource = page.source, initialPerson = page.person,
                    viewModel = socialViewModel,
                    onOpenSharedActivity = { pages = pages + MemberProfilePage(it.id, "friend_profile", isActivity = true) },
                    onBack = back,
                )
            }
        }
    }
}


private class MemberProfileViewModelOwner(parent: androidx.lifecycle.ViewModelStoreOwner) :
    androidx.lifecycle.ViewModelStoreOwner, androidx.lifecycle.HasDefaultViewModelProviderFactory {
    override val viewModelStore = androidx.lifecycle.ViewModelStore()
    private val defaults = parent as androidx.lifecycle.HasDefaultViewModelProviderFactory
    override val defaultViewModelProviderFactory get() = defaults.defaultViewModelProviderFactory
    override val defaultViewModelCreationExtras get() = defaults.defaultViewModelCreationExtras
}
