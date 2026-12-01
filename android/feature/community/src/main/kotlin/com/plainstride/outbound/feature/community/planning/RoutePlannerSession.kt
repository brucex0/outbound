package com.plainstride.outbound.feature.community.planning

import android.util.Log
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*

data class PlannerState(
    val activity: PlannerActivity, val targetDistanceM: Double?, val start: PlannerPlace? = null,
    val waypoints: List<PlannerPlace> = emptyList(), val lessClimbing: Boolean = false, val shape: String = "loop",
    val hybridEnabled: Boolean = false, val enrichmentEnabled: Boolean = false, val capabilitiesReady: Boolean = false,
    val nearbyTrails: List<PlannerTrail> = emptyList(), val loadingTrails: Boolean = false,
    val nearbyPlaces: List<PlannerPlace> = emptyList(), val loadingPlaces: Boolean = false,
    val nextPageToken: String? = null, val continuationExhausted: Boolean = false,
    val candidates: List<PlannerCandidate> = emptyList(), val selected: PlannerCandidate? = null,
    val searchEmpty: Boolean = false, val searchFailed: Boolean = false, val searchResults: List<PlannerPlace> = emptyList(), val searching: Boolean = false,
    val choosingStart: Boolean = false, val locationUnavailable: Boolean = false, val busy: Boolean = false, val locating: Boolean = false, val accepting: Boolean = false,
    val rateLimited: Boolean = false, val resultsCurrent: Boolean = false, val generationUnavailable: Boolean = false, val completed: Boolean = false, val explicitPreview: Boolean = false, val reverse: Boolean = false,
    val message: PlannerMessage? = null,
)
enum class PlannerMessage { FAILED, LOCATION_UNAVAILABLE, NO_PLACES, INVALID_DISTANCE, SAVE_FAILED, CACHED_FALLBACK, RATE_LIMITED }

/** Intent and account revisions guard every asynchronous result and canonical acceptance. */
class RoutePlannerSession(
    private val accountId: String, activity: PlannerActivity, initialDistanceM: Double?,
    private val services: PlannerServices, private val scope: CoroutineScope, initialAccepted: AcceptedPlannerRoute? = null,
) {
    private val initialReverse = initialAccepted?.reverse == true
    private val restoredCanonical = initialAccepted?.takeIf { it.accountId == accountId }?.candidate?.takeIf { it.points.size >= 2 && it.points.all { point -> point.valid } }
    private val restored = restoredCanonical?.let { if (initialAccepted?.reverse == true) it.copy(points = it.points.reversed(), elevationGainM = it.elevationLossM, elevationLossM = it.elevationGainM) else it }
    private val restoredTarget = initialAccepted?.plannerTargetDistanceM?.takeIf { restored != null && it.isFinite() && it in 1000.0..50000.0 }
    private val mutable = MutableStateFlow(PlannerState(activity, restoredTarget ?: initialDistanceM,
        start = restored?.let { PlannerPlace(it.points.first(), it.name) },
        candidates = listOfNotNull(restored), selected = restored, resultsCurrent = restored != null, completed = restored != null, explicitPreview = restored != null, reverse = initialAccepted?.reverse == true))
    val state: StateFlow<PlannerState> = mutable.asStateFlow()
    private val accountCurrent = services.accountGuard(accountId)
    private var active = true
    private var visible = true
    private var locationAttempted = false
    private var capabilitiesJob: Job? = null
    private var placesJob: Job? = null
    private var trailsJob: Job? = null
    val current get() = active && accountCurrent()
    private var revision = 0L
    private var job: Job? = null
    private var retainedCandidatesUsable = false
    private var searchJob: Job? = null
    private var searchRevision = 0L
    private var seed = kotlin.random.Random.nextInt(1, 1000000)
    init {
        services.event("opened", activity)
        if (restored != null) services.event("restored", activity, restored.source)
        if (restoredTarget != null) services.event("distance_restored", activity)
        loadCapabilities()
    }
    private fun loadCapabilities() {
        val restoreRevision = revision
        capabilitiesJob = scope.launch {
            try {
                val hybrid = services.hybridEnabled(accountId)
                val enriched = services.enrichmentEnabled(accountId)
                if (current && visible) {
                    if (restoredCanonical?.source == PlannerSource.GENERATED && valid(restoreRevision)) {
                        restoreSuggestions(restoreRevision, hybrid, enriched)
                    }
                    if (!current || !visible) return@launch
                    mutable.value = state.value.copy(hybridEnabled = hybrid, enrichmentEnabled = enriched, capabilitiesReady = true)
                    services.event(if (enriched) "enrichment_enabled" else "provider_only", state.value.activity)
                }
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) {
                diagnostic("capabilities", error)
                if (current && visible) mutable.value = state.value.copy(capabilitiesReady = true)
            }
        }
    }
    /** Restore only a fresh cache context; never generate or re-adopt on reopen. */
    private suspend fun restoreSuggestions(token: Long, hybrid: Boolean, enriched: Boolean) {
        val selected = restoredCanonical ?: return
        val target = state.value.targetDistanceM ?: run { event("selected_only"); return }
        try {
            val context = services.restoredSuggestions(accountId, selected, target, hybrid, enriched)
            if (!valid(token)) return
            if (context == null) { event("selected_only"); return }
            val request = context.request
            val alternatives = withContext(Dispatchers.Default) {
                rankPlannerCandidates(context.candidates.filter {
                    it.id.removePrefix("generated:") != selected.id.removePrefix("generated:") &&
                        !sameCorridor(it.points, selected.points)
                }, request).take(2)
            }
            if (!valid(token)) return
            mutable.value = state.value.copy(
                start = PlannerPlace(request.start), waypoints = request.waypoints.map { PlannerPlace(it) },
                lessClimbing = request.lessClimbing, shape = request.shape,
                candidates = listOfNotNull(restored) + alternatives,
            )
            event(if (alternatives.isEmpty()) "selected_only" else "alternatives_restored")
        } catch (error: CancellationException) { throw error }
        catch (error: Exception) {
            diagnostic("cache_restore", error)
            if (valid(token)) { event("cache_error"); event("selected_only") }
        }
    }
    private fun invalidate(): Long { job?.cancel(); retainedCandidatesUsable = false; return ++revision }
    private fun valid(value: Long) = current && visible && value == revision
    private fun diagnostic(operation: String, error: Exception) { Log.w("PlainstridePlanner", "$operation failed type=${error.javaClass.simpleName}") }
    fun event(result: String) { services.event(result, state.value.activity) }
    fun edit(
        distance: Double? = state.value.targetDistanceM, start: PlannerPlace? = state.value.start,
        waypoints: List<PlannerPlace> = state.value.waypoints, lessClimbing: Boolean = state.value.lessClimbing, shape: String = state.value.shape,
    ) {
        val old = state.value
        if (distance == old.targetDistanceM && start == old.start && waypoints == old.waypoints && lessClimbing == old.lessClimbing && shape == old.shape) { mutable.value = old.copy(choosingStart = false); return }
        if (shape != old.shape) event(if (shape == "loop") "shape_loop" else "shape_outback")
        invalidate()
        mutable.value = old.copy(targetDistanceM = distance, start = start, waypoints = waypoints, lessClimbing = lessClimbing,
            shape = shape, nextPageToken = null, continuationExhausted = false, nearbyTrails = emptyList(),
            nearbyPlaces = emptyList(), loadingTrails = false, loadingPlaces = false, candidates = emptyList(),
            selected = null, busy = false, locating = false, accepting = false, message = null,
            resultsCurrent = false, rateLimited = false, generationUnavailable = false, completed = false, explicitPreview = false, reverse = false, locationUnavailable = false, choosingStart = false)
    }
    /** One atomic committed mutation; the screen owns disposable options drafts. */
    fun applyOptions(waypoints:List<PlannerPlace>,lessClimbing:Boolean,shape:String) {
        if(!current || waypoints.size>5 || waypoints.any { !it.coordinate.valid })return
        edit(waypoints=waypoints,lessClimbing=lessClimbing,shape=shape)
        event("options_applied");event("waypoint_count_${waypoints.size}")
    }
    fun search(query: String) {
        searchJob?.cancel(); val token = ++searchRevision
        mutable.value = state.value.copy(searchResults = emptyList(), searching = true, searchEmpty = false, searchFailed = false, message = null)
        searchJob = scope.launch {
            try {
                delay(300)
                val places = services.search(query)
                if (current && token == searchRevision) {
                    mutable.value = state.value.copy(searchResults = places, searching = false, searchEmpty = places.isEmpty())
                    event(if (places.isEmpty()) "search_empty" else "search_results")
                }
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) { diagnostic("search", error); if (current && token == searchRevision) { mutable.value = state.value.copy(searching = false, searchFailed = true); event("search_failure") } }
        }
    }
    fun clearSearch() { searchJob?.cancel(); searchRevision++; mutable.value = state.value.copy(searchResults = emptyList(), searching = false, searchEmpty = false, searchFailed = false) }
    fun beginChoosingStart() {
        // A map draft stops GPS/search, but leaves the committed intent's generation alive.
        if (state.value.locating) invalidate()
        clearSearch()
        mutable.value = state.value.copy(locating = false, choosingStart = true)
    }
    private var startDragActive = false
    fun cancelChoosingStart() {
        if (startDragActive) event("start_drag_cancelled")
        startDragActive = false
        mutable.value = state.value.copy(choosingStart = false)
    }
    fun locationDenied() { if (!current || !visible) return; locationAttempted = true; mutable.value = state.value.copy(locationUnavailable = true); event("location_unavailable") }
    fun beginStartDrag() {
        if (!current || state.value.accepting || startDragActive) return
        beginChoosingStart()
        startDragActive = true
        event("start_drag_started")
    }
    fun finishStartDrag(coordinate: PlannerCoordinate) {
        if (!startDragActive || !current || state.value.accepting) return
        startDragActive = false
        if (!coordinate.valid) { cancelChoosingStart(); return }
        event("start_drag_completed")
        // Keep a named start and its current results when the pin returns unchanged.
        if (coordinate == state.value.start?.coordinate) cancelChoosingStart()
        else edit(start = PlannerPlace(coordinate))
    }
    fun locate() {
        if (!current || !visible) return
        locationAttempted = true
        val token = invalidate()
        mutable.value = state.value.copy(busy = false, locating = true, message = null, locationUnavailable = false)
        job = scope.launch {
            try {
                val place = services.currentLocation()
                if (valid(token)) {
                    mutable.value = state.value.copy(locating = false)
                    if (place != null) { edit(start = place); event("location_success") }
                    else { mutable.value = state.value.copy(message = PlannerMessage.LOCATION_UNAVAILABLE, locationUnavailable = true); event("location_unavailable") }
                }
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) { diagnostic("location", error); if (valid(token)) mutable.value = state.value.copy(locating = false, message = PlannerMessage.LOCATION_UNAVAILABLE, locationUnavailable = true) }
        }
    }
    fun generate(reuseExisting: Boolean = false) {
        val value = state.value
        if (!current || !visible || value.accepting || value.choosingStart || !value.capabilitiesReady || value.activity == PlannerActivity.CYCLING) return
        if (!reuseExisting && value.hybridEnabled && value.completed && value.continuationExhausted) { event("exhausted"); return }
        val distance = value.targetDistanceM
        if (distance == null || !distance.isFinite() || distance !in 1000.0..50000.0) { mutable.value = value.copy(message = PlannerMessage.INVALID_DISTANCE); return }
        val start = value.start ?: return
        val request = PlannerRequest(start.coordinate, value.waypoints.map { it.coordinate }, distance, value.activity, value.lessClimbing,
            seed.also { seed = (seed + 1) % 1000001 }, value.shape, value.nextPageToken.takeUnless { reuseExisting }, value.enrichmentEnabled)
        val matching = value.candidates.filter { matchesPlannerIntent(it, request) }
        val token = invalidate()
        retainedCandidatesUsable = value.resultsCurrent && matching.isNotEmpty()
        mutable.value = value.copy(candidates = matching, selected = value.selected?.takeIf { selected -> matching.any { it.id == selected.id } } ?: matching.firstOrNull(), busy = true, message = null, explicitPreview = false, reverse = false, resultsCurrent = false)
        if (request.pageToken != null) event("continued")
        job = scope.launch {
            var fallback = value.candidates
            try {
                val cached = try { services.cachedSuggestions(accountId, request) }
                catch (error: CancellationException) { throw error }
                catch (error: Exception) { diagnostic("cache_read", error); event("cache_error"); emptyList() }
                if (!valid(token)) return@launch
                fallback = rankPlannerCandidates(cached + value.candidates, request).take(3)
                if (reuseExisting && fallback.isNotEmpty()) mutable.value = state.value.copy(candidates = fallback, selected = fallback.first(), resultsCurrent = true)
                if (!reuseExisting) event("cache_bypass")
                val result = services.candidates(accountId, request.copy(reuseExisting = reuseExisting, cachedCandidates = fallback)) { existing ->
                    if (valid(token) && reuseExisting && existing.isNotEmpty()) {
                        val ranked = rankPlannerCandidates(existing + fallback, request).take(3)
                        mutable.value = state.value.copy(candidates = ranked, selected = ranked.firstOrNull(), resultsCurrent = true)
                    }
                }
                if (!valid(token)) return@launch
                val ranked = rankPlannerCandidates(result.candidates + if (reuseExisting || result.generationUnavailable) fallback else emptyList(), request).take(3)
                mutable.value = state.value.copy(busy = false, candidates = ranked, selected = ranked.firstOrNull(), resultsCurrent = true,
                    generationUnavailable = result.generationUnavailable, rateLimited = result.rateLimited,
                    nextPageToken = if (result.generationUnavailable && !result.continuationExpired) value.nextPageToken else result.nextPageToken,
                    continuationExhausted = value.hybridEnabled && result.providerAttempted && (result.continuationExpired || !result.generationUnavailable && result.nextPageToken == null),
                    completed = true, message = if (result.generationUnavailable && ranked.isNotEmpty()) PlannerMessage.CACHED_FALLBACK else if (result.rateLimited) PlannerMessage.RATE_LIMITED else null)
                event(if (result.generationUnavailable) "failure" else if (ranked.isEmpty()) "empty" else "success")
                try { services.saveSuggestions(accountId, request, result.generatedCandidates) }
                catch (error: CancellationException) { throw error }
                catch (error: Exception) { diagnostic("cache_write", error); event("cache_error") }
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) {
                diagnostic("generation", error)
                if (valid(token)) {
                    mutable.value = state.value.copy(busy = false, candidates = fallback, selected = fallback.firstOrNull(), resultsCurrent = true, generationUnavailable = true,
                        message = if (fallback.isEmpty()) PlannerMessage.FAILED else PlannerMessage.CACHED_FALLBACK)
                    event("failure")
                }
            }
        }
    }
    fun loadPlaces() {
        val value = state.value; val start = value.start ?: return; val token = revision
        mutable.value = value.copy(loadingPlaces = true)
        placesJob?.cancel()
        placesJob = scope.launch {
            try { val places = services.nearbyPlaces(start.coordinate); if (valid(token)) mutable.value = state.value.copy(nearbyPlaces = places, loadingPlaces = false) }
            catch (error: CancellationException) { throw error }
            catch (error: Exception) { diagnostic("nearby_places", error); if (valid(token)) mutable.value = state.value.copy(loadingPlaces = false, message = PlannerMessage.FAILED) }
        }
    }
    fun loadNearbyTrails() {
        val value = state.value; val start = value.start ?: return; if (!value.enrichmentEnabled) return
        val token = revision
        mutable.value = value.copy(loadingTrails = true)
        event("trails_opened")
        trailsJob?.cancel()
        trailsJob = scope.launch {
            try { val trails = services.nearbyTrails(accountId, start.coordinate, value.activity); if (valid(token)) mutable.value = state.value.copy(nearbyTrails = trails, loadingTrails = false) }
            catch (error: CancellationException) { throw error }
            catch (error: Exception) { diagnostic("nearby_trails", error); if (valid(token)) { mutable.value = state.value.copy(loadingTrails = false, message = PlannerMessage.FAILED); event("trails_failed") } }
        }
    }
    fun adopt(trail: PlannerTrail, displayName: String) {
        if (!current || !state.value.enrichmentEnabled || trail.candidate.quality?.restricted == true || trail.candidate.points.size !in 3..100000 || trail.candidate.points.any { !it.valid }) return
        invalidate()
        val candidate = trail.candidate.copy(name = displayName, requestedStart = trail.candidate.points.first(), snappedStart = trail.candidate.points.first())
        mutable.value = state.value.copy(start = PlannerPlace(candidate.points.first(), displayName), targetDistanceM = candidate.distanceM,
            waypoints = emptyList(), candidates = listOf(candidate), selected = candidate, busy = false, locating = false,
            nearbyTrails = emptyList(), loadingTrails = false, completed = true, resultsCurrent = true, explicitPreview = true, reverse = false, nextPageToken = null, continuationExhausted = true)
        event("trail_adopted")
    }
    fun select(candidate: PlannerCandidate?) { if (!state.value.accepting) { mutable.value = state.value.copy(selected = candidate, reverse = state.value.explicitPreview && candidate?.id == restored?.id && initialReverse); event("browsed") } }
    fun consumeMessage() { mutable.value = state.value.copy(message = null) }
    fun canUse(candidate: PlannerCandidate): Boolean {
        val value = state.value
        if (!current || value.accepting || !value.resultsCurrent || value.locating || value.choosingStart || value.candidates.none { it.id == candidate.id }) return false
        if (value.explicitPreview) return true
        val start = value.start ?: return false
        val distance = value.targetDistanceM ?: return false
        return matchesPlannerIntent(candidate, PlannerRequest(start.coordinate, value.waypoints.map { it.coordinate }, distance, value.activity, value.lessClimbing, 0, value.shape))
    }
    fun candidateTitle(candidate: PlannerCandidate, number: Int, context: android.content.Context): String {
        if (state.value.explicitPreview && state.value.candidates.size == 1) candidate.name?.let { return it }
        if (candidate.source != PlannerSource.GENERATED || candidate.provenance?.canonical == true) candidate.name?.let { return it }
        val numbered = context.getString(if (candidate.shape == null || candidate.shape == "loop") com.plainstride.outbound.feature.community.R.string.planner_loop_number else com.plainstride.outbound.feature.community.R.string.planner_route_number, number)
        var title = numbered
        var suffix = 2
        while (state.value.candidates.any { it.source != PlannerSource.GENERATED && it.name.equals(title, ignoreCase = true) }) title = "$numbered (${suffix++})"
        return title
    }
    fun accept(callback: (AcceptedPlannerRoute) -> Unit, candidate: PlannerCandidate? = state.value.selected) {
        if (candidate == null || !canUse(candidate)) return
        val reverse = state.value.reverse && candidate.id == state.value.selected?.id
        val token = invalidate()
        mutable.value = state.value.copy(busy = false, accepting = true)
        job = scope.launch {
            try {
                check(accountCurrent())
                val canonical = restoredCanonical?.takeIf { state.value.explicitPreview && it.id == candidate.id } ?: candidate
                val accepted = services.accept(accountId, canonical)
                if (valid(token)) { mutable.value = state.value.copy(accepting = false); services.event("accepted", candidate.activity, candidate.source); callback(accepted.copy(reverse = reverse, plannerTargetDistanceM = state.value.targetDistanceM?.takeIf { it.isFinite() && it in 1000.0..50000.0 })) }
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) { diagnostic("accept", error); if (valid(token)) mutable.value = state.value.copy(accepting = false, message = PlannerMessage.SAVE_FAILED) }
        }
    }
    /** Visibility is separate from owner lifetime so switching tabs keeps the draft. */
    fun resumeRequests(): Boolean {
        if (!current) return false
        visible = true
        if (!state.value.capabilitiesReady && capabilitiesJob?.isActive != true) loadCapabilities()
        return state.value.start == null && !state.value.locationUnavailable && !locationAttempted
    }
    fun generateAutomatically() {
        val value = state.value
        if (!value.busy && !value.locating && !value.explicitPreview && !value.resultsCurrent && !value.completed) generate(reuseExisting = true)
    }
    fun suspendRequests() {
        visible = false
        // Restore only a comparison that was usable and still matched the
        // request before More started; keep normal active-request behavior.
        val restoreReadiness = retainedCandidatesUsable && state.value.candidates.isNotEmpty()
        invalidate(); clearSearch(); capabilitiesJob?.cancel(); placesJob?.cancel(); trailsJob?.cancel()
        if (state.value.locating) locationAttempted = false
        mutable.value = state.value.copy(busy = false, locating = false, searching = false, accepting = false,
            resultsCurrent = state.value.resultsCurrent || restoreReadiness,
            loadingPlaces = false, loadingTrails = false, choosingStart = false)
    }
    fun close() { suspendRequests(); active = false }
    fun cancel() { event("cancelled"); close() }
}
