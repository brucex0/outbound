package com.plainstride.outbound.core.designsystem

import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Paint
import android.os.SystemClock
import android.provider.Settings
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.LocationOn
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.unit.IntOffset
import kotlin.math.roundToInt
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import com.google.android.gms.maps.GoogleMapOptions
import com.google.android.gms.maps.LocationSource
import com.google.android.gms.maps.CameraUpdateFactory
import com.google.android.gms.maps.model.BitmapDescriptorFactory
import com.google.android.gms.maps.model.BitmapDescriptor
import com.google.android.gms.maps.model.CameraPosition
import com.google.android.gms.maps.model.LatLng
import com.google.android.gms.maps.model.LatLngBounds
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import com.google.maps.android.compose.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import java.util.RandomAccess

data class MapCoordinate(val latitude: Double, val longitude: Double)

/** Project newly observed points while keeping earlier route and SDK coordinates reusable. */
@Composable
fun <T> rememberMapTrackCoordinates(points: List<T>, toCoordinate: (T) -> MapCoordinate): List<MapCoordinate> {
    val projection = remember(toCoordinate) { MapTrackProjection(toCoordinate) }
    return projection.update(points)
}

internal class MapTrackProjection<T>(private val toCoordinate: (T) -> MapCoordinate) {
    private var source: List<T> = emptyList()
    private var coordinates = ArrayList<MapCoordinate>()
    private var latLngs = ArrayList<LatLng>()
    private var projection: List<MapCoordinate> = emptyList()

    fun update(points: List<T>): List<MapCoordinate> {
        if (source === points) return projection
        val samePrefix = source.size <= points.size && source.indices.all { source[it] == points[it] }
        source = points
        if (samePrefix && coordinates.size == points.size) return projection
        if (!samePrefix) {
            // Older views may still be in use by Compose and the Maps SDK.
            coordinates = ArrayList()
            latLngs = ArrayList()
        }
        for (index in coordinates.size until points.size) {
            val coordinate = toCoordinate(points[index])
            coordinates.add(coordinate)
            latLngs.add(LatLng(coordinate.latitude, coordinate.longitude))
        }
        projection = ProjectedMapCoordinates(
            ImmutablePointRange(coordinates, 0, coordinates.size),
            ImmutablePointRange(latLngs, 0, latLngs.size),
        )
        return projection
    }
}

private class ProjectedMapCoordinates(
    private val coordinates: ImmutablePointRange<MapCoordinate>,
    val latLngs: ImmutablePointRange<LatLng>,
) : List<MapCoordinate> by coordinates, RandomAccess {
    override fun subList(fromIndex: Int, toIndex: Int): List<MapCoordinate> = ProjectedMapCoordinates(
        coordinates.subList(fromIndex, toIndex), latLngs.subList(fromIndex, toIndex),
    )

    override fun equals(other: Any?): Boolean = coordinates == if (other is ProjectedMapCoordinates) other.coordinates else other
    override fun hashCode(): Int = coordinates.hashCode()
}

/** A fixed-size view of storage that is only ever appended to. */
private class ImmutablePointRange<T>(
    private val points: List<T>,
    private val start: Int,
    override val size: Int,
) : AbstractList<T>(), RandomAccess {
    override fun get(index: Int): T {
        if (index !in indices) throw IndexOutOfBoundsException("Index $index outside size $size")
        return points[start + index]
    }

    override fun subList(fromIndex: Int, toIndex: Int): ImmutablePointRange<T> {
        if (fromIndex < 0 || toIndex > size) throw IndexOutOfBoundsException("Range $fromIndex..<$toIndex outside size $size")
        require(fromIndex <= toIndex)
        return ImmutablePointRange(points, start + fromIndex, toIndex - fromIndex)
    }

    override fun equals(other: Any?): Boolean {
        if (other is ImmutablePointRange<*> && points === other.points) {
            if (start == other.start && size == other.size) return true
        }
        return super.equals(other)
    }

    override fun hashCode(): Int = super.hashCode()
}

data class MapCameraSnapshot(
    val target: MapCoordinate,
    val zoom: Float,
    val bearingDegrees: Float = 0f,
    val tiltDegrees: Float = 0f,
)
typealias MapCameraSnapshotReader = () -> MapCameraSnapshot

data class MapRouteSegment(
    val points: List<MapCoordinate>, val color: Color, val id: String? = null,
    val width: Float = 12f, val casingColor: Color? = null, val casingWidth: Float = 20f, val zIndex: Float = 2f,
)
/** Semantic map comparison colors remain distinct from theme accents and road/start meaning. */
data class PlannerMapColors(val selected: Color, val alternative: Color, val casing: Color)
@Composable fun plannerMapColors(): PlannerMapColors {
    val dark = MaterialTheme.colorScheme.background.luminance() < .5f
    return PlannerMapColors(
        // design-system-allow: semantic selected blue/cyan and alternative purple/lavender map routes remain independent of theme accents.
        selected = if (dark) Color(0xFF53CFFF) else Color(0xFF005FCC),
        // design-system-allow: purple/lavender distinguishes unselected route geometry from the selected blue/cyan route.
        alternative = (if (dark) Color(0xFFC5A3FF) else Color(0xFF7B3FB2)).copy(alpha = .85f),
        casing = if (dark) Color.Black.copy(alpha = .85f) else Color.White.copy(alpha = .95f),
    )
}
data class MapRouteMarker(
    val id: String,
    val coordinate: MapCoordinate,
    val title: String,
    val selected: Boolean = false,
    val icon: BitmapDescriptor? = null,
    val animatePosition: Boolean = false,
    val animatedRunner: Boolean = false,
    val runnerMoving: Boolean = true,
    val rotationDegrees: Float = 0f,
    val anchor: Offset = Offset(0.5f, 1f),
    val alpha: Float = 1f,
    val participantInitials: String? = null,
    val pinColor: Color? = null,
    val draggable: Boolean = false,
    /** Opt-in Compose pin: drag immediately instead of the SDK long-press gesture. */
    val directDrag: Boolean = false,
    val dragHint: String? = null,
    val showInfoWindow: Boolean = false,
    val number: Int? = null,
)

private class SuppliedMapLocationSource : LocationSource {
    private var listener: LocationSource.OnLocationChangedListener? = null
    private var location: android.location.Location? = null
    fun update(value: android.location.Location?) {
        location = value
        value?.let { listener?.onLocationChanged(it) }
    }
    override fun activate(value: LocationSource.OnLocationChangedListener) {
        listener = value
        location?.let(value::onLocationChanged)
    }
    override fun deactivate() { listener = null }
}

/** Shared route renderer. Missing credentials fail closed to an accessible non-map state. */
@Composable
@SuppressLint("MissingPermission")
fun PlainstrideRouteMap(
    points: List<MapCoordinate>,
    modifier: Modifier = Modifier,
    showUserLocation: Boolean = false,
    preciseLocationGranted: Boolean = false,
    focusOnUser: Boolean = false,
    interactive: Boolean = true,
    showEndpointMarkers: Boolean = true,
    launchRouteStyle: Boolean = false,
    showPointsOfInterest: Boolean = true,
    routeSegments: List<MapRouteSegment> = emptyList(),
    markers: List<MapRouteMarker> = emptyList(),
    onMarkerClick: ((String) -> Unit)? = null,
    focusInitialSelection: Boolean = false,
    bottomContentPadding: Dp = 0.dp,
    fitRoutePadding: Dp = 48.dp,
    fitRouteOnChange: Boolean = true,
    followCoordinate: MapCoordinate? = null,
    initialCameraCoordinate: MapCoordinate? = null,
    initialCameraSnapshot: MapCameraSnapshot? = null,
    restoreCameraSnapshot: MapCameraSnapshot? = null,
    deferUntilInitialCameraCoordinate: Boolean = false,
    onCameraSnapshotReader: ((MapCameraSnapshotReader?) -> Unit)? = null,
    followAnimationDurationMs: Int = Int.MAX_VALUE,
    followBearingDegrees: Float? = null,
    followTiltDegrees: Float = 0f,
    followZoom: Float = 16f,
    resumeFollowAfterGesture: Boolean = true,
    recenterRequest: Int = 0,
    onMapLoadedCallback: (() -> Unit)? = null,
    useSuppliedUserLocation: Boolean = false,
    suppliedUserLocation: android.location.Location? = null,
    onMapClick: ((MapCoordinate) -> Unit)? = null,
    onRouteClick: ((String) -> Unit)? = null,
    onMarkerDragStarted: ((String) -> Unit)? = null,
    onMarkerDragEnd: ((String, MapCoordinate) -> Unit)? = null,
    onMarkerDragCancelled: ((String) -> Unit)? = null,
    topContentPadding: Dp = 0.dp,
    fitBoundsPoints: List<MapCoordinate>? = null,
    // Reserve route framing independently from native logo/control placement.
    routeFitBottomPadding: Dp = bottomContentPadding,
    // Non-null lets a host place its own location control away from its map overlays.
    suppliedLocationRecenterRequest: Int? = null,
    fitBoundsRequest: Int = 0,
) {
    val context = LocalContext.current
    val description = stringResource(R.string.route_map_description)
    val configured = remember(context) {
        runCatching {
            context.packageManager.getApplicationInfo(context.packageName, PackageManager.GET_META_DATA)
                .metaData?.getString("com.google.android.geo.API_KEY").orEmpty().isNotBlank()
        }.getOrDefault(false)
    }
    if (!configured) {
        Box(modifier.padding(top = topContentPadding, bottom = bottomContentPadding), contentAlignment = Alignment.Center) {
            Text(stringResource(R.string.route_map_unavailable), color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        return
    }
    val initialCoordinate = followCoordinate ?: initialCameraCoordinate ?: initialCameraSnapshot?.target
    var retainedInitialCoordinate by remember { mutableStateOf(initialCoordinate) }
    val pendingInitialCoordinate = initialCoordinate.takeIf { retainedInitialCoordinate == null }
    LaunchedEffect(pendingInitialCoordinate) {
        if (pendingInitialCoordinate != null) retainedInitialCoordinate = pendingInitialCoordinate
    }
    val cameraCoordinate = initialCoordinate ?: retainedInitialCoordinate
    if (deferUntilInitialCameraCoordinate && cameraCoordinate == null) {
        // Creating the map before preflight has a fix would expose the SDK's
        // world camera. Keep the caller's GPS-wait surface until we can seed it.
        Box(modifier)
        return
    }
    val mapColorScheme = plainstrideMapColorScheme()
    val mapStyle = remember(showPointsOfInterest, mapColorScheme) {
        // Google native dark tiles do not support JSON styling. Prefer matching app appearance.
        if (showPointsOfInterest || mapColorScheme == ComposeMapColorScheme.DARK) null else com.google.android.gms.maps.model.MapStyleOptions(
            """[{"featureType":"poi","stylers":[{"visibility":"off"}]}]"""
        )
    }
    val suppliedSource = remember { SuppliedMapLocationSource() }
    LaunchedEffect(suppliedUserLocation) { suppliedSource.update(suppliedUserLocation) }
    val camera = rememberCameraPositionState {
        // A ready start should open at its known location, without flying in
        // from the map SDK's default world view during the countdown.
        (initialCameraSnapshot?.target ?: cameraCoordinate)?.let { coordinate ->
            position = CameraPosition.Builder()
                .target(LatLng(coordinate.latitude, coordinate.longitude))
                .zoom(initialCameraSnapshot?.zoom ?: followZoom)
                .bearing(initialCameraSnapshot?.bearingDegrees ?: followBearingDegrees ?: 0f)
                .tilt(initialCameraSnapshot?.tiltDegrees ?: followTiltDegrees)
                .build()
        }
    }
    val snapshotReaderCallback by rememberUpdatedState(onCameraSnapshotReader)
    DisposableEffect(camera) {
        // The owner reads this only at Start; camera frames do not update shell state.
        snapshotReaderCallback?.invoke {
            val position = camera.position
            MapCameraSnapshot(
                MapCoordinate(position.target.latitude, position.target.longitude),
                position.zoom, position.bearing, position.tilt,
            )
        }
        onDispose { snapshotReaderCallback?.invoke(null) }
    }
    var mapLoaded by remember { mutableStateOf(false) }
    val density = androidx.compose.ui.platform.LocalDensity.current
    val fitRoutePaddingPx = with(density) { fitRoutePadding.toPx().toInt() }
    var launchMapSize by remember { mutableStateOf(IntSize.Zero) }
    // A seeded camera already has its requested framing. Do not replace it
    // with the fallback user-location zoom when map loading finishes.
    var didFocusOnUser by remember { mutableStateOf(cameraCoordinate != null) }
    var didFocusRoute by remember { mutableStateOf(false) }
    var lastFitBoundsRequest by remember { mutableStateOf(0) }
    var didFocusSelectedMarker by remember { mutableStateOf(false) }
    LaunchedEffect(focusOnUser, preciseLocationGranted, mapLoaded, useSuppliedUserLocation, suppliedUserLocation) {
        if (!mapLoaded) return@LaunchedEffect
        if (focusOnUser && preciseLocationGranted && !didFocusOnUser) {
            val client = LocationServices.getFusedLocationProviderClient(context)
            fun focus(location: android.location.Location?) {
                if (location != null && !didFocusOnUser) {
                    didFocusOnUser = true
                    camera.move(CameraUpdateFactory.newLatLngZoom(LatLng(location.latitude, location.longitude), 15f))
                }
            }
            if (useSuppliedUserLocation) {
                focus(suppliedUserLocation)
            } else client.lastLocation
                .addOnSuccessListener { location ->
                    if (location != null) focus(location)
                    else client.getCurrentLocation(Priority.PRIORITY_BALANCED_POWER_ACCURACY, CancellationTokenSource().token).addOnSuccessListener(::focus)
                }
        }
    }
    LaunchedEffect(suppliedLocationRecenterRequest, mapLoaded) {
        if (!mapLoaded || !preciseLocationGranted || suppliedLocationRecenterRequest == null ||
            suppliedLocationRecenterRequest == 0) return@LaunchedEffect
        val location = suppliedUserLocation ?: return@LaunchedEffect
        val update = CameraUpdateFactory.newCameraPosition(
            CameraPosition.builder(camera.position)
                .target(LatLng(location.latitude, location.longitude))
                .build(),
        )
        if (android.animation.ValueAnimator.areAnimatorsEnabled()) camera.animate(update)
        else camera.move(update)
    }
    val boundsPoints = fitBoundsPoints ?: points
    val directDragMap = markers.any { it.directDrag }
    val routeFramingViewport = if (routeFitBottomPadding > bottomContentPadding) launchMapSize else IntSize.Zero
    val fitKey = listOf(boundsPoints, topContentPadding, bottomContentPadding, routeFitBottomPadding, fitRoutePadding, routeFramingViewport)
    LaunchedEffect(restoreCameraSnapshot, mapLoaded) {
        if (mapLoaded) restoreCameraSnapshot?.let { snapshot ->
            camera.move(CameraUpdateFactory.newCameraPosition(CameraPosition.builder()
                .target(LatLng(snapshot.target.latitude,snapshot.target.longitude)).zoom(snapshot.zoom)
                .bearing(snapshot.bearingDegrees).tilt(snapshot.tiltDegrees).build()))
        }
    }
    var lastDirectDragFitKey by remember { mutableStateOf<List<Any>?>(null) }
    LaunchedEffect(boundsPoints, fitRouteOnChange, fitBoundsRequest, topContentPadding, bottomContentPadding, routeFitBottomPadding, fitRoutePadding, routeFramingViewport, mapLoaded) {
        if (!mapLoaded) return@LaunchedEffect
        if ((fitRouteOnChange || fitBoundsRequest != lastFitBoundsRequest) && boundsPoints.isNotEmpty() && (!directDragMap || fitKey != lastDirectDragFitKey)) {
            val isInitialRouteFocus = !didFocusRoute
            if (!isInitialRouteFocus) delay(250)
            val bounds = LatLngBounds.builder().also { builder -> boundsPoints.forEach { builder.include(LatLng(it.latitude, it.longitude)) } }.build()
            val framedBounds = routeFramingBounds(
                bounds, routeFramingViewport,
                with(density) { topContentPadding.toPx().toDouble() },
                with(density) { bottomContentPadding.toPx().toDouble() },
                with(density) { routeFitBottomPadding.toPx().toDouble() },
                fitRoutePaddingPx.toDouble(),
            )
            val update = CameraUpdateFactory.newLatLngBounds(framedBounds, fitRoutePaddingPx)
            runCatching {
                if (isInitialRouteFocus) camera.move(update) else camera.animate(update)
                didFocusRoute = true
                lastFitBoundsRequest = fitBoundsRequest
                lastDirectDragFitKey = fitKey
            }
        }
    }
    val followTarget by rememberUpdatedState(followCoordinate?.let {
        MapFollowTarget(it, followBearingDegrees, followTiltDegrees, followZoom)
    })
    val selectedMarker = markers.firstOrNull(MapRouteMarker::selected)
    var followPausedByGesture by remember { mutableStateOf(false) }
    LaunchedEffect(recenterRequest, followCoordinate != null, selectedMarker?.id) { followPausedByGesture = false }
    LaunchedEffect(camera, followAnimationDurationMs, resumeFollowAfterGesture) {
        if (followAnimationDurationMs != 0) return@LaunchedEffect
        snapshotFlow { camera.isMoving && camera.cameraMoveStartedReason == CameraMoveStartedReason.GESTURE }
            .collect { gesturing -> if (gesturing || resumeFollowAfterGesture) followPausedByGesture = gesturing }
    }
    LaunchedEffect(followCoordinate != null, followAnimationDurationMs, mapLoaded, recenterRequest, followPausedByGesture, selectedMarker?.id) {
        if (!mapLoaded || followTarget == null || followPausedByGesture) return@LaunchedEffect
        if (followAnimationDurationMs == 0) {
            // Live coordinates are already interpolated alongside the runner marker.
            // Only a focus/recenter transition needs its own camera interpolation.
            val start = camera.position
            if (start != followTarget?.cameraPosition(start)) {
                animate(0f, 1f, animationSpec = tween(LIVE_MAP_MOTION_MS, easing = LinearEasing)) { fraction, _ ->
                    followTarget?.cameraPosition(camera.position)?.let { target ->
                        camera.move(CameraUpdateFactory.newCameraPosition(interpolateCameraPosition(start, target, fraction)))
                    }
                }
            }
            snapshotFlow { followTarget }.collect { target ->
                target?.let { camera.move(CameraUpdateFactory.newCameraPosition(it.cameraPosition(camera.position))) }
            }
        } else {
            snapshotFlow { followTarget }.collectLatest { target ->
                target?.let {
                    camera.animate(CameraUpdateFactory.newCameraPosition(it.cameraPosition(camera.position)), followAnimationDurationMs)
                }
            }
        }
    }
    LaunchedEffect(selectedMarker?.id, mapLoaded, followCoordinate != null, focusInitialSelection, recenterRequest) {
        if (!mapLoaded || followCoordinate != null) return@LaunchedEffect
        selectedMarker?.let { marker ->
            if (didFocusSelectedMarker || focusInitialSelection) {
                camera.animate(CameraUpdateFactory.newLatLng(LatLng(marker.coordinate.latitude, marker.coordinate.longitude)))
            }
            didFocusSelectedMarker = true
        }
    }
    val routeAction = LocalPlainstrideThemeColors.current.action
    val routeActionInk = LocalPlainstrideThemeColors.current.actionForeground
    val routeDensity = androidx.compose.ui.platform.LocalDensity.current.density
    val directionSamples = remember(points, launchRouteStyle) {
        if (launchRouteStyle) launchDirectionSamples(points) else emptyList()
    }
    val directionIcon = remember(context, routeAction, mapLoaded, launchRouteStyle, routeDensity) {
        if (mapLoaded && launchRouteStyle) launchDirectionIcon(context, routeAction) else null
    }
    val visibleDirections by remember(directionSamples, camera, routeDensity, launchMapSize) {
        derivedStateOf {
            // Reading position refreshes projection after pan/zoom/rotation without changing camera ownership.
            camera.position
            val projection = camera.projection
            if (projection == null) emptyList() else buildList {
                val endpoints = listOfNotNull(points.firstOrNull(), points.lastOrNull()).map {
                    projection.toScreenLocation(LatLng(it.latitude, it.longitude))
                }
                val accepted = mutableListOf<android.graphics.Point>()
                directionSamples.forEach { sample ->
                    val tip = projection.toScreenLocation(LatLng(sample.tip.latitude, sample.tip.longitude))
                    val behind = projection.toScreenLocation(LatLng(sample.behind.latitude, sample.behind.longitude))
                    fun separated(point: android.graphics.Point, minimum: Float) =
                        kotlin.math.hypot((point.x - tip.x).toDouble(), (point.y - tip.y).toDouble()) >= minimum * routeDensity
                    if (accepted.size < 12 && tip.x >= 12*routeDensity && tip.x <= launchMapSize.width-12*routeDensity &&
                        tip.y >= 12*routeDensity && tip.y <= launchMapSize.height-12*routeDensity &&
                        kotlin.math.hypot((tip.x-behind.x).toDouble(), (tip.y-behind.y).toDouble()) > .1*routeDensity &&
                        endpoints.all { separated(it, 30f) } && accepted.all { separated(it, 70f) }) {
                        val rotation = Math.toDegrees(kotlin.math.atan2((tip.x-behind.x).toDouble(), (behind.y-tip.y).toDouble())).toFloat()
                        add(sample.tip to rotation)
                        accepted.add(tip)
                    }
                }
            }
        }
    }
    val mapBackground = MaterialTheme.colorScheme.background
    Box(modifier.clipToBounds().background(mapBackground)) {
    GoogleMap(
        modifier = Modifier.fillMaxSize().onSizeChanged { launchMapSize = it }.semantics { contentDescription = description },
        cameraPositionState = camera,
        mapColorScheme = mapColorScheme,
        googleMapOptionsFactory = {
            GoogleMapOptions().mapColorScheme(mapColorScheme.value).backgroundColor(mapBackground.toArgb())
        },
        locationSource = suppliedSource.takeIf { useSuppliedUserLocation },
        properties = MapProperties(
            isMyLocationEnabled = showUserLocation && preciseLocationGranted,
            mapStyleOptions = mapStyle,
        ),
        onMapClick = { onMapClick?.invoke(MapCoordinate(it.latitude, it.longitude)) },
        onMapLoaded = { mapLoaded = true; onMapLoadedCallback?.invoke() },
        contentPadding = PaddingValues(top = topContentPadding, bottom = bottomContentPadding),
        uiSettings = MapUiSettings(
            compassEnabled = interactive,
            indoorLevelPickerEnabled = interactive,
            mapToolbarEnabled = interactive,
            myLocationButtonEnabled = interactive && showUserLocation && preciseLocationGranted &&
                suppliedLocationRecenterRequest == null,
            rotationGesturesEnabled = interactive,
            scrollGesturesEnabled = interactive,
            scrollGesturesEnabledDuringRotateOrZoom = interactive,
            tiltGesturesEnabled = interactive,
            zoomControlsEnabled = false,
            zoomGesturesEnabled = interactive,
        ),
    ) {
        if (points.size > 1) {
            if (routeSegments.isEmpty()) {
                val latLngs = remember(points) {
                    (points as? ProjectedMapCoordinates)?.latLngs ?: points.map { LatLng(it.latitude, it.longitude) }
                }
                Polyline(points = latLngs, color = if (launchRouteStyle) Color.White.copy(alpha = .9f) else Color.Black.copy(alpha = 0.18f),
                    width = if (launchRouteStyle) 8f * routeDensity else 20f, zIndex = 1f,
                    startCap = if (launchRouteStyle) com.google.android.gms.maps.model.RoundCap() else com.google.android.gms.maps.model.ButtCap(),
                    endCap = if (launchRouteStyle) com.google.android.gms.maps.model.RoundCap() else com.google.android.gms.maps.model.ButtCap())
                Polyline(points = latLngs, color = if (launchRouteStyle) routeAction else MaterialTheme.colorScheme.primary,
                    width = if (launchRouteStyle) 5f * routeDensity else 12f, zIndex = 2f,
                    startCap = if (launchRouteStyle) com.google.android.gms.maps.model.RoundCap() else com.google.android.gms.maps.model.ButtCap(),
                    endCap = if (launchRouteStyle) com.google.android.gms.maps.model.RoundCap() else com.google.android.gms.maps.model.ButtCap())
            } else {
                routeSegments.filter { it.points.size > 1 }.forEach { segment ->
                    val segmentPoints = remember(segment.points) {
                        (segment.points as? ProjectedMapCoordinates)?.latLngs ?: segment.points.map { LatLng(it.latitude, it.longitude) }
                    }
                    Polyline(points = segmentPoints, color = segment.casingColor ?: Color.Black.copy(alpha = 0.18f), width = segment.casingWidth, zIndex = segment.zIndex - .1f)
                    Polyline(
                        points = segmentPoints,
                        color = segment.color,
                        clickable = onRouteClick != null && segment.id != null,
                        onClick = { segment.id?.let { onRouteClick?.invoke(it) } },
                        width = segment.width,
                        zIndex = segment.zIndex,
                    )
                }
            }
        }
        if (launchRouteStyle && directionIcon != null) {
            visibleDirections.forEach { (coordinate, rotation) ->
                Marker(state = rememberUpdatedMarkerState(LatLng(coordinate.latitude, coordinate.longitude)),
                    icon = directionIcon, anchor = Offset(.5f, .5f), rotation = rotation, zIndex = 3f,
                    onClick = { true })
            }
        }
        if (showEndpointMarkers && launchRouteStyle && mapLoaded) {
            val start = points.firstOrNull()
            val finish = points.lastOrNull()
            val loop = start != null && finish != null && distanceMeters(start, finish) <= 20
            val finishIcon = remember(context, routeAction, routeActionInk, routeDensity) { launchEndpointIcon(context, routeAction, routeActionInk, false) }
            val startIcon = remember(context, routeDensity) {
                // design-system-allow: semantic green marks the route start, matching the iOS route map.
                launchEndpointIcon(context, Color(0xFF34C759), Color.White, true)
            }
            if (start != null && !loop) Marker(state = rememberUpdatedMarkerState(LatLng(start.latitude, start.longitude)),
                title = stringResource(R.string.route_start), icon = startIcon, anchor = Offset(.5f,.5f), zIndex = 4f)
            val finishCoordinate = if (loop) start else finish
            if (finishCoordinate != null) Marker(state = rememberUpdatedMarkerState(LatLng(finishCoordinate.latitude, finishCoordinate.longitude)),
                title = stringResource(if (loop) R.string.route_start_and_finish else R.string.route_finish), icon = finishIcon, anchor = Offset(.5f,.5f), zIndex = 4f)
        } else if (showEndpointMarkers) {
            points.firstOrNull()?.let { Marker(state = rememberUpdatedMarkerState(LatLng(it.latitude, it.longitude)), title = stringResource(R.string.route_start)) }
            points.lastOrNull()?.takeIf { points.size > 1 }?.let { Marker(state = rememberUpdatedMarkerState(LatLng(it.latitude, it.longitude)), title = stringResource(R.string.route_finish)) }
        }
        markers.filterNot { it.directDrag }.forEach { marker ->
            key(marker.id) {
                val markerPosition = remember(marker.id) {
                    MarkerState(LatLng(marker.coordinate.latitude, marker.coordinate.longitude))
                }
                val dragStarted by rememberUpdatedState(onMarkerDragStarted)
                val dragEnded by rememberUpdatedState(onMarkerDragEnd)
                LaunchedEffect(marker.id, marker.draggable) {
                    if (marker.draggable) {
                        var wasDragging = false
                        snapshotFlow { markerPosition.isDragging }.collect { dragging ->
                            if (dragging && !wasDragging) dragStarted?.invoke(marker.id)
                            if (!dragging && wasDragging) dragEnded?.invoke(marker.id, MapCoordinate(markerPosition.position.latitude, markerPosition.position.longitude))
                            wasDragging = dragging
                        }
                    }
                }
                LaunchedEffect(marker.id, marker.coordinate, marker.animatePosition) {
                    val target = LatLng(marker.coordinate.latitude, marker.coordinate.longitude)
                    if (!marker.animatePosition) {
                        markerPosition.position = target
                    } else {
                        val start = markerPosition.position
                        val startedAt = SystemClock.uptimeMillis()
                        val durationMs = 900L
                        while (true) {
                            val progress = ((SystemClock.uptimeMillis() - startedAt).toFloat() / durationMs).coerceIn(0f, 1f)
                            markerPosition.position = LatLng(
                                start.latitude + (target.latitude - start.latitude) * progress,
                                start.longitude + (target.longitude - start.longitude) * progress,
                            )
                            if (progress >= 1f) break
                            delay(16)
                        }
                    }
                }
                if (marker.animatedRunner) {
                    val motionEnabled = remember(context) { systemMotionEnabled(context) }
                    val tint = MaterialTheme.colorScheme.primary
                    val figureColor = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.84f)
                    val runnerFrames = remember(context, tint, figureColor, mapLoaded) {
                        if (mapLoaded) createRunnerFrameIcons(context, tint, figureColor) else emptyList()
                    }
                    val isMoving = motionEnabled && marker.runnerMoving
                    var phase by remember(marker.id) { mutableFloatStateOf(0f) }
                    LaunchedEffect(marker.id, isMoving) {
                        if (!isMoving) {
                            phase = 0f
                            return@LaunchedEffect
                        }
                        val startedAt = SystemClock.uptimeMillis()
                        while (true) {
                            phase = ((SystemClock.uptimeMillis() - startedAt) % RUNNER_STRIDE_CYCLE_MS).toFloat() / RUNNER_STRIDE_CYCLE_MS
                            delay(RUNNER_FRAME_INTERVAL_MS)
                        }
                    }
                    val frame = if (isMoving) (phase * RUNNER_ANIMATION_FRAMES).toInt() else 0
                    Marker(
                        state = markerPosition,
                        draggable = marker.draggable && onMarkerDragEnd != null,
                        title = marker.title,
                        alpha = marker.alpha,
                        icon = runnerFrames.getOrNull(frame) ?: BitmapDescriptorFactory.defaultMarker(BitmapDescriptorFactory.HUE_AZURE),
                        rotation = marker.rotationDegrees,
                        anchor = Offset(0.5f, 0.5f),
                        zIndex = if (marker.selected) 4f else 3f,
                        onClick = { onMarkerClick?.invoke(marker.id); true },
                    )
                } else {
                    // Keep descriptor identity stable across live-pose recompositions:
                    // repeated setIcon calls reload the SDK texture and flash the pin.
                    val numberSurface = MaterialTheme.colorScheme.surface
                    val numberInk = MaterialTheme.colorScheme.onSurface
                    val icon = remember(context, marker.icon, marker.selected, marker.id, marker.participantInitials, marker.alpha, marker.pinColor, marker.number, numberSurface, numberInk) {
                        marker.icon ?: marker.number?.let { number -> plannerNumberIcon(context, number, (marker.pinColor ?: numberInk).toArgb(), numberSurface.toArgb(), numberInk.toArgb()) } ?: marker.participantInitials?.let {
                            createParticipantPinIcon(context, marker.id, it, marker.alpha, marker.pinColor)
                        } ?: BitmapDescriptorFactory.defaultMarker(
                            if (marker.selected) BitmapDescriptorFactory.HUE_ORANGE else BitmapDescriptorFactory.HUE_AZURE,
                        )
                    }
                    LaunchedEffect(marker.showInfoWindow) {
                        if (marker.showInfoWindow) markerPosition.showInfoWindow() else markerPosition.hideInfoWindow()
                    }
                    Marker(
                        state = markerPosition,
                        draggable = marker.draggable && onMarkerDragEnd != null,
                        title = marker.title,
                        alpha = if (marker.participantInitials != null) 1f else marker.alpha,
                        icon = icon,
                        anchor = if (marker.participantInitials != null) Offset(0.5f, 0.5f) else marker.anchor,
                        zIndex = if (marker.selected) 4f else 3f,
                        onClick = { onMarkerClick?.invoke(marker.id); true },
                    )
                }
            }
        }
    }
    markers.filter { it.directDrag }.forEach { marker ->
        key(marker.id) {
            DirectDragMapPin(marker, camera, mapLoaded, interactive,
                onMarkerClick, onMarkerDragStarted, onMarkerDragEnd, onMarkerDragCancelled)
        }
    }
    }
}

/** Expand southward at the fit scale so route overlays do not also lift native attribution. */
internal fun routeFramingBounds(
    bounds: LatLngBounds,
    viewport: IntSize,
    topPadding: Double,
    nativeBottomPadding: Double,
    routeBottomPadding: Double,
    edgePadding: Double,
): LatLngBounds {
    val extraBottom = routeBottomPadding - nativeBottomPadding
    val usableWidth = viewport.width - 2 * edgePadding
    val usableHeight = viewport.height - topPadding - routeBottomPadding - 2 * edgePadding
    // A fully occluded/tiny viewport has no meaningful unobstructed fit region.
    if (extraBottom <= 0 || usableWidth <= 0 || usableHeight <= 0) return bounds
    fun mercatorY(latitude: Double): Double {
        val sine = kotlin.math.sin(Math.toRadians(latitude.coerceIn(-85.05112878, 85.05112878)))
        return .5 - kotlin.math.ln((1 + sine) / (1 - sine)) / (4 * Math.PI)
    }
    val north = mercatorY(bounds.northeast.latitude)
    val south = mercatorY(bounds.southwest.latitude)
    val longitudeSpan = (bounds.northeast.longitude - bounds.southwest.longitude + 360) % 360 / 360
    val scale = maxOf(longitudeSpan / usableWidth, (south - north) / usableHeight)
    val expandedSouth = (south + extraBottom * scale).coerceAtMost(1.0)
    val southLatitude = minOf(bounds.southwest.latitude,
        Math.toDegrees(kotlin.math.atan(kotlin.math.sinh(Math.PI * (1 - 2 * expandedSouth)))))
    return LatLngBounds(LatLng(southLatitude, bounds.southwest.longitude), bounds.northeast)
}

/** A screen-space draft owns drag frames; only release reaches the feature's intent owner. */
@Composable private fun DirectDragMapPin(
    marker: MapRouteMarker, camera: CameraPositionState, loaded: Boolean, interactive: Boolean,
    onClick: ((String) -> Unit)?, onStarted: ((String) -> Unit)?,
    onEnded: ((String, MapCoordinate) -> Unit)?, onCancelled: ((String) -> Unit)?,
) {
    var dragOrigin by remember { mutableStateOf<Offset?>(null) }
    var dragCoordinate by remember { mutableStateOf(marker.coordinate) }
    var translation by remember { mutableStateOf(Offset.Zero) }
    val currentMarker by rememberUpdatedState(marker)
    val started by rememberUpdatedState(onStarted)
    val ended by rememberUpdatedState(onEnded)
    val cancelled by rememberUpdatedState(onCancelled)
    DisposableEffect(marker.id) {
        onDispose { if (dragOrigin != null) cancelled?.invoke(marker.id) }
    }
    val position = run {
        camera.position // Refresh projection when the map moves, without moving the camera.
        if (!loaded) null else dragOrigin?.plus(translation) ?: camera.projection
            ?.toScreenLocation(LatLng(marker.coordinate.latitude, marker.coordinate.longitude))
            ?.let { Offset(it.x.toFloat(), it.y.toFloat()) }
    } ?: return
    val halfSize = with(androidx.compose.ui.platform.LocalDensity.current) { 24.dp.toPx() }
    Surface(
        modifier = Modifier.offset { IntOffset((position.x-halfSize).roundToInt(), (position.y-halfSize).roundToInt()) }
            .size(48.dp)
            .semantics { contentDescription = listOfNotNull(marker.title, marker.dragHint).joinToString(". ") }
            .pointerInput(marker.id, marker.draggable, interactive) {
                if (marker.draggable && interactive) detectDragGestures(
                    orientationLock = null,
                    onDragStart = { down, change, overSlop ->
                        camera.projection?.toScreenLocation(LatLng(currentMarker.coordinate.latitude, currentMarker.coordinate.longitude))?.let {
                            dragOrigin = Offset(it.x.toFloat(), it.y.toFloat()); dragCoordinate = currentMarker.coordinate
                            // Include movement up to touch slop; the first onDrag adds overSlop.
                            translation = change.position - down.position - overSlop
                            started?.invoke(marker.id)
                        }
                    },
                    onDrag = { change, amount ->
                        if (dragOrigin != null) { change.consume(); translation += amount }
                    },
                    onDragEnd = { change ->
                        translation += change.positionChange()
                        val unchanged = translation.getDistance() <= 1f
                        val target = dragOrigin?.plus(translation)?.let { camera.projection?.fromScreenLocation(android.graphics.Point(it.x.roundToInt(), it.y.roundToInt())) }
                        dragOrigin = null; translation = Offset.Zero
                        if (unchanged) ended?.invoke(marker.id, dragCoordinate)
                        else if (target != null) ended?.invoke(marker.id, MapCoordinate(target.latitude, target.longitude))
                        else cancelled?.invoke(marker.id)
                    },
                    onDragCancel = { dragOrigin = null; translation = Offset.Zero; cancelled?.invoke(marker.id) },
                )
            }
            .clickable(enabled = interactive && marker.draggable) { onClick?.invoke(marker.id) },
        shape = CircleShape, color = MaterialTheme.colorScheme.surface, contentColor = MaterialTheme.colorScheme.onSurface,
        shadowElevation = 3.dp,
    ) { Box(contentAlignment = Alignment.Center) { Icon(Icons.Outlined.LocationOn, null, Modifier.size(32.dp)) } }
}

/** Shared live-route map configuration for local recording and remote follower location sources. */
@Composable
fun PlainstrideLiveRouteMap(
    recordedRoute: List<MapCoordinate>,
    runnerLocation: MapCoordinate?,
    modifier: Modifier = Modifier,
    plannedRoute: List<MapCoordinate> = emptyList(),
    recordedRouteSegments: List<MapRouteSegment> = emptyList(),
    followRunner: Boolean = true,
    rotateWithRunner: Boolean = true,
    showRunnerMascot: Boolean = true,
    runnerMoving: Boolean = true,
    showUserLocation: Boolean = false,
    showEndpointMarkers: Boolean = false,
    interactive: Boolean = true,
    zoom: Float = 16f,
    bottomContentPadding: Dp = 0.dp,
    additionalMarkers: List<MapRouteMarker> = emptyList(),
    onAdditionalMarkerClick: ((String) -> Unit)? = null,
    recenterRequest: Int = 0,
    resumeFollowAfterGesture: Boolean = true,
    deferUntilInitialCameraCoordinate: Boolean = false,
    initialCameraSnapshot: MapCameraSnapshot? = null,
) {
    var mapReady by remember { mutableStateOf(false) }
    val bearing = remember(recordedRoute, rotateWithRunner) {
        if (rotateWithRunner) routeBearing(recordedRoute) else null
    }
    val pose = rememberLiveMapPose(runnerLocation, bearing)
    val selectedParticipant = additionalMarkers.firstOrNull { it.selected }
    val participantPose = key(selectedParticipant?.id) {
        rememberLiveMapPose(selectedParticipant?.coordinate, null)
    }
    val cameraPose = if (followRunner) pose else participantPose
    val routeColor = MaterialTheme.colorScheme.primary
    val segments = remember(plannedRoute, recordedRoute, recordedRouteSegments, routeColor) {
        buildList {
            if (plannedRoute.size > 1) add(MapRouteSegment(plannedRoute, Color(0xFFFF5200)))
            if (recordedRouteSegments.isNotEmpty()) addAll(recordedRouteSegments)
            else if (recordedRoute.size > 1) add(MapRouteSegment(recordedRoute, routeColor))
        }
    }
    val mapPoints = when {
        recordedRoute.isNotEmpty() -> recordedRoute
        plannedRoute.isNotEmpty() -> plannedRoute
        else -> listOfNotNull(runnerLocation)
    }
    val runnerMarker = if (pose != null && (!showRunnerMascot || mapReady)) {
        listOf(
            MapRouteMarker(
                id = "live-runner",
                coordinate = pose.coordinate,
                title = stringResource(R.string.route_map_runner),
                selected = additionalMarkers.none { it.selected },
                animatedRunner = showRunnerMascot,
                runnerMoving = runnerMoving,
                rotationDegrees = pose.bearing ?: 0f,
            ),
        )
    } else emptyList()
    PlainstrideRouteMap(
        points = mapPoints,
        modifier = modifier,
        showUserLocation = showUserLocation && !showRunnerMascot,
        preciseLocationGranted = showUserLocation && !showRunnerMascot,
        interactive = interactive,
        showEndpointMarkers = false,
        routeSegments = segments,
        markers = runnerMarker + additionalMarkers.map { marker ->
            if (marker.id == selectedParticipant?.id && participantPose != null) {
                marker.copy(coordinate = participantPose.coordinate, animatePosition = false)
            } else marker
        } + if (showEndpointMarkers) buildList {
            plannedRoute.firstOrNull()?.let { add(MapRouteMarker("planned-start", it, stringResource(R.string.route_start))) }
            plannedRoute.lastOrNull()?.takeIf { plannedRoute.size > 1 }?.let { add(MapRouteMarker("planned-finish", it, stringResource(R.string.route_finish))) }
        } else emptyList(),
        onMarkerClick = { id ->
            if (id == "live-runner" || additionalMarkers.any { it.id == id }) onAdditionalMarkerClick?.invoke(id)
        },
        focusInitialSelection = true,
        bottomContentPadding = bottomContentPadding,
        fitRouteOnChange = false,
        followCoordinate = cameraPose?.coordinate,
        initialCameraCoordinate = if (followRunner) runnerLocation else selectedParticipant?.coordinate,
        initialCameraSnapshot = initialCameraSnapshot,
        deferUntilInitialCameraCoordinate = deferUntilInitialCameraCoordinate,
        followAnimationDurationMs = 0,
        followBearingDegrees = cameraPose?.bearing,
        followTiltDegrees = cameraPose?.tilt ?: 0f,
        followZoom = zoom,
        resumeFollowAfterGesture = resumeFollowAfterGesture,
        recenterRequest = recenterRequest,
        onMapLoadedCallback = { mapReady = true },
    )
}

private const val LIVE_MAP_MOTION_MS = 900

private data class LiveMapPose(val coordinate: MapCoordinate, val bearing: Float?, val tilt: Float = if (bearing == null) 0f else 45f)

/** One frame clock for the runner and camera; new fixes resume from the displayed pose. */
@Composable
private fun rememberLiveMapPose(coordinate: MapCoordinate?, bearing: Float?): LiveMapPose? {
    var pose by remember { mutableStateOf(coordinate?.let { LiveMapPose(it, bearing) }) }
    LaunchedEffect(coordinate, bearing) {
        val target = coordinate?.let { LiveMapPose(it, bearing) }
        val start = pose
        if (start == null || target == null) {
            pose = target
        } else {
            animate(0f, 1f, animationSpec = tween(LIVE_MAP_MOTION_MS, easing = LinearEasing)) { fraction, _ ->
                pose = LiveMapPose(
                    interpolateCoordinate(start.coordinate, target.coordinate, fraction),
                    target.bearing?.let { interpolateBearing(start.bearing ?: 0f, it, fraction) },
                    start.tilt + (target.tilt - start.tilt) * fraction,
                )
            }
        }
    }
    return pose
}

private data class MapFollowTarget(val coordinate: MapCoordinate, val bearing: Float?, val tilt: Float, val zoom: Float) {
    fun cameraPosition(current: CameraPosition): CameraPosition = CameraPosition.Builder()
        .target(LatLng(coordinate.latitude, coordinate.longitude))
        .zoom(zoom)
        .bearing(bearing ?: current.bearing)
        .tilt(if (bearing == null) current.tilt else tilt)
        .build()
}

private fun interpolateBearing(start: Float, end: Float, fraction: Float): Float {
    val delta = (end - start + 540f) % 360f - 180f
    return (start + delta * fraction + 360f) % 360f
}

private fun interpolateCoordinate(start: MapCoordinate, end: MapCoordinate, fraction: Float): MapCoordinate {
    if (fraction >= 1f) return end
    val longitudeDelta = (end.longitude - start.longitude + 540.0) % 360.0 - 180.0
    return MapCoordinate(
        start.latitude + (end.latitude - start.latitude) * fraction,
        (start.longitude + longitudeDelta * fraction + 540.0) % 360.0 - 180.0,
    )
}

private fun interpolateCameraPosition(start: CameraPosition, end: CameraPosition, fraction: Float): CameraPosition {
    val coordinate = interpolateCoordinate(
        MapCoordinate(start.target.latitude, start.target.longitude),
        MapCoordinate(end.target.latitude, end.target.longitude),
        fraction,
    )
    return CameraPosition.Builder()
        .target(LatLng(coordinate.latitude, coordinate.longitude))
        .bearing(interpolateBearing(start.bearing, end.bearing, fraction))
        .tilt(start.tilt + (end.tilt - start.tilt) * fraction)
        .zoom(start.zoom + (end.zoom - start.zoom) * fraction)
        .build()
}

/** iOS LiveGroupParticipantPin: 34dp initials circle, white ring, and a soft shadow. */
private fun createParticipantPinIcon(context: Context, id: String, initials: String, fillAlpha: Float, pinColor: Color? = null): BitmapDescriptor {
    val density = context.resources.displayMetrics.density
    val size = (46f * density).toInt().coerceAtLeast(1)
    val center = size / 2f
    val radius = 17f * density
    val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bitmap)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    val palette = intArrayOf(0xFF007AFF.toInt(), 0xFF34C759.toInt(), 0xFFAF52DE.toInt(), 0xFFFF2D55.toInt(), 0xFF30B0C7.toInt())
    // Swift's hash is randomized per process; use a stable Android assignment from the same palette.
    paint.color = pinColor?.toArgb() ?: palette[Math.floorMod(id.hashCode(), palette.size)]
    paint.alpha = (fillAlpha.coerceIn(0f, 1f) * 255).toInt()
    paint.setShadowLayer(4f * density, 0f, 0f, 0x55000000)
    canvas.drawCircle(center, center, radius, paint)
    paint.clearShadowLayer()
    paint.color = android.graphics.Color.WHITE
    paint.alpha = 255
    paint.style = Paint.Style.STROKE
    paint.strokeWidth = 3f * density
    canvas.drawCircle(center, center, radius - 1.5f * density, paint)
    paint.style = Paint.Style.FILL
    if(pinColor!=null)paint.color=if(pinColor.luminance()>.5f)android.graphics.Color.BLACK else android.graphics.Color.WHITE
    paint.typeface = android.graphics.Typeface.create("sans-serif-black", android.graphics.Typeface.BOLD)
    paint.textSize = 12f * density
    paint.textAlign = Paint.Align.CENTER
    val maxWidth = 27f * density
    val width = paint.measureText(initials)
    if (width > maxWidth) paint.textSize *= maxWidth / width
    val baseline = center - (paint.ascent() + paint.descent()) / 2f
    canvas.drawText(initials, center, baseline, paint)
    return BitmapDescriptorFactory.fromBitmap(bitmap)
}

private fun createRunnerFrameIcons(context: Context, tint: Color, figureColor: Color): List<BitmapDescriptor> {
    val density = context.resources.displayMetrics.density
    val size = (32f * density).toInt().coerceAtLeast(1)
    val bodyColor = figureColor.toArgb()
    val tintColor = tint.toArgb()
    return List(RUNNER_ANIMATION_FRAMES) { frame ->
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = AndroidCanvas(bitmap)
        val scale = density
        val center = size / 2f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = android.graphics.Color.WHITE
        paint.alpha = 235
        canvas.drawCircle(center, center, 11.5f * scale, paint)

        val stride = kotlin.math.sin(2.0 * Math.PI * frame / RUNNER_ANIMATION_FRAMES).toFloat() * 38f
        fun point(x: Float, y: Float) = Offset(x * scale, y * scale)
        fun limb(start: Offset, angleDegrees: Float, lengthDp: Float, widthDp: Float, color: Int) {
            val angle = Math.toRadians(angleDegrees.toDouble())
            val endX = start.x + kotlin.math.sin(angle).toFloat() * lengthDp * scale
            val endY = start.y + kotlin.math.cos(angle).toFloat() * lengthDp * scale
            paint.color = color
            paint.alpha = android.graphics.Color.alpha(color)
            paint.style = Paint.Style.STROKE
            paint.strokeCap = Paint.Cap.ROUND
            paint.strokeWidth = widthDp * scale
            canvas.drawLine(start.x, start.y, endX, endY, paint)
        }

        limb(point(13f, 19f), -stride, 9f, 3f, bodyColor)
        limb(point(19f, 19f), stride, 9f, 3f, bodyColor)
        limb(point(12f, 13f), stride * 0.9f, 8f, 2.5f, bodyColor)
        limb(point(20f, 13f), -stride * 0.9f, 8f, 2.5f, bodyColor)

        paint.color = tintColor
        paint.alpha = android.graphics.Color.alpha(tintColor)
        paint.style = Paint.Style.STROKE
        paint.strokeCap = Paint.Cap.ROUND
        paint.strokeWidth = 8f * scale
        canvas.drawLine(16f * scale, 10f * scale, 16f * scale, 21f * scale, paint)

        paint.color = bodyColor
        paint.alpha = android.graphics.Color.alpha(bodyColor)
        paint.style = Paint.Style.FILL
        canvas.drawCircle(16f * scale, 7f * scale, 3.5f * scale, paint)

        paint.color = android.graphics.Color.WHITE
        paint.alpha = 255
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 1.2f * scale
        canvas.drawCircle(center, center, 11.5f * scale, paint)
        BitmapDescriptorFactory.fromBitmap(bitmap)
    }
}

private fun systemMotionEnabled(context: Context): Boolean = runCatching {
    Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) > 0f
}.getOrDefault(true)

private const val RUNNER_ANIMATION_FRAMES = 10
private const val RUNNER_STRIDE_CYCLE_MS = 606
private const val RUNNER_FRAME_INTERVAL_MS = 66L

private fun routeBearing(route: List<MapCoordinate>): Float? {
    val end = route.lastOrNull() ?: return null
    val startIndex = (route.lastIndex - 1 downTo 0).firstOrNull { distanceMeters(route[it], end) >= 3.0 } ?: return null
    val start = route[startIndex]
    val startLatitude = Math.toRadians(start.latitude)
    val endLatitude = Math.toRadians(end.latitude)
    val longitudeDelta = Math.toRadians(end.longitude - start.longitude)
    val y = kotlin.math.sin(longitudeDelta) * kotlin.math.cos(endLatitude)
    val x = kotlin.math.cos(startLatitude) * kotlin.math.sin(endLatitude) -
        kotlin.math.sin(startLatitude) * kotlin.math.cos(endLatitude) * kotlin.math.cos(longitudeDelta)
    return ((Math.toDegrees(kotlin.math.atan2(y, x)) + 360.0) % 360.0).toFloat()
}

private fun distanceMeters(a: MapCoordinate, b: MapCoordinate): Double {
    val lat1 = Math.toRadians(a.latitude)
    val lat2 = Math.toRadians(b.latitude)
    val deltaLat = lat2 - lat1
    val deltaLon = Math.toRadians(b.longitude - a.longitude)
    val haversine = kotlin.math.sin(deltaLat / 2).let { it * it } +
        kotlin.math.cos(lat1) * kotlin.math.cos(lat2) * kotlin.math.sin(deltaLon / 2).let { it * it }
    return 6_371_000.0 * 2.0 * kotlin.math.atan2(kotlin.math.sqrt(haversine), kotlin.math.sqrt(1.0 - haversine))
}


private data class LaunchDirectionSample(val tip: MapCoordinate, val behind: MapCoordinate)

/** Bounded, distance-spaced pool; screen projection suppresses crowded/endpoint arrows. */
private fun launchDirectionSamples(points: List<MapCoordinate>): List<LaunchDirectionSample> {
    if (points.size < 2 || points.any { !it.latitude.isFinite() || !it.longitude.isFinite() || it.latitude !in -90.0..90.0 || it.longitude !in -180.0..180.0 }) return emptyList()
    val segments = points.zipWithNext().map { (a,b) -> Triple(a,b,distanceMeters(a,b)) }.filter { it.third > .01 }
    val total = segments.sumOf { it.third }
    if (!total.isFinite() || total <= 0) return emptyList()
    var index = 0
    var traversed = 0.0
    return (1..128).map { number ->
        val target = total * number / 129
        while (index < segments.lastIndex && traversed + segments[index].third < target) {
            traversed += segments[index].third
            index++
        }
        val segment = segments[index]
        val fraction = ((target - traversed) / segment.third).coerceIn(0.0, 1.0).toFloat()
        LaunchDirectionSample(interpolateCoordinate(segment.first,segment.second,fraction),
            interpolateCoordinate(segment.first,segment.second,(fraction-.25f).coerceAtLeast(0f)))
    }
}

private fun launchDirectionIcon(context: Context, color: Color): BitmapDescriptor {
    val density = context.resources.displayMetrics.density
    val size = (20*density).toInt().coerceAtLeast(1)
    val bitmap = Bitmap.createBitmap(size,size,Bitmap.Config.ARGB_8888)
    val canvas = AndroidCanvas(bitmap)
    val path = android.graphics.Path().apply {
        moveTo(5*density,13*density); lineTo(10*density,7*density); lineTo(15*density,13*density)
    }
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style=Paint.Style.STROKE; strokeJoin=Paint.Join.ROUND; strokeCap=Paint.Cap.ROUND }
    paint.color=android.graphics.Color.WHITE; paint.strokeWidth=5*density
    canvas.drawPath(path,paint)
    paint.color=color.toArgb(); paint.strokeWidth=2.5f*density
    canvas.drawPath(path,paint)
    return BitmapDescriptorFactory.fromBitmap(bitmap)
}

private fun launchEndpointIcon(context: Context, color: Color, foreground: Color, start: Boolean): BitmapDescriptor {
    val density=context.resources.displayMetrics.density
    val size=(34*density).toInt().coerceAtLeast(1)
    val bitmap=Bitmap.createBitmap(size,size,Bitmap.Config.ARGB_8888)
    val canvas=AndroidCanvas(bitmap)
    val paint=Paint(Paint.ANTI_ALIAS_FLAG)
    paint.color=color.toArgb(); canvas.drawCircle(17*density,17*density,15*density,paint)
    paint.style=Paint.Style.STROKE; paint.strokeWidth=2*density; paint.color=android.graphics.Color.WHITE
    canvas.drawCircle(17*density,17*density,14*density,paint)
    paint.style=Paint.Style.FILL
    paint.color=foreground.toArgb()
    if (start) {
        // A runner glyph preserves the start meaning independently of color.
        paint.strokeWidth=2*density; paint.strokeCap=Paint.Cap.ROUND
        canvas.drawCircle(18*density,10*density,2*density,paint)
        canvas.drawLine(17*density,14*density,14*density,20*density,paint)
        canvas.drawLine(17*density,14*density,22*density,17*density,paint)
        canvas.drawLine(14*density,20*density,20*density,23*density,paint)
        canvas.drawLine(14*density,20*density,10*density,25*density,paint)
    } else {
        // Checkered finish stays distinct when start and finish coincide.
        for (row in 0..2) for (column in 0..3) if ((row+column)%2==0) {
            canvas.drawRect((11+column*3)*density,(11+row*3)*density,(14+column*3)*density,(14+row*3)*density,paint)
        }
        paint.strokeWidth=1.5f*density; canvas.drawLine(11*density,11*density,11*density,25*density,paint)
    }
    return BitmapDescriptorFactory.fromBitmap(bitmap)
}
