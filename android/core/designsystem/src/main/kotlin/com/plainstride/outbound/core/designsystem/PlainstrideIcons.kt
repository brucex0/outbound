package com.plainstride.outbound.core.designsystem

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Map
import androidx.compose.material.icons.outlined.Route
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.group
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.unit.dp

/** Product concepts shared across entry points; callers own labels, state and tint. */
object PlainstrideIcons {
    /** Closed textbook with a marked cover, visible spine, and lower page edge. */
    val Plan: ImageVector by lazy {
        ImageVector.Builder("PlanBook", 24.dp, 24.dp, 24f, 24f).apply {
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 2.1f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(19.6f, 16.4f)
                lineTo(19.6f, 5.1f)
                curveTo(19.6f, 3.5f, 18.8f, 2.7f, 17.1f, 2.7f)
                lineTo(6.9f, 2.7f)
                curveTo(5.2f, 2.7f, 4.4f, 3.5f, 4.4f, 5.1f)
                lineTo(4.4f, 19.0f)
                curveTo(4.4f, 20.7f, 5.2f, 21.5f, 6.9f, 21.5f)
                lineTo(19.9f, 21.5f)
                curveTo(18.6f, 20.0f, 18.5f, 18.3f, 19.6f, 16.4f)
                lineTo(6.9f, 16.4f)
                curveTo(5.2f, 16.4f, 4.4f, 17.3f, 4.4f, 19.0f)
                moveTo(7.7f, 2.8f)
                lineTo(7.7f, 16.4f)
                moveTo(10.8f, 7.5f)
                lineTo(16.6f, 7.5f)
                moveTo(10.8f, 10.1f)
                lineTo(15.3f, 10.1f)
            }
        }.build()
    }

    val Routes: ImageVector get() = Icons.Outlined.Map
    val RoutePath: ImageVector get() = Icons.Outlined.Route

    /** Matches the iOS BathroomScale asset's casing, analog dial, and mirrored footprints. */
    val BathroomScale: ImageVector by lazy {
        ImageVector.Builder("BathroomScale", 24.dp, 24.dp, 64f, 64f).apply {
            val ink = SolidColor(Color.Black)
            path(stroke = ink, strokeLineWidth = 4.4f) {
                moveTo(17f, 4f)
                lineTo(47f, 4f)
                arcTo(12f, 12f, 0f, false, true, 59f, 16f)
                lineTo(59f, 48f)
                arcTo(12f, 12f, 0f, false, true, 47f, 60f)
                lineTo(17f, 60f)
                arcTo(12f, 12f, 0f, false, true, 5f, 48f)
                lineTo(5f, 16f)
                arcTo(12f, 12f, 0f, false, true, 17f, 4f)
                close()
            }
            path(
                stroke = ink,
                strokeLineWidth = 3.5f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(15f, 29f)
                curveTo(17f, 8f, 47f, 8f, 49f, 29f)
                close()
                moveTo(32f, 29f)
                lineTo(36f, 21f)
            }
            for (footprintScale in listOf(1f, -1f)) {
                group(scaleX = footprintScale, pivotX = 32f) {
                    path(fill = ink) {
                        moveTo(26.5f, 54f)
                        curveTo(23.5f, 55f, 20.5f, 54.5f, 20f, 52f)
                        curveTo(19.5f, 48f, 16f, 44.5f, 16f, 40f)
                        curveTo(16f, 35.5f, 22f, 34f, 25.5f, 36f)
                        curveTo(29f, 38f, 26.5f, 43f, 26.5f, 47f)
                        curveTo(26.5f, 49.5f, 29f, 52.5f, 26.5f, 54f)
                        close()
                    }
                }
            }
        }.build()
    }

    /** An original Android vector of the side-lunge flexibility pose used for warm-up. */
    val Stretch: ImageVector by lazy {
        ImageVector.Builder("Stretch", 24.dp, 24.dp, 24f, 24f).apply {
            path(fill = SolidColor(Color.Black)) {
                moveTo(11.5f, 4f)
                curveTo(11.5f, 6.8f, 7.3f, 6.8f, 7.3f, 4f)
                curveTo(7.3f, 1.2f, 11.5f, 1.2f, 11.5f, 4f)
                close()
            }
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 2.5f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(9.1f, 8.3f)
                lineTo(5f, 11.9f)
                lineTo(6.8f, 15.1f)
                moveTo(9.1f, 8.3f)
                lineTo(12.2f, 9.6f)
                lineTo(11.3f, 13.4f)
                moveTo(9.7f, 14.5f)
                lineTo(6.6f, 16.4f)
                lineTo(6.6f, 21.5f)
                moveTo(9.7f, 14.5f)
                lineTo(21.6f, 20.8f)
            }
            path(
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 3.3f,
                strokeLineCap = StrokeCap.Round,
            ) {
                moveTo(9.1f, 8.8f)
                lineTo(9.7f, 14.5f)
            }
        }.build()
    }

    // Authored side-profile dog silhouette; callers supply the companion's localized name.
    val Dog: ImageVector by lazy {
        ImageVector.Builder("Dog", 24.dp, 24.dp, 24f, 24f).apply {
            path(fill = SolidColor(Color.Black)) {
                moveTo(4f, 11f)
                curveTo(2f, 10f, 1f, 8f, 1f, 6f)
                lineTo(3f, 6f)
                curveTo(3f, 8f, 4f, 9f, 6f, 9f)
                lineTo(13f, 9f)
                lineTo(16f, 5f)
                lineTo(16f, 2f)
                lineTo(19f, 4f)
                lineTo(20f, 7f)
                lineTo(23f, 8f)
                lineTo(23f, 11f)
                lineTo(19f, 12f)
                lineTo(19f, 21f)
                lineTo(16f, 21f)
                lineTo(15f, 15f)
                lineTo(9f, 15f)
                lineTo(7f, 21f)
                lineTo(4f, 21f)
                lineTo(4f, 11f)
                close()
            }
        }.build()
    }

    // Authored Android vector: two overlapping palms with impact rays. This is an
    // invitation to receive encouragement; heart reactions and microphone recording
    // deliberately retain their own symbols. No SF Symbols artwork is embedded.
    val Cheer: ImageVector by lazy {
        ImageVector.Builder("ClappingHands", 24.dp, 24.dp, 24f, 24f).apply {
            path(
                stroke = SolidColor(Color.Black), strokeLineWidth = 1.6f,
                strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
            ) {
                // Rear palm and fingers remain separated from the foreground hand.
                moveTo(15.5f, 20.5f)
                lineTo(18.5f, 17.5f)
                curveTo(20f, 16f, 20.5f, 14f, 20f, 12f)
                lineTo(18.6f, 7.3f)
                curveTo(18.2f, 6f, 16.4f, 6.5f, 16.7f, 7.8f)
                lineTo(17.1f, 10f)
                moveTo(18.6f, 7.3f)
                lineTo(15.6f, 3.7f)
                curveTo(14.7f, 2.6f, 13.3f, 3.8f, 14.1f, 4.9f)
                lineTo(16.7f, 8.5f)
            }
            path(
                stroke = SolidColor(Color.Black), strokeLineWidth = 1.6f,
                strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
            ) {
                moveTo(9f, 21f)
                lineTo(5.5f, 17.5f)
                curveTo(4f, 16f, 3.5f, 14f, 4f, 12f)
                lineTo(4.6f, 9.7f)
                curveTo(5f, 8.3f, 6.8f, 8.8f, 6.5f, 10.1f)
                lineTo(6.2f, 11.7f)
                lineTo(9.2f, 14.7f)
                lineTo(4.4f, 7.7f)
                curveTo(3.6f, 6.5f, 5.2f, 5.4f, 6f, 6.6f)
                lineTo(10.1f, 12.2f)
                lineTo(5.9f, 5.1f)
                curveTo(5.2f, 3.8f, 6.9f, 2.9f, 7.6f, 4.2f)
                lineTo(11.7f, 11.2f)
                lineTo(8.7f, 5.2f)
                curveTo(8f, 3.9f, 9.8f, 3.1f, 10.4f, 4.4f)
                lineTo(13.9f, 11.2f)
                curveTo(15.3f, 13.8f, 15.6f, 16f, 14f, 18f)
                lineTo(12f, 21f)
                close()
                // Applause rays distinguish this from a wave or prayer.
                moveTo(18.5f, 2f); lineTo(19.3f, 3.4f)
                moveTo(21.6f, 4.4f); lineTo(20.5f, 5.2f)
                moveTo(21.7f, 8f); lineTo(23f, 8f)
            }
        }.build()
    }
}
