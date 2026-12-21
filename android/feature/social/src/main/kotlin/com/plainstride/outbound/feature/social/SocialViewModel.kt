package com.plainstride.outbound.feature.social

import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dagger.hilt.android.lifecycle.HiltViewModel
import java.text.Normalizer
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import com.plainstride.outbound.core.analytics.*

data class SocialUiState(
    val destinationLoading: Boolean = false, val destinationFailed: Boolean = false,
    val liveSessions: List<ActiveLiveSession> = emptyList(),
    val home: SocialHome = SocialHome(), val loading: Boolean = true, val refreshing: Boolean = false,
    val search: String = "", val searchResults: List<SocialPerson> = emptyList(),
    val groupDirectory: List<GroupSummary> = emptyList(), val groupDirectoryQuery: String = "",
    val groupDirectoryNextCursor: String? = null,
    val groupDirectoryLoading: Boolean = false, val groupDirectoryFailed: Boolean = false,
    val selectedProfile: SocialPerson? = null, val selectedGroupDetail: GroupSummary? = null,
    val selectedGroupId: String? = null, val selectedGroupInvitationId: String? = null, val groupLoading: Boolean = false,
    val groupLoadFailed: Boolean = false, val groupUnavailable: Boolean = false,
    val groupInvitationResponding: Boolean = false,
    val pendingGroupPhotoIds: Set<String> = emptySet(), val groupPhotoRetrying: Boolean = false,
    val selectedPost:SocialPost?=null,val comments:List<SocialComment> = emptyList(),
    val commentsLoading: Boolean = false,
    val selectedActivityPost: SocialPost? = null,
    val pendingMapVisibilityPosts: Set<String> = emptySet(),
    val activityDetailPhotos: List<ActivityPhoto> = emptyList(),
    val activityDetailPhotosLoading: Boolean = false,
    val activityDetailPhotoBytes: Map<String, ByteArray> = emptyMap(),
    val selectedEvent:SocialEvent?=null,val selectedInvitation:SocialInvitation?=null,
    val eventCancelling: Boolean = false,
    val eventParticipationUpdating: Boolean = false,
    val eventAttendanceNeedsRefresh: Boolean = false,
    val eventRsvpNeedsRefresh: Boolean = false,
    val eventUnavailable: Boolean = false,
    val feedCursor: String? = null, val feedLoading: Boolean = false,
    val feedLoadFailed: Boolean = false,
    val connectionRequestLoading: Boolean = false,
    val connectionsLoadingMore: Boolean = false,
    val connectionsLoadFailed: Boolean = false,
    val connectionProfileLoading: Boolean = false, val connectionProfileCode: String? = null,
    val connectionProfileIsSelf: Boolean = false,
)
enum class SocialMessage { ACTION_COMPLETE, ACTION_FAILED, MAP_VISIBILITY_SAVED, MAP_VISIBILITY_FAILED, FEED_REFRESH_FAILED, REPORTED, BLOCKED, GROUP_CREATED, GROUP_PHOTO_FAILED, GROUP_CREATION_FAILED, GROUP_SETTINGS_SAVED, GROUP_SETTINGS_FAILED, GROUP_JOINED, GROUP_MEMBERSHIP_PENDING, GROUP_DECLINED, GROUP_INVITATION_FAILED, EVENT_CANCELLATION_FAILED }
enum class ConnectionFeedback { REQUESTED, ALREADY_PENDING, INCOMING_PENDING, ALREADY_CONNECTED, SELF, UPDATED, REQUEST_FAILED, PROFILE_LOAD_FAILED, INVITE_LINK_FAILED }
sealed interface ConnectionEffect {
    data class Feedback(val value: ConnectionFeedback, val closeScanner: Boolean) : ConnectionEffect
    data class ShareInvitation(val url: String) : ConnectionEffect
}

@HiltViewModel class SocialViewModel @Inject constructor(
    private val groups: com.plainstride.outbound.core.data.GroupActivityRepository,
    private val repository: SocialRepository,
    private val destinations: SocialDestinationCache,
    private val analytics: ProductAnalytics,
) : ViewModel() {
    private val mutableState = MutableStateFlow(SocialUiState())
    val state = mutableState.asStateFlow()
    val messages = MutableSharedFlow<SocialMessage>(extraBufferCapacity = 4)
    private val mutableEventAttendanceFeedback = MutableSharedFlow<EventAttendanceFeedback?>(extraBufferCapacity = 1)
    internal val eventAttendanceFeedback = mutableEventAttendanceFeedback.asSharedFlow()
    val connectionEffects = MutableSharedFlow<ConnectionEffect>(extraBufferCapacity = 4)
    private var homeJob: Job? = null
    private var profileJob: Job? = null
    private var profileRefreshJob: Job? = null
    private var profileObservationJob: Job? = null
    private var profileRevision = 0L
    private var accountId: String? = null
    private var localeTag = "en"
    private var searchJob: Job? = null
    private var groupDirectoryJob: Job? = null
    private var groupLoadJob: Job? = null
    private var groupCacheJob: Job? = null
    private var activityPhotoJob: Job? = null
    private var commentsLoadJob: Job? = null
    private var activityFeedLoadTracked = false
    private var feedPagesLoaded = 1
    private var connectionPagesLoaded = 1
    private val connectionRefreshLock = Mutex()

    private val pendingGroupPhotos=mutableMapOf<String,String>()
    private var trackHomeExposure = false
    fun start(accountId: String, localeTag: String, trackOpen: Boolean = true) {
        if (trackOpen) analytics.record(AnalyticsEvent("social_opened", mapOf(AnalyticsProperty.Source to "tab")))
        if (this.accountId == accountId && this.localeTag == localeTag) {
            if (trackOpen) {
                trackHomeExposure = true
                if (!activityFeedLoadTracked) trackActivityFeedLoaded(mutableState.value.home.posts)
            }
            return
        }
        trackHomeExposure = trackOpen
        homeJob?.cancel()
        profileJob?.cancel()
        profileRefreshJob?.cancel()
        profileObservationJob?.cancel()
        profileRevision++
        eventParticipationRevision++
        if(this.accountId!=accountId) pendingGroupPhotos.clear()
        mutableState.value = SocialUiState(pendingGroupPhotoIds=pendingGroupPhotos.keys.toSet())
        this.accountId = accountId; this.localeTag = localeTag
        groupLoadJob?.cancel()
        groupCacheJob?.cancel()
        mutableState.update { it.copy(liveSessions = emptyList(), selectedGroupId = null, selectedGroupDetail = null, groupLoading = false, groupLoadFailed = false, groupUnavailable = false, groupInvitationResponding = false) }
        groupDirectoryJob?.cancel()
        mutableState.update { it.copy(groupDirectory = emptyList(), groupDirectoryQuery = "", groupDirectoryNextCursor = null, groupDirectoryLoading = false, groupDirectoryFailed = false) }
        activityFeedLoadTracked = false
        feedPagesLoaded = 1
        connectionPagesLoaded = 1
        homeJob = viewModelScope.launch { repository.observeHome(accountId, localeTag).collect { cached ->
            when (cached) {
                CachedSocialHome.Empty -> Unit
                is CachedSocialHome.Available -> {
                    mutableState.update { state -> state.copy(
                        home = cached.value.copy(posts = cached.value.posts.map { incoming ->
                            val pending = state.home.posts.firstOrNull { it.id == incoming.id && it.id in cheerRequests }
                            if (pending != null) incoming.copy(viewerHasCheered = pending.viewerHasCheered, cheerCount = pending.cheerCount) else incoming
                        }), loading = false,
                        selectedActivityPost = state.selectedActivityPost?.let { selected -> cached.value.posts.firstOrNull { it.id == selected.id && it.id !in cheerRequests } ?: selected },
                        selectedPost = state.selectedPost?.let { selected -> cached.value.posts.firstOrNull { it.id == selected.id && it.id !in cheerRequests } ?: selected },
                    ) }
                    if (trackHomeExposure && !activityFeedLoadTracked) trackActivityFeedLoaded(cached.value.posts)
                }
            }
        } }
        refresh()
    }

    fun retryGroupParticipation() = viewModelScope.launch { groups.flush() }
    fun refresh() = refresh(manual = false)
    fun refreshFeed() = refresh(manual = true)

    private fun refresh(manual: Boolean) { val account = accountId ?: return; viewModelScope.launch {
        groups.flush()
        mutableState.update { it.copy(refreshing = true) }
        connectionRefreshLock.withLock {
            val result = repository.refresh(account, localeTag, mutableState.value.home.let { SocialPage(it.connections, it.connectionNextCursor) })
                .onFailure {
                    logPresenceFailure("feed_refresh", it)
                    if (manual) messages.emit(SocialMessage.FEED_REFRESH_FAILED)
                }
            analytics.record(AnalyticsEvent("social_feed_refresh_result", mapOf(
                AnalyticsProperty.SourceType to if (manual) "manual" else "automatic",
                AnalyticsProperty.Result to if (result.isSuccess) "success" else "failure",
            )))
        }
        refreshLiveSessions()
        mutableState.update { it.copy(refreshing = false, loading = false) }
    } }
    /** Called only while Social is selected and the app is in the foreground. */
    suspend fun refreshActiveNow() = coroutineScope {
        val account = accountId ?: return@coroutineScope
        val connections = async {
            connectionRefreshLock.withLock {
                repository.refreshConnections(account, localeTag, mutableState.value.home.connections.size)
                    .onFailure { logPresenceFailure("connections_refresh", it) }
            }
        }
        val live = async { refreshLiveSessions() }
        connections.await()
        live.await()
    }

    private suspend fun refreshLiveSessions() {
        val account = accountId ?: return
        repository.invitedLiveSessions().onSuccess { sessions ->
            currentCoroutineContext().ensureActive()
            if (accountId == account) mutableState.update { it.copy(liveSessions = sessions.filter { session -> session.status == "active" }) }
        }.onFailure { logPresenceFailure("live_sessions_refresh", it) }
    }

    private suspend fun logPresenceFailure(operation: String, error: Throwable) {
        currentCoroutineContext().ensureActive()
        if (error is CancellationException) throw error
        Log.w("PlainstrideSocial", "$operation failed category=${(error as? SocialException)?.reason ?: error.javaClass.simpleName} status=${(error as? SocialException)?.httpStatus}")
    }

    fun trackConnectionsOpened(entrySource: String) = analytics.record(AnalyticsEvent(
        "connections_opened",
        mapOf(AnalyticsProperty.EntrySource to entrySource),
    ))
    fun search(query: String) {
        mutableState.update { it.copy(search = query) }; searchJob?.cancel()
        val normalized = Normalizer.normalize(query.trim(), Normalizer.Form.NFKC)
        if (normalized.isEmpty()) { mutableState.update { it.copy(searchResults = emptyList()) }; return }
        searchJob = viewModelScope.launch { delay(300); repository.searchPeople(normalized).onSuccess { people -> mutableState.update { it.copy(searchResults = people) } } }
    }
    fun searchGroupDirectory(query: String) {
        mutableState.update { it.copy(groupDirectoryQuery = query, groupDirectory = emptyList(), groupDirectoryNextCursor = null) }
        groupDirectoryJob?.cancel()
        groupDirectoryJob = viewModelScope.launch {
            delay(300)
            loadGroupDirectory(query)
        }
    }
    fun refreshGroupDirectory() {
        groupDirectoryJob?.cancel()
        groupDirectoryJob = viewModelScope.launch { loadGroupDirectory(mutableState.value.groupDirectoryQuery, cursor = null) }
    }
    fun loadMoreGroupDirectory() {
        val state = mutableState.value
        val cursor = state.groupDirectoryNextCursor ?: return
        if (state.groupDirectoryLoading) return
        groupDirectoryJob?.cancel()
        groupDirectoryJob = viewModelScope.launch { loadGroupDirectory(state.groupDirectoryQuery, cursor) }
    }
    private suspend fun loadGroupDirectory(query: String, cursor: String? = null) {
        mutableState.update { it.copy(groupDirectoryLoading = true, groupDirectoryFailed = false) }
        repository.discoverGroups(query, cursor).onSuccess { response ->
            val groups = response.groups.filter { group -> group.currentUserRole == null }
            mutableState.update { state -> state.copy(
                groupDirectory = if (cursor == null) groups else (state.groupDirectory + groups).distinctBy(GroupSummary::id),
                groupDirectoryNextCursor = response.nextCursor,
                groupDirectoryLoading = false,
            ) }
            if (query.isNotBlank()) analytics.record(AnalyticsEvent("group_discovery_searched", mapOf(
                AnalyticsProperty.EntrySource to "groups",
                AnalyticsProperty.CountBucket to countBucket(groups.size),
            )))
        }.onFailure {
            mutableState.update { it.copy(groupDirectoryLoading = false, groupDirectoryFailed = true) }
        }
    }
    fun loadMore() { val cursor = mutableState.value.home.nextCursor ?: return; if (mutableState.value.feedLoading) return
        viewModelScope.launch {
            mutableState.update { it.copy(feedLoading = true, feedLoadFailed = false) }
            repository.loadFeed(cursor).onSuccess { page ->
                mutableState.update { s -> s.copy(home = s.home.copy(posts = (s.home.posts + page.items).distinctBy(SocialPost::id), nextCursor = page.nextCursor)) }
                feedPagesLoaded += 1
                analytics.record(AnalyticsEvent("paginated_list_page_loaded", mapOf(
                    AnalyticsProperty.Source to "activity_feed",
                    AnalyticsProperty.CountBucket to countBucket(page.items.size),
                    AnalyticsProperty.PageDepthBucket to when { feedPagesLoaded == 2 -> "page_2"; feedPagesLoaded <= 4 -> "pages_3_4"; else -> "page_5_plus" },
                )))
            }.onFailure { mutableState.update { it.copy(feedLoadFailed = true) } }
            mutableState.update { it.copy(feedLoading = false) }
        }
    }
    fun loadMoreConnections() {
        val current = mutableState.value
        if (current.home.connectionNextCursor == null || current.connectionsLoadingMore) return
        viewModelScope.launch {
            mutableState.update { it.copy(connectionsLoadingMore = true, connectionsLoadFailed = false) }
            connectionRefreshLock.withLock {
                val latestCursor = mutableState.value.home.connectionNextCursor
                if (latestCursor != null) repository.loadConnections(accountId ?: return@withLock, localeTag, latestCursor).onSuccess { page ->
                    connectionPagesLoaded += 1
                    analytics.record(AnalyticsEvent("paginated_list_page_loaded", mapOf(
                        AnalyticsProperty.Source to "connections",
                        AnalyticsProperty.CountBucket to countBucket(page.items.size),
                        AnalyticsProperty.PageDepthBucket to when { connectionPagesLoaded == 2 -> "page_2"; connectionPagesLoaded <= 4 -> "pages_3_4"; else -> "page_5_plus" },
                    )))
                }.onFailure { logPresenceFailure("connections_page_load", it); mutableState.update { it.copy(connectionsLoadFailed = true) } }
            }
            mutableState.update { it.copy(connectionsLoadingMore = false) }
        }
    }
    private val cheerRequests = mutableSetOf<String>()

    /** Feed, activity detail and the comment drawer always receive the same post mutation. */
    private fun updatePost(id: String, transform: (SocialPost) -> SocialPost) {
        mutableState.update { state -> state.copy(
            home = state.home.copy(posts = state.home.posts.map { if (it.id == id) transform(it) else it }),
            selectedActivityPost = state.selectedActivityPost?.let { if (it.id == id) transform(it) else it },
            selectedPost = state.selectedPost?.let { if (it.id == id) transform(it) else it },
        ) }
    }

    private suspend fun persistPost(id: String) {
        val account = accountId ?: return
        val state = mutableState.value
        val post = state.home.posts.firstOrNull { it.id == id }
            ?: state.selectedActivityPost?.takeIf { it.id == id } ?: return
        try {
            repository.cachePost(account, localeTag, post)
            destinations.savePost(account, post)
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            // The server mutation succeeded; a local cache failure must not report it as failed.
            logPresenceFailure("post_cache_write", error)
        }
    }

    fun toggleCheer(post: SocialPost) {
        if (!cheerRequests.add(post.id)) return
        val current = mutableState.value.home.posts.firstOrNull { it.id == post.id }
            ?: mutableState.value.selectedActivityPost?.takeIf { it.id == post.id } ?: post
        val cheered = !current.viewerHasCheered
        updatePost(post.id) { it.copy(viewerHasCheered = cheered, cheerCount = (current.cheerCount + if (cheered) 1 else -1).coerceAtLeast(0)) }
        mutate("social_cheer_toggled") {
            try {
                repository.setCheer(post.id, cheered).getOrElse { error ->
                    updatePost(post.id) { it.copy(viewerHasCheered = current.viewerHasCheered, cheerCount = current.cheerCount) }
                    throw error
                }
                persistPost(post.id)
            } finally { cheerRequests.remove(post.id) }
        }
    }
    fun trackSocialTabSelected(tab: String) = analytics.record(AnalyticsEvent("social_tab_selected", mapOf(
        AnalyticsProperty.SelectionType to tab,
        AnalyticsProperty.EntrySource to "tab_row",
    )))
    fun trackActivityDetailOpened() = analytics.record(AnalyticsEvent("activity_detail_opened", mapOf(AnalyticsProperty.SourceType to "social_feed")))
    fun trackFirstFeedCardVisible(post: SocialPost) = analytics.record(AnalyticsEvent(
        "social_feed_first_card_visible",
        mapOf(AnalyticsProperty.SourceType to if (post.isCurrentUser) "self" else "connection"),
    ))
    fun trackActiveNowExposed(count: Int) = analytics.record(AnalyticsEvent(
        "social_active_now_exposed",
        mapOf(AnalyticsProperty.CountBucket to countBucket(count)),
    ))
    fun trackActiveNowSelected(selection: String) = analytics.record(AnalyticsEvent(
        "social_active_now_selected",
        mapOf(AnalyticsProperty.SelectionType to selection, AnalyticsProperty.EntrySource to "active_now"),
    ))
    fun trackUpcomingExposed(events: List<SocialEvent>) = analytics.record(AnalyticsEvent(
        "social_upcoming_exposed",
        mapOf(
            AnalyticsProperty.CountBucket to countBucket(events.size),
            AnalyticsProperty.SourceType to if (events.any { it.source?.kind == "directInvitation" && !it.joined }) "action_required" else "relevant",
        ),
    ))
    fun trackUpcomingSelected(selection: String) = analytics.record(AnalyticsEvent(
        "social_upcoming_selected",
        mapOf(AnalyticsProperty.SelectionType to selection, AnalyticsProperty.EntrySource to "feed"),
    ))
    fun trackActivitySplitsViewed(count: Int) {
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "social_activity_recorded_splits",
        )))
        analytics.record(AnalyticsEvent("activity_splits_viewed", mapOf(
            AnalyticsProperty.SourceType to "social_feed",
            AnalyticsProperty.CountBucket to countBucket(count),
        )))
    }
    private fun trackActivityFeedLoaded(posts: List<SocialPost>) {
        activityFeedLoadTracked = true
        val source = when {
            posts.isEmpty() -> "empty"
            posts.any { !it.isCurrentUser } -> "connections"
            else -> "self_only"
        }
        val exactTimestampCount = posts.count { it.activity?.startedAt?.isNotBlank() == true }
        val timestampSource = when {
            posts.isEmpty() -> "empty"
            exactTimestampCount == posts.size -> "activity_start"
            exactTimestampCount == 0 -> "post_created_fallback"
            else -> "mixed"
        }
        analytics.record(AnalyticsEvent("activity_feed_loaded", mapOf(
            AnalyticsProperty.CountBucket to countBucket(posts.size),
            AnalyticsProperty.SourceType to source,
            AnalyticsProperty.TimestampSource to timestampSource,
        )))
    }

    fun trackGroupMomentOpened(type: String) = analytics.record(AnalyticsEvent("group_moment_opened", mapOf(
        AnalyticsProperty.EntrySource to "group_detail",
        AnalyticsProperty.SelectionType to type.takeIf { it in setOf("cheer", "completed_activity", "weekly_completion") }.orEmpty().ifEmpty { "other" },
    )))

    suspend fun loadGroupMomentPhoto(url: String): ByteArray? {
        val path = android.net.Uri.parse(url).pathSegments
        val marker = path.indexOf("activity-photos")
        val photoId = path.getOrNull(marker + 1)
        val representation = path.getOrNull(marker + 2)
        if (marker < 0 || photoId == null || representation !in setOf("thumbnail", "content")) return null
        val result = repository.downloadPostPhoto(photoId, thumbnail = representation == "thumbnail")
        result.exceptionOrNull()?.let { error ->
            if (error is CancellationException) throw error
            Log.w("PlainstrideSocial", "Load moment photo failed (HTTP ${(error as? SocialException)?.httpStatus}, type ${error.javaClass.simpleName})")
        }
        return result.getOrNull()
    }

    suspend fun loadGroupMomentResults(eventId: String): Result<ActivityEventResult> {
        val result = repository.eventResults(eventId)
        result.exceptionOrNull()?.let { error ->
            if (error is CancellationException) throw error
            Log.w("PlainstrideSocial", "Load moment participation results failed (HTTP ${(error as? SocialException)?.httpStatus}, type ${error.javaClass.simpleName})")
        }
        analytics.record(AnalyticsEvent("group_moment_results_loaded", buildMap {
            put(AnalyticsProperty.Result, if (result.isSuccess) "success" else "failure")
            result.getOrNull()?.let { put(AnalyticsProperty.CountBucket, countBucket(it.participants.size)) }
        }))
        return result
    }

    private fun countBucket(count: Int) = when (count.coerceAtLeast(0)) {
        0 -> "0"
        1 -> "1"
        in 2..3 -> "2_3"
        in 4..7 -> "4_7"
        else -> "8_plus"
    }
    fun trackActivityPhotoPreviewed() = analytics.record(AnalyticsEvent(
        "photo_previewed",
        mapOf(AnalyticsProperty.SourceType to "activity_detail_carousel"),
    ))
    suspend fun ensureActivityDetail(postId: String): Boolean {
        if (mutableState.value.selectedActivityPost?.id == postId) return true
        val account = accountId
        val cached = mutableState.value.home.posts.firstOrNull { it.id == postId }
            ?: account?.let { destinations.post(it, postId) }
            ?: cachedHome()?.posts?.firstOrNull { it.id == postId }
        if (cached != null) openActivityDetail(cached)
        // Notifications can refer to posts older than the currently loaded feed.
        var cursor: String? = null
        val visited = mutableSetOf<String?>()
        while (visited.add(cursor)) {
            currentCoroutineContext().ensureActive()
            val result = repository.loadFeed(cursor)
            val page = result.getOrElse { error ->
                if (error is kotlinx.coroutines.CancellationException) throw error
                android.util.Log.w("PlainstrideSocial", "notification_post_load failed category=${(error as? SocialException)?.reason ?: SocialError.UNEXPECTED} status=${(error as? SocialException)?.httpStatus} type=${error.javaClass.simpleName}")
                return cached != null
            }
            page.items.firstOrNull { it.id == postId }?.let {
                if (account != null) destinations.savePost(account, it)
                openActivityDetail(it)
                return true
            }
            cursor = page.nextCursor ?: break
        }
        android.util.Log.i("PlainstrideSocial", "notification_post_load unavailable in visible feed")
        closeActivityDetail()
        return false
    }

    fun openActivityDetail(post: SocialPost) {
        val activity = post.activity ?: return
        val firstOpen = mutableState.value.selectedActivityPost?.id != post.id
        activityPhotoJob?.cancel()
        mutableState.update { state -> state.copy(
            home = state.home.copy(posts = state.home.posts.map { if (it.id == post.id) post else it }),
            selectedActivityPost = post,
            activityDetailPhotos = activity.photos,
            activityDetailPhotosLoading = activity.totalPhotoCount > activity.photos.size,
            activityDetailPhotoBytes = emptyMap(),
        ) }
        if (firstOpen) {
            trackActivityDetailOpened()
            trackIndoorExposed(activity, "social_activity_detail")
        }
        if (firstOpen && activity.recognitions.isNotEmpty()) analytics.record(AnalyticsEvent("activity_recognition_viewed", mapOf(
            AnalyticsProperty.SourceType to "social_feed",
            AnalyticsProperty.CountBucket to countBucket(activity.recognitions.size),
        )))
        if (firstOpen && activity.energyKilocalories != null) analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "completed_workout_calories",
            AnalyticsProperty.SourceType to "social_feed",
        )))
        activityPhotoJob = viewModelScope.launch {
            var photos = activity.photos
            if (activity.totalPhotoCount > photos.size) {
                repository.loadPostPhotos(post.id).onSuccess { photos = it }
            }
            if (mutableState.value.selectedActivityPost?.id != post.id) return@launch
            mutableState.update { it.copy(activityDetailPhotos = photos, activityDetailPhotosLoading = false) }
            photos.forEach { photo ->
                launch {
                    repository.downloadPostPhoto(photo.id).onSuccess { bytes ->
                        mutableState.update { state ->
                            if (state.selectedActivityPost?.id == post.id) {
                                state.copy(activityDetailPhotoBytes = state.activityDetailPhotoBytes + (photo.id to bytes))
                            } else state
                        }
                    }
                }
            }
        }
    }
    fun loadActivityPhotoContent(photoId: String) {
        val postId = mutableState.value.selectedActivityPost?.id ?: return
        if (mutableState.value.activityDetailPhotoBytes.containsKey("content:$photoId")) return
        viewModelScope.launch {
            repository.downloadPostPhoto(photoId, thumbnail = false).onSuccess { bytes ->
                mutableState.update { state ->
                    if (state.selectedActivityPost?.id == postId) {
                        state.copy(activityDetailPhotoBytes = state.activityDetailPhotoBytes + ("content:$photoId" to bytes))
                    } else state
                }
            }
        }
    }
    suspend fun loadFeedPhotoThumbnail(url: String): ByteArray? {
        val path = android.net.Uri.parse(url).pathSegments
        val marker = path.indexOf("activity-photos")
        val photoId = path.getOrNull(marker + 1)
        val representation = path.getOrNull(marker + 2)
        if (marker >= 0 && photoId != null && representation == "thumbnail") {
            return repository.downloadPostPhoto(photoId, thumbnail = true).getOrNull()
        }
        return null
    }
    fun closeActivityDetail() {
        activityPhotoJob?.cancel()
        activityPhotoJob = null
        mutableState.update { it.copy(
            selectedActivityPost = null,
            activityDetailPhotos = emptyList(),
            activityDetailPhotosLoading = false,
            activityDetailPhotoBytes = emptyMap(),
        ) }
    }
    fun prepareProfile(person: SocialPerson, onReady: () -> Unit) = viewModelScope.launch {
        if (person.isGuest) return@launch
        val account = accountId ?: return@launch
        try {
            repository.cacheProfilePreview(account, person)
            onReady()
        } catch (error: Exception) {
            if (error is CancellationException) throw error
            logGroupFailure("profile_preview_store", error)
            // Cache storage is best effort; the ID-addressed page can still fetch online.
            onReady()
        }
    }
    private suspend fun cachedHome(): SocialHome? = accountId?.let { account ->
        (repository.observeHome(account, localeTag).first() as? CachedSocialHome.Available)?.value
    }

    private fun observeProfile(account: String, id: String) {
        profileObservationJob?.cancel()
        profileObservationJob = viewModelScope.launch {
            repository.observeProfile(account, id).collect { person ->
                if (accountId != account || person == null) return@collect
                mutableState.update { state ->
                    if (person.relationship == "blocked") state.copy(selectedProfile = null, destinationFailed = true, destinationLoading = false)
                    else state.copy(selectedProfile = person)
                }
            }
        }
    }

    fun loadProfile(id: String, entrySource: String) {
        profileJob?.cancel()
        profileRefreshJob?.cancel()
        val account = accountId ?: return
        val revision = ++profileRevision
        observeProfile(account, id)
        profileJob = viewModelScope.launch {
            mutableState.update { it.copy(destinationLoading = true, destinationFailed = false, selectedProfile = null, connectionProfileIsSelf = id == account) }
            val home = cachedHome() ?: mutableState.value.home
            val cached = repository.observeProfile(account, id).first()
                ?: home.connections.firstOrNull { it.id == id }
                ?: repository.cachedProfilePreview(account, id)
                ?: home.posts.firstOrNull { it.author.id == id }?.author
            if (accountId != account || revision != profileRevision) return@launch
            if (cached != null && cached.relationship != "blocked") mutableState.update { it.copy(selectedProfile = cached) }
            val result = repository.profile(account, id)
            if (accountId != account || revision != profileRevision) return@launch
            result.onSuccess { person ->
                mutableState.update { it.copy(selectedProfile = person, destinationLoading = false) }
                if (person.id != account && person.relationship !in setOf("accepted", "connected")) {
                    analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "profile_activities_restricted")))
                }
            }.onFailure {
                if ((it as? SocialException)?.reason in setOf(SocialError.FORBIDDEN, SocialError.NOT_FOUND)) mutableState.update { state -> state.copy(selectedProfile = null) }
                destinationFailure("profile_load", it)
            }
            if (result.isSuccess || cached != null) analytics.record(AnalyticsEvent("social_profile_opened", mapOf(
                AnalyticsProperty.Source to "social", AnalyticsProperty.EntrySource to entrySource,
            )))
        }
    }

    fun loadEvent(id: String, entrySource: String) = viewModelScope.launch {
        val account = accountId ?: return@launch
        val freshness = destinations.eventFreshness(account, id)
        if (mutableState.value.selectedEvent?.id == id && !freshness.accessDenied) return@launch
        eventEntrySource = entrySource
        mutableState.update {
            it.copy(destinationLoading = true, destinationFailed = false, selectedEvent = null,
                eventAttendanceNeedsRefresh = false, eventRsvpNeedsRefresh = freshness.rsvpNeedsRefresh,
                eventUnavailable = freshness.eventUnavailable)
        }
        val revision = eventParticipationRevision
        val cached = if (freshness.accessDenied) null else {
            destinations.event(account, id)
                ?: cachedHome()?.let { home -> (home.upcomingRuns + home.pastEvents).firstOrNull { it.id == id } }
        }
        if (accountId != account || eventParticipationRevision != revision) return@launch
        if (cached != null && !freshness.accessDenied) mutableState.update {
            it.copy(selectedEvent = cached, eventRsvpNeedsRefresh = freshness.rsvpNeedsRefresh)
        }
        val detailRevision = freshness.revision
        val result = repository.event(account, id)
        if (accountId != account || eventParticipationRevision != revision) return@launch
        if (freshness.revision != detailRevision) {
            mutableState.update {
                it.copy(selectedEvent = it.selectedEvent.takeUnless { freshness.accessDenied },
                    destinationLoading = false, destinationFailed = freshness.accessDenied || it.selectedEvent == null,
                    eventRsvpNeedsRefresh = it.eventRsvpNeedsRefresh || freshness.rsvpNeedsRefresh,
                    eventUnavailable = freshness.eventUnavailable)
            }
            return@launch
        }
        result.onSuccess { event ->
            val pendingRsvp = freshness.acceptDetail()
            mutableState.update {
                it.copy(selectedEvent = event, destinationLoading = false, eventRsvpNeedsRefresh = freshness.rsvpNeedsRefresh,
                    eventUnavailable = false)
            }
            resolvePendingRsvp(event, pendingRsvp)
            analytics.record(AnalyticsEvent("activity_event_detail_opened", mapOf(AnalyticsProperty.EntrySource to entrySource)))
            destinations.saveEvent(account, event)
        }.onFailure { error ->
            handleEventDetailFailure(account, id, "event_load", error, opening = true)
        }
    }

    private suspend fun handleEventDetailFailure(
        account: String, eventId: String, operation: String, error: Throwable, opening: Boolean = false,
    ) {
        if (error is CancellationException) throw error
        val failure = error as? SocialException
        val status = failure?.httpStatus
        val accessDenied = status == 403 || status == 404 ||
            failure?.reason == SocialError.FORBIDDEN || failure?.reason == SocialError.NOT_FOUND
        if (accessDenied) {
            val freshness = destinations.eventFreshness(account, eventId)
            freshness.denyAccess(status)
            mutableState.update { state ->
                if (opening || state.selectedEvent?.id == eventId) {
                    state.copy(selectedEvent = null, destinationLoading = false, destinationFailed = true,
                        eventUnavailable = freshness.eventUnavailable)
                } else state
            }
        }
        if (opening) destinationFailure(operation, error) else logGroupFailure(operation, error)
        if (accessDenied) {
            try {
                destinations.remove(account, "event", eventId)
            } catch (cacheError: Exception) {
                if (cacheError is CancellationException) throw cacheError
                logGroupFailure("event_cache_remove", cacheError)
            }
        }
    }

    fun loadInvitation(id: String) = viewModelScope.launch {
        if (mutableState.value.selectedInvitation?.id == id) return@launch
        mutableState.update { it.copy(destinationLoading = true, destinationFailed = false) }
        val account = accountId ?: return@launch
        val initial = destinations.invitation(account, id)
            ?: cachedHome()?.invitations?.firstOrNull { it.id == id || it.objectId == id }
        if (initial != null) mutableState.update { it.copy(selectedInvitation = initial) }
        val refresh = repository.refresh(account, localeTag, SocialPage(emptyList(), null))
        val cached = repository.observeHome(account, localeTag).first()
        val home = (cached as? CachedSocialHome.Available)?.value ?: mutableState.value.home
        val invitation = home.invitations.firstOrNull { it.id == id || it.objectId == id }
        if (invitation == null) {
            if (refresh.isSuccess) mutableState.update { it.copy(selectedInvitation = null) }
            destinationFailure("invitation_load", refresh.exceptionOrNull() ?: SocialException(SocialError.NOT_FOUND))
        } else {
            destinations.saveInvitation(account, invitation)
            mutableState.update { it.copy(selectedInvitation = invitation, destinationLoading = false) }
        }
    }

    fun resolveGroupInvite(token: String, onResolved: (String) -> Unit) = viewModelScope.launch {
        mutableState.update { it.copy(destinationLoading = true, destinationFailed = false) }
        repository.consumeGroupInvite(token).onSuccess { group ->
            accountId?.let { destinations.saveGroup(it, group, null) }
            analytics.record(AnalyticsEvent("group_invite_link_consumed", mapOf(AnalyticsProperty.Result to "success")))
            onResolved(group.id)
        }.onFailure {
            if (it is CancellationException) throw it
            analytics.record(AnalyticsEvent("group_invite_link_consumed", mapOf(AnalyticsProperty.Result to "failure")))
            destinationFailure("group_invite_resolve", it)
        }
    }

    private fun destinationFailure(operation: String, error: Throwable) {
        if (error is CancellationException) throw error
        logGroupFailure(operation, error)
        mutableState.update { it.copy(destinationLoading = false, destinationFailed = true) }
        analytics.record(AnalyticsEvent("social_operation_failed", mapOf(
            AnalyticsProperty.SourceType to operation, AnalyticsProperty.ErrorCategory to "api_unavailable",
        )))
    }
    fun closeTarget() { closeGroup(); mutableState.update { it.copy(selectedEvent = null, selectedInvitation = null) } }
    fun closeEvent()=mutableState.update{it.copy(selectedEvent=null)}
    fun openGroup(group: GroupSummary) = loadGroup(group.id, "groups")

    fun retryGroup() { mutableState.value.selectedGroupId?.let { loadGroup(it, "group_retry", mutableState.value.selectedGroupInvitationId) } }

    fun loadGroup(id: String, entrySource: String, invitationId: String? = null) {
        val targetInvitationId = invitationId ?: if (entrySource == "invitation") mutableState.value.home.invitations.firstOrNull { it.kind == "group" && it.objectId == id }?.id else null
        groupLoadJob?.cancel()
        groupCacheJob?.cancel()
        mutableState.update { it.copy(selectedGroupId = id, selectedGroupInvitationId = targetInvitationId, selectedGroupDetail = null, groupLoading = true, groupLoadFailed = false, groupUnavailable = false) }
        groupLoadJob = viewModelScope.launch {
            val account = accountId
            if (account != null) groupCacheJob = viewModelScope.launch {
                destinations.observeGroup(account, id).collect { group ->
                    if (group != null) mutableState.update { state ->
                        if (state.selectedGroupId == id && !state.groupUnavailable && state.selectedGroupDetail?.invitationPreview == false) state.copy(selectedGroupDetail = group) else state
                    }
                }
            }
            val cached = account?.let { destinations.group(it, id, targetInvitationId) }
                ?: cachedHome()?.groups?.firstOrNull { it.id == id }
            if (cached != null && mutableState.value.selectedGroupId == id) mutableState.update { it.copy(selectedGroupDetail = cached) }
            repository.group(id, targetInvitationId).onSuccess { incoming ->
                val group = if (account != null) destinations.saveGroup(account, incoming, targetInvitationId) else incoming
                if (mutableState.value.selectedGroupId != id) return@onSuccess
                mutableState.update { it.copy(selectedGroupDetail = group, groupLoading = false) }
                analytics.record(AnalyticsEvent("group_opened", mapOf(
                    AnalyticsProperty.EntrySource to entrySource,
                    AnalyticsProperty.SelectionType to if (group.invitationPreview) "invited" else "group",
                )))
                if (group.invitationPreview) analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "group_invitation_preview")))
            }.onFailure { error ->
                if (error is CancellationException) throw error
                if (mutableState.value.selectedGroupId != id) return@onFailure
                logGroupFailure("load group detail", error)
                val unavailable = (error as? SocialException)?.reason in setOf(SocialError.FORBIDDEN, SocialError.NOT_FOUND, SocialError.CONFLICT)
                mutableState.update { it.copy(selectedGroupDetail = if (unavailable) null else it.selectedGroupDetail, groupLoading = false, groupLoadFailed = true, groupUnavailable = unavailable) }
                if (unavailable && account != null) destinations.removeGroup(account, id, targetInvitationId)
            }
        }
    }

    fun respondToGroupPreview(group: GroupSummary, accept: Boolean) {
        val invitation = group.pendingInvitation ?: return
        if (mutableState.value.groupInvitationResponding) return
        val account = accountId
        mutableState.update { it.copy(groupInvitationResponding = true) }
        viewModelScope.launch {
            val result = if (accept) repository.acceptGroupInvitation(invitation.id) else
                repository.respondToInvitation(SocialInvitation(invitation.id, "group", group.name, invitation.sender, group.id), false).map { null }
            if (accountId != account) return@launch
            mutableState.update { it.copy(groupInvitationResponding = false) }
            result.onSuccess { joined ->
                if (account != null) {
                    if (accept && joined != null) {
                        destinations.saveGroup(account, joined, invitation.id)
                        destinations.saveGroup(account, joined, null)
                    } else destinations.removeGroup(account, group.id, invitation.id)
                }
                mutableState.update { state ->
                    val pendingInvitation = joined?.takeIf { it.invitationPreview }?.pendingInvitation
                    val invitations = state.home.invitations.filterNot { it.id == invitation.id } +
                        (pendingInvitation?.let { listOf(SocialInvitation(it.id, "group", group.name, it.sender, group.id, it.status)) } ?: emptyList())
                    state.copy(home = state.home.copy(invitations = invitations, groups = if(joined?.invitationPreview == true) state.home.groups.filterNot { it.id == group.id } else state.home.groups))
                }
                if (mutableState.value.selectedGroupId == group.id) {
                    if (accept && joined != null) mutableState.update { it.copy(selectedGroupDetail = joined) }
                    else closeGroup()
                }
                val properties = mutableMapOf<AnalyticsProperty, Any>(AnalyticsProperty.EntrySource to "group_invitation_preview")
                if (accept) properties[AnalyticsProperty.ParticipantCountBucket] = countBucket(joined?.memberCount ?: group.memberCount)
                analytics.record(AnalyticsEvent(if (accept) "group_invitation_accepted" else "group_invitation_declined", properties))
                if (joined?.invitationPreview == true) analytics.record(AnalyticsEvent("group_membership_request_submitted", mapOf(AnalyticsProperty.SourceType to "member_invitation")))
                messages.emit(if (accept && joined?.invitationPreview == true) SocialMessage.GROUP_MEMBERSHIP_PENDING else if (accept) SocialMessage.GROUP_JOINED else SocialMessage.GROUP_DECLINED)
                refresh()
            }.onFailure { error ->
                if (error is CancellationException) throw error
                logGroupFailure(if (accept) "accept group invitation" else "decline group invitation", error)
                analytics.record(AnalyticsEvent("group_operation_failed", mapOf(
                    AnalyticsProperty.SourceType to "group_invitation_preview", AnalyticsProperty.ErrorCategory to "api_unavailable",
                )))
                messages.emit(SocialMessage.GROUP_INVITATION_FAILED)
                // Revalidate after failure so a revoked/expired invitation loses its actions.
                if (mutableState.value.selectedGroupId == group.id) loadGroup(group.id, "group_retry", invitation.id)
            }
        }
    }

    private fun logGroupFailure(operation: String, error: Throwable) {
        val apiError = error as? SocialException
        Log.w("SocialViewModel", "$operation failed status=${apiError?.httpStatus} category=${apiError?.reason ?: error.javaClass.simpleName}")
    }
    fun consumeGroupInvite(token: String) = mutate("group_invite_link_consumed") { repository.consumeGroupInvite(token).getOrThrow().let { group -> mutableState.update { it.copy(selectedGroupDetail = group) } }; refresh() }
    fun closeGroup() {
        groupLoadJob?.cancel()
        groupCacheJob?.cancel()
        mutableState.update { it.copy(selectedGroupId = null, selectedGroupInvitationId = null, selectedGroupDetail = null, groupLoading = false, groupLoadFailed = false, groupUnavailable = false) }
    }
    /** Refresh after a nested event returns, retaining the current page on transient failure. */
    fun refreshSelectedGroup() = viewModelScope.launch {
        val state = mutableState.value
        val id = state.selectedGroupId ?: return@launch
        val account = accountId ?: return@launch
        runCatching { repository.group(id, state.selectedGroupInvitationId).getOrThrow() }.onSuccess { incoming ->
            val group = destinations.saveGroup(account, incoming, state.selectedGroupInvitationId)
            if (accountId == account && mutableState.value.selectedGroupId == id) mutableState.update { it.copy(selectedGroupDetail = group, groupLoading = false, groupLoadFailed = false, groupUnavailable = false) }
        }.onFailure { error ->
            if (error is CancellationException) throw error
            logGroupFailure("group_return_refresh", error)
            if ((error as? SocialException)?.reason in setOf(SocialError.FORBIDDEN, SocialError.NOT_FOUND)) {
                destinations.removeGroup(account, id, state.selectedGroupInvitationId)
                if (accountId == account && mutableState.value.selectedGroupId == id) mutableState.update { it.copy(selectedGroupDetail = null, groupUnavailable = true, groupLoadFailed = true) }
            }
        }
    }
    fun joinGroup(group: GroupSummary) = mutate("social_group_membership_changed") { repository.setGroupMembership(group.id, group.role == null).getOrThrow(); if(group.role == null && group.joinPolicy == "request") analytics.record(AnalyticsEvent("group_membership_request_submitted",mapOf(AnalyticsProperty.SourceType to "self_join"))); refresh(); refreshGroupDirectory() }
    fun reportPerson(person: SocialPerson, reason: ReportReason, feedback: (Boolean) -> Unit) = mutate("social_content_reported", SocialMessage.REPORTED, feedback) { repository.reportPerson(person.id, reason).getOrThrow() }
    fun report(post: SocialPost, reason: String) = mutate("social_content_reported", SocialMessage.REPORTED) { repository.reportPost(post.id, ReportReason.entries.firstOrNull { it.wireValue == reason } ?: ReportReason.OTHER).getOrThrow() }
    fun setPostMapVisibility(post: SocialPost, hideRouteEndpoints: Boolean) {
        val account = accountId ?: return
        if (!post.isCurrentUser || post.id in mutableState.value.pendingMapVisibilityPosts) return
        mutableState.update { it.copy(pendingMapVisibilityPosts = it.pendingMapVisibilityPosts + post.id) }
        viewModelScope.launch {
            try {
                connectionRefreshLock.withLock {
                    if (accountId != account) return@withLock
                    val updated = repository.setPostMapVisibility(post.id, hideRouteEndpoints).getOrThrow()
                    if (accountId != account) return@withLock
                    updatePost(post.id) { it.copy(activity = updated.activity, hideRouteEndpoints = updated.hideRouteEndpoints) }
                    persistPost(post.id)
                }
                if (accountId == account) messages.emit(SocialMessage.MAP_VISIBILITY_SAVED)
                trackPostMapVisibility(hideRouteEndpoints, "success")
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                logPresenceFailure("post_map_visibility_update", error)
                if (accountId == account) messages.emit(SocialMessage.MAP_VISIBILITY_FAILED)
                trackPostMapVisibility(hideRouteEndpoints, "failure")
            } finally {
                if (accountId == account) {
                    mutableState.update { it.copy(pendingMapVisibilityPosts = it.pendingMapVisibilityPosts - post.id) }
                }
            }
        }
    }

    private fun trackPostMapVisibility(hideRouteEndpoints: Boolean, result: String) {
        analytics.record(AnalyticsEvent("social_post_map_visibility_changed", mapOf(
            AnalyticsProperty.SelectionType to if (hideRouteEndpoints) "hide_endpoints" else "show_full_route",
            AnalyticsProperty.Result to result,
        )))
    }

    fun deletePost(post: SocialPost) = mutate("social_post_deleted") { repository.deletePost(post.id).getOrThrow(); refresh() }
    fun block(post: SocialPost) = mutate("social_person_blocked", SocialMessage.BLOCKED) {
        val account = accountId ?: return@mutate
        repository.block(post.author.id).getOrThrow()
        repository.revokeProfile(account, post.author.id, blocked = true)
        if (accountId == account) {
            profileRevision++
            profileJob?.cancel()
        profileRefreshJob?.cancel()
            mutableState.update { state -> state.copy(
                selectedProfile = state.selectedProfile?.takeUnless { it.id == post.author.id },
                home = state.home.copy(posts = state.home.posts.filterNot { it.author.id == post.author.id }, connections = state.home.connections.filterNot { it.id == post.author.id }),
            ) }
            refresh()
        }
    }
    fun openComments(post: SocialPost) {
        commentsLoadJob?.cancel()
        mutableState.update { it.copy(selectedPost = post, comments = emptyList(), commentsLoading = true) }
        commentsLoadJob = viewModelScope.launch {
            repository.comments(post.id).onSuccess { comments ->
                mutableState.update { if (it.selectedPost?.id == post.id) it.copy(comments = comments, commentsLoading = false) else it }
            }.onFailure { error ->
                if (error is CancellationException) throw error
                logPresenceFailure("comments_load", error)
                mutableState.update { it.copy(commentsLoading = false) }
                messages.emit(SocialMessage.ACTION_FAILED)
            }
        }
        analytics.record(AnalyticsEvent("social_comments_opened"))
    }
    fun closeComments() {
        commentsLoadJob?.cancel()
        mutableState.update { it.copy(selectedPost = null, comments = emptyList(), commentsLoading = false) }
    }
    fun addComment(body: String, feedback: (Boolean) -> Unit) {
        val post = mutableState.value.selectedPost ?: return
        val clean = body.trim(); if (clean.isEmpty()) return
        mutate("social_comment_created", feedback = feedback, emitFailureMessage = false) {
            val comment = repository.addComment(post.id, clean).getOrThrow()
            updatePost(post.id) { it.copy(commentCount = it.commentCount + 1) }
            mutableState.update { if (it.selectedPost?.id == post.id) it.copy(comments = (it.comments + comment).distinctBy { item -> item.id }) else it }
            persistPost(post.id)
        }
    }
    fun reportComment(comment: SocialComment) = mutate("social_content_reported", SocialMessage.REPORTED) {
        repository.reportComment(comment.id).getOrThrow()
    }
    fun trackIndoorExposed(activity: FeedActivity, source: String = "social_feed") {
        if (!activity.isIndoor) return
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to if (activity.indoorArea?.isValid == true) "social_indoor_area" else "social_indoor_run",
            AnalyticsProperty.SourceType to source,
        )))
    }

    fun trackSaveRouteExposed() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "save_route")))
    fun deleteComment(comment: SocialComment) {
        val post = mutableState.value.selectedPost ?: return
        val previousIndex = mutableState.value.comments.indexOfFirst { it.id == comment.id }
        if (previousIndex < 0) return
        updatePost(post.id) { it.copy(commentCount = (it.commentCount - 1).coerceAtLeast(0)) }
        mutableState.update { it.copy(comments = it.comments.filterNot { item -> item.id == comment.id }) }
        mutate("social_comment_deleted") {
            repository.deleteComment(comment.id).getOrElse { error ->
                updatePost(post.id) { it.copy(commentCount = it.commentCount + 1) }
                mutableState.update { state ->
                    if (state.selectedPost?.id == post.id && state.comments.none { it.id == comment.id }) {
                        state.copy(comments = state.comments.toMutableList().apply { add(previousIndex.coerceAtMost(size), comment) })
                    } else state
                }
                throw error
            }
            persistPost(post.id)
        }
    }

    private var eventParticipationRevision = 0L

    private fun beginEventParticipationChange(eventId: String): String? {
        val account = accountId ?: return null
        val state = mutableState.value
        val freshness = destinations.eventFreshness(account, eventId)
        if (state.selectedEvent?.id != eventId || state.eventParticipationUpdating || state.eventAttendanceNeedsRefresh ||
            state.eventRsvpNeedsRefresh || freshness.rsvpNeedsRefresh || freshness.accessDenied ||
            state.eventCancelling || state.destinationLoading || state.destinationFailed
        ) return null
        eventParticipationRevision++
        mutableState.update { it.copy(eventParticipationUpdating = true) }
        return account
    }

    private fun finishEventParticipationChange(account: String, revision: Long) {
        if (accountId == account && eventParticipationRevision == revision) {
            mutableState.update { it.copy(eventParticipationUpdating = false) }
        }
    }

    fun setEventRsvp(eventId: String, going: Boolean, mode: String = "in_person") {
        val event = mutableState.value.selectedEvent?.takeIf { it.id == eventId } ?: return
        if (event.joined == going) return
        val account = beginEventParticipationChange(eventId) ?: return
        val revision = eventParticipationRevision
        val attempt = EventRsvpAttempt(going, eventEntrySource)
        val freshness = destinations.eventFreshness(account, eventId)
        freshness.beginRsvp(attempt)
        mutableState.update { it.copy(eventRsvpNeedsRefresh = true) }
        viewModelScope.launch {
            try {
                mutableEventAttendanceFeedback.tryEmit(null)
                // A cancelled request may also have reached the server before this destination was popped.
                var needsConfirmation = true
                val result = try {
                    repository.setEventRsvp(account, eventId, going, mode).also { response ->
                        val error = response.exceptionOrNull()
                        if (error is CancellationException) throw error
                        val failure = error as? SocialException
                        val status = failure?.httpStatus
                        needsConfirmation = error != null && when (status) {
                            null -> failure?.reason != SocialError.SIGNED_OUT
                            408 -> true
                            in 400..499 -> false
                            else -> true
                        }
                    }
                } finally {
                    freshness.finishRsvp(needsConfirmation)
                }
                if (accountId != account || eventParticipationRevision != revision) return@launch
                result.onFailure { logGroupFailure("event_rsvp", it) }
                if (needsConfirmation && mutableState.value.selectedEvent?.id != eventId) return@launch
                if (!needsConfirmation) reportEventRsvpResult(eventId, attempt, result.isSuccess)
                refreshParticipationDetail(account, eventId, revision, "event_rsvp_refresh")
                if (result.isSuccess && accountId == account) refresh()
            } finally {
                finishEventParticipationChange(account, revision)
            }
        }
    }

    private suspend fun reportEventRsvpResult(eventId: String, attempt: EventRsvpAttempt, success: Boolean) {
        val outcome = if (success) "success" else "failure"
        analytics.record(AnalyticsEvent("activity_event_rsvp_result", mapOf(
            AnalyticsProperty.EntrySource to attempt.entrySource,
            AnalyticsProperty.SelectionType to if (attempt.going) "join" else "leave",
            AnalyticsProperty.Result to outcome,
        )))
        analytics.record(AnalyticsEvent("social_event_rsvp_changed", mapOf(AnalyticsProperty.Result to outcome)))
        if (mutableState.value.selectedEvent?.id == eventId) {
            mutableEventAttendanceFeedback.emit(when {
                !success -> EventAttendanceFeedback.RSVP_FAILED
                attempt.going -> EventAttendanceFeedback.RSVP_JOINED
                else -> EventAttendanceFeedback.RSVP_LEFT
            })
        }
    }

    private suspend fun resolvePendingRsvp(event: SocialEvent, attempt: EventRsvpAttempt?) {
        if (attempt != null) reportEventRsvpResult(event.id, attempt, success = event.joined == attempt.going)
    }

    internal fun changeEventAttendance(eventId: String, action: EventAttendanceAction) {
        val state = mutableState.value
        val event = state.selectedEvent?.takeIf { it.id == eventId } ?: return
        if (action != event.attendanceAction(java.time.Instant.now())) return
        val account = beginEventParticipationChange(eventId) ?: return
        val revision = eventParticipationRevision
        // A write may reach the server even when its response is lost. Only a fresh snapshot can enable more commands.
        mutableState.update { it.copy(eventAttendanceNeedsRefresh = true) }
        viewModelScope.launch {
            try {
                mutableEventAttendanceFeedback.emit(null)
                val arrivalAction = action == EventAttendanceAction.CHECK_IN
                val result = if (arrivalAction) repository.setEventArrival(account, eventId, arrived = true)
                    else repository.setEventFinish(account, eventId, finished = true)
                val operation = if (arrivalAction) "activity_event_arrival_changed" else "activity_event_finish_changed"
                result.onFailure { error ->
                    if (error is CancellationException) throw error
                    logGroupFailure(operation, error)
                }
                if (accountId != account || eventParticipationRevision != revision) return@launch
                analytics.record(AnalyticsEvent(operation, mapOf(
                    AnalyticsProperty.SelectionType to when (action) {
                        EventAttendanceAction.CHECK_IN -> "arrive"
                        EventAttendanceAction.FINISH -> "finish"
                    },
                    AnalyticsProperty.Result to if (result.isSuccess) "success" else "failure",
                )))
                if (mutableState.value.selectedEvent?.id != eventId) return@launch
                if (result.isFailure) mutableEventAttendanceFeedback.emit(EventAttendanceFeedback.UPDATE_FAILED)
                // A competing update or a lost POST response can also leave the displayed snapshot stale.
                val refreshed = refreshParticipationDetail(account, eventId, revision, "event_attendance_refresh")
                if (refreshed == false && result.isSuccess && mutableState.value.selectedEvent?.id == eventId) {
                    mutableEventAttendanceFeedback.emit(EventAttendanceFeedback.REFRESH_FAILED)
                }
            } finally {
                finishEventParticipationChange(account, revision)
            }
        }
    }

    private suspend fun refreshParticipationDetail(account: String, eventId: String, revision: Long, operation: String): Boolean? {
        val freshness = destinations.eventFreshness(account, eventId)
        val detailRevision = freshness.revision
        val result = repository.event(account, eventId)
        if (accountId != account || eventParticipationRevision != revision || freshness.revision != detailRevision) return null
        result.onSuccess {
            if (freshness.awaitingRsvpConfirmation && mutableState.value.selectedEvent?.id != eventId) return null
            publishParticipationChange(account, freshness, it)
        }.onFailure { handleEventDetailFailure(account, eventId, operation, it) }
        return result.isSuccess
    }

    private suspend fun publishParticipationChange(account: String, freshness: EventDetailFreshness, updated: SocialEvent) {
        val pendingRsvp = freshness.acceptDetail()
        mutableState.update { state ->
            if (state.selectedEvent?.id == updated.id) {
                state.copy(selectedEvent = updated, eventAttendanceNeedsRefresh = false,
                    eventRsvpNeedsRefresh = freshness.rsvpNeedsRefresh, destinationFailed = false)
            } else state
        }
        resolvePendingRsvp(updated, pendingRsvp)
        destinations.saveEvent(account, updated)
    }

    private var guestLinkRevision = 0
    private var guestLinkMutationInFlight = false

    fun setGuestLink(eventId: String, enabled: Boolean, completed: () -> Unit) = mutate(
        "weekly_run_guest_link_changed", feedback = { completed() },
        properties = mapOf(AnalyticsProperty.SelectionType to if (enabled) "enabled" else "revoked"),
    ) {
        if (guestLinkMutationInFlight) return@mutate
        guestLinkRevision += 1
        guestLinkMutationInFlight = true
        val account = accountId
        try {
            val guests = repository.setGuestLink(eventId, enabled).getOrThrow()
            if (accountId == account) mutableState.update { state ->
                if (state.selectedEvent?.id == eventId) state.copy(selectedEvent = state.selectedEvent.copy(weeklyGuests = guests)) else state
            }
        } finally {
            guestLinkRevision += 1
            guestLinkMutationInFlight = false
        }
    }

    fun refreshEvent(eventId: String) = viewModelScope.launch {
        val state = mutableState.value
        if (state.destinationLoading || state.eventParticipationUpdating || guestLinkMutationInFlight) return@launch
        val linkRevision = guestLinkRevision
        val participationRevision = eventParticipationRevision
        val account = accountId ?: return@launch
        val freshness = destinations.eventFreshness(account, eventId)
        val detailRevision = freshness.revision
        val result = repository.event(account, eventId)
        val current = mutableState.value
        if (accountId != account || guestLinkRevision != linkRevision || guestLinkMutationInFlight ||
            eventParticipationRevision != participationRevision || freshness.revision != detailRevision ||
            current.selectedEvent?.id != eventId
        ) return@launch
        result.onSuccess { updated ->
            if (current.eventAttendanceNeedsRefresh || current.eventRsvpNeedsRefresh || freshness.rsvpNeedsRefresh) {
                publishParticipationChange(account, freshness, updated)
                if (current.eventAttendanceNeedsRefresh) mutableEventAttendanceFeedback.emit(null)
            } else {
                mutableState.update { it.copy(selectedEvent = updated, destinationFailed = false) }
            }
        }.onFailure { handleEventDetailFailure(account, eventId, "event_poll", it) }
    }
    fun shareActivity(event: SocialEvent, weekly: Boolean, completed: () -> Unit) = mutate("social_activity_link_shared", feedback = { completed() }, properties = mapOf(AnalyticsProperty.SelectionType to if (weekly) "series" else "occurrence")) {
        val account = accountId
        val url = if (weekly) {
            val guests = repository.setGuestLink(event.id, true).getOrThrow()
            if (accountId == account) mutableState.update { state ->
                if (state.selectedEvent?.id == event.id) state.copy(selectedEvent = state.selectedEvent.copy(weeklyGuests = guests)) else state
            }
            requireNotNull(guests.invitationURL)
        } else {
            val invitation = repository.inviteToEvent(event.id, null).getOrThrow()
            "https://plainstride.ai/invite/activity/${requireNotNull(invitation.token)}"
        }
        if (accountId == account) connectionEffects.emit(ConnectionEffect.ShareInvitation(url))
    }
    fun inviteToEvent(event:SocialEvent,person:SocialPerson?)=mutate("social_event_invitation_sent"){repository.inviteToEvent(event.id,person?.id).getOrThrow()}
    fun connect(person: SocialPerson) = profileMutation("social_connection_requested", "profile_connection_request") { account ->
        val response = repository.connect(person.id).getOrThrow()
        if (accountId != account) return@profileMutation
        val direction = if (response.requesterId == account) "outgoing" else "incoming"
        val updated = person.copy(relationshipDetails = SocialRelationship(response.id, response.status, direction), relationship = response.status,
            connectionId = response.id, connectionDirection = direction, recognitions = emptyList())
        repository.reconcileProfile(account, updated)
        mutableState.update { if (it.selectedProfile?.id == person.id) it.copy(selectedProfile = updated) else it }
        refreshProfileAfterMutation(account, person.id)
        refresh()
    }
    fun acceptConnection(connectionId: String) = profileMutation("social_connection_accepted") { account ->
        val person = mutableState.value.selectedProfile?.takeIf { it.connectionId == connectionId }
            ?: mutableState.value.home.connections.firstOrNull { it.connectionId == connectionId }
        repository.accept(connectionId).getOrThrow()
        if (accountId != account) return@profileMutation
        person?.let {
            repository.reconcileProfile(account, it.copy(relationshipDetails = SocialRelationship(connectionId, "accepted", it.connectionDirection ?: "incoming"), relationship = "accepted"))
            refreshProfileAfterMutation(account, it.id)
        }
        refresh()
    }
    private fun profileMutation(event: String, feature: String? = null, operation: suspend (String) -> Unit): Job? {
        val account = accountId ?: return null
        if (mutableState.value.connectionRequestLoading) return null
        profileRevision++
        profileJob?.cancel()
        profileRefreshJob?.cancel()
        mutableState.update { it.copy(connectionRequestLoading = true) }
        return viewModelScope.launch {
            try {
                operation(account)
                if (accountId != account) return@launch
                messages.emit(SocialMessage.ACTION_COMPLETE)
                analytics.record(AnalyticsEvent(event, mapOf(AnalyticsProperty.Result to "success")))
                feature?.let { analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to it, AnalyticsProperty.Result to "success"))) }
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                logGroupFailure("profile_connection_mutation", error)
                if (accountId == account) messages.emit(SocialMessage.ACTION_FAILED)
                analytics.record(AnalyticsEvent(event, mapOf(AnalyticsProperty.Result to "failure")))
                feature?.let { analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to it, AnalyticsProperty.Result to "failure"))) }
            } finally {
                if (accountId == account) mutableState.update { it.copy(connectionRequestLoading = false) }
            }
        }
    }
    private fun refreshProfileAfterMutation(account: String, id: String) {
        profileRefreshJob?.cancel()
        profileRefreshJob = viewModelScope.launch {
            if (accountId != account) return@launch
            // Refresh is best effort: it never changes a successful mutation into a failed action.
            repository.profile(account, id).onFailure { logGroupFailure("profile_refresh_after_connection", it) }
        }
    }
    fun removeConnection(connectionId: String) = mutate("social_connection_removed") {
        removeConnectionAndRefresh(connectionId)
    }
    fun disconnectProfile(connectionId: String, onRemoved: () -> Unit, feedback: (Boolean) -> Unit) = profileMutation("social_connection_removed") { account ->
        removeConnectionAndRefresh(connectionId)
        if (accountId == account) { feedback(true); onRemoved() }
    }
    private suspend fun removeConnectionAndRefresh(connectionId: String) {
        val account = accountId ?: return
        val person = mutableState.value.selectedProfile?.takeIf { it.connectionId == connectionId }
            ?: mutableState.value.home.connections.firstOrNull { it.connectionId == connectionId }
        repository.removeConnection(connectionId).getOrThrow()
        person?.let { repository.revokeProfile(account, it.id) }
        if (accountId != account) return
        profileRevision++
        profileJob?.cancel()
        profileRefreshJob?.cancel()
        mutableState.update { state -> state.copy(
            home = state.home.copy(connections = state.home.connections.filterNot { it.connectionId == connectionId }),
        ) }
        refresh()
    }
    fun trackGroupEventRouteSaved(route: ActivityEventRoute?, linkedGroup: Boolean = true) = analytics.record(AnalyticsEvent(if(route==null) "route_removed" else "route_selected",mapOf(AnalyticsProperty.SourceType to if (linkedGroup) "scheduled_group_run" else "scheduled_activity",AnalyticsProperty.SelectionType to (route?.direction?:"removed"))))
    fun trackGroupCardMinimized(minimized:Boolean) = analytics.record(AnalyticsEvent("feature_exposed",mapOf(AnalyticsProperty.Feature to "today_group_card",AnalyticsProperty.Result to if(minimized)"minimized" else "restored")))
    fun trackGroupRunScannerOpened() = analytics.record(AnalyticsEvent("feature_exposed",mapOf(AnalyticsProperty.Feature to "group_run_qr_scanner")))
    fun scannerOpened() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "connection_qr_scanner")))
    fun inviteByLink() = viewModelScope.launch {
        repository.referralLink().fold(
            onSuccess = { connectionEffects.emit(ConnectionEffect.ShareInvitation(it.url)) },
            onFailure = { connectionEffects.emit(ConnectionEffect.Feedback(ConnectionFeedback.INVITE_LINK_FAILED, closeScanner = false)) },
        )
    }
    fun openConnectionCodeProfile(code: String) {
        if (mutableState.value.connectionProfileLoading ||
            (mutableState.value.connectionProfileCode == code && mutableState.value.selectedProfile != null)) return
        mutableState.update { it.copy(connectionProfileLoading = true, destinationLoading = true, destinationFailed = false, selectedProfile = null, connectionProfileCode = null, connectionProfileIsSelf = false) }
        profileJob?.cancel()
        profileRefreshJob?.cancel()
        val revision = ++profileRevision
        profileJob = viewModelScope.launch {
            val account = accountId ?: return@launch
            destinations.connection(account, code)?.let { preview ->
                if (accountId != account || revision != profileRevision) return@launch
                observeProfile(account, preview.person.id)
                mutableState.update { it.copy(selectedProfile = preview.person, connectionProfileCode = code, connectionProfileIsSelf = preview.isSelf) }
            }
            repository.connectionLinkPreview(code).fold(
                onSuccess = { preview ->
                    if (accountId != account || revision != profileRevision) return@fold
                    val current = repository.profile(account, preview.person.id).getOrElse { error ->
                        logGroupFailure("connection_profile_identity_refresh", error)
                        repository.observeProfile(account, preview.person.id).first() ?: preview.person
                    }
                    if (accountId != account || revision != profileRevision) return@fold
                    if (current.relationship == "blocked") {
                        mutableState.update { it.copy(selectedProfile = null, destinationFailed = true, destinationLoading = false, connectionProfileLoading = false) }
                        return@fold
                    }
                    observeProfile(account, preview.person.id)
                    destinations.saveConnection(account, code, preview.copy(person = current))
                    mutableState.update { it.copy(
                        connectionProfileLoading = false, destinationLoading = false,
                        selectedProfile = current,
                        connectionProfileCode = code,
                        connectionProfileIsSelf = preview.isSelf,
                    ) }
                    analytics.record(AnalyticsEvent("social_profile_opened", mapOf(AnalyticsProperty.EntrySource to "connection_qr_code")))
                },
                onFailure = { error ->
                    if (accountId != account || revision != profileRevision) return@fold
                    if ((error as? SocialException)?.reason in setOf(SocialError.FORBIDDEN, SocialError.NOT_FOUND)) {
                        destinations.remove(account, "connection", code)
                        mutableState.update { it.copy(selectedProfile = null, connectionProfileCode = null) }
                    }
                    mutableState.update { it.copy(connectionProfileLoading = false) }
                    destinationFailure("connection_profile_load", error)
                    val reason = (error as? SocialException)?.reason
                    analytics.record(AnalyticsEvent("social_operation_failed", mapOf(
                        AnalyticsProperty.SourceType to "connection_qr_profile",
                        AnalyticsProperty.ErrorCategory to if (reason in setOf(SocialError.FORBIDDEN, SocialError.NOT_FOUND, SocialError.INVALID_RESPONSE)) "invalid_link" else "api_unavailable",
                    )))
                    connectionEffects.emit(ConnectionEffect.Feedback(ConnectionFeedback.PROFILE_LOAD_FAILED, closeScanner = false))
                },
            )
        }
    }
    fun connectFromConnectionCode() {
        val code = mutableState.value.connectionProfileCode ?: return
        if (mutableState.value.connectionRequestLoading) return
        val revision = ++profileRevision
        profileJob?.cancel()
        profileRefreshJob?.cancel()
        mutableState.update { it.copy(connectionRequestLoading = true) }
        viewModelScope.launch {
            val account = accountId ?: return@launch
            repository.consumeConnectionLink(code).fold(
                onSuccess = { response ->
                    if (accountId != account || revision != profileRevision) return@fold
                    repository.reconcileProfile(account, response.person)
                    mutableState.update { it.copy(connectionRequestLoading = false, selectedProfile = response.person) }
                    analytics.record(AnalyticsEvent("connection_qr_code_request_result", mapOf(
                        AnalyticsProperty.Result to (response.result.takeIf { it in CONNECTION_RESULTS } ?: "unknown"),
                    )))
                    connectionEffects.emit(ConnectionEffect.Feedback(connectionFeedback(response.result), closeScanner = false))
                    if (response.result != "self") refresh()
                },
                onFailure = {
                    if (accountId != account || revision != profileRevision) return@fold
                    logGroupFailure("profile_code_connection_request", it)
                    mutableState.update { it.copy(connectionRequestLoading = false) }
                    analytics.record(AnalyticsEvent("connection_qr_code_request_result", mapOf(AnalyticsProperty.Result to "failure")))
                    connectionEffects.emit(ConnectionEffect.Feedback(ConnectionFeedback.REQUEST_FAILED, closeScanner = false))
                },
            )
        }
    }
    fun setupCommunity(body:SetupGroupBody, photo:String?, completed:(GroupSummary?)->Unit)=viewModelScope.launch {
        val account=accountId
        repository.setupGroup(body).fold(onSuccess={ created ->
            if(accountId!=account) return@fold
            val group=if(photo!=null) {
                pendingGroupPhotos[created.id]=photo
                repository.uploadGroupImage(created.id,photo).fold(onSuccess={ updated -> pendingGroupPhotos.remove(created.id); analytics.record(AnalyticsEvent("group_photo_upload",mapOf(AnalyticsProperty.Result to "success"))); updated },onFailure={ logGroupFailure("group_image_upload",it); analytics.record(AnalyticsEvent("group_photo_upload",mapOf(AnalyticsProperty.Result to "failure"))); messages.emit(SocialMessage.GROUP_PHOTO_FAILED); created })
            } else created
            if(accountId!=account) return@fold
            mutableState.update{it.copy(selectedGroupDetail=group,pendingGroupPhotoIds=pendingGroupPhotos.keys.toSet())}; refresh()
            analytics.record(AnalyticsEvent("group_creation_completed",mapOf(AnalyticsProperty.SelectionType to "community",AnalyticsProperty.SourceType to body.joinPolicy)))
            completed(group)
        },onFailure={ if(accountId==account) { logGroupFailure("group_setup",it); messages.emit(SocialMessage.GROUP_CREATION_FAILED); completed(null) } })
    }
    fun retryGroupPhoto(group:GroupSummary, completed:(Boolean)->Unit={})=viewModelScope.launch {
        if(mutableState.value.groupPhotoRetrying) return@launch
        val photo=pendingGroupPhotos[group.id] ?: return@launch
        val account=accountId
        mutableState.update{it.copy(groupPhotoRetrying=true)}
        try {
            repository.uploadGroupImage(group.id,photo).fold(onSuccess={ updated ->
                if(accountId!=account) return@fold
                pendingGroupPhotos.remove(group.id)
                analytics.record(AnalyticsEvent("group_photo_upload",mapOf(AnalyticsProperty.Result to "success",AnalyticsProperty.SourceType to "retry")))
                mutableState.update{it.copy(selectedGroupDetail=if(it.selectedGroupId==group.id) updated else it.selectedGroupDetail,pendingGroupPhotoIds=pendingGroupPhotos.keys.toSet())}
                refresh(); messages.emit(SocialMessage.ACTION_COMPLETE); completed(true)
            },onFailure={ if(accountId==account) { logGroupFailure("group_image_retry",it); analytics.record(AnalyticsEvent("group_photo_upload",mapOf(AnalyticsProperty.Result to "failure",AnalyticsProperty.SourceType to "retry"))); messages.emit(SocialMessage.GROUP_PHOTO_FAILED); completed(false) } })
        } finally { if(accountId==account) mutableState.update{it.copy(groupPhotoRetrying=false)} }
    }
    suspend fun shareCommunity(id:String):Result<CommunityShareLink> = repository.shareCommunity(id).also { result ->
        result.onFailure { logGroupFailure("group_share_link",it) }
        analytics.record(AnalyticsEvent("group_share_link_created",mapOf(AnalyticsProperty.Result to if(result.isSuccess) "success" else "failure")))
    }
    suspend fun previewCommunity(token:String):Result<CommunityPreview> = repository.previewCommunity(token).also { result -> result.onFailure { logGroupFailure("community_preview",it) }; analytics.record(AnalyticsEvent("group_share_preview",mapOf(AnalyticsProperty.Result to if(result.isSuccess) "success" else "failure"))) }
    suspend fun joinCommunity(token:String):Result<CommunityJoinResult> = repository.joinCommunity(token).also { result ->
        result.onFailure { logGroupFailure("community_join",it) }
        result.onSuccess { response -> response.group?.let { group -> mutableState.update{it.copy(selectedGroupDetail=group)} }; refresh() }
        analytics.record(AnalyticsEvent("group_share_join",mapOf(AnalyticsProperty.Result to (result.getOrNull()?.status ?: "failure"))))
    }
    fun createGroup(template:String,name:String?,city:String?,members:List<SocialPerson>,timeZone:String?,idempotencyKey:String,activityInterests:List<String> = emptyList(),onComplete:(Boolean)->Unit={})=viewModelScope.launch {
        repository.createGroup(template,name,city,members.map{it.id},timeZone,idempotencyKey,activityInterests).fold(
            onSuccess = { created ->
                mutableState.update { it.copy(selectedGroupDetail=created) }
                refresh()
                if (template == "motivation") messages.emit(SocialMessage.GROUP_CREATED)
                analytics.record(AnalyticsEvent("group_creation_completed", mapOf(
                    AnalyticsProperty.EntrySource to "social",
                    AnalyticsProperty.ParticipantCountBucket to countBucket(members.size + 1),
                )))
                if (members.isNotEmpty()) analytics.record(AnalyticsEvent("group_invitation_sent", mapOf(
                    AnalyticsProperty.EntrySource to "creation",
                    AnalyticsProperty.ParticipantCountBucket to countBucket(members.size),
                    AnalyticsProperty.Result to "success",
                )))
                onComplete(true)
            },
            onFailure = {
                messages.emit(SocialMessage.GROUP_CREATION_FAILED)
                analytics.record(AnalyticsEvent("group_creation_failed", mapOf(
                    AnalyticsProperty.EntrySource to "social",
                    AnalyticsProperty.ErrorCategory to "api_unavailable",
                )))
                onComplete(false)
            },
        )
    }
    fun trackGroupTemplateSelected(template:String) = analytics.record(AnalyticsEvent("group_template_selected", mapOf(AnalyticsProperty.SelectionType to template)))
    fun trackGroupInvitePickerOpened() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(
        AnalyticsProperty.Feature to "group_invite_picker",
    )))
    fun inviteToGroup(group:GroupSummary,members:List<SocialPerson>,idempotencyKey:String)=mutate("group_invitation_sent"){repository.inviteToGroup(group.id,members.map{it.id},idempotencyKey).getOrThrow();openGroup(group)}
    fun saveGroupTheme(group: GroupSummary, draft: GroupThemeDraft, completed: (Boolean) -> Unit) = viewModelScope.launch {
        // A theme and a personal commitment are independent server mutations. Publish each
        // accepted snapshot immediately, and retain the editor if either operation fails.
        suspend fun save(event: String, properties: Map<AnalyticsProperty, Any>, operation: suspend () -> GroupSummary): Boolean {
            return try {
                val updated = operation()
                mutableState.update { if (it.selectedGroupId == group.id) it.copy(selectedGroupDetail = updated) else it }
                analytics.record(AnalyticsEvent(event, properties + (AnalyticsProperty.Result to "success")))
                true
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                logGroupFailure(event, error)
                analytics.record(AnalyticsEvent(event, properties + (AnalyticsProperty.Result to "failure")))
                messages.emit(SocialMessage.ACTION_FAILED)
                false
            }
        }
        if (draft.focusChanged && !save("group_theme_changed", mapOf(
                AnalyticsProperty.SelectionType to if (draft.themeKey == "custom") "custom" else "curated",
                AnalyticsProperty.SourceType to draft.apply,
            )) { repository.setGroupFocus(group.id, GroupFocusBody(draft.themeKey, draft.customTitle, draft.customNote, draft.apply)).getOrThrow() }) {
            completed(false)
            return@launch
        }
        if (draft.commitmentChanged && !save("group_target_changed", mapOf(
                AnalyticsProperty.SelectionType to if (draft.hasCommitment) "target" else "cleared",
                AnalyticsProperty.TargetBucket to countBucket(draft.target),
                AnalyticsProperty.SourceType to "now",
            )) { repository.setGroupCommitment(group.id, draft.target.takeIf { draft.hasCommitment }, false).getOrThrow() }) {
            completed(false)
            return@launch
        }
        completed(true)
        if (draft.focusChanged || draft.commitmentChanged) {
            messages.emit(SocialMessage.ACTION_COMPLETE)
            refresh()
        }
    }
    fun trackGroupActivityMapOpened() = analytics.record(AnalyticsEvent("feature_exposed", mapOf(AnalyticsProperty.Feature to "activity_event_location_picker")))

    fun trackGroupActivityLocation(source: String) = analytics.record(AnalyticsEvent("activity_event_location_selected", mapOf(AnalyticsProperty.SourceType to source)))
    fun createPlannedActivity(body: CreateEventBody, completed: (Boolean) -> Unit, onCreated: (SocialEvent) -> Unit = {}) = mutate("activity_event_created", feedback = completed) {
        val event=repository.createEvent(body).getOrThrow()
        refresh()
        onCreated(event)
    }
    fun createGroupActivity(group: GroupSummary, body: CreateEventBody, completed: (Boolean) -> Unit) = mutate("group_activity_created", feedback = completed) {
        repository.createEvent(body.copy(groupId = group.id)).getOrThrow()
        if (body.recurrence != null) analytics.record(AnalyticsEvent("activity_event_recurrence_configured", mapOf(AnalyticsProperty.SelectionType to "weekly", AnalyticsProperty.SourceType to "group_activity")))
        openGroup(group)
    }
    fun saveMembershipPolicy(group:GroupSummary,joinPolicy:String,approvalRequired:Boolean,memberInvitesAllowed:Boolean,completed:(Boolean)->Unit)=mutate("group_membership_policy_changed", feedback=completed, properties=mapOf(AnalyticsProperty.SourceType to joinPolicy, AnalyticsProperty.SelectionType to if(approvalRequired) "approval_required" else "direct", AnalyticsProperty.ChangeType to if(memberInvitesAllowed) "member_invites_on" else "member_invites_off")) {
        val updated=repository.updateGroupMembershipPolicy(group.id,joinPolicy,approvalRequired,memberInvitesAllowed).getOrThrow()
        mutableState.update { if(it.selectedGroupId==group.id) it.copy(selectedGroupDetail=updated) else it }
        refresh()
    }
    fun reviewMembership(group:GroupSummary,requestId:String,approve:Boolean,completed:(Boolean)->Unit)=mutate("group_membership_request_reviewed", feedback=completed, properties=mapOf(AnalyticsProperty.SourceType to if(approve) "approve" else "deny")) {
        val updated=repository.reviewGroupMembership(group.id,requestId,approve).getOrThrow()
        mutableState.update { if(it.selectedGroupId==group.id) it.copy(selectedGroupDetail=updated) else it }
        refresh()
    }
    fun updatePlannedEvent(event:SocialEvent,body:CreateEventBody,completed:(Boolean)->Unit)=mutate("activity_event_series_changed", feedback=completed, properties=mapOf(AnalyticsProperty.SelectionType to body.scope)) {
        val updated=repository.updateEvent(event.id,body).getOrThrow()
        mutableState.update { if(it.selectedEvent?.id==event.id) it.copy(selectedEvent=updated) else it }
        refresh()
    }
    fun cancelPlannedEvent(event: SocialEvent, scope: String, completed: (Boolean) -> Unit) {
        if (mutableState.value.eventCancelling) return
        val account = accountId ?: return
        mutableState.update { it.copy(eventCancelling = true) }
        viewModelScope.launch {
            try {
                val result = runCatching { repository.cancelEvent(event.id, scope).getOrThrow() }
                result.exceptionOrNull()?.let { if (it is CancellationException) throw it }
                val properties = mapOf(AnalyticsProperty.EntrySource to eventEntrySource, AnalyticsProperty.GroupRunEnabled to (event.group != null), AnalyticsProperty.Result to if (result.isSuccess) "success" else "failure")
                analytics.record(AnalyticsEvent("activity_event_cancellation_result", properties))
                if (event.seriesId != null) analytics.record(AnalyticsEvent("activity_event_series_changed", mapOf(AnalyticsProperty.SelectionType to scope, AnalyticsProperty.Result to if (result.isSuccess) "success" else "failure")))
                val updated = result.getOrElse { error ->
                    if (error is CancellationException) throw error
                    logGroupFailure("cancel_planned_event", error)
                    messages.emit(SocialMessage.EVENT_CANCELLATION_FAILED)
                    completed(false)
                    return@launch
                }
                destinations.recordCancellation(account, updated)
                try { repository.removeCancelledEvent(account, localeTag, event.id) }
                catch (error: Exception) {
                    if (error is CancellationException) throw error
                    logGroupFailure("cancel_event_home_cache", error)
                }
                mutableState.update { if (it.selectedEvent?.id == event.id) it.copy(selectedEvent = updated) else it }
                // Returning Group pages refresh the canonical list, including all edited
                // recurrence segments. A refresh failure must never undo cancellation or
                // keep this detail open after the server has accepted the mutation.
                refresh()
                completed(true)
            } finally {
                mutableState.update { it.copy(eventCancelling = false) }
            }
        }
    }
    fun setGroupArchived(group:GroupSummary,archived:Boolean)=mutate("group_lifecycle_changed"){repository.setGroupArchived(group.id,archived).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}};refresh()}
    fun renameGroup(group:GroupSummary,name:String)=mutate("group_renamed"){repository.renameGroup(group.id,name).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}};refresh()}
    fun saveGroupSettings(group:GroupSummary,name:String,city:String,resetWeekday:Int,timeZone:String,apply:String,muted:Boolean,applyChanged:Boolean,allowMembersToPlan:Boolean)=viewModelScope.launch {
        runCatching {
            var updated = group
            val detailsChanged = name.trim() != group.name || city.trim() != group.city.orEmpty()
            val memberActivityCreationChanged = allowMembersToPlan != group.memberActivityCreation
            if (detailsChanged || memberActivityCreationChanged) {
                val detailsUpdate = repository.updateGroupDetails(group.id, name, city, allowMembersToPlan.takeIf { memberActivityCreationChanged })
                if (memberActivityCreationChanged && detailsUpdate.isFailure) analytics.record(AnalyticsEvent("group_membership_policy_changed", mapOf(
                    AnalyticsProperty.SourceType to "group_settings",
                    AnalyticsProperty.SelectionType to if (allowMembersToPlan) "enabled" else "disabled",
                    AnalyticsProperty.ChangeType to "member_activity_creation",
                    AnalyticsProperty.Result to "failure",
                )))
                updated = detailsUpdate.getOrThrow()
                if (name.trim() != group.name) analytics.record(AnalyticsEvent("group_name_changed"))
                if (city.trim() != group.city.orEmpty()) analytics.record(AnalyticsEvent("group_location_changed"))
                if (memberActivityCreationChanged) {
                    analytics.record(AnalyticsEvent("group_membership_policy_changed", mapOf(
                        AnalyticsProperty.SourceType to "group_settings",
                        AnalyticsProperty.SelectionType to if (allowMembersToPlan) "enabled" else "disabled",
                        AnalyticsProperty.ChangeType to "member_activity_creation",
                        AnalyticsProperty.Result to "success",
                    )))
                }
            }
            if (resetWeekday != group.resetWeekday || timeZone.trim() != group.timeZone || applyChanged) {
                updated = repository.updateGroupCalendar(group.id, resetWeekday, timeZone.trim(), apply).getOrThrow()
                analytics.record(AnalyticsEvent("group_calendar_changed", mapOf(AnalyticsProperty.SourceType to apply)))
            }
            if (muted != group.currentUserMuted) {
                updated = repository.muteGroup(group.id, muted).getOrThrow()
                analytics.record(AnalyticsEvent("group_notifications_changed", mapOf(AnalyticsProperty.SelectionType to if (muted) "muted" else "unmuted")))
            }
            mutableState.update { it.copy(selectedGroupDetail = updated) }
            refresh()
        }.onSuccess { messages.emit(SocialMessage.GROUP_SETTINGS_SAVED) }
            .onFailure {
                Log.w("SocialViewModel", "Group settings save failed (${it.javaClass.simpleName})")
                analytics.record(AnalyticsEvent("group_operation_failed", mapOf(
                    AnalyticsProperty.SourceType to "group_settings",
                    AnalyticsProperty.ErrorCategory to "api_unavailable",
                )))
                messages.emit(SocialMessage.GROUP_SETTINGS_FAILED)
            }
    }
    fun cancelGroupInvitation(group:GroupSummary,invitationId:String)=mutate("group_invitation_cancelled"){repository.cancelGroupInvitation(group.id,invitationId).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}};refresh()}
    fun updateGroupMemberRole(group:GroupSummary,userId:String,role:String)=mutate("group_member_role_changed"){repository.updateGroupMemberRole(group.id,userId,role).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}};refresh()}
    fun transferGroupOwnership(group:GroupSummary,userId:String)=mutate("group_ownership_transferred"){repository.transferGroupOwnership(group.id,userId).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}};refresh()}
    fun createGroupNotice(group:GroupSummary,title:String?,body:String,pinned:Boolean)=mutate("group_notice_published"){repository.createGroupNotice(group.id,title,body,pinned).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}}}
    fun markGroupNoticesRead(group:GroupSummary)=mutate("group_notices_read"){repository.markGroupNoticesRead(group.id).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}}}
    fun setGroupCommitment(group:GroupSummary,target:Int?,skipped:Boolean)=mutate("group_personal_target_changed"){repository.setGroupCommitment(group.id,target,skipped).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}};refresh()}
    fun muteGroup(group:GroupSummary,muted:Boolean)=mutate("group_notifications_changed"){repository.muteGroup(group.id,muted).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}}}
    fun leaveGroup(group:GroupSummary)=mutate("group_member_left"){repository.leaveGroup(group.id).getOrThrow();closeGroup();refresh()}
    fun removeGroupMember(group:GroupSummary,userId:String)=mutate("group_member_removed"){repository.removeGroupMember(group.id,userId).getOrThrow().let{updated->mutableState.update{it.copy(selectedGroupDetail=updated)}};refresh()}
    fun trackGroupMembersOpened(memberCount: Int) = analytics.record(AnalyticsEvent("group_members_opened", mapOf(
        AnalyticsProperty.EntrySource to "group_detail",
        AnalyticsProperty.ParticipantCountBucket to when (memberCount.coerceAtLeast(0)) {
            0 -> "0"; 1 -> "1"; in 2..3 -> "2_3"; in 4..7 -> "4_7"; else -> "8_plus"
        },
    )))
    fun respondToInvitation(invitation:SocialInvitation,accept:Boolean,feedback:((Boolean)->Unit)?=null)=mutate("social_invitation_responded",feedback=feedback){repository.respondToInvitation(invitation,accept).getOrThrow();closeTarget();refresh()}
    private var eventEntrySource = "social_upcoming"
    private fun mutate(
        event: String,
        success: SocialMessage = SocialMessage.ACTION_COMPLETE,
        feedback: ((Boolean) -> Unit)? = null,
        failure: SocialMessage = SocialMessage.ACTION_FAILED,
        emitFailureMessage: Boolean = true,
        properties: Map<AnalyticsProperty, Any> = emptyMap(),
        block: suspend () -> Unit,
    ) = viewModelScope.launch {
        runCatching { block() }.onSuccess {
            feedback?.invoke(true)
            messages.emit(success)
            analytics.record(AnalyticsEvent(event, properties + (AnalyticsProperty.Result to "success")))
        }.onFailure { error ->
            if (error is CancellationException) throw error
            val socialError = error as? SocialException
            Log.w("SocialViewModel", "$event failed (type=${error.javaClass.simpleName}, status=${socialError?.httpStatus}, reason=${socialError?.reason})")
            feedback?.invoke(false)
            if (emitFailureMessage) messages.emit(failure)
            analytics.record(AnalyticsEvent(event, properties + (AnalyticsProperty.Result to "failure")))
        }
    }

    private companion object {
        val CONNECTION_RESULTS = setOf("requested", "already_pending", "incoming_pending", "already_connected", "self")
        fun connectionFeedback(result: String) = when (result) {
            "requested" -> ConnectionFeedback.REQUESTED
            "already_pending" -> ConnectionFeedback.ALREADY_PENDING
            "incoming_pending" -> ConnectionFeedback.INCOMING_PENDING
            "already_connected" -> ConnectionFeedback.ALREADY_CONNECTED
            "self" -> ConnectionFeedback.SELF
            else -> ConnectionFeedback.UPDATED
        }
    }
}
