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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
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
private val RailTrailingInset = 8.dp
private val RailGap = 4.dp
private val RailBackingDiameter = 40.dp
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

data class TodayLogWeightAction(val label: String, val onClick: () -> Unit)

internal data class TodayHeaderGeometry(
    val height: Dp = HeaderInset + ControlTarget,
    val actionTop: Dp = HeaderInset + ControlTarget + RailGap,
    val captionClearance: Dp = 0.dp,
    val persistentToolHeight: Dp = 0.dp,
) {
    val minimumRailBottom: Dp get() = actionTop + persistentToolHeight + ControlTarget + RailGap
}

@Composable
internal fun TodayMapControls(
    weather: WeatherGuidance?,
    useFahrenheit: Boolean,
    inboxCount: Int,
    railEligible: Boolean,
    logWeightAction: TodayLogWeightAction?,
    expanded: Boolean,
    discoveryHints: Boolean,
    onDiscoveryLabelsVisible: (Boolean) -> Unit,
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
    val backing = MaterialTheme.colorScheme.surface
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
    val weightAction = logWeightAction.takeIf { railEligible }
    val weightSpace = if (weightAction != null) ControlTarget + RailGap else 0.dp
    val actionTop = header.actionTop + weightSpace
    val viewportHeight = minOf(actionsHeight, (availableHeight - actionTop).coerceAtLeast(0.dp))
    Box(Modifier.fillMaxWidth()) {
        weightAction?.let { action ->
            IconButton(
                onClick = action.onClick,
                modifier = Modifier.align(Alignment.TopEnd).padding(top = header.actionTop, end = RailTrailingInset)
                    .size(ControlTarget).railButtonBacking(backing).testTag("today.logWeight")
                    .semantics { contentDescription = action.label },
            ) {
                RailGlyph(PlainstrideIcons.BathroomScale, glow, Modifier.size(32.dp))
            }
        }
        if (railEligible && viewportHeight > 0.dp) {
            val offset = if (reduceMotion) 0.dp else 7.dp
            val duration = if (reduceMotion) 120 else RevealMillis
            AnimatedVisibility(
                visible = expanded,
                modifier = Modifier.padding(top = actionTop),
                enter = fadeIn(tween(duration, easing = if (reduceMotion) LinearEasing else RevealEase)) +
                    slideInVertically(tween(duration, easing = RevealEase)) { with(density) { -offset.roundToPx() } },
                exit = fadeOut(tween(duration, easing = if (reduceMotion) LinearEasing else RevealEase)) +
                    slideOutVertically(tween(duration, easing = RevealEase)) { with(density) { -offset.roundToPx() } },
            ) {
                RailActions(actions, expanded, discoveryHints, onDiscoveryLabelsVisible, photo, viewportHeight, header.captionClearance, glow, backing, onAction)
            }
        }
        TodayConditionsHeader(
            weather = weather,
            useFahrenheit = useFahrenheit,
            inboxCount = inboxCount,
            showToggle = railEligible,
            expanded = expanded,
            reduceMotion = reduceMotion,
            halo = glow,
            backing = backing,
            onToggle = onToggle,
            onInbox = onInbox,
            onWeather = onWeather,
            onGeometryChanged = { onHeaderGeometryChanged(it.copy(persistentToolHeight = weightSpace)) },
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun TodayConditionsHeader(
    weather: WeatherGuidance?,
    useFahrenheit: Boolean,
    inboxCount: Int,
    showToggle: Boolean,
    expanded: Boolean,
    reduceMotion: Boolean,
    halo: Color,
    backing: Color,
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
                modifier = Modifier.size(ControlTarget).railButtonBacking(backing).testTag("today.inbox")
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
            RailToggle(expanded, reduceMotion, halo, backing, onToggle)
        }.single().measure(Constraints.fixed(target, target)) else null
        // Keep weather immediately before the bell, sharing the control gap
        // while retaining a leading screen inset for its compact fallback.
        val bellX = width - railInset - target - regularGap - bell.width
        val connection = subcompose("connections") {
            com.plainstride.outbound.core.designsystem.ConnectionsAction(
                modifier = Modifier.size(ControlTarget).railButtonBacking(backing),
            )
        }.singleOrNull()?.measure(Constraints.fixed(target, target))
        val connectionWidth = connection?.let { it.width + regularGap } ?: 0
        val weatherCapacity = (bellX - regularGap - inset - connectionWidth).coerceAtLeast(0)
        val full = subcompose("full_weather") {
            WeatherPill(weather, useFahrenheit, showPlace = true, onClick = onWeather)
        }.single().measure(Constraints())
        val pill = if (full.width <= weatherCapacity) full else {
            subcompose("compact_weather") {
                WeatherPill(weather, useFahrenheit, showPlace = false, onClick = onWeather)
            }.single().measure(Constraints(maxWidth = weatherCapacity))
        }
        val pillX = bellX - regularGap - pill.width
        val connectionX = pillX - regularGap - (connection?.width ?: 0)
        val rowHeight = maxOf(target, pill.height)
        val pillY = inset + (rowHeight - pill.height) / 2
        val height = inset + rowHeight
        val actionTop = inset + rowHeight + RailGap.roundToPx()
        val geometry = TodayHeaderGeometry(
            height = height.toDp(),
            actionTop = actionTop.toDp(),
            captionClearance = (pillY + pill.height - actionTop).coerceAtLeast(0).toDp(),
        )
        layout(width, height) {
            pill.placeRelative(pillX, pillY)
            connection?.placeRelative(connectionX, inset + (rowHeight - target) / 2)
            bell.placeRelative(bellX, inset + (rowHeight - bell.height) / 2)
            toggle?.placeRelative(width - railInset - target, inset + (rowHeight - target) / 2)
            onGeometryChanged(geometry)
        }
    }
}

@Composable
internal fun TodayRecenterButton(enabled: Boolean, onRecenter: () -> Unit) {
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
private fun WeatherPill(weather: WeatherGuidance?, useFahrenheit: Boolean, showPlace: Boolean, onClick: () -> Unit) {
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
        modifier = Modifier.testTag("today.weather").semantics {
            contentDescription = listOfNotNull(title, readings).joinToString(" ")
        },
        shape = RoundedCornerShape(24.dp),
        color = MaterialTheme.colorScheme.surface,
        contentColor = MaterialTheme.colorScheme.primary,
        shadowElevation = 2.dp,
    ) {
        val content = Modifier.heightIn(min = ControlTarget).padding(horizontal = 12.dp, vertical = 6.dp)
        Row(content.clearAndSetSemantics { }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Icon(symbol, null, Modifier.size(18.dp))
            if (showPlace && title != null) Text(title, style = textStyle, maxLines = 1, softWrap = false)
            Text(readings, style = textStyle, maxLines = 1, softWrap = false)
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
private fun RailToggle(expanded: Boolean, reduceMotion: Boolean, halo: Color, backing: Color, onToggle: () -> Unit) {
    val description = stringResource(if (expanded) R.string.today_rail_collapse else R.string.today_rail_expand)
    val state = stringResource(if (expanded) R.string.today_rail_expanded else R.string.today_rail_collapsed)
    val rotation by animateFloatAsState(
        if (expanded && !reduceMotion) 180f else 0f,
        animationSpec = if (reduceMotion) snap() else tween(RevealMillis, easing = RevealEase),
        label = "Activity tools chevron",
    )
    IconButton(
        onClick = onToggle,
        modifier = Modifier.size(ControlTarget).railButtonBacking(backing).testTag("today.action_rail.toggle").semantics {
            contentDescription = description
            stateDescription = state
        },
    ) {
        val icon = if (expanded && reduceMotion) Icons.Filled.ExpandLess else Icons.Filled.ExpandMore
        RailGlyph(icon, halo, Modifier.size(24.dp).rotate(rotation))
    }
}

@Composable
private fun RailActions(
    actions: List<RailAction>,
    expanded: Boolean,
    discoveryHints: Boolean,
    onDiscoveryLabelsVisible: (Boolean) -> Unit,
    photo: Bitmap?,
    viewportHeight: Dp,
    captionClearance: Dp,
    halo: Color,
    backing: Color,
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

    LaunchedEffect(timedLabels) { onDiscoveryLabelsVisible(timedLabels) }
    DisposableEffect(Unit) { onDispose { onDiscoveryLabelsVisible(false) } }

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
                    modifier = Modifier.size(ControlTarget).railButtonBacking(backing)
                        .testTag("today.action_rail.${action.tag}")
                        .semantics {
                            contentDescription = action.title
                            if (added != null) stateDescription = added
                        },
                    interactionSource = interactions[index],
                ) {
                    when (action.event) {
                        TodayRailEvent.STRETCH -> RailGlyph(PlainstrideIcons.Stretch, halo, Modifier.size(24.dp))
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

private fun Modifier.railButtonBacking(neutral: Color): Modifier = drawBehind {
    drawCircle(color = neutral, radius = RailBackingDiameter.toPx() / 2)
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
