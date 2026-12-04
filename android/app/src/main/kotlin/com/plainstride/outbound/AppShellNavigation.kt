package com.plainstride.outbound

import android.util.Log
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavHostController

/** A late close callback may dismiss its own page, but never the primary shell. */
internal fun NavHostController.popAppDetail(owner: NavBackStackEntry): Boolean {
    if (currentBackStackEntry !== owner) return false
    if (currentDestination?.route == APP_SHELL_ROUTE || previousBackStackEntry == null) return false
    return popBackStack()
}

/** Repair an empty/orphaned graph before opening a shell-dependent page. */
internal fun NavHostController.appShellEntryOrNull(): NavBackStackEntry? =
    try {
        getBackStackEntry(APP_SHELL_ROUTE)
    } catch (_: IllegalArgumentException) {
        // An empty or orphaned restored graph is repaired by its host.
        null
    }

internal fun NavHostController.ensureAppShell() {
    if (appShellEntryOrNull() != null) return
    Log.w("PlainstrideNavigation", "restore_app_shell missing_root")
    navigate(APP_SHELL_ROUTE) {
        popUpTo(graph.id)
        launchSingleTop = true
    }
}

internal fun NavHostController.returnToAppShell() {
    ensureAppShell()
    popBackStack(APP_SHELL_ROUTE, inclusive = false)
}

/** Companion and recording reuse a shell-owned model. */
internal fun NavHostController.navigateWithAppShell(route: String) {
    ensureAppShell()
    navigate(route) { launchSingleTop = true }
}

/** Replace only this exact instance; a delayed resolution cannot consume a newer link. */
internal fun NavHostController.replaceAppDetail(owner: NavBackStackEntry, route: String): Boolean {
    if (!popAppDetail(owner)) return false
    navigate(route) { launchSingleTop = true }
    return true
}

/** A recovered session is a one-shot entry event, never a constraint on browsing. */
@Composable
internal fun RecoverRecordingSession(
    controller: NavHostController,
    accountId: String?,
    activeAccountId: String?,
    suppressed: Boolean,
    onInactive: () -> Unit,
) {
    val active = accountId != null && activeAccountId == accountId
    var handled by rememberSaveable(accountId) { mutableStateOf(false) }
    LaunchedEffect(accountId, active) {
        if (!active) { handled = false; onInactive() }
        else if (!handled) {
            handled = true
            val existing = try { controller.getBackStackEntry("recording") } catch (_: IllegalArgumentException) { null }
            if (!suppressed && existing == null) controller.navigateWithAppShell("recording")
        }
    }
}

/** Service/journal state belongs to its account even while a different account signs in. */
internal fun recordingAccountMatches(
    accountId: String?,
    snapshot: com.plainstride.outbound.feature.recording.RecordingSnapshot,
    activeAccountId: String?,
): Boolean = accountId != null && (activeAccountId == null || activeAccountId == accountId) &&
    (snapshot.status == com.plainstride.outbound.feature.recording.RecordingStatus.IDLE || snapshot.accountId == accountId)

internal fun NavHostController.allowRecordingAccount(
    accountId: String?,
    snapshot: com.plainstride.outbound.feature.recording.RecordingSnapshot,
    activeAccountId: String?,
    onDenied: () -> Unit,
): Boolean {
    if (recordingAccountMatches(accountId, snapshot, activeAccountId)) return true
    Log.w("PlainstrideNavigation", "open_recording account_mismatch")
    returnToAppShell()
    onDenied()
    return false
}
