package com.plainstride.outbound.core.designsystem

import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf

/** Root tab headers explicitly render the shared action; descendant headers never inherit it. */
val LocalConnectionsAction = staticCompositionLocalOf<@Composable () -> Unit> { {} }

@Composable
fun ConnectionsAction() { LocalConnectionsAction.current() }
