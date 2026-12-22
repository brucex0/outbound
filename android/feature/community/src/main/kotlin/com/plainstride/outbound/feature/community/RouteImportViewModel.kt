package com.plainstride.outbound.feature.community

import android.content.ContentResolver
import android.net.Uri
import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.feature.community.planning.AndroidPlannerServices
import com.plainstride.outbound.feature.community.planning.PlannerActivity
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

internal enum class RouteImportWork { FILE, LINK, DIRECTIONS }

internal data class RouteImportState(
    val id: String? = null,
    val reading: RouteImportWork? = null,
    val route: CommunityRoute? = null,
    val link: MapsRouteLink? = null,
    val maps: MapsImportDraft? = null,
    val linkError: MapsLinkProblem? = null,
    val saving: Boolean = false,
    val saved: Boolean = false,
) {
    val inPreview get() = reading != null || route != null || maps != null
}

@HiltViewModel
internal class RouteImportViewModel @Inject constructor(
    private val repository: FindRouteRepository,
    private val planner: AndroidPlannerServices,
    private val mapsImport: MapsRouteImportService,
    private val analytics: ProductAnalytics,
) : ViewModel() {
    private data class Presentation(
        val id: String,
        val account: String,
        val sport: PlannerActivity,
        val entry: RouteFinderEntry,
        val currentAccount: () -> Boolean,
    )

    private var presentation: Presentation? = null
    private var read: Job? = null
    private val mutable = MutableStateFlow(RouteImportState())
    val state = mutable.asStateFlow()
    private val messages = MutableSharedFlow<Int>(extraBufferCapacity = 1)
    val feedback = messages.asSharedFlow()

    fun open(id: String, account: String, sport: PlannerActivity, entry: RouteFinderEntry) {
        if (owner(id) != null) return
        read?.cancel()
        val current = planner.accountGuard(account)
        if (!current()) return
        presentation = Presentation(id, account, sport, entry, current)
        mutable.value = RouteImportState(id = id)
        event("feature_exposed", "opened", feature = "external_route_planning")
    }

    private fun owner(id: String): Presentation? =
        presentation?.takeIf { it.id == id && it.currentAccount() }

    private fun current(expected: Presentation) =
        presentation === expected && expected.currentAccount()

    fun filePickerOpened(id: String) {
        owner(id)?.let { fileEvent(it, "picker_opened") }
    }

    fun filePickerFailed(id: String) {
        val owner = owner(id) ?: return
        fileEvent(owner, "file_failed")
        complete("failure", null)
        messages.tryEmit(R.string.finder_import_invalid)
    }

    fun promptCopied(id: String) {
        if (owner(id) != null) event("feature_exposed", "prompt_copied", feature = "external_route_planning")
    }

    fun openFile(id: String, resolver: ContentResolver, uri: Uri?, fallbackName: String) {
        val owner = owner(id) ?: return
        if (uri == null) {
            fileEvent(owner, "picker_cancelled")
            return
        }
        if (state.value.inPreview || state.value.saving) return
        mutable.value = RouteImportState(id = id, reading = RouteImportWork.FILE)
        read = viewModelScope.launch {
            try {
                val route = readRouteFile(resolver, uri, owner.sport, fallbackName)
                if (current(owner)) {
                    mutable.value = RouteImportState(id = id, route = route)
                    fileEvent(owner, "previewed")
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                Log.w("PlainstrideRoutes", "find_import_read failed type=${error.javaClass.simpleName}")
                if (current(owner)) {
                    mutable.value = RouteImportState(id = id)
                    filePickerFailed(id)
                }
            }
        }
    }

    fun openLink(id: String, text: String, currentLocation: String) {
        val owner = owner(id) ?: return
        if (state.value.inPreview || state.value.saving || text.isBlank()) return
        mutable.value = RouteImportState(id = id, reading = RouteImportWork.LINK)
        read = viewModelScope.launch {
            var link: MapsRouteLink? = null
            try {
                link = MapsRouteLink.extract(text) ?: throw MapsLinkException(MapsLinkProblem.INVALID)
                val draft = mapsImport.plan(link, currentLocation)
                if (current(owner)) {
                    mutable.value = RouteImportState(id = id, link = link, maps = draft, reading = RouteImportWork.DIRECTIONS)
                    finishRebuild(owner, draft)
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (current(owner)) linkFailed(id, link, error)
            }
        }
    }

    fun clearLinkError(id: String) {
        if (owner(id) != null && !state.value.inPreview && state.value.linkError != null) {
            mutable.value = RouteImportState(id = id)
        }
    }

    fun rename(id: String, name: String) {
        if (owner(id) == null || state.value.saving || state.value.saved) return
        val draft = state.value.maps ?: return
        if (state.value.reading != null) return
        mutable.value = state.value.copy(maps = draft.copy(name = name.take(120)))
    }

    fun editStop(id: String, index: Int, name: String) {
        if (owner(id) == null || state.value.reading != null || state.value.saving || state.value.saved) return
        val draft = state.value.maps ?: return
        val stop = draft.stops.getOrNull(index) ?: return
        val input = try {
            mapsStop(name)
        } catch (error: MapsLinkException) {
            Log.w("PlainstrideRoutes", "map_import_stop_edit failed reason=${error.problem.name}")
            mutable.value = state.value.copy(
                maps = draft.copy(stops = draft.stops.toMutableList().apply { this[index] = stop.copy(issue = MapsLinkProblem.PLACE) }),
                route = null, linkError = MapsLinkProblem.PLACE,
            )
            return
        }
        val changed = draft.stops.toMutableList().apply { this[index] = MapsImportStop(input) }
        rebuild(id, draft.copy(stops = changed))
    }

    fun moveStop(id: String, index: Int, offset: Int) {
        val draft = state.value.maps ?: return
        if (index !in draft.stops.indices || index + offset !in draft.stops.indices) return
        val changed = draft.stops.toMutableList().apply { add(index + offset, removeAt(index)) }
        rebuild(id, draft.copy(stops = changed))
    }

    fun removeStop(id: String, index: Int) {
        val draft = state.value.maps ?: return
        if (draft.stops.size <= 2 || index !in draft.stops.indices) return
        rebuild(id, draft.copy(stops = draft.stops.filterIndexed { position, _ -> position != index }))
    }

    fun retry(id: String) {
        state.value.maps?.let { rebuild(id, it) }
    }

    private fun rebuild(id: String, draft: MapsImportDraft) {
        val owner = owner(id) ?: return
        val original = state.value
        if (original.reading != null || original.saving || original.saved) return
        mutable.value = original.copy(reading = RouteImportWork.DIRECTIONS, route = null, maps = draft, linkError = null)
        read = viewModelScope.launch {
            try {
                finishRebuild(owner, draft)
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                if (current(owner)) linkFailed(id, original.link, error)
            }
        }
    }

    private suspend fun finishRebuild(owner: Presentation, draft: MapsImportDraft) {
        val resolved = mapsImport.resolve(draft)
        if (!current(owner)) return
        mutable.value = state.value.copy(maps = resolved)
        if (resolved.stops.any { it.coordinate == null }) {
            mutable.value = state.value.copy(reading = null, linkError = MapsLinkProblem.PLACE)
            return
        }
        val route = mapsImport.rebuild(owner.account, owner.sport, resolved)
        if (current(owner)) mutable.value = state.value.copy(reading = null, route = route)
    }

    private fun linkFailed(id: String, link: MapsRouteLink?, error: Exception) {
        if (owner(id) == null) return
        val linkError = error as? MapsLinkException
        val problem = linkError?.problem ?: MapsLinkProblem.UNAVAILABLE
        Log.w("PlainstrideRoutes", "maps_import failed provider=${link?.provider} reason=$problem type=${linkError?.diagnostic ?: error.javaClass.simpleName}")
        mutable.value = state.value.copy(reading = null, linkError = problem, link = link)
        if (state.value.maps == null) complete("failure", link?.provider, isLink = true)
    }

    fun back(id: String): Boolean {
        val owner = owner(id) ?: return false
        val state = state.value
        if (state.saving) return true
        if (!state.inPreview || state.saved) return false
        read?.cancel()
        if (state.link == null && (state.route != null || state.reading == RouteImportWork.FILE)) fileEvent(owner, "preview_cancelled")
        mutable.value = RouteImportState(id = id)
        return true
    }

    fun close(id: String) {
        if (presentation?.id != id || state.value.saving) return
        back(id)
        read?.cancel()
        presentation = null
        mutable.value = RouteImportState()
    }

    fun save(id: String) {
        val owner = owner(id) ?: return
        val state = state.value
        val route = state.routeForSave() ?: return
        if (state.saving || state.saved) return
        mutable.value = state.copy(saving = true)
        val provider = state.link?.provider
        viewModelScope.launch {
            try {
                repository.saveImport(owner.account, route)
                if (current(owner)) {
                    if (provider == null) fileEvent(owner, "saved")
                    complete("success", provider)
                    mutable.value = mutable.value.copy(route = route, saving = false, saved = true)
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                Log.w("PlainstrideRoutes", "route_import_save failed type=${error.javaClass.simpleName}")
                if (current(owner)) {
                    if (provider == null) fileEvent(owner, "save_failed")
                    complete("failure", provider)
                    mutable.value = mutable.value.copy(saving = false)
                    messages.tryEmit(R.string.route_action_failed)
                }
            }
        }
    }

    private fun fileEvent(owner: Presentation, result: String) =
        event("feature_exposed", result, feature = owner.entry.importFeature)

    private fun complete(result: String, provider: MapsLinkProvider?, isLink: Boolean = provider != null) {
        if (isLink) event("route_import_completed", result, source = provider?.analyticsSource ?: "maps_link_paste")
        else event("route_imported", result, source = "document_picker")
    }

    private fun event(name: String, result: String, feature: String? = null, source: String? = null) {
        analytics.record(AnalyticsEvent(name, buildMap {
            put(AnalyticsProperty.Result, result)
            if (feature != null) put(AnalyticsProperty.Feature, feature)
            if (source != null) {
                put(if (name == "route_import_completed") AnalyticsProperty.SourceType else AnalyticsProperty.Source, source)
            }
        }))
    }
}

internal fun RouteImportState.routeForSave(): CommunityRoute? {
    val route = route ?: return null
    val name = maps?.name?.trim()?.takeIf { it.isNotEmpty() } ?: return route.takeIf { maps == null }
    return route.copy(name = name, plannerSnapshot = route.plannerSnapshot?.copy(name = name))
}
