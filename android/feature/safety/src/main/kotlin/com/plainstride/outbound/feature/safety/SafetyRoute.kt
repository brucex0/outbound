package com.plainstride.outbound.feature.safety

import com.plainstride.outbound.feature.social.isRoomOpen

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.feature.social.SocialPerson
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem

/** Feature-owned Android integration for permissions, contact picking, and safe link sharing. */
@Composable
fun SafetyRoute(
    targetId: String? = null,
    targetKind: String = "group",
    connections: List<SocialPerson> = emptyList(),
    accountId: String? = null,
    unitSystem: MeasurementUnitSystem = MeasurementUnitSystem.metric,
    viewModel: SafetySettingsViewModel = hiltViewModel(),
    liveCheerEntrySource: String = "notification",
    onBack: () -> Unit = {},
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    LaunchedEffect(viewModel) {
        viewModel.roomErrors.collect { android.widget.Toast.makeText(context,R.string.run_together_error,android.widget.Toast.LENGTH_LONG).show() }
    }
    val contacts by viewModel.trustedContacts.collectAsStateWithLifecycle()
    val activeShare by viewModel.activeShare.collectAsStateWithLifecycle()
    val groupRun by viewModel.groupRun.collectAsStateWithLifecycle()
    val eventRoom by viewModel.eventRoom.collectAsStateWithLifecycle()
    val eventInvitation by viewModel.eventInvitation.collectAsStateWithLifecycle()
    val groupDetail by viewModel.groupDetail.collectAsStateWithLifecycle()
    val groupDetailLoading by viewModel.groupDetailLoading.collectAsStateWithLifecycle()
    val follower by viewModel.follower.collectAsStateWithLifecycle()
    val followerTrack by viewModel.followerTrack.collectAsStateWithLifecycle()
    val followerLoading by viewModel.followerLoading.collectAsStateWithLifecycle()
    val followerMessage by viewModel.followerMessage.collectAsStateWithLifecycle()
    LaunchedEffect(targetId, targetKind) { targetId?.takeIf(String::isNotBlank)?.let { if(targetKind=="live") viewModel.openLiveShare(it, liveCheerEntrySource) else viewModel.openGroup(it) } }
    DisposableEffect(targetKind,targetId){onDispose{if(targetKind=="live")viewModel.stopWatchingLiveShare()}}
    LaunchedEffect(accountId) { viewModel.onAccountActivated(accountId) }
    LaunchedEffect(connections) { viewModel.onConnectionsUpdated(connections) }
    val permissionPrefs=remember{context.getSharedPreferences("notification_permission",android.content.Context.MODE_PRIVATE)}
    var requested by remember { mutableStateOf(permissionPrefs.getBoolean("requested",false)) }
    val activity = context.findActivity()
    var permission by remember { mutableStateOf(notificationPermissionState(context,requested,activity?.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)==true)) }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        requested = true;permissionPrefs.edit().putBoolean("requested",true).apply()
        permission = notificationPermissionState(context, requested, activity?.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)==true)
    }
    val share: (String) -> Unit = { url ->
        context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url), null))
    }
    var pickingConnection by remember { mutableStateOf(false) }
    if (pickingConnection) {
        TrustedConnectionPickerDialog(
            connections = connections.filter { contact -> contacts.none { it.id == contact.id } },
            close = { pickingConnection = false },
            confirm = { contact -> pickingConnection = false; viewModel.add(contact) },
        )
    }
    if(targetId!=null){
        SafetyDetailFrame(onBack) {
            if(targetKind=="live") LiveCheerFollowerScreen(follower?.takeIf{it.id==targetId},followerTrack,followerLoading,followerMessage,unitSystem,viewModel::sendVoiceCheer,accountId)
            else GroupRunDetailScreen(groupDetail?.takeIf{it.id==targetId}?.let{cached -> groupRun?.takeIf{it.id==targetId} ?: cached},groupDetailLoading,{viewModel.openGroup(targetId)},share,{
                viewModel.leaveGroupDetail(targetId){success ->
                    if(success)onBack() else android.widget.Toast.makeText(context,com.plainstride.outbound.feature.social.R.string.social_profile_action_failed,android.widget.Toast.LENGTH_SHORT).show()
                }
            })
        }
        return
    }
    val settings: @Composable () -> Unit = {
        SafetySettingsScreen(
            contacts = contacts,
            permission = permission,
            onRequestPermission = { requested=true;permissionPrefs.edit().putBoolean("requested",true).apply();permissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS) },
            onOpenSettings = { context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:${context.packageName}"))) },
            onAdd = { pickingConnection = true },
            onRemove = viewModel::remove,
            onArm = viewModel::arm,
            activeShare = activeShare,
            groupRun = groupRun,
            eventRoom = eventRoom, eventInvitation = eventInvitation,
            onShareRoomMap = { (eventRoom?.id ?: groupRun?.activityEventId)?.let { viewModel.joinActivityGroupRun(it) } },
            onShare = { url -> if(url==eventInvitation || url==groupRun?.inviteURL)viewModel.trackGroupInviteShared();share(url) },
            onCreateGroup = { viewModel.createGroup(context.getString(R.string.run_together_title)) },
            onJoinGroup = viewModel::joinGroup,
            onLeaveGroup = viewModel::leaveGroup,
            onEndGroupConfirmationOpened = viewModel::trackEndGroupConfirmationOpened,
        )
    }
    settings()
}

private fun notificationPermissionState(context: android.content.Context, requested:Boolean=false, rationale:Boolean=false): NotificationPermissionState =
    if (android.os.Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
        NotificationPermissionState.GRANTED
    } else {
        if(requested&&!rationale) NotificationPermissionState.PERMANENTLY_DENIED else NotificationPermissionState.DENIED
    }
private tailrec fun android.content.Context.findActivity():android.app.Activity?=when(this){is android.app.Activity->this;is android.content.ContextWrapper->baseContext.findActivity();else->null}

/** Today hosts directly, without loading Safety contacts or permission controls. */
@Composable
fun RunTogetherDirectInviteRoute(
    accountId: String?,
    preferredEventId: String? = null,
    onBack: () -> Unit,
    onPlanLater: () -> Unit = {},
    onOpenParticipants: (String) -> Unit = {},
    coachContent: (@Composable (com.plainstride.outbound.feature.social.SocialEvent) -> Unit)? = null,
    viewModel: SafetySettingsViewModel = hiltViewModel(),
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val phase by viewModel.directInvite.collectAsStateWithLifecycle()
    val joining by viewModel.groupJoining.collectAsStateWithLifecycle()
    val eventRoom by viewModel.eventRoom.collectAsStateWithLifecycle()
    val groupRun by viewModel.groupRun.collectAsStateWithLifecycle()
    val invitation by viewModel.eventInvitation.collectAsStateWithLifecycle()
    LaunchedEffect(viewModel) {
        viewModel.roomErrors.collect { android.widget.Toast.makeText(context, R.string.run_together_error, android.widget.Toast.LENGTH_LONG).show() }
    }
    LaunchedEffect(accountId) {
        if (accountId != null) viewModel.openDirectInvite(context.getString(R.string.run_together_title), preferredEventId)
    }
    RunTogetherDirectInviteScreen(
        phase, eventRoom, groupRun, invitation, joining, onBack,
        { viewModel.retryDirectInvite(context.getString(R.string.run_together_title), preferredEventId) },
        { url ->
            if (url == viewModel.eventInvitation.value || url == viewModel.groupRun.value?.inviteURL) {
                viewModel.trackGroupInviteShared()
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url), null))
            }
        },
        { (eventRoom?.id ?: groupRun?.activityEventId)?.let(viewModel::shareDirectInviteMap) },
        viewModel::leaveDirectInvite, viewModel::trackEndGroupConfirmationOpened,
        onPlanLater = { viewModel.trackDirectInvitePlanLater(); onPlanLater() },
        onOpenParticipants = onOpenParticipants,
        coachContent = coachContent,
        onStart = { viewModel.startDirectInvite(context.getString(R.string.run_together_title), it) },
        onSharingChanged = { enabled -> (eventRoom?.id ?: groupRun?.activityEventId)?.let { viewModel.setDirectInviteSharing(it, enabled) } },
    )
}
