package com.plainstride.outbound.core.designsystem

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Groups
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.model.activity.*

@Composable
fun GroupSpeakingWaveform(contentDescription: String?, modifier: Modifier = Modifier) {
    val color = MaterialTheme.colorScheme.onSurface
    val relativeHeights = remember { listOf(.24f, .58f, .90f, .58f, .24f) }
    val transition = rememberInfiniteTransition(label = "Speaking")
    val phase = transition.animateFloat(
        initialValue = 0f,
        targetValue = 5f,
        animationSpec = infiniteRepeatable(tween(750, easing = LinearEasing)),
        label = "Waveform",
    )
    Canvas(modifier.then(
        if (contentDescription == null) Modifier else Modifier.semantics {
            this.contentDescription = contentDescription
        },
    )) {
        val currentPhase = phase.value
        relativeHeights.forEachIndexed { index, height ->
            val x = size.width * (index + 1) / (relativeHeights.size + 1)
            val halfHeight = size.height * height / 2f
            val distance = (currentPhase - index + relativeHeights.size) % relativeHeights.size
            val alpha = .45f + .55f * (1f - distance.coerceAtMost(2f) / 2f)
            drawLine(color.copy(alpha = alpha), Offset(x, center.y - halfHeight), Offset(x, center.y + halfHeight), 2.dp.toPx(), StrokeCap.Round)
        }
    }
}

@Composable fun GroupActivityAttributionRow(attribution: GroupActivityAttribution?, activityType: String, modifier: Modifier = Modifier, onOpen: (String) -> Unit = {}) {
    val eventId = attribution?.id
    if (activityType.lowercase() in setOf("running", "trail_running")) {
        val names = attribution?.companionFirstNameSummary()
        Row(
            modifier.fillMaxWidth().then(
                if (eventId != null) Modifier.heightIn(min = 48.dp).clickable(
                    role = androidx.compose.ui.semantics.Role.Button,
                    onClick = { onOpen(eventId) },
                ) else Modifier,
            ),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Outlined.Groups, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(
                names?.let { stringResource(R.string.group_activity_run_with, it) }
                    ?: stringResource(R.string.group_activity_label),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
            )
        }
        return
    }
    Column(modifier.then(if (eventId != null) Modifier.clickable(onClick = { onOpen(eventId) }) else Modifier), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Groups, null, Modifier.size(16.dp), tint = MaterialTheme.colorScheme.primary)
            Text(attribution?.groupName?.let { stringResource(R.string.group_activity_named, it) } ?: stringResource(R.string.group_activity_label), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
        }
        attribution?.title?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
        val people = attribution?.participants.orEmpty()
        if (people.isNotEmpty()) {
            val names = people.take(2).joinToString(", ") { it.person.displayName } + if (people.size > 2) " +${people.size - 2}" else ""
            val phrase = if (people.any { it.attendanceMode != "in_person" }) R.string.group_activity_joined_with else when (activityType.lowercase()) {
                "running", "trail_running" -> R.string.group_activity_ran_with
                "walking" -> R.string.group_activity_walked_with
                "hiking" -> R.string.group_activity_hiked_with
                "cycling" -> R.string.group_activity_rode_with
                "swimming" -> R.string.group_activity_swam_with
                else -> R.string.group_activity_worked_out_with
            }
            Text(stringResource(phrase, names), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable fun groupParticipantStatus(participant: GroupActivityParticipant): String = stringResource(when {
    participant.outcome in setOf("completed", "no_recording") -> R.string.group_activity_finished
    participant.isRecording -> R.string.group_activity_recording
    participant.startedAt != null -> R.string.group_activity_started
    else -> R.string.group_activity_not_started
})

@Composable fun GroupActivityPresencePanel(title: String, participants: List<GroupActivityParticipant>, sharing: Boolean, busy: Boolean, onToggle: () -> Unit, modifier: Modifier = Modifier, avatar: (@Composable (GroupActivityPerson) -> Unit)? = null, onSelectParticipant: ((GroupActivityParticipant) -> Unit)? = null, showsParticipantRoster: Boolean = true) {
    var expanded by rememberSaveable(title) { mutableStateOf(false) }
    Surface(modifier, shape = MaterialTheme.shapes.large, tonalElevation = 4.dp) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Column(Modifier.fillMaxWidth().clickable { expanded = !expanded }) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) { Icon(Icons.Outlined.Groups, null, Modifier.size(20.dp)); Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleSmall); Icon(if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, stringResource(if (expanded) R.string.group_activity_collapse else R.string.group_activity_expand)) }
                Text(stringResource(R.string.group_activity_counts, participants.count { it.status == "going" }, participants.count { it.startedAt != null }, participants.count { it.outcome in setOf("completed", "no_recording") }), style = MaterialTheme.typography.bodySmall)
            }
            if (expanded) {
                if (showsParticipantRoster) Column(Modifier.heightIn(max = 180.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    participants.forEach { participant -> Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (avatar != null) avatar(participant.person)
                        Row(Modifier.weight(1f).heightIn(min = 48.dp).then(
                            if (onSelectParticipant != null) Modifier.clickable(role = androidx.compose.ui.semantics.Role.Button) { onSelectParticipant(participant) } else Modifier
                        ), verticalAlignment = Alignment.CenterVertically) {
                            Text(participant.person.displayName, Modifier.weight(1f), style = MaterialTheme.typography.bodySmall)
                            Text(groupParticipantStatus(participant), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    } }
                }
                val locationLabel = stringResource(R.string.group_activity_share_location)
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(locationLabel, Modifier.weight(1f))
                    Switch(checked = sharing, onCheckedChange = { if (it != sharing) onToggle() }, enabled = !busy,
                        modifier = Modifier.semantics { contentDescription = locationLabel })
                }
            }
        }
    }
}
