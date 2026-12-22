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
import com.plainstride.outbound.feature.community.readSharedGpx
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch

internal data class SharedRoutePreview(
    val owner: AccountRequestContext,
    val route: CommunityRoute,
    val shown: Boolean = false,
    val saving: Boolean = false,
    val saved: Boolean = false,
)

/** One pending preview at a time for the lifetime of the activity and its URI grants. */
@HiltViewModel
internal class SharedRouteViewModel @Inject constructor(
    @ApplicationContext private val context: Context,
    private val sessions: SessionCoordinator,
    private val tokens: AccessTokenProvider,
    private val routes: CommunityRouteRepository,
    private val analytics: ProductAnalytics,
) : ViewModel() {
    private val queue = ArrayDeque<Uri>()
    private var queueGeneration = sessions.generation
    private var read: Job? = null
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

    fun receive(uri: Uri) {
        checkScope()
        if (sessions.state.value == SessionState.SignedOut) {
            messages.trySend(R.string.shared_route_sign_in)
            return
        }
        if (uri in queue) return
        if (queue.size == 4) {
            messages.trySend(RouteR.string.route_action_failed)
            return
        }
        queue.addLast(uri)
        readNext()
    }

    fun owns(preview: SharedRoutePreview): Boolean =
        pending.value?.route?.id == preview.route.id && tokens.isCurrent(preview.owner)

    fun shown(preview: SharedRoutePreview) {
        val current = pending.value?.takeIf { owns(preview) && !it.shown } ?: return
        pending.value = current.copy(shown = true)
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to "shared_route_preview",
            AnalyticsProperty.Result to "opened",
        )))
    }

    fun close(preview: SharedRoutePreview) {
        if (!owns(preview) || pending.value?.saving != false) return
        pending.value = null
        queue.removeFirstOrNull()
        readNext()
    }

    fun save(preview: SharedRoutePreview) {
        val current = pending.value?.takeIf { owns(preview) && !it.saving && !it.saved } ?: return
        pending.value = current.copy(saving = true)
        viewModelScope.launch {
            try {
                routes.saveImport(preview.owner, preview.route)
                if (owns(preview)) {
                    pending.value = pending.value?.copy(saving = false, saved = true)
                    messages.trySend(RouteR.string.finder_route_saved)
                    recordImport("success")
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (owns(preview)) {
                    messages.trySend(RouteR.string.route_action_failed)
                    recordImport("failure")
                }
                Log.w("PlainstrideRoutes", "shared_gpx_save failed type=${error.javaClass.simpleName}")
            } finally {
                if (owns(preview)) pending.value = pending.value?.copy(saving = false)
            }
        }
    }

    private fun checkScope() {
        val generation = sessions.generation
        if (queueGeneration != generation || sessions.state.value == SessionState.SignedOut) {
            read?.cancel()
            read = null
            queue.clear()
            pending.value = null
            queueGeneration = generation
        }
    }

    private fun readNext() {
        if (pending.value != null || read?.isActive == true || queue.isEmpty()) return
        val owner = tokens.currentContext() ?: return
        read = viewModelScope.launch {
            while (queue.isNotEmpty() && tokens.isCurrent(owner)) {
                val uri = queue.first()
                try {
                    val route = readSharedGpx(context.contentResolver, uri, context.getString(RouteR.string.finder_imported_route))
                    if (tokens.isCurrent(owner)) {
                        read = null
                        pending.value = SharedRoutePreview(owner, route)
                    }
                    return@launch
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    Log.w("PlainstrideRoutes", "shared_gpx_read failed type=${error.javaClass.simpleName}")
                    if (!tokens.isCurrent(owner)) return@launch
                    queue.removeFirst()
                    messages.trySend(RouteR.string.finder_import_invalid)
                    recordImport("failure")
                }
            }
        }
    }

    private fun recordImport(result: String) {
        analytics.record(AnalyticsEvent("route_imported", mapOf(
            AnalyticsProperty.Source to "share_sheet",
            AnalyticsProperty.Result to result,
        )))
    }
}
