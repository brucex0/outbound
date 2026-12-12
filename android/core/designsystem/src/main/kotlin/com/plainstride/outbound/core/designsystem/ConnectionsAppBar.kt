package com.plainstride.outbound.core.designsystem

import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp

/** The signed-in app host supplies one shared connection action; fixtures/auth default to none. */
val LocalConnectionsAction = staticCompositionLocalOf<@Composable () -> Unit> { {} }

@Composable
fun ConnectionsAction() { LocalConnectionsAction.current() }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectionsTopAppBar(
    title: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    navigationIcon: @Composable () -> Unit = {},
    actions: @Composable RowScope.() -> Unit = {},
    expandedHeight: Dp = TopAppBarDefaults.TopAppBarExpandedHeight,
    windowInsets: WindowInsets = TopAppBarDefaults.windowInsets,
    colors: TopAppBarColors = TopAppBarDefaults.topAppBarColors(),
    scrollBehavior: TopAppBarScrollBehavior? = null,
) { TopAppBar(title, modifier, navigationIcon, { ConnectionsAction(); actions() }, expandedHeight, windowInsets, colors, scrollBehavior) }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectionsCenterAlignedTopAppBar(
    title: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    navigationIcon: @Composable () -> Unit = {},
    actions: @Composable RowScope.() -> Unit = {},
    expandedHeight: Dp = TopAppBarDefaults.TopAppBarExpandedHeight,
    windowInsets: WindowInsets = TopAppBarDefaults.windowInsets,
    colors: TopAppBarColors = TopAppBarDefaults.centerAlignedTopAppBarColors(),
    scrollBehavior: TopAppBarScrollBehavior? = null,
) { CenterAlignedTopAppBar(title, modifier, navigationIcon, { ConnectionsAction(); actions() }, expandedHeight, windowInsets, colors, scrollBehavior) }
