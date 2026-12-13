package com.plainstride.outbound

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.designsystem.LocalConnectionsAction

@Composable
internal fun ConnectionsHost(
    accountId: String?,
    model: ConnectionsViewModel,
    onOpenHealth: () -> Unit,
    content: @Composable () -> Unit,
) {
    val snapshot by model.state.collectAsStateWithLifecycle()
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(accountId) { model.start(accountId) }
    DisposableEffect(owner, accountId) {
        fun update() = model.foreground(accountId != null && owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
        val observer = LifecycleEventObserver { _, _ -> update() }
        owner.lifecycle.addObserver(observer); update()
        onDispose { owner.lifecycle.removeObserver(observer); model.foreground(false) }
    }
    ConnectionsPresentation(accountId, snapshot, model::record, onOpenHealth, content)
}

/** Presentation accepts immutable state so bounded fixtures never touch user accounts or watches. */
@Composable
internal fun ConnectionsPresentation(
    accountId: String?, snapshot: ConnectionsSnapshot,
    onRecord: (String, ConnectionKind?) -> Unit,
    onOpenHealth: () -> Unit,
    content: @Composable () -> Unit,
) {
    val items = snapshot.items.takeIf { snapshot.accountId == accountId }.orEmpty()
    var focusedId by rememberSaveable(accountId) { mutableStateOf<String?>(null) }
    var detailId by rememberSaveable(accountId) { mutableStateOf<String?>(null) }
    var adding by rememberSaveable(accountId) { mutableStateOf(false) }
    val focused = items.firstOrNull { it.id == focusedId } ?: items.firstOrNull()
    fun select(item: AppConnection) { focusedId = item.id; detailId = item.id; onRecord("details", item.kind) }
    CompositionLocalProvider(LocalConnectionsAction provides {
        if (accountId != null) {
            var expanded by remember { mutableStateOf(false) }
            Box {
                val label = if (focused == null) stringResource(R.string.connections_add)
                    else stringResource(R.string.connections_accessibility, connectionName(focused), connectionStatus(focused))
                IconButton(onClick = {
                    if (items.isEmpty()) { adding = true; onRecord("add", null) }
                    else if (items.size == 1) select(items.single())
                    else { expanded = true; onRecord("menu", null) }
                }, modifier = Modifier.semantics { contentDescription = label }) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        BadgedBox(badge = { if (items.isEmpty()) Badge(containerColor = MaterialTheme.colorScheme.primary, contentColor = MaterialTheme.colorScheme.onPrimary) { Text("+") } }) {
                            ConnectionIcon(focused?.kind, null)
                        }
                        if (items.size > 1) Icon(Icons.Outlined.ExpandMore, null, Modifier.size(14.dp))
                    }
                }
                DropdownMenu(expanded, { expanded = false }) {
                    items.forEach { item ->
                        DropdownMenuItem(text = { Column { Text(connectionName(item)); Text(connectionStatus(item), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) } }, leadingIcon = { ConnectionIcon(item.kind, null) },
                            trailingIcon = { if (item.id == focused?.id) Icon(Icons.Outlined.Check, null) },
                            onClick = { expanded = false; select(item) })
                    }
                    HorizontalDivider()
                    DropdownMenuItem(text = { Text(stringResource(R.string.connections_add)) }, leadingIcon = { Icon(Icons.Outlined.Add, null) },
                        onClick = { expanded = false; adding = true; onRecord("add", null) })
                }
            }
        }
    }, content = content)
    val detail = items.firstOrNull { it.id == detailId }
    if (detail != null) AlertDialog(
        onDismissRequest = { detailId = null },
        icon = { ConnectionIcon(detail.kind, null) },
        title = { Text(connectionName(detail)) },
        text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(when (detail.kind) {
                ConnectionKind.WEAR -> if (detail.reachable) R.string.connections_wear_reachable else R.string.connections_wear_unreachable
                ConnectionKind.GARMIN -> R.string.connections_garmin_detail
                ConnectionKind.HEALTH -> R.string.connections_health_detail
            }))
            TextButton(onClick = { detailId = null; adding = true; onRecord("add", null) }) {
                Text(stringResource(R.string.connections_add))
            }
        } },
        confirmButton = { TextButton(onClick = { detailId = null }) { Text(stringResource(R.string.connections_done)) } },
        dismissButton = { if (detail.kind == ConnectionKind.HEALTH) TextButton(onClick = { detailId = null; onOpenHealth() }) { Text(stringResource(R.string.connections_manage)) } },
    )
    if (adding) {
        AlertDialog(onDismissRequest = { adding = false }, title = { Text(stringResource(R.string.connections_add)) },
            text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.connections_wear_setup))
                TextButton(onClick = { adding = false; onRecord("health_setup", ConnectionKind.HEALTH); onOpenHealth() }) { Text(stringResource(R.string.connections_health)) }
                Text(stringResource(R.string.connections_garmin_setup), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            } },
            confirmButton = { TextButton(onClick = { adding = false }) { Text(stringResource(R.string.connections_done)) } })
    }
}

@Composable private fun connectionName(item: AppConnection): String = when (item.kind) {
    ConnectionKind.WEAR -> item.name ?: stringResource(R.string.connections_wear)
    ConnectionKind.GARMIN -> stringResource(R.string.connections_garmin)
    ConnectionKind.HEALTH -> stringResource(R.string.connections_health)
}

@Composable private fun ConnectionIcon(kind: ConnectionKind?, description: String?) {
    if (kind == ConnectionKind.GARMIN) {
        Image(painterResource(R.drawable.garmin_connect), description, Modifier.size(24.dp))
        return
    }
    val icon: ImageVector = when (kind) {
        ConnectionKind.HEALTH -> Icons.Outlined.FavoriteBorder
        else -> Icons.Outlined.Watch
    }
    Icon(icon, description, Modifier.size(24.dp))
}

@Composable private fun connectionStatus(item: AppConnection): String = stringResource(when (item.kind) {
    ConnectionKind.WEAR -> if (item.reachable) R.string.connections_live else R.string.connections_unavailable
    ConnectionKind.GARMIN -> R.string.connections_account_sync
    ConnectionKind.HEALTH -> R.string.connections_health_sync
})
