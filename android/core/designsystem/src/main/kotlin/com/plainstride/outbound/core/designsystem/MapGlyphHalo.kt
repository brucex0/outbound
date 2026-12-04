package com.plainstride.outbound.core.designsystem

import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.unit.dp

/** A small contrast edge around map icon ink, with no visible control background. */
@Composable
fun Modifier.mapGlyphHalo(imageVector: ImageVector, color: Color): Modifier {
    val glyph = rememberVectorPainter(imageVector)
    return drawWithCache {
        val samples = listOf(.45.dp to .55f, 1.1.dp to .18f).map { (distance, opacity) ->
            val radius = distance.toPx()
            val offsets = listOf(Offset(radius, 0f), Offset(-radius, 0f), Offset(0f, radius), Offset(0f, -radius))
            offsets to ColorFilter.tint(color.copy(alpha = color.alpha * opacity))
        }
        onDrawBehind {
            samples.forEach { (offsets, tint) ->
                offsets.forEach { offset ->
                    translate(offset.x, offset.y) {
                        with(glyph) { draw(size, colorFilter = tint) }
                    }
                }
            }
        }
    }
}
