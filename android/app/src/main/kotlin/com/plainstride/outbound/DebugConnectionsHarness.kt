package com.plainstride.outbound

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.designsystem.ConnectionsTopAppBar

/** Explicit DEBUG intent only: no identity, network, health or device repository access. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun DebugConnectionsHarness() {
    var count by remember { mutableIntStateOf(0) }
    val items = listOf(
        AppConnection("wear:fixture", ConnectionKind.WEAR, "Wear OS", true),
        AppConnection("garmin", ConnectionKind.GARMIN),
        AppConnection("wear:offline", ConnectionKind.WEAR, "Wear OS 2", false),
        AppConnection("health", ConnectionKind.HEALTH),
    ).take(count)
    ConnectionsPresentation("fixture", ConnectionsSnapshot("fixture", items), { _, _ -> }, {}) {
        Scaffold(topBar = { ConnectionsTopAppBar(title = { Text("Connections preview", maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) }, navigationIcon = {
            IconButton(onClick = {}) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }
        }, actions = { TextButton(onClick = {}) { Text("Done") } }) }) { padding ->
            Column(Modifier.padding(padding).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Synthetic connections only")
                listOf(0, 1, 4).forEach { value -> Button(onClick = { count = value }) { Text("$value connections") } }
            }
        }
    }
}
