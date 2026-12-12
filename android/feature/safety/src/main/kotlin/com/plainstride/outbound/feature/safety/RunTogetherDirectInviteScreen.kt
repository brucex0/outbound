package com.plainstride.outbound.feature.safety

import com.plainstride.outbound.core.designsystem.ConnectionsTopAppBar
import com.plainstride.outbound.core.designsystem.ConnectionsCenterAlignedTopAppBar

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.IosShare
import androidx.compose.foundation.Image
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.font.FontWeight
import com.plainstride.outbound.core.designsystem.LocalPlainstrideThemeColors
import com.plainstride.outbound.core.designsystem.groupParticipantStatus
import com.plainstride.outbound.core.model.activity.GroupActivityParticipant
import com.plainstride.outbound.core.model.activity.GroupActivityPerson
import com.plainstride.outbound.feature.social.SocialEvent
import com.plainstride.outbound.feature.social.SocialProfileAvatar
import com.plainstride.outbound.feature.social.isRoomOpen
import com.plainstride.outbound.core.designsystem.R as DesignR

/** Stateless rendering seam for the explicit Today entry, separate from Safety's manual lobby. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RunTogetherDirectInviteScreen(
    phase: DirectInvitePhase,
    room: SocialEvent?,
    run: GroupRun?,
    invitation: String?,
    joining: Boolean,
    onDone: () -> Unit,
    onRetry: () -> Unit,
    onShare: (String) -> Unit,
    onShareMap: () -> Unit,
    onLeave: (String) -> Unit,
    onEndConfirmationOpened: () -> Unit,
    onStart: (Boolean) -> Unit = {},
    onSharingChanged: (Boolean) -> Unit = {},
    onPlanLater: () -> Unit = {},
    onOpenParticipants: (String) -> Unit = {},
    coachContent: (@Composable (SocialEvent) -> Unit)? = null,
) {
    var sharesLocation by rememberSaveable { mutableStateOf(true) }
    val theme = LocalPlainstrideThemeColors.current
    val eventId = room?.id ?: run?.activityEventId
    val open = phase != DirectInvitePhase.Closed && (room?.isRoomOpen
        ?: (run != null && run.eventClosedAt == null && run.capabilities.mapJoin && run.status == "active"))
    val matchingRun = run?.takeIf { room == null || it.activityEventId == room.id }
    val sharing = matchingRun?.let { it.status == "active" && it.participants.any { person -> person.userId == it.currentUserId && person.status in setOf("active", "stale") } } == true
    val capabilities = room?.capabilities ?: matchingRun?.capabilities
    val canClose = capabilities?.let { it.canClose && it.directInvite } == true
    val mutationsEnabled = phase != DirectInvitePhase.Preparing && phase != DirectInvitePhase.Stopping && !joining
    var pendingEndId by remember { mutableStateOf<String?>(null) }
    if (pendingEndId != null && open && canClose) {
        AlertDialog(
            onDismissRequest = { pendingEndId = null },
            title = { Text(stringResource(R.string.run_together_end_confirmation_title)) },
            text = { Text(stringResource(R.string.run_together_end_confirmation_message)) },
            confirmButton = { TextButton(onClick = {
                val confirmed = pendingEndId
                pendingEndId = null
                if (confirmed == eventId && confirmed != null && mutationsEnabled) onLeave(confirmed)
            }, enabled = mutationsEnabled, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) {
                Text(stringResource(R.string.run_together_end))
            } },
            dismissButton = { TextButton({ pendingEndId = null }, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurface)) { Text(stringResource(R.string.cheer_picker_cancel)) } },
        )
    }
    val listState=rememberLazyListState()
    LaunchedEffect(open) { if(open)listState.scrollToItem(0) }
    val inviteURL = invitation ?: matchingRun?.inviteURL
    Scaffold(topBar = { ConnectionsCenterAlignedTopAppBar(
        title = { Text(stringResource(R.string.run_together_title), style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
        colors = TopAppBarDefaults.centerAlignedTopAppBarColors(containerColor = MaterialTheme.colorScheme.background),
        navigationIcon = { IconButton(onDone) { Icon(Icons.Outlined.Close, stringResource(R.string.run_together_close)) } },
        actions = {
            if (open && capabilities?.canInvite == true) {
                if (inviteURL != null) TextButton({ onShare(inviteURL) }) {
                    Icon(Icons.Outlined.IosShare, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(4.dp))
                    Text(stringResource(R.string.run_together_invite_action))
                } else TextButton(onRetry, enabled = mutationsEnabled) { Text(stringResource(R.string.run_together_invite_action)) }
            }
            if (open && canClose) TextButton({ pendingEndId = eventId; onEndConfirmationOpened() }, enabled = mutationsEnabled,
                colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.run_together_end_short)) }
        },
    ) }) { insets ->
        LazyColumn(Modifier.fillMaxSize().padding(insets), state=listState, contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            if (open) {
                val eventTitle = room?.name ?: matchingRun?.title
                if (!eventTitle.isNullOrBlank() && (capabilities?.directInvite != true || eventTitle.lowercase() !in setOf("run", "run together", "run together now", "跑步", "一起跑", "立即一起跑"))) {
                    item { Text(eventTitle, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold) }
                }
                if (room != null && coachContent != null) item { coachContent(room) }
                if (inviteURL != null || capabilities?.canInvite == true) item {
                    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        if (inviteURL != null) {
                            Text(stringResource(R.string.run_together_scan_help), style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center)
                            val qr = remember(inviteURL) { com.plainstride.outbound.feature.social.personalInviteQrBitmap(inviteURL) }
                            qr?.let { Image(it.asImageBitmap(), stringResource(R.string.run_together_qr_accessibility), Modifier.widthIn(max = 280.dp).fillMaxWidth().aspectRatio(1f)) }

                        } else {
                            Text(stringResource(R.string.run_together_invite_unavailable), color = MaterialTheme.colorScheme.onSurfaceVariant)
                            if (phase == DirectInvitePhase.Preparing) CircularProgressIndicator()
                            if (phase == DirectInvitePhase.Failed) TextButton(onRetry, colors = ButtonDefaults.buttonColors(containerColor = theme.action, contentColor = theme.actionForeground)) { Text(stringResource(R.string.run_together_retry)) }
                        }
                    }
                }
                item {
                    val liveMapStatus = when {
                        sharing -> R.string.run_together_ready
                        capabilities?.canInvite == true -> R.string.run_together_invite_only
                        else -> DesignR.string.group_activity_location_not_sharing
                    }
                    Text(stringResource(liveMapStatus), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                item { TextButton({ eventId?.let(onOpenParticipants) }) { Text(stringResource(R.string.run_together_participants), style = MaterialTheme.typography.titleMedium) } }
                if (room != null) item {
                    Text(stringResource(DesignR.string.group_activity_counts, room.attendeeCount, room.startedCount,
                        room.participants.count { it.outcome in setOf("completed", "no_recording") }),
                        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (room?.participants?.isNotEmpty() == true) {
                    items(room.participants, key = { it.person.id }) { person ->
                        ListItem(colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background), headlineContent = { Text(person.person.displayName) }, supportingContent = {
                            Text(groupParticipantStatus(GroupActivityParticipant(
                                GroupActivityPerson(person.person.id, person.person.displayName, person.person.avatarUrl),
                                person.status, person.outcome, person.attendanceMode, person.startedAt, person.isRecording)))
                        }, leadingContent = { SocialProfileAvatar(person.person, entrySource = "live_group_roster", size = 40.dp) })
                    }
                } else if (matchingRun?.participants?.isNotEmpty() == true) {
                    items(matchingRun.participants, key = GroupRunParticipant::id) { person ->
                        ListItem(colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.background), headlineContent = { Text(person.displayName) }, supportingContent = {
                            Text(stringResource(if (person.status in setOf("active", "stale")) R.string.run_together_sharing else R.string.run_together_left))
                        })
                    }
                } else item { Text(stringResource(R.string.run_together_roster_empty), color = MaterialTheme.colorScheme.onSurfaceVariant) }
                if (capabilities?.directInvite == true && capabilities.mapJoin) item {
                    LocationCheckbox(sharing, mutationsEnabled, onSharingChanged)
                }
                if (capabilities?.directInvite != true && !sharing && eventId != null && capabilities?.mapJoin == true) item {
                    OutlinedButton(onShareMap, enabled = mutationsEnabled) { Text(stringResource(DesignR.string.group_activity_share_location)) }
                }
                if (!canClose && eventId != null && ((room?.capabilities ?: matchingRun?.capabilities)?.directInvite == true || sharing)) item {
                    OutlinedButton(onClick = {
                        if (canClose) { pendingEndId = eventId; onEndConfirmationOpened() } else onLeave(eventId)
                    }, enabled = mutationsEnabled, colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error)) {
                        Text(stringResource(if (canClose) R.string.run_together_end else if ((room?.capabilities ?: matchingRun?.capabilities)?.directInvite == true) R.string.run_together_leave else DesignR.string.group_activity_stop_sharing))
                    }
                }
            } else if (phase == DirectInvitePhase.Idle) {
                item { Text(stringResource(R.string.run_together_setup_intro), style = MaterialTheme.typography.bodyMedium) }
                item { LocationCheckbox(sharesLocation, true) { sharesLocation = it } }
                item { Text(stringResource(R.string.run_together_setup_location_consent), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                item { FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button({ onStart(sharesLocation) }, colors = ButtonDefaults.buttonColors(containerColor = theme.action, contentColor = theme.actionForeground)) { Text(stringResource(R.string.run_together_start_now)) }
                    Spacer(Modifier.width(8.dp))
                    OutlinedButton(onPlanLater) { Text(stringResource(R.string.run_together_plan_later)) }
                } }
            } else if (phase == DirectInvitePhase.Preparing || joining) {
                item { Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(); Text(stringResource(R.string.run_together_preparing)) } }
            } else if (phase == DirectInvitePhase.Failed) {
                item { Text(stringResource(R.string.run_together_error), color = MaterialTheme.colorScheme.onSurfaceVariant) }
                item { Button(onRetry, colors = ButtonDefaults.buttonColors(containerColor = theme.action, contentColor = theme.actionForeground)) { Text(stringResource(R.string.run_together_retry)) } }
            } else item { Text(stringResource(R.string.run_together_invite_closed), color = MaterialTheme.colorScheme.onSurfaceVariant) }
        }
    }
}

@Composable
private fun LocationCheckbox(checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(
        value = checked, enabled = enabled, role = Role.Checkbox, onValueChange = onChange,
    ), verticalAlignment = Alignment.CenterVertically) {
        Checkbox(checked = checked, onCheckedChange = null, enabled = enabled)
        Spacer(Modifier.width(8.dp))
        Text(stringResource(DesignR.string.group_activity_share_location_short), style = MaterialTheme.typography.bodyMedium)
    }
}
