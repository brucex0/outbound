package com.plainstride.outbound.core.designsystem

import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier

/** Root tab headers explicitly render the shared action; descendant headers never inherit it. */
val LocalConnectionsAction = staticCompositionLocalOf<@Composable (Modifier) -> Unit> { {} }

@Composable
fun ConnectionsAction(modifier: Modifier = Modifier) {
    LocalConnectionsAction.current(modifier)
}
