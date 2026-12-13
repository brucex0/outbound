package com.plainstride.outbound

import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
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
    val busy by model.busy.collectAsStateWithLifecycle()
    val context = androidx.compose.ui.platform.LocalContext.current
    val snackbars = remember(accountId) { SnackbarHostState() }
    LaunchedEffect(model, snackbars) { model.messages.collect { success -> snackbars.showSnackbar(context.getString(if (success) R.string.garmin_disconnected_feedback else R.string.garmin_failed)) } }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(accountId) { model.start(accountId) }
    DisposableEffect(owner, accountId) {
        fun update() = model.foreground(accountId != null && owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
        val observer = LifecycleEventObserver { _, _ -> update() }
        owner.lifecycle.addObserver(observer); update()
        onDispose { owner.lifecycle.removeObserver(observer); model.foreground(false) }
    }
    ConnectionsPresentation(accountId, snapshot, model::record, onOpenHealth, content = content,
        busy = busy, snackbars = snackbars, onConnectGarmin = { model.authorize { url ->
            try { context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url))) }
            catch (error: Exception) { android.util.Log.w("Connections", "garmin_browser failed category=${error.javaClass.simpleName}"); model.messages.tryEmit(false) }
        } }, onDisconnectGarmin = model::disconnect, onRetryGarmin = model::retry)
}

/** Presentation accepts immutable state so bounded fixtures never touch user accounts or watches. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ConnectionsPresentation(
    accountId: String?, snapshot: ConnectionsSnapshot,
    onRecord: (String, ConnectionKind?) -> Unit,
    onOpenHealth: () -> Unit,
    busy: Boolean = false,
    snackbars: SnackbarHostState? = null,
    onConnectGarmin: () -> Unit = {},
    onDisconnectGarmin: () -> Unit = {},
    onRetryGarmin: () -> Unit = {},
    content: @Composable () -> Unit,
) {
    val current = snapshot.takeIf { it.accountId == accountId } ?: ConnectionsSnapshot(accountId)
    val items = current.items
    var focusedId by rememberSaveable(accountId) { mutableStateOf<String?>(null) }
    var detailId by rememberSaveable(accountId) { mutableStateOf<String?>(null) }
    var adding by rememberSaveable(accountId) { mutableStateOf(false) }
    var root by rememberSaveable(accountId) { mutableStateOf(false) }
    var confirmsDisconnect by remember(accountId) { mutableStateOf(false) }
    var showsPrivacy by remember(accountId) { mutableStateOf(false) }
    fun closeSheet() {
        root = false
        adding = false
        detailId = null
    }
    val focused = items.firstOrNull { it.id == focusedId } ?: items.firstOrNull()
    fun select(item: AppConnection) { focusedId = item.id; detailId = item.id; onRecord("details", item.kind) }
    CompositionLocalProvider(LocalConnectionsAction provides {
        if (accountId != null) {
            Box {
                val label = if (focused == null) stringResource(R.string.connections_add)
                    else stringResource(R.string.connections_accessibility, connectionName(focused), connectionStatus(focused))
                IconButton(onClick = {
                    if (items.isEmpty()) { root = true; onRecord("add", null) }
                    else if (items.size == 1) { root = true; onRecord("details", items.single().kind) }
                    else { root = true; onRecord("details", null) }
                }, modifier = Modifier.semantics { contentDescription = label }) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        BadgedBox(badge = { if (items.isEmpty()) Badge(containerColor = MaterialTheme.colorScheme.primary, contentColor = MaterialTheme.colorScheme.onPrimary) { Text("+") } }) {
                            ConnectionIcon(focused?.kind, null)
                        }
                    }
                }

            }
        }
    }, content = content)
    val detail = items.firstOrNull { it.id == detailId }
        ?: if (detailId == "garmin") AppConnection("garmin", ConnectionKind.GARMIN) else null
    if (root || adding || detail != null) ModalBottomSheet(onDismissRequest = ::closeSheet) {
        androidx.activity.compose.BackHandler(enabled = detail != null || adding) {
            if (detail != null) detailId = null else adding = false
        }
        Column {
            Box(Modifier.weight(1f, fill = false)) {
                when {
                    detail != null -> {
                        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                IconButton(onClick = { detailId = null }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.connections_back)) }
                                ConnectionIcon(detail.kind, null)
                                Text(connectionName(detail), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                                TextButton(onClick = ::closeSheet) { Text(stringResource(R.string.connections_done)) }
                            }
                            if (detail.kind == ConnectionKind.GARMIN) {
                                val status = current.garmin
                                val canConnect = status?.available == true && status.clientImportReady && !status.connected && !status.disconnectPending
                                Text(stringResource(when {
                                    status?.disconnectPending == true -> R.string.garmin_disconnect_pending
                                    status?.connected == true && status.activityImportEnabled && status.clientImportReady -> R.string.garmin_connected
                                    status?.connected == true -> R.string.garmin_paused
                                    status?.available == true && status.clientImportReady -> R.string.garmin_not_connected
                                    status == null -> if (current.garminError) R.string.garmin_failed else R.string.garmin_checking
                                    else -> R.string.garmin_unavailable
                                }))
                                current.lastImportedAt?.let { raw ->
                                    val date = remember(raw) { runCatching { java.time.Instant.parse(raw).atZone(java.time.ZoneId.systemDefault()).format(java.time.format.DateTimeFormatter.ofLocalizedDateTime(java.time.format.FormatStyle.MEDIUM, java.time.format.FormatStyle.SHORT)) }.getOrDefault(raw) }
                                    Text(stringResource(R.string.garmin_last_import, date), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                if (canConnect && !current.garminError) Text(stringResource(R.string.garmin_consent), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                if (current.garminError) {
                                    if (status != null) Text(stringResource(R.string.garmin_failed))
                                    TextButton(onClick = onRetryGarmin, enabled = !busy) { Text(stringResource(R.string.garmin_retry)) }
                                }
                                if (canConnect && !current.garminError) Button(onClick = onConnectGarmin, enabled = !busy) { Text(stringResource(R.string.garmin_connect)) }
                                TextButton(onClick = { showsPrivacy = true; onRecord("garmin_privacy", ConnectionKind.GARMIN) }) { Text(stringResource(R.string.garmin_data_privacy)) }
                                if (status?.connected == true) TextButton(onClick = { confirmsDisconnect = true }, enabled = !busy, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text(stringResource(R.string.garmin_disconnect)) }
                                if (status?.disconnectPending == true) TextButton(onClick = onDisconnectGarmin, enabled = !busy) { Text(stringResource(R.string.garmin_retry_disconnect)) }
                                if (busy) CircularProgressIndicator(Modifier.size(24.dp))
                            } else {
                                Text(stringResource(if (detail.kind == ConnectionKind.WEAR) { if (detail.reachable) R.string.connections_wear_reachable else R.string.connections_wear_unreachable } else R.string.connections_health_detail))
                                if (detail.kind == ConnectionKind.HEALTH) TextButton(onClick = { closeSheet(); onOpenHealth() }) { Text(stringResource(R.string.connections_manage)) }
                            }
                        }
                    }
                    adding -> Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            IconButton(onClick = { adding = false }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.connections_back)) }
                            Text(stringResource(R.string.connections_add), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                            TextButton(onClick = ::closeSheet) { Text(stringResource(R.string.connections_done)) }
                        }
                        Text(stringResource(R.string.connections_wear_setup))
                        TextButton(onClick = { closeSheet(); onRecord("health_setup", ConnectionKind.HEALTH); onOpenHealth() }) { Text(stringResource(R.string.connections_health)) }
                        TextButton(onClick = { detailId = "garmin"; onRecord("details", ConnectionKind.GARMIN) }) { ConnectionIcon(ConnectionKind.GARMIN, null); Spacer(Modifier.width(8.dp)); Text(stringResource(R.string.connections_garmin)) }
                    }
                    else -> {
                        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(stringResource(R.string.connections_title), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                                TextButton(onClick = ::closeSheet) { Text(stringResource(R.string.connections_done)) }
                            }
                            items.forEach { item ->
                                Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable { select(item) }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    ConnectionIcon(item.kind, null)
                                    Column(Modifier.weight(1f)) { Text(connectionName(item)); Text(connectionStatus(item), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                                    Icon(Icons.Outlined.ChevronRight, null)
                                }
                            }
                            TextButton(onClick = { adding = true; onRecord("add", null) }) { Icon(Icons.Outlined.Add, null); Spacer(Modifier.width(8.dp)); Text(stringResource(R.string.connections_add)) }
                        }
                    }
                }
            }
            if (snackbars != null) SnackbarHost(snackbars, Modifier.fillMaxWidth())
        }
    }
    if (confirmsDisconnect) AlertDialog(onDismissRequest = { confirmsDisconnect = false }, title = { Text(stringResource(R.string.garmin_disconnect_confirm)) },
        text = { Text(stringResource(R.string.garmin_disconnect_detail)) },
        confirmButton = { TextButton(onClick = { confirmsDisconnect = false; onDisconnectGarmin() }) { Text(stringResource(R.string.garmin_disconnect)) } },
        dismissButton = { TextButton(onClick = { confirmsDisconnect = false }) { Text(stringResource(android.R.string.cancel)) } })
    if (showsPrivacy) AlertDialog(onDismissRequest = { showsPrivacy = false }, title = { Text(stringResource(R.string.garmin_data_privacy)) },
        text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(R.string.garmin_privacy_detail))
            val uri = androidx.compose.ui.platform.LocalUriHandler.current
            TextButton(onClick = { uri.openUri("https://run.plainstride.com/privacy/garmin") }) { Text(stringResource(R.string.garmin_privacy_notice)) }
        } }, confirmButton = { TextButton(onClick = { showsPrivacy = false }) { Text(stringResource(R.string.connections_done)) } })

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
