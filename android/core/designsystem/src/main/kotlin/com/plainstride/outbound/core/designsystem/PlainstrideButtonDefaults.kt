package com.plainstride.outbound.core.designsystem

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.ui.unit.dp

/** Compact product actions retain visible insets independently of their touch target. */
object PlainstrideButtonDefaults {
    val CompactContentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp)
    val MinimumTouchTarget = 48.dp
}
