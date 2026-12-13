package com.plainstride.outbound

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch

/** Explicit DEBUG intent only: no identity, network, health or device repository access. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun DebugConnectionsHarness() {
    var count by remember { mutableIntStateOf(0) }
    var garminMode by remember { mutableStateOf("connected") }
    val snackbars = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val failed = stringResource(R.string.garmin_failed)
    val items = listOf(
        AppConnection("wear:fixture", ConnectionKind.WEAR, "Wear OS", true),
        AppConnection("garmin", ConnectionKind.GARMIN),
        AppConnection("wear:offline", ConnectionKind.WEAR, "Wear OS 2", false),
        AppConnection("health", ConnectionKind.HEALTH),
    ).take(count)
    val importedAt = "2026-12-12T17:30:00Z"
    val garmin = com.plainstride.outbound.core.network.GarminConnectionStatus(
        connected = garminMode != "disconnected" && garminMode != "pending",
        available = true, activityImportEnabled = garminMode == "connected", disconnectPending = garminMode == "pending",
        lastImportedAt = importedAt, clientImportReady = true,
    )
    ConnectionsPresentation("fixture", ConnectionsSnapshot("fixture", items, importedAt, garmin, garminMode == "failure"), { _, _ -> }, {},
        snackbars = snackbars,
        onConnectGarmin = { garminMode = "connected" },
        onDisconnectGarmin = {
            if (garminMode == "connected") scope.launch { snackbars.showSnackbar(failed, duration = SnackbarDuration.Long) }
            else garminMode = "disconnected"
        },
        onRetryGarmin = { garminMode = "connected" }) {
        Scaffold(topBar = { TopAppBar(title = { Text("Connections preview", maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) }, navigationIcon = {
            IconButton(onClick = {}) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }
        }, actions = { com.plainstride.outbound.core.designsystem.ConnectionsAction(); TextButton(onClick = {}) { Text("Done") } }) }) { padding ->
            Column(Modifier.padding(padding).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Synthetic connections only")
                listOf("connected", "paused", "pending", "failure", "disconnected").forEach { value -> TextButton(onClick = { garminMode = value; count = 4 }) { Text(value) } }
                listOf(0, 1, 4).forEach { value -> Button(onClick = { count = value }) { Text("$value connections") } }
            }
        }
    }
}
