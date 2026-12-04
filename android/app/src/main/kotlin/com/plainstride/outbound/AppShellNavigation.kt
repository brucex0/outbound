package com.plainstride.outbound

import android.util.Log
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavHostController

/** A late close callback may dismiss its own page, but never the primary shell. */
internal fun NavHostController.popAppDetail(owner: NavBackStackEntry? = null): Boolean {
    if (owner != null && currentBackStackEntry !== owner) return false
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
