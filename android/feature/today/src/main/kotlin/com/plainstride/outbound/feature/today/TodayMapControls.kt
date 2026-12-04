package com.plainstride.outbound.feature.today

import android.app.UiModeManager
import android.graphics.Bitmap
import android.os.Build
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.automirrored.filled.DirectionsRun
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.MyLocation
import androidx.compose.material.icons.filled.NightsStay
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material.icons.filled.Thunderstorm
import androidx.compose.material.icons.filled.Umbrella
import androidx.compose.material.icons.filled.WbCloudy
import androidx.compose.material.icons.filled.WbSunny
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.designsystem.NotificationCenterIcon
import com.plainstride.outbound.core.designsystem.PlainstrideIcons
import com.plainstride.outbound.core.designsystem.mapGlyphHalo
import com.plainstride.outbound.core.designsystem.R as DesignR
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

private val HeaderInset = 16.dp
private val ControlTarget = 48.dp
private val ControlGap = 8.dp
private val CompactControlGap = 4.dp
private val RailTrailingInset = 8.dp
private val RailGap = 4.dp
private val RailScrimWidth = 82.dp
private val RailScrimOutset = 16.dp
private val RailScrimTail = 12.dp
private val RevealEase = CubicBezierEasing(.42f, 0f, .58f, 1f)
private const val RevealMillis = 230

enum class TodayRailEvent(val result: String) {
    EXPANDED("expanded"), COLLAPSED("collapsed"), STRETCH("stretch"), PHOTO("photo"), GROUP_RUN("group_run"),
}

private data class RailAction(
    val tag: String,
    val title: String,
    val event: TodayRailEvent,
    val onClick: () -> Unit,
)

internal data class TodayHeaderGeometry(
    val height: Dp = HeaderInset + ControlTarget,
    val actionTop: Dp = HeaderInset + ControlTarget + RailGap,
    val captionClearance: Dp = 0.dp,
) {
    val minimumRailBottom: Dp get() = actionTop + ControlTarget + RailGap
}

@Composable
internal fun TodayMapControls(
    weather: WeatherGuidance?,
    useFahrenheit: Boolean,
    inboxCount: Int,
    showRecenter: Boolean,
    canRecenter: Boolean,
    onRecenter: () -> Unit,
    railEligible: Boolean,
    expanded: Boolean,
    discoveryHints: Boolean,
    photo: Bitmap?,
    availableHeight: Dp,
    header: TodayHeaderGeometry,
    onHeaderGeometryChanged: (TodayHeaderGeometry) -> Unit,
    onToggle: () -> Unit,
    onWeather: () -> Unit,
    onInbox: () -> Unit,
    onOpenStretch: () -> Unit,
    onOpenPhoto: () -> Unit,
    onOpenRunTogether: (() -> Unit)?,
    onAction: (TodayRailEvent) -> Unit,
) {
    val density = LocalDensity.current
    val contrast = rememberSystemContrast()
    val primary = MaterialTheme.colorScheme.primary
    val glow = (if (primary.luminance() > .42f) Color.Black else Color.White)
        .copy(alpha = .44f + contrast.coerceIn(0f, 1f) * .26f)
    val reduceMotion = rememberReducedMotion()
    val actions = buildList {
        val stretch = stringResource(R.string.today_stretch)
        val camera = stringResource(if (photo == null) R.string.today_take_photo else R.string.today_rail_view_photo)
        val group = stringResource(DesignR.string.group_activity_run_together)
        add(RailAction("stretch", stretch, TodayRailEvent.STRETCH, onOpenStretch))
        add(RailAction("photo", camera, TodayRailEvent.PHOTO, onOpenPhoto))
        if (onOpenRunTogether != null) add(RailAction("group", group, TodayRailEvent.GROUP_RUN, onOpenRunTogether))
    }
    val actionsHeight = ControlTarget * actions.size + RailGap * (actions.size - 1)
    val viewportHeight = minOf(actionsHeight, (availableHeight - header.actionTop).coerceAtLeast(0.dp))
    val scrimHeight = minOf(
        availableHeight,
        if (expanded && viewportHeight > 0.dp) header.actionTop + viewportHeight + RailScrimTail
        else HeaderInset + ControlTarget + RailScrimTail,
    )
    Box(Modifier.fillMaxWidth()) {
        if (railEligible && scrimHeight > 0.dp) {
            RailScrim(
                contrast,
                Modifier.align(Alignment.TopEnd).offset(x = RailScrimOutset)
                    .width(RailScrimWidth).height(scrimHeight),
            )
        }
        if (railEligible && viewportHeight > 0.dp) {
            val offset = if (reduceMotion) 0.dp else 7.dp
            val duration = if (reduceMotion) 120 else RevealMillis
            AnimatedVisibility(
                visible = expanded,
                modifier = Modifier.padding(top = header.actionTop),
                enter = fadeIn(tween(duration, easing = if (reduceMotion) LinearEasing else RevealEase)) +
                    slideInVertically(tween(duration, easing = RevealEase)) { with(density) { -offset.roundToPx() } },
                exit = fadeOut(tween(duration, easing = if (reduceMotion) LinearEasing else RevealEase)) +
                    slideOutVertically(tween(duration, easing = RevealEase)) { with(density) { -offset.roundToPx() } },
            ) {
                RailActions(actions, expanded, discoveryHints, photo, viewportHeight, header.captionClearance, glow, onAction)
            }
        }
        TodayConditionsHeader(
            weather = weather,
            useFahrenheit = useFahrenheit,
            inboxCount = inboxCount,
            showRecenter = showRecenter,
            canRecenter = canRecenter,
            onRecenter = onRecenter,
            showToggle = railEligible,
            expanded = expanded,
            reduceMotion = reduceMotion,
            halo = glow,
            onToggle = onToggle,
            onInbox = onInbox,
            onWeather = onWeather,
            onGeometryChanged = onHeaderGeometryChanged,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun TodayConditionsHeader(
    weather: WeatherGuidance?,
    useFahrenheit: Boolean,
    inboxCount: Int,
    showRecenter: Boolean,
    canRecenter: Boolean,
    onRecenter: () -> Unit,
    showToggle: Boolean,
    expanded: Boolean,
    reduceMotion: Boolean,
    halo: Color,
    onToggle: () -> Unit,
    onInbox: () -> Unit,
    onWeather: () -> Unit,
    onGeometryChanged: (TodayHeaderGeometry) -> Unit,
    modifier: Modifier = Modifier,
) {
    SubcomposeLayout(modifier) { constraints ->
        val width = constraints.maxWidth
        val inset = HeaderInset.roundToPx()
        val target = ControlTarget.roundToPx()
        val regularGap = ControlGap.roundToPx()
        val railInset = RailTrailingInset.roundToPx()
        val bell = subcompose("bell") {
            val description = if (inboxCount > 0) stringResource(R.string.today_inbox_count, inboxCount)
                else stringResource(R.string.today_inbox)
            IconButton(
                onClick = onInbox,
                modifier = Modifier.size(ControlTarget).testTag("today.inbox")
                    .semantics { contentDescription = description },
            ) {
                NotificationCenterIcon(
                    badgeLabel = inboxCount.takeIf { it > 0 }?.coerceAtMost(99)?.toString(),
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.primary,
                    halo = halo,
                    speakBadge = false,
                )
            }
        }.single().measure(Constraints.fixed(target, target))
        val toggle = if (showToggle) subcompose("toggle") {
            RailToggle(expanded, reduceMotion, halo, onToggle)
        }.single().measure(Constraints.fixed(target, target)) else null
        val recenter = if (showRecenter) subcompose("recenter") {
            TodayRecenterButton(canRecenter, onRecenter)
        }.single().measure(Constraints.fixed(target, target)) else null
        // Reserve the same trailing space while temporarily hiding the idle rail. This
        // keeps the centered pill and map framing stable on permission and detail sheets.
        val fullRowWidth = (width - inset * 2).coerceAtLeast(0)
        val inline = subcompose("inline_weather") {
            WeatherPill(weather, useFahrenheit, wrapped = false, onClick = onWeather)
        }.single().measure(Constraints(maxWidth = fullRowWidth))
        val sideSpace = (width - inline.width) / 2
        val minimumSideSpace = railInset + target + bell.width
        val gap = if (sideSpace >= minimumSideSpace + regularGap * 2) regularGap
            else CompactControlGap.roundToPx()
        val needsFullWidth = inline.width >= fullRowWidth
        val wraps = sideSpace < minimumSideSpace + gap * 2 || inline.height > target
        val needsStackedLabel = wraps && (needsFullWidth || fontScale >= 1.8f)
        val pill = if (needsStackedLabel) {
            subcompose("wrapped_weather") {
                WeatherPill(weather, useFahrenheit, wrapped = true, onClick = onWeather)
            }.single().measure(Constraints(maxWidth = fullRowWidth))
        } else inline
        val pillX = (width - pill.width) / 2
        val rowHeight = maxOf(target, if (wraps) 0 else pill.height)
        val pillY = if (wraps) inset + rowHeight + regularGap else inset + (rowHeight - pill.height) / 2
        val bellX = if (wraps) width - railInset - target - regularGap - bell.width else pillX + pill.width + gap
        val pillBottom = pillY + pill.height
        val height = if (wraps) pillBottom else inset + rowHeight
        val actionGap = RailGap.roundToPx()
        val normalActionTop = inset + target + actionGap
        val overlapsIconLane = pillX + pill.width + actionGap > width - railInset - target
        val actionTop = if (wraps && overlapsIconLane) pillBottom + actionGap else normalActionTop
        val geometry = TodayHeaderGeometry(
            height = height.toDp(),
            actionTop = actionTop.toDp(),
            captionClearance = (pillBottom - actionTop).coerceAtLeast(0).toDp(),
        )
        layout(width, height) {
            pill.placeRelative(pillX, pillY)
            bell.placeRelative(bellX, inset + (rowHeight - bell.height) / 2)
            recenter?.placeRelative(inset, inset + (rowHeight - target) / 2)
            toggle?.placeRelative(width - railInset - target, inset + (rowHeight - target) / 2)
            onGeometryChanged(geometry)
        }
    }
}

@Composable
private fun TodayRecenterButton(enabled: Boolean, onRecenter: () -> Unit) {
    val description = stringResource(R.string.today_recenter_map)
    IconButton(
        onClick = onRecenter,
        enabled = enabled,
        modifier = Modifier.size(ControlTarget).testTag("today.recenter")
            .semantics { contentDescription = description },
    ) {
        Surface(
            modifier = Modifier.size(36.dp),
            shape = CircleShape,
            color = MaterialTheme.colorScheme.surface,
            shadowElevation = 2.dp,
        ) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    Icons.Filled.MyLocation,
                    contentDescription = null,
                    modifier = Modifier.size(20.dp),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = if (enabled) 1f else .38f),
                )
            }
        }
    }
}

@Composable
private fun WeatherPill(weather: WeatherGuidance?, useFahrenheit: Boolean, wrapped: Boolean, onClick: () -> Unit) {
    val title = weather?.placeName?.takeIf(String::isNotBlank)
    val readings = weather?.let {
        val value = if (useFahrenheit) it.temperatureCelsius * 9 / 5 + 32 else it.temperatureCelsius
        val unit = if (useFahrenheit) "°F" else "°C"
        "${value.roundToInt()}$unit"
    } ?: stringResource(R.string.today_weather)
    val symbol = weatherSymbol(weather?.symbolName)
    val textStyle = MaterialTheme.typography.labelLarge
    Surface(
        onClick = onClick,
        modifier = Modifier.testTag("today.weather"),
        shape = RoundedCornerShape(24.dp),
        color = MaterialTheme.colorScheme.surface,
        contentColor = MaterialTheme.colorScheme.primary,
        shadowElevation = 2.dp,
    ) {
        val content = Modifier.heightIn(min = ControlTarget).padding(horizontal = 12.dp, vertical = 6.dp)
        if (wrapped && title != null) {
            Column(content, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Text(title, style = textStyle, textAlign = TextAlign.Center)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Icon(symbol, null, Modifier.size(18.dp))
                    Text(readings, style = textStyle)
                }
            }
        } else {
            Row(content, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Icon(symbol, null, Modifier.size(18.dp))
                if (title != null) Text(title, style = textStyle, maxLines = 1, softWrap = false)
                Text(readings, style = textStyle, maxLines = if (wrapped) Int.MAX_VALUE else 1, softWrap = wrapped)
            }
        }
    }
}

private fun weatherSymbol(code: String?): ImageVector = when {
    code == null -> Icons.Filled.Cloud
    "thunder" in code -> Icons.Filled.Thunderstorm
    "snow" in code || "sleet" in code -> Icons.Filled.AcUnit
    "rain" in code -> Icons.Filled.Umbrella
    code.startsWith("clearsky") && code.endsWith("_night") -> Icons.Filled.NightsStay
    code.startsWith("clearsky") -> Icons.Filled.WbSunny
    code.startsWith("fair") || code.startsWith("partlycloudy") -> Icons.Filled.WbCloudy
    else -> Icons.Filled.Cloud
}

@Composable
private fun RailToggle(expanded: Boolean, reduceMotion: Boolean, halo: Color, onToggle: () -> Unit) {
    val description = stringResource(if (expanded) R.string.today_rail_collapse else R.string.today_rail_expand)
    val state = stringResource(if (expanded) R.string.today_rail_expanded else R.string.today_rail_collapsed)
    val rotation by animateFloatAsState(
        if (expanded && !reduceMotion) 180f else 0f,
        animationSpec = if (reduceMotion) snap() else tween(RevealMillis, easing = RevealEase),
        label = "Activity tools chevron",
    )
    IconButton(
        onClick = onToggle,
        modifier = Modifier.size(ControlTarget).testTag("today.action_rail.toggle").semantics {
            contentDescription = description
            stateDescription = state
        },
    ) {
        val icon = if (expanded && reduceMotion) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore
        RailGlyph(icon, halo, Modifier.size(19.dp).rotate(rotation))
    }
}

@Composable
private fun RailActions(
    actions: List<RailAction>,
    expanded: Boolean,
    discoveryHints: Boolean,
    photo: Bitmap?,
    viewportHeight: Dp,
    captionClearance: Dp,
    halo: Color,
    onAction: (TodayRailEvent) -> Unit,
) {
    val scroll = rememberScrollState()
    val density = LocalDensity.current
    val interactions = remember(actions.size) { List(actions.size) { MutableInteractionSource() } }
    var timedLabels by remember { mutableStateOf(false) }
    LaunchedEffect(expanded, discoveryHints) {
        timedLabels = false
        if (expanded && discoveryHints) {
            timedLabels = true
            delay(3_000)
            timedLabels = false
        }
    }

    BoxWithConstraints(Modifier.fillMaxWidth().height(viewportHeight).clipToBounds()) {
        val labelWidth = minOf(180.dp, maxWidth - HeaderInset - RailTrailingInset - ControlTarget - ControlGap).coerceAtLeast(0.dp)
        Box(
            Modifier.align(Alignment.TopEnd)
                .padding(end = RailTrailingInset + ControlTarget + ControlGap)
                .width(labelWidth)
                .offset { IntOffset(0, -scroll.value) }
                .clearAndSetSemantics {},
        ) {
            actions.forEachIndexed { index, action ->
                val pressed by interactions[index].collectIsPressedAsState()
                // Captions are a separate, non-interactive layer. A map drag over a
                // caption still reaches the map even when the icon lane can scroll.
                Box(
                    Modifier.offset(y = (ControlTarget + RailGap) * index).height(ControlTarget).fillMaxWidth(),
                    contentAlignment = Alignment.CenterEnd,
                ) {
                    val alpha by animateFloatAsState(
                        if (expanded && (timedLabels || pressed)) 1f else 0f,
                        animationSpec = tween(120),
                        label = "Activity tool caption",
                    )
                    val clearsWeather = captionClearance == 0.dp || with(density) {
                        ((ControlTarget + RailGap) * index).toPx() - scroll.value >= captionClearance.toPx()
                    }
                    if (clearsWeather && alpha > 0f) Surface(
                        modifier = Modifier.graphicsLayer { this.alpha = alpha },
                        color = MaterialTheme.colorScheme.surface.copy(alpha = .92f),
                        contentColor = MaterialTheme.colorScheme.onSurface,
                        shape = CircleShape,
                    ) {
                        Text(action.title, Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                            style = MaterialTheme.typography.labelMedium, maxLines = 2, textAlign = TextAlign.End)
                    }
                }
            }
        }
        Column(
            Modifier.align(Alignment.TopEnd).padding(end = RailTrailingInset).width(ControlTarget)
                .verticalScroll(scroll, enabled = expanded),
            verticalArrangement = Arrangement.spacedBy(RailGap),
        ) {
            actions.forEachIndexed { index, action ->
                val added = if (action.event == TodayRailEvent.PHOTO && photo != null) stringResource(R.string.today_rail_photo_added) else null
                IconButton(
                    onClick = { onAction(action.event); action.onClick() },
                    enabled = expanded,
                    modifier = Modifier.size(ControlTarget)
                        .testTag("today.action_rail.${action.tag}")
                        .semantics {
                            contentDescription = action.title
                            if (added != null) stateDescription = added
                        },
                    interactionSource = interactions[index],
                ) {
                    when (action.event) {
                        TodayRailEvent.STRETCH -> RailGlyph(PlainstrideIcons.Stretch, halo, Modifier.size(21.dp))
                        TodayRailEvent.PHOTO -> if (photo != null) {
                            Image(photo.asImageBitmap(), null, Modifier.size(30.dp).clip(CircleShape), contentScale = ContentScale.Crop)
                        } else RailGlyph(Icons.Filled.PhotoCamera, halo, Modifier.size(24.dp))
                        TodayRailEvent.GROUP_RUN -> Box(Modifier.size(36.dp), contentAlignment = Alignment.Center) {
                            RailGlyph(Icons.AutoMirrored.Filled.DirectionsRun, halo, Modifier.offset(x = (-7).dp, y = (-2).dp).size(20.dp))
                            RailGlyph(Icons.AutoMirrored.Filled.DirectionsRun, halo, Modifier.offset(x = 5.dp, y = 2.dp).size(24.dp))
                        }
                        TodayRailEvent.EXPANDED, TodayRailEvent.COLLAPSED -> Unit
                    }
                }
            }
        }
    }
}

@Composable
private fun RailGlyph(icon: ImageVector, halo: Color, modifier: Modifier) {
    Icon(icon, contentDescription = null, modifier.mapGlyphHalo(icon, halo), tint = MaterialTheme.colorScheme.primary)
}

@Composable
private fun RailScrim(contrast: Float, modifier: Modifier) {
    // Today uses Google's light tiles in both appearance modes.
    val neutral = Color.White
    Box(
        modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithCache {
                val peak = .27f + contrast.coerceIn(0f, 1f) * .14f
                val rtl = layoutDirection == LayoutDirection.Rtl
                val glyphInset = RailTrailingInset + ControlTarget / 2
                val glyphAxis = 1f - (RailScrimOutset + glyphInset).value / RailScrimWidth.value
                val verticalShoulder = (28.dp.toPx() / size.height).coerceAtMost(.5f)
                val horizontal = Brush.horizontalGradient(
                    0f to neutral.copy(alpha = 0f),
                    .20f to neutral.copy(alpha = peak * .53f),
                    glyphAxis to neutral.copy(alpha = peak),
                    .57f to neutral.copy(alpha = peak * .68f),
                    .80f to neutral.copy(alpha = 0f),
                    1f to neutral.copy(alpha = 0f),
                    startX = if (rtl) size.width else 0f,
                    endX = if (rtl) 0f else size.width,
                )
                val mask = Brush.verticalGradient(
                    0f to Color.Transparent, verticalShoulder to Color.White,
                    (1f - verticalShoulder) to Color.White, 1f to Color.Transparent,
                    endY = size.height,
                )
                onDrawBehind {
                    drawRect(horizontal)
                    drawRect(mask, blendMode = BlendMode.DstIn)
                }
            },
    )
}

@Composable
private fun rememberSystemContrast(): Float {
    if (Build.VERSION.SDK_INT < 34) return 0f
    val context = LocalContext.current
    val manager = remember(context) { context.getSystemService(UiModeManager::class.java) }
    var contrast by remember(manager) { mutableStateOf(manager?.contrast ?: 0f) }
    DisposableEffect(manager) {
        val listener = UiModeManager.ContrastChangeListener { contrast = it }
        manager?.addContrastChangeListener(context.mainExecutor, listener)
        onDispose { manager?.removeContrastChangeListener(listener) }
    }
    return contrast
}

@Composable
private fun rememberReducedMotion(): Boolean {
    val context = LocalContext.current
    var reduced by remember(context) {
        mutableStateOf(!android.animation.ValueAnimator.areAnimatorsEnabled())
    }
    LaunchedEffect(context) {
        val scale = currentCoroutineContext()[MotionDurationScale] ?: return@LaunchedEffect
        androidx.compose.runtime.snapshotFlow { scale.scaleFactor }.collect { reduced = it == 0f }
    }
    return reduced
}
