package com.plainstride.outbound.core.designsystem

import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp

/** Shared bell glyph and badge appearance. The calling tab owns the label and displayed count. */
@Composable
fun NotificationCenterIcon(
    badgeLabel: String?,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    tint: Color = LocalContentColor.current,
    halo: Color? = null,
    speakBadge: Boolean = true,
) {
    BadgedBox(modifier = modifier, badge = {
        if (badgeLabel != null) {
            val density = LocalDensity.current
            // Keep the compact visual count inside the fixed-size bell button.
            val badgeDensity = Density(density.density, density.fontScale.coerceAtMost(1f))
            CompositionLocalProvider(LocalDensity provides badgeDensity) {
                Badge(
                    modifier = if (speakBadge) Modifier else Modifier.clearAndSetSemantics {},
                    containerColor = NotificationBadgeRed,
                    contentColor = Color.White,
                ) { Text(badgeLabel) }
            }
        }
    }) {
        val icon = Icons.Filled.Notifications
        val glyphModifier = Modifier.size(24.dp)
        Icon(
            icon,
            contentDescription = contentDescription,
            modifier = if (halo != null) glyphModifier.mapGlyphHalo(icon, halo) else glyphModifier,
            tint = tint,
        )
    }
}
