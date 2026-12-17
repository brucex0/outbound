package com.plainstride.outbound

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.google.firebase.messaging.FirebaseMessaging
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.location.LocationServices
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import com.plainstride.outbound.core.model.activity.localCoachingReference
import com.plainstride.outbound.progress.progressSnapshot
import com.plainstride.outbound.progress.statisticsTotals
import java.time.Instant
import javax.inject.Inject
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import kotlinx.coroutines.async
import com.plainstride.outbound.core.data.ActivityRepository
import com.plainstride.outbound.feature.community.*
import com.plainstride.outbound.feature.health.*
import com.plainstride.outbound.feature.progress.*
import com.plainstride.outbound.feature.safety.*
import com.plainstride.outbound.notifications.PlainstrideMessagingService
import com.plainstride.outbound.feature.recording.*
import com.plainstride.outbound.feature.today.TodayRepository
import com.plainstride.outbound.feature.today.CachedResource
import com.plainstride.outbound.core.model.RunnerInsight
import com.plainstride.outbound.feature.social.CachedSocialHome
import com.plainstride.outbound.feature.social.RecognitionAward
import com.plainstride.outbound.feature.social.SocialPerson
import com.plainstride.outbound.feature.social.SocialRepository
import com.plainstride.outbound.reminders.PlannedWorkoutReminderCoordinator
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.network.PlainstrideJson
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

data class P0IntegrationState(
    val routes: RouteLibrary = RouteLibrary(), val routeScope: RouteScope = RouteScope.DISCOVERY, val routeQuery: String = "", val routeLibraryLoading: Boolean = false, val routeLibraryLoadFailed: Boolean = false,
    val routeNearbyStart: com.plainstride.outbound.feature.community.planning.PlannerCoordinate? = null,
    val selectedCommunityRoute: CommunityRoute? = null, val communityRouteLoading: Boolean = false,
    val notifications: List<InboxNotification> = emptyList(),
    val notificationAccountId: String? = null,
    val progress: ProgressScreenState = ProgressScreenState(ProgressStatsEngine.snapshot(emptyList())),
    val completedToday: Boolean = false,
    val weeklyRunGoal: com.plainstride.outbound.core.model.WeeklyRunGoal? = null,
    val statisticsWeekStart: Instant? = null,
    val statisticsWeekEnd: Instant? = null,
    val coachingReferencePace: Double? = null,
    val defaultGearId: String? = null,
    val gearShoes: List<GearItem> = emptyList(),
    val gearMileage: List<GearMileageSummary> = emptyList(),
    val pushEnabled: Boolean = true,
    val connections: List<SocialPerson> = emptyList(),
    // Only a complete, successful network roster can prune persisted Cheer recipients.
    val cheerRecipientRoster: CheerRecipientRoster? = null,
    val recognitions: List<RecognitionAward> = emptyList(),
    val insights: List<RunnerInsight> = emptyList(),
    val weightKilograms: Double? = null,
)

@HiltViewModel class P0IntegrationViewModel @Inject constructor(
    private val routes: CommunityRouteRepository, private val safety: LiveShareCoordinator,
    private val destinationCache: com.plainstride.outbound.core.database.AccountCacheDao,
    private val activities: ActivityRepository,
    private val today: TodayRepository,
    private val social: SocialRepository,
    private val gear: GearRepository,
    private val reminderCoordinator: PlannedWorkoutReminderCoordinator,
    private val analytics: ProductAnalytics,
    @param:ApplicationContext private val context: Context,
) : ViewModel() {
    private val companionAttention = FoxCompanionAttention(context.getSharedPreferences(FoxCompanionAttention.PREFERENCES, Context.MODE_PRIVATE))
    private val mutable = MutableStateFlow(P0IntegrationState(pushEnabled=context.getSharedPreferences(PlainstrideMessagingService.PREFERENCES,Context.MODE_PRIVATE).getBoolean(PUSH_ENABLED,true))); val state = mutable.asStateFlow()
    private var socialObservation: Job? = null
    private var activityObservation: Job? = null
    private var statisticsObservation: Job? = null
    private var pendingObservation: Job? = null
    private var serverStatistics: kotlinx.serialization.json.JsonObject? = null
    private var accountId: String? = null; private var locale = "en"; private var routeObservation: Job? = null
    fun trackRunInvitationReviewOpened() {
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "run_together_invitation_review",
            AnalyticsProperty.Result to "opened",
        )))
    }
    fun trackGroupControlsOpened() {
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "today_group_controls",
            AnalyticsProperty.Result to "opened",
        )))
    }
    fun trackGroupRecordingSelection(joined: Boolean, entrySource: String = "today") {
        analytics.record(AnalyticsEvent("group_activity_recording_selection_changed", mapOf(
            AnalyticsProperty.SelectionType to if (joined) "joined" else "solo",
            AnalyticsProperty.EntrySource to entrySource,
        )))
    }
    fun trackCoachingReference(available: Boolean) {
        val source = if (available) "server_statistics" else "unavailable"
        android.util.Log.i("PlainstrideLiveCoach", "resolve athlete_reference source=$source")
        analytics.record(AnalyticsEvent("live_guidance_reference_resolved", mapOf(AnalyticsProperty.SourceType to source)))
    }
    fun refreshStatistics() {
        val id = accountId ?: return
        viewModelScope.launch { if (!activities.refreshStatistics(id) && accountId == id) mutable.update { it.copy(progress = it.progress.copy(isCached = true)) } }
    }
    fun trackProgressEvent(event: ProgressAnalyticsEvent) {
        val properties = buildMap {
            event.properties["entry_source"]?.let { put(AnalyticsProperty.EntrySource, it) }
            event.properties["count_bucket"]?.let { put(AnalyticsProperty.CountBucket, it) }
            event.properties["source_type"]?.let { put(AnalyticsProperty.SourceType, it) }
            event.properties["control"]?.let { put(AnalyticsProperty.Control, it) }
            event.properties["selection_type"]?.let { put(AnalyticsProperty.SelectionType, it) }
        }
        analytics.record(AnalyticsEvent(event.name, properties))
    }
    fun prepareLaunchGear(collection: GearCollection) {
        mutable.update { it.copy(defaultGearId = collection.defaultShoe?.id?.toString(), gearShoes = collection.shoes) }
    }

    fun start(accountId: String, locale: String, launchGear: GearCollection? = null) {
        if (this.accountId == accountId && this.locale == locale) return
        if (this.accountId != accountId) mutable.update { it.copy(notifications = emptyList(), notificationAccountId = accountId, connections = emptyList(), cheerRecipientRoster = null, routeNearbyStart = null) }
        this.accountId = accountId
        this.locale = locale
        serverStatistics = null
        mutable.update { it.copy(progress = ProgressScreenState(ProgressStatsEngine.snapshot(emptyList())), weeklyRunGoal = null, statisticsWeekStart = null, statisticsWeekEnd = null) }
        pendingObservation?.cancel()
        pendingObservation = viewModelScope.launch { combine(activities.observePendingSyncCount(accountId), activities.observeStatisticsPending(accountId)) { count, dirty -> maxOf(count, if (dirty) 1 else 0) }.collect { pending ->
            val expired = serverStatistics?.get("computedAt")?.jsonPrimitive?.contentOrNull?.let { java.time.Duration.between(Instant.parse(it), Instant.now()).seconds > 60 } ?: true
            mutable.update { it.copy(progress = it.progress.copy(pendingChanges = pending, isCached = expired || pending > 0)) }
        } }
        statisticsObservation?.cancel()
        statisticsObservation = viewModelScope.launch {
            activities.observeStatistics(accountId).collect { payload ->
                if (payload == null || this@P0IntegrationViewModel.accountId != accountId) return@collect
                try {
                    val zone = java.time.ZoneId.of(payload.getValue("timeZone").jsonPrimitive.content)
                    val garmin = payload["includesGarminActivities"]?.jsonPrimitive?.contentOrNull == "true"
                    val all = payload.getValue("all").jsonObject.progressSnapshot(zone).copy(includesGarminActivities = garmin)
                    val sports = payload.getValue("sports").jsonObject.mapValues { it.value.jsonObject.progressSnapshot(zone).copy(includesGarminActivities = garmin) }
                    val weeklyRunGoal = payload["weeklyRunGoal"]?.jsonObject?.let { goal ->
                        com.plainstride.outbound.core.model.WeeklyRunGoal(
                            completedRuns = goal.getValue("completedRuns").jsonPrimitive.content.toInt(),
                            targetRuns = goal["targetRuns"]?.jsonPrimitive?.intOrNull,
                            scheduledRunsByToday = goal["scheduledRunsByToday"]?.jsonPrimitive?.intOrNull,
                        )
                    }
                    serverStatistics = payload
                    mutable.update { state -> state.copy(weeklyRunGoal = weeklyRunGoal, statisticsWeekStart = Instant.parse(payload.getValue("weekStart").jsonPrimitive.content), statisticsWeekEnd = Instant.parse(payload.getValue("weekEnd").jsonPrimitive.content), coachingReferencePace = payload["coachingReferencePace"]?.jsonPrimitive?.doubleOrNull, progress = state.progress.copy(stats = all, bySport = sports, isAvailable = true, isCached = state.progress.pendingChanges > 0 || java.time.Duration.between(Instant.parse(payload.getValue("computedAt").jsonPrimitive.content), Instant.now()).seconds > 60, accountWeek = payload.getValue("currentWeek").jsonObject.statisticsTotals())) }
                    refreshGearState()
                } catch (e: Exception) {
                    if (e is kotlinx.coroutines.CancellationException) throw e
                    android.util.Log.e("PlainstrideStatistics", "snapshot_decode_failed type=${e.javaClass.simpleName}")
                    mutable.update { it.copy(progress = it.progress.copy(isCached = true)) }
                }
            }
        }
        viewModelScope.launch { if (!activities.refreshStatistics(accountId)) mutable.update { it.copy(progress = it.progress.copy(isCached = true)) } }
        mutable.update { it.copy(coachingReferencePace = null, weightKilograms = null, defaultGearId = launchGear?.defaultShoe?.id?.toString(), gearShoes = launchGear?.shoes.orEmpty(), gearMileage = emptyList()) }
        observeRoutes()
        reminderCoordinator.observe(viewModelScope, accountId, locale)
        viewModelScope.launch {
            gear.configure(accountId)
            refreshGearState()
        }
        viewModelScope.launch {
            today.trainingProfile().onSuccess { profile -> mutable.update { it.copy(weightKilograms = profile.weightKilograms) } }
        }
        activityObservation?.cancel()
        activityObservation = viewModelScope.launch {
            activities.observePage(accountId, limit = 30).collect { page ->
                val savedActivities = page.activities
                val items = savedActivities.mapNotNull { activity ->
                    runCatching {
                        val zones = activity.heartRateZonesJson?.let(PlainstrideJson::parseToJsonElement)?.jsonObject
                            ?.get("zones")?.jsonArray?.mapNotNull { element ->
                                val zone = element.jsonObject
                                val index = zone["index"]?.jsonPrimitive?.intOrNull ?: return@mapNotNull null
                                val seconds = zone["seconds"]?.jsonPrimitive?.intOrNull ?: return@mapNotNull null
                                index to seconds
                            }?.toMap().orEmpty()
                        val goalCompleted = activity.goalJson?.let(PlainstrideJson::parseToJsonElement)?.jsonObject?.let { goal ->
                            val kind = goal["kind"]?.jsonPrimitive?.contentOrNull
                            val target = goal["value"]?.jsonPrimitive
                            when (kind) {
                                "distance" -> target?.doubleOrNull?.let { activity.distanceM >= it * 0.98 }
                                "time" -> target?.intOrNull?.let { activity.durationSecs >= it * 0.98 }
                                "calories" -> target?.intOrNull?.let { targetCalories -> activity.energyKilocalories?.let { it >= targetCalories * 0.98 } }
                                else -> null
                            }
                        }
                        ProgressActivity(
                            id = activity.id,
                            title = activity.title,
                            startedAt = Instant.parse(activity.startedAt),
                            durationSeconds = activity.durationSecs,
                            distanceMeters = activity.distanceM,
                            elevationGainMeters = activity.elevationGainM,
                            averageHeartRate = activity.averageHeartRateBpm,
                            routePoints = emptyList(),
                            activityType = activity.type.name,
                            goalCompleted = goalCompleted,
                            heartRateZoneSeconds = zones,
                        )
                    }.getOrNull()
                }
                mutable.update { state -> state.copy(
                    progress = state.progress.copy(activities = items.take(6)),
                    coachingReferencePace = serverStatistics?.get("coachingReferencePace")?.jsonPrimitive?.doubleOrNull,
                ) }
                refreshGearState()
            }
        }
        viewModelScope.launch(Dispatchers.IO) {
            val result = activities.synchronize(accountId)
            if (result.uploaded > 0) social.refresh(accountId, locale)
            if (!activities.refreshStatistics(accountId)) mutable.update { it.copy(progress = it.progress.copy(isCached = true)) }
        }
        viewModelScope.launch {
            today.observePersonalization(accountId, locale).collect { resource ->
                val snapshot = when (resource) {
                    is CachedResource.Available -> resource.value
                    is CachedResource.Failed -> resource.cachedValue
                    CachedResource.Loading -> null
                }
                snapshot?.let { value -> mutable.update { it.copy(insights = value.insights) } }
            }
        }
        socialObservation?.cancel()
        socialObservation = viewModelScope.launch {
            social.observeHome(accountId, locale).collect { cached ->
                if (this@P0IntegrationViewModel.accountId == accountId && cached is CachedSocialHome.Available) mutable.update { state -> state.copy(
                    connections = cached.value.connections.filter { it.relationship in setOf("accepted", "connected") },
                    recognitions = cached.value.recognitions,
                ) }
            }
        }
        viewModelScope.launch { social.refresh(accountId, locale) }
        refreshRoutes()
        refreshInbox()
        registerPush()
    }

    fun addGearShoe(shoe: NewShoe) = viewModelScope.launch {
        val collection = gear.collection()
        gear.replace(collection.adding(shoe.name, shoe.brand, shoe.model, shoe.purpose, shoe.distanceLimitMeters))
        refreshGearState()
    }

    fun setDefaultGearShoe(item: GearItem) = viewModelScope.launch {
        gear.replace(gear.collection().settingDefault(item.id))
        refreshGearState()
    }

    fun retireGearShoe(item: GearItem) = viewModelScope.launch {
        gear.replace(gear.collection().retiring(item.id))
        refreshGearState()
    }

    fun trackShoeSelected(selectionType: String) {
        analytics.record(AnalyticsEvent("shoe_selected", mapOf(AnalyticsProperty.SelectionType to selectionType)))
    }

    fun trackTodayRouteLibraryOpened() {
        analytics.record(AnalyticsEvent("route_library_opened"))
    }

    fun routeSelectionMode(): String = accountId?.let { id ->
        context.getSharedPreferences("route_selection_modes", Context.MODE_PRIVATE).getString(id, "nearby")
    }?.takeIf { it in setOf("generate", "nearby", "saved") } ?: "nearby"

    fun rememberRouteSelectionMode(mode: String) {
        if (mode !in setOf("generate", "nearby", "saved")) return
        val id = accountId ?: return
        context.getSharedPreferences("route_selection_modes", Context.MODE_PRIVATE).edit().putString(id, mode).apply()
        trackRouteMode("route_library_tab", mode)
    }

    fun trackRouteMode(change: String, mode: String) {
        if (change !in setOf("route_entry", "route_library_tab") || mode !in setOf("generate", "nearby", "saved")) return
        analytics.record(AnalyticsEvent("activity_configuration_changed", mapOf(
            AnalyticsProperty.ChangeType to change, AnalyticsProperty.SelectionType to mode,
        )))
    }

    fun suspendRouteLibrary() {
        routeRefreshJob?.cancel()
        mutable.update { it.copy(routeLibraryLoading = false) }
    }

    fun trackTodayRouteSelected(route: CommunityRoute) {
        analytics.record(AnalyticsEvent("route_selected", mapOf(
            AnalyticsProperty.SourceType to if (route.source == com.plainstride.outbound.feature.community.CommunityRouteSource.RACE_COURSE) "race_course" else if (route.source == com.plainstride.outbound.feature.community.CommunityRouteSource.GENERATED) "generated" else if (route.id.startsWith("import:")) "imported" else "community",
            AnalyticsProperty.DistanceBucket to routeDistanceBucket(route.distanceM),
        )))
    }

    fun trackTodayRouteRemoved(route: CommunityRoute?) {
        route ?: return
        analytics.record(AnalyticsEvent("route_removed", mapOf(
            AnalyticsProperty.SourceType to if (route.source == com.plainstride.outbound.feature.community.CommunityRouteSource.RACE_COURSE) "race_course" else if (route.source == com.plainstride.outbound.feature.community.CommunityRouteSource.GENERATED) "generated" else if (route.id.startsWith("import:")) "imported" else "community",
        )))
    }

    fun trackTodayRouteDirection(reverse: Boolean) {
        analytics.record(AnalyticsEvent("activity_configuration_changed", mapOf(
            AnalyticsProperty.ChangeType to "route_direction",
            AnalyticsProperty.SelectionType to if (reverse) "reverse" else "forward",
        )))
    }

    private fun routeDistanceBucket(meters: Double): String = when (maxOf(0.0, meters)) {
        in 0.0..<1_000.0 -> "under_1k"
        in 1_000.0..<3_000.0 -> "1k_3k"
        in 3_000.0..<5_000.0 -> "3k_5k"
        in 5_000.0..<10_000.0 -> "5k_10k"
        in 10_000.0..<21_097.5 -> "10k_half"
        else -> "half_plus"
    }

    private suspend fun refreshGearState() {
        val collection = gear.collection()
        mutable.update { state ->
            state.copy(
                defaultGearId = collection.defaultShoe?.id?.toString(),
                gearShoes = collection.shoes,
                gearMileage = serverStatistics?.get("gear")?.jsonObject?.let { totals ->
                    collection.mileage(totals.mapNotNull { (id, raw) ->
                        val obj = raw.jsonObject
                        try { ActivityGearDistance(java.util.UUID.fromString(id), obj.getValue("distanceMeters").jsonPrimitive.double, obj["lastUsedAt"]?.jsonPrimitive?.contentOrNull?.let(Instant::parse) ?: Instant.EPOCH) }
                        catch (e: IllegalArgumentException) { android.util.Log.w("PlainstrideStatistics", "gear_snapshot_invalid type=${e.javaClass.simpleName}"); null }
                    })
                } ?: collection.mileage(emptyList()),
            )
        }
    }
    private var routeRefreshJob: kotlinx.coroutines.Job? = null
    fun scope(value:RouteScope){mutable.update{it.copy(routeScope=value,routeQuery="",routes=RouteLibrary(),routeNearbyStart=null)};observeRoutes();refreshRoutes()}
    fun search(value:String){
        val oldScope=mutable.value.routeScope
        mutable.update{it.copy(routeScope=RouteScope.DISCOVERY,routeQuery=value.trim(),routeNearbyStart=null)}
        if(oldScope!=RouteScope.DISCOVERY)observeRoutes()
        refreshRoutes()
    }
    fun loadCommunityRoute(id:String) {
        mutable.update { it.copy(selectedCommunityRoute = null, communityRouteLoading = true) }
        viewModelScope.launch(Dispatchers.IO) {
            routes.detail(id)
                .onSuccess { route -> mutable.update { it.copy(selectedCommunityRoute = route, communityRouteLoading = false) } }
                .onFailure { mutable.update { it.copy(communityRouteLoading = false) } }
        }
    }
    fun clearCommunityRoute(){mutable.update{it.copy(selectedCommunityRoute=null,communityRouteLoading=false)}}
    fun removePublishedRoute(id:String)=viewModelScope.launch{routes.remove(id).onSuccess{clearCommunityRoute();refreshRoutes()}}
    fun refreshRoutes():Job?{val id=accountId?:return null;val requestedScope=mutable.value.routeScope;val query=mutable.value.routeQuery;routeRefreshJob?.cancel();mutable.update { it.copy(routeLibraryLoading=true,routeLibraryLoadFailed=false) };routeRefreshJob=viewModelScope.launch(Dispatchers.IO){
        val location=if(requestedScope==RouteScope.NEARBY&&(
            context.checkSelfPermission(android.Manifest.permission.ACCESS_COARSE_LOCATION)==android.content.pm.PackageManager.PERMISSION_GRANTED ||
            context.checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)==android.content.pm.PackageManager.PERMISSION_GRANTED
        ))runCatching{Tasks.await(LocationServices.getFusedLocationProviderClient(context).lastLocation)}.getOrNull() else null
        fun coarse(value:Double?)=value?.let{kotlin.math.round(it*100.0)/100.0}
        val start = if (location != null) com.plainstride.outbound.feature.community.planning.PlannerCoordinate(requireNotNull(coarse(location.latitude)), requireNotNull(coarse(location.longitude))) else null
        if(accountId == id && mutable.value.routeScope == requestedScope && mutable.value.routeQuery == query) mutable.update { it.copy(routeNearbyStart=start) }
        val result=routes.refresh(id,locale,requestedScope,query,start?.latitude,start?.longitude)
        if(mutable.value.routeScope==requestedScope && mutable.value.routeQuery==query) mutable.update { it.copy(routeLibraryLoading=false,routeLibraryLoadFailed=result.isFailure) }
    };return routeRefreshJob}
    fun bookmark(route:CommunityRoute)=viewModelScope.launch{routes.bookmark(route.id,!route.isBookmarked);refreshRoutes()}
    suspend fun publishSavedActivityRoute(activityId:String,name:String,entrySource:String = "me_activity_detail"):Boolean {
        analytics.record(AnalyticsEvent("route_publish_started",mapOf(AnalyticsProperty.EntrySource to entrySource)))
        val result=routes.publish(activityId,name,null)
        result.onFailure { error ->
            if (error is kotlinx.coroutines.CancellationException) throw error
            val requestError = error as? com.plainstride.outbound.feature.community.RouteRequestException
            android.util.Log.w("PlainstrideRoutes", "route_publish failed status=${requestError?.status} category=${requestError?.code ?: error.javaClass.simpleName}")
        }
        analytics.record(AnalyticsEvent(if(result.isSuccess)"route_publish_completed" else "route_publish_failed",mapOf(AnalyticsProperty.EntrySource to entrySource)+if(result.isFailure)mapOf(AnalyticsProperty.ErrorCategory to "request_failed") else emptyMap()))
        if(result.isSuccess)refreshRoutes()
        return result.isSuccess
    }
    /** Refresh shared durable state independently of the currently selected tab. */
    suspend fun refreshSocialState(source: String) = kotlinx.coroutines.coroutineScope {
        val account = accountId ?: return@coroutineScope
        val requestedLocale = locale
        val inbox = async { inboxMutex.lock(); try { loadInbox() } finally { inboxMutex.unlock() } }
        // Exhaust pagination: absence from a partial or cached roster cannot revoke consent.
        val roster = async { social.refreshConnections(account, requestedLocale, Int.MAX_VALUE) }
        val inboxSucceeded = inbox.await()
        val rosterResult = roster.await()
        rosterResult.onSuccess { page ->
            if (accountId == account && page.nextCursor == null) mutable.update { state -> state.copy(
                cheerRecipientRoster = CheerRecipientRoster(account, page.items.asSequence()
                    .filter { it.relationship in setOf("accepted", "connected") }.map { it.id }.toSet()),
            ) }
        }.onFailure { error ->
            if (error is kotlinx.coroutines.CancellationException) throw error
            android.util.Log.w("PlainstrideSocial", "shared_connections_refresh failed type=${error.javaClass.simpleName} status=${(error as? com.plainstride.outbound.feature.social.SocialException)?.httpStatus}")
        }
        if (accountId == account) analytics.record(AnalyticsEvent("social_state_refresh_result", mapOf(
            AnalyticsProperty.SourceType to if(source=="push") "push" else "foreground",
            AnalyticsProperty.Result to if(inboxSucceeded && rosterResult.isSuccess) "success" else "failure",
        )))
    }

    private val inboxMutex = kotlinx.coroutines.sync.Mutex()
    fun refreshInbox() = viewModelScope.launch {
        inboxMutex.lock()
        try { loadInbox() } finally { inboxMutex.unlock() }
    }
    private suspend fun loadInbox(): Boolean {
        val requestedAccount = accountId ?: return false
        return safety.inbox().fold(onSuccess = { response ->
            if (accountId != requestedAccount) return@fold false
            mutable.update { it.copy(notifications = response.notifications) }
            try {
                response.notifications.forEach { item ->
                    destinationCache.upsert(com.plainstride.outbound.core.database.AccountCacheEntity(requestedAccount, "inbox.detail", item.id, "und", PlainstrideJson.encodeToString(item), null, System.currentTimeMillis(), null))
                }
            } catch (error: Exception) {
                if (error is kotlinx.coroutines.CancellationException) throw error
                android.util.Log.w("PlainstrideInbox", "inbox_cache_write failed type=${error.javaClass.simpleName}")
            }
            true
        }, onFailure = { error ->
            if (error is kotlinx.coroutines.CancellationException) throw error
            android.util.Log.w("PlainstrideInbox", "inbox_refresh failed type=${error.javaClass.simpleName}")
            false
        })
    }
    fun trackPushOpened(destination: String, type: String) {
        analytics.record(AnalyticsEvent("push_notification_opened", mapOf(
            AnalyticsProperty.SourceType to if (type in setOf("cheer", "comment", "connectionRequest", "connectionAccepted", "runInvitation", "groupInvitation", "liveCheerInvitation")) type else "other",
            AnalyticsProperty.Destination to if (destination in setOf("post", "connections", "event", "group", "group_run", "invitation", "live", "activity", "inbox")) destination else "inbox",
        )))
    }
    fun openInbox() = viewModelScope.launch {
        inboxMutex.lock()
        try {
            if (!loadInbox()) return@launch
            val items = NotificationPresentationPolicy.items(mutable.value.notifications)
            val readAt = Instant.now().toString()
            mutable.update { state -> state.copy(notifications = state.notifications.map { notification ->
                if (notification.readAt == null) notification.copy(readAt = readAt) else notification
            }) }
            analytics.record(AnalyticsEvent("notification_center_opened", mapOf(
                AnalyticsProperty.CountBucket to notificationCountBucket(items.size),
            )))
            items.groupBy { it.presentation.section }.forEach { (section, sectionItems) ->
                analytics.record(AnalyticsEvent("notification_section_exposed", mapOf(
                    AnalyticsProperty.Section to section.analyticsValue,
                    AnalyticsProperty.CountBucket to notificationCountBucket(sectionItems.size),
                )))
            }
            safety.markInboxRead().onFailure { error ->
                if (error is kotlinx.coroutines.CancellationException) throw error
                android.util.Log.w("PlainstrideInbox", "inbox_mark_read failed type=${error.javaClass.simpleName}")
                // Restore server read state after a failed write.
                loadInbox()
            }
        } finally { inboxMutex.unlock() }
    }
    fun openNotification(item: NotificationCenterItem) {
        analytics.record(AnalyticsEvent("notification_action_selected", mapOf(
            AnalyticsProperty.Section to item.presentation.section.analyticsValue,
            AnalyticsProperty.Category to item.presentation.category.analyticsValue,
            AnalyticsProperty.SelectionType to if (item.notifications.size > 1) "aggregated" else "single",
            AnalyticsProperty.CountBucket to notificationCountBucket(item.notifications.size),
        )))
    }
    fun claimCompanionDelivery(): NotificationCenterItem? = accountId?.let {
        companionAttention.claim(it, mutable.value.notifications)
    }
    fun trackCompanionPresence(result: String) {
        if (result !in setOf("idle", "delivery", "celebration")) return
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "fox_companion_presence",
            AnalyticsProperty.Result to result,
        )))
    }
    fun trackCompanionAction(selection: String) {
        if (selection !in setOf("notification_preview", "notification_dismissed", "envelope_opened")) return
        analytics.record(AnalyticsEvent("fox_companion_action_selected", mapOf(AnalyticsProperty.SelectionType to selection)))
    }
    private fun observeRoutes(){val id=accountId?:return;routeObservation?.cancel();routeObservation=viewModelScope.launch{routes.observe(id,locale,mutable.value.routeScope).collect{value->mutable.update{s->s.copy(routes=value)}}}}
    private fun registerPush()=viewModelScope.launch(Dispatchers.IO){val preferences=context.getSharedPreferences(PlainstrideMessagingService.PREFERENCES,Context.MODE_PRIVATE);if(!preferences.getBoolean(PUSH_ENABLED,true))return@launch;val cached=preferences.getString(PlainstrideMessagingService.TOKEN,null);val token=cached?:runCatching{Tasks.await(FirebaseMessaging.getInstance().token)}.getOrNull();if(token!=null)safety.registerToken(token,context.packageName,locale)}
    fun setPushEnabled(enabled:Boolean)=viewModelScope.launch(Dispatchers.IO){val preferences=context.getSharedPreferences(PlainstrideMessagingService.PREFERENCES,Context.MODE_PRIVATE);preferences.edit().putBoolean(PUSH_ENABLED,enabled).apply();mutable.update{it.copy(pushEnabled=enabled)};val token=preferences.getString(PlainstrideMessagingService.TOKEN,null)?:return@launch;if(enabled)safety.registerToken(token,context.packageName,locale)else safety.unregisterToken(token)}
    fun trackPushPermissionResult(granted:Boolean) = analytics.record(AnalyticsEvent("push_notification_permission_completed", mapOf(
        AnalyticsProperty.Permission to "notifications",
        AnalyticsProperty.Result to if (granted) "granted" else "denied",
    )))
    fun trackPushPermissionPromptExposed(entrySource: String) = analytics.record(AnalyticsEvent("push_notification_prompt_exposed", mapOf(
        AnalyticsProperty.EntrySource to entrySource,
    )))
    fun trackPushPermissionPromptAction(entrySource: String, selection: String) = analytics.record(AnalyticsEvent("push_notification_prompt_action_selected", mapOf(
        AnalyticsProperty.EntrySource to entrySource,
        AnalyticsProperty.SelectionType to selection,
    )))
    fun trackPrimaryTabSelected(destination: String) = analytics.record(AnalyticsEvent("primary_tab_selected", mapOf(
        AnalyticsProperty.Destination to destination,
    )))
    fun trackAssistantOpened(destination: String, entrySource: String = "persistent_launcher") = analytics.record(AnalyticsEvent("assistant_launcher_opened", mapOf(
        AnalyticsProperty.Destination to destination,
        AnalyticsProperty.EntrySource to entrySource,
    )))
    fun trackAssistantDestinationOpened(destination: String) = analytics.record(AnalyticsEvent("assistant_destination_opened", mapOf(
        AnalyticsProperty.Destination to destination,
        AnalyticsProperty.EntrySource to "assistant",
    )))
    fun trackAssistantLauncherEligibleExposure(destination: String) = analytics.record(AnalyticsEvent("assistant_launcher_eligible_exposure", mapOf(
        AnalyticsProperty.Destination to destination,
        AnalyticsProperty.EntrySource to "app_shell",
    )))
    fun trackRouteImport(success: Boolean) = analytics.record(AnalyticsEvent("route_imported", mapOf(
        AnalyticsProperty.Result to if (success) "success" else "failure",
        AnalyticsProperty.Source to "document_picker",
    )))
    fun trackImportedRouteDeleted() = analytics.record(AnalyticsEvent("route_import_deleted", mapOf(
        AnalyticsProperty.Result to "deleted",
    )))
    private fun notificationCountBucket(count: Int): String = when {
        count <= 0 -> "0"
        count == 1 -> "1"
        count <= 3 -> "2_3"
        count <= 9 -> "4_9"
        else -> "10_plus"
    }
    private companion object{const val PUSH_ENABLED="push_enabled"}
}

private fun routeSegmentMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
    val earthRadius = 6_371_000.0
    val latitudeDelta = Math.toRadians(lat2 - lat1)
    val longitudeDelta = Math.toRadians(lon2 - lon1)
    val a = kotlin.math.sin(latitudeDelta / 2).let { it * it } +
        kotlin.math.cos(Math.toRadians(lat1)) * kotlin.math.cos(Math.toRadians(lat2)) *
        kotlin.math.sin(longitudeDelta / 2).let { it * it }
    return 2 * earthRadius * kotlin.math.asin(kotlin.math.sqrt(a.coerceIn(0.0, 1.0)))
}
