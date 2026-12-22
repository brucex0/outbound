package com.plainstride.outbound

import android.content.Context
import android.net.Uri
import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.auth.SessionCoordinator
import com.plainstride.outbound.core.auth.SessionState
import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.AccountRequestContext
import com.plainstride.outbound.feature.community.CommunityRoute
import com.plainstride.outbound.feature.community.CommunityRouteRepository
import com.plainstride.outbound.feature.community.R as RouteR
import com.plainstride.outbound.feature.community.MapsLinkProblem
import com.plainstride.outbound.feature.community.ShareRouteSource
import com.plainstride.outbound.feature.community.SharedMapsRouteException
import com.plainstride.outbound.feature.community.SharedMapsRoutePlan
import com.plainstride.outbound.feature.community.SharedMapsRouteRepository
import com.plainstride.outbound.feature.community.SharedRouteFileType
import com.plainstride.outbound.feature.community.readSharedRouteFile
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import java.util.UUID
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal sealed interface SharedRouteInput {
    data class Document(val uri: Uri, val type: SharedRouteFileType) : SharedRouteInput
    data class MapsText(val text: String) : SharedRouteInput
}

internal sealed interface SharedRouteContent {
    data object Loading : SharedRouteContent
    data class Start(val destination: String, val input: String = "", val issue: MapsLinkProblem? = null) : SharedRouteContent
    data class Ready(val route: CommunityRoute, val driving: Boolean = false) : SharedRouteContent
    data class Failed(val problem: MapsLinkProblem) : SharedRouteContent
}

internal data class SharedRoutePreview(
    val id: String,
    val owner: AccountRequestContext,
    val content: SharedRouteContent,
    val source: ShareRouteSource,
    val shown: Boolean = false,
    val saving: Boolean = false,
    val saved: Boolean = false,
    val showPinTip: Boolean = false,
)

/** One pending preview at a time for the lifetime of the activity and its URI grants. */
@HiltViewModel
internal class SharedRouteViewModel @Inject constructor(
    @ApplicationContext private val context: Context,
    private val sessions: SessionCoordinator,
    private val tokens: AccessTokenProvider,
    private val routes: CommunityRouteRepository,
    private val maps: SharedMapsRouteRepository,
    private val analytics: ProductAnalytics,
) : ViewModel() {
    private val queue = ArrayDeque<SharedRouteInput>()
    private var queueGeneration = sessions.generation
    private var queueOwner = tokens.currentContext()
    private var read: Job? = null
    private var mapsPlan: SharedMapsRoutePlan? = null
    private var chosenStart: String? = null
    private val preferences = context.getSharedPreferences("route_share", Context.MODE_PRIVATE)
    private val pending = MutableStateFlow<SharedRoutePreview?>(null)
    val preview = pending.asStateFlow()
    private val messages = Channel<Int>(Channel.BUFFERED)
    val feedback = messages.receiveAsFlow()

    init {
        viewModelScope.launch {
            sessions.state.collect {
                checkScope()
                readNext()
            }
        }
    }

    fun receive(input: SharedRouteInput) {
        checkScope()
        if (sessions.state.value == SessionState.SignedOut) {
            messages.trySend(R.string.shared_route_sign_in)
            return
        }
        if (input in queue) return
        if (queue.size == 4) {
            messages.trySend(RouteR.string.route_action_failed)
            return
        }
        queue.addLast(input)
        readNext()
    }

    fun invalidInput(text: Boolean) {
        Log.w("PlainstrideRouteShare", "read_intent failed reason=invalid_payload")
        messages.trySend(if (text) R.string.shared_route_invalid_link else RouteR.string.finder_import_invalid)
    }

    fun owns(preview: SharedRoutePreview): Boolean =
        pending.value?.id == preview.id && tokens.isCurrent(preview.owner)

    fun shown(preview: SharedRoutePreview) {
        val current = pending.value?.takeIf { owns(preview) && !it.shown } ?: return
        pending.value = current.copy(shown = true)
        record(current.source, "opened")
    }

    fun close(preview: SharedRoutePreview) {
        val current = pending.value?.takeIf { owns(preview) && !it.saving } ?: return
        if (!current.saved) record(current.source, "cancelled")
        read?.cancel()
        read = null
        mapsPlan = null
        chosenStart = null
        pending.value = null
        queue.removeFirstOrNull()
        readNext()
    }

    fun updateStart(preview: SharedRoutePreview, value: String) {
        val current = pending.value?.takeIf { owns(preview) } ?: return
        val start = current.content as? SharedRouteContent.Start ?: return
        if (value.length <= 280) pending.value = current.copy(content = start.copy(input = value, issue = null))
    }

    fun chooseStart(preview: SharedRoutePreview) {
        val current = pending.value?.takeIf { owns(preview) } ?: return
        val start = current.content as? SharedRouteContent.Start ?: return
        if (start.input.isBlank()) return
        chosenStart = start.input
        loadMaps(current)
    }

    fun retry(preview: SharedRoutePreview) {
        val current = pending.value?.takeIf { owns(preview) } ?: return
        val error = current.content as? SharedRouteContent.Failed ?: return
        if (error.problem.retryable) loadMaps(current)
    }

    fun save(preview: SharedRoutePreview) {
        val current = pending.value?.takeIf { owns(preview) && !it.saving && !it.saved } ?: return
        val content = current.content as? SharedRouteContent.Ready ?: return
        pending.value = current.copy(saving = true)
        viewModelScope.launch {
            try {
                val route = content.route
                val saved = route.copy(plannerSnapshot = route.plannerSnapshot?.copy(isSaved = true))
                withContext(Dispatchers.IO) { routes.saveImport(current.owner, saved) }
                update(preview) {
                    val showTip = it.source.isMaps && !preferences.getBoolean(PIN_TIP_SHOWN, false)
                    it.copy(content = content.copy(route = saved), saving = false, saved = true, showPinTip = showTip)
                }
                if (owns(preview)) {
                    if (!current.source.isMaps) messages.trySend(RouteR.string.finder_route_saved)
                    recordImport(current.source, "success")
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (owns(preview)) {
                    messages.trySend(RouteR.string.route_action_failed)
                    recordImport(current.source, "failure")
                }
                Log.w("PlainstrideRouteShare", "save_shared_route failed source=${current.source.eventValue} type=${error.javaClass.simpleName}")
            } finally {
                update(preview) { it.copy(saving = false) }
            }
        }
    }

    fun used(preview: SharedRoutePreview) {
        if (owns(preview)) record(preview.source, "used")
    }

    fun pinTipShown(preview: SharedRoutePreview) {
        val current = pending.value?.takeIf { owns(preview) && it.showPinTip } ?: return
        if (!preferences.getBoolean(PIN_TIP_SHOWN, false)) {
            preferences.edit().putBoolean(PIN_TIP_SHOWN, true).apply()
            record(current.source, "pin_tip_shown")
        }
    }

    fun dismissPinTip(preview: SharedRoutePreview) {
        pinTipShown(preview)
        if (owns(preview)) record(preview.source, "pin_tip_dismissed")
        update(preview) { it.copy(showPinTip = false) }
    }

    private fun checkScope() {
        val owner = tokens.currentContext()
        val generation = owner?.generation ?: sessions.generation
        if (generation != queueGeneration || (queueOwner != null && queueOwner != owner) ||
            sessions.state.value == SessionState.SignedOut) {
            if (sessions.state.value == SessionState.SignedOut && queue.isNotEmpty()) messages.trySend(R.string.shared_route_sign_in)
            read?.cancel()
            read = null
            mapsPlan = null
            chosenStart = null
            queue.clear()
            pending.value = null
        }
        // A cold share can wait without an owner until the existing session is restored.
        queueGeneration = generation
        queueOwner = owner
    }

    private fun readNext() {
        if (pending.value != null || read?.isActive == true || queue.isEmpty()) return
        val owner = tokens.currentContext() ?: return
        when (val input = queue.first()) {
            is SharedRouteInput.Document -> readFile(owner, input)
            is SharedRouteInput.MapsText -> {
                val arrival = SharedRoutePreview(UUID.randomUUID().toString(), owner, SharedRouteContent.Loading, ShareRouteSource.UNKNOWN)
                pending.value = arrival
                loadMaps(arrival)
            }
        }
    }

    private fun readFile(owner: AccountRequestContext, input: SharedRouteInput.Document) {
        read = viewModelScope.launch {
            try {
                val route = readSharedRouteFile(
                    context.contentResolver, input.uri, context.getString(RouteR.string.finder_imported_route), input.type,
                )
                if (tokens.isCurrent(owner)) {
                    pending.value = SharedRoutePreview(route.id, owner, SharedRouteContent.Ready(route), input.type.source)
                    record(input.type.source, "previewed")
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                Log.w("PlainstrideRouteShare", "read_shared_file failed source=${input.type.source.eventValue} type=${error.javaClass.simpleName}")
                if (!tokens.isCurrent(owner)) return@launch
                queue.removeFirst()
                messages.trySend(RouteR.string.finder_import_invalid)
                recordImport(input.type.source, "failure")
            } finally {
                if (tokens.isCurrent(owner)) {
                    read = null
                    readNext()
                }
            }
        }
    }

    private fun loadMaps(preview: SharedRoutePreview) {
        val input = queue.firstOrNull() as? SharedRouteInput.MapsText ?: return
        update(preview) { it.copy(content = SharedRouteContent.Loading) }
        read = viewModelScope.launch {
            try {
                val plan = mapsPlan ?: maps.plan(input.text)
                if (!owns(preview)) return@launch
                mapsPlan = plan
                val start = chosenStart
                val content = if (plan.needsStart && start == null) {
                    SharedRouteContent.Start(plan.destination)
                } else {
                    SharedRouteContent.Ready(maps.rebuild(preview.owner, plan, start), plan.driving)
                }
                update(preview) { it.copy(content = content, source = plan.source) }
                if (owns(preview)) record(plan.source, if (content is SharedRouteContent.Start) "start_required" else "previewed")
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (!owns(preview)) return@launch
                val mapsError = error as? SharedMapsRouteException
                val problem = mapsError?.problem ?: MapsLinkProblem.UNAVAILABLE
                val plan = mapsPlan
                val source = mapsError?.source ?: plan?.source ?: preview.source
                Log.w("PlainstrideRouteShare", "preview_maps failed source=${source.eventValue} reason=${problem.eventValue} type=${mapsError?.diagnostic ?: error.javaClass.simpleName}")
                val canEditStart = plan?.needsStart == true && problem in setOf(
                    MapsLinkProblem.START, MapsLinkProblem.NO_ROUTE, MapsLinkProblem.INVALID,
                )
                val content = if (canEditStart && plan != null) {
                    SharedRouteContent.Start(plan.destination, chosenStart.orEmpty(), issue = problem)
                } else SharedRouteContent.Failed(problem)
                update(preview) { it.copy(content = content, source = source) }
                record(source, problem.eventValue)
            }
        }
    }

    private inline fun update(preview: SharedRoutePreview, change: (SharedRoutePreview) -> SharedRoutePreview) {
        pending.value?.takeIf { owns(preview) }?.let { pending.value = change(it) }
    }

    private fun record(source: ShareRouteSource, result: String) {
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "shared_route_preview",
            AnalyticsProperty.SourceType to source.eventValue,
            AnalyticsProperty.Result to result,
        )))
    }

    private fun recordImport(source: ShareRouteSource, result: String) {
        analytics.record(AnalyticsEvent("route_imported", mapOf(
            AnalyticsProperty.Source to "share_sheet",
            AnalyticsProperty.SourceType to source.eventValue,
            AnalyticsProperty.Result to result,
        )))
    }

    private companion object {
        const val PIN_TIP_SHOWN = "android_share_pin_tip_shown"
    }
}
