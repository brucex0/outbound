package com.plainstride.outbound.feature.safety

import com.plainstride.outbound.core.designsystem.ConnectionsTopAppBar
import com.plainstride.outbound.core.designsystem.ConnectionsCenterAlignedTopAppBar

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp

/** Collects an invite only. The app's shared consent owns accepting and location opt-in. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun JoinGroupRunScreen(onBack: () -> Unit, onInvite: (String) -> Unit, onScannerOpened: () -> Unit = {}) {
    var invite by rememberSaveable { mutableStateOf("") }
    var scanning by rememberSaveable { mutableStateOf(false) }
    if(scanning) {
        androidx.activity.compose.BackHandler { scanning=false }
        com.plainstride.outbound.feature.social.ActivityInvitationScannerDestination(onCode={ scanning=false;onInvite(it) },onBack={ scanning=false })
        return
    }
    Scaffold(topBar={ ConnectionsCenterAlignedTopAppBar(title={ Text(stringResource(R.string.run_together_join_title), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },navigationIcon={ IconButton(onBack) { Icon(Icons.Outlined.Close,stringResource(R.string.run_together_close)) } }) }) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding().verticalScroll(rememberScrollState()).padding(16.dp),verticalArrangement=Arrangement.spacedBy(16.dp)) {
            Text(stringResource(R.string.run_together_join_help),style=MaterialTheme.typography.bodyMedium)
            OutlinedTextField(value=invite,onValueChange={invite=it},modifier=Modifier.fillMaxWidth(),label={Text(stringResource(R.string.safety_group_invite))},singleLine=true)
            FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                Button(onClick={onInvite(invite.trim())},enabled=com.plainstride.outbound.feature.social.activityEventInvitationToken(invite)!=null) { Text(stringResource(R.string.run_together_review_invite)) }
                OutlinedButton({onScannerOpened();scanning=true}) { Text(stringResource(R.string.run_together_scan)) }
            }
        }
    }
}
