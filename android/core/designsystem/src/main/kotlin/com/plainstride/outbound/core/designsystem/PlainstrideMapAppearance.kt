package com.plainstride.outbound.core.designsystem

import androidx.compose.runtime.Composable
import com.google.maps.android.compose.ComposeMapColorScheme

/** Native map tiles follow the resolved app appearance without replacing the retained map/camera. */
@Composable
fun plainstrideMapColorScheme(): ComposeMapColorScheme =
    if (LocalPlainstrideDarkTheme.current) ComposeMapColorScheme.DARK else ComposeMapColorScheme.LIGHT
