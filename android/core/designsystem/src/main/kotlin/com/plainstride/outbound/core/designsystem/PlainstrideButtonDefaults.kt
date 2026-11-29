package com.plainstride.outbound.core.designsystem

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/** Native compact actions: visible insets and accessible layout targets are independent. */
object PlainstrideButtonDefaults {
    val CompactContentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)

    // Set a nonzero incoming minimum so the native button's 40 dp default does not override it.
    // Material reserves a 48 dp target outside the surface; content can still grow for large text.
    val CompactModifier = Modifier.minimumInteractiveComponentSize().defaultMinSize(minHeight = 36.dp)
}
