package com.plainstride.outbound.feature.community

import android.content.ContentResolver
import android.net.Uri
import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.AnalyticsProperty
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute
import com.plainstride.outbound.feature.community.planning.AndroidPlannerServices
import com.plainstride.outbound.feature.community.planning.PlannerActivity
import com.plainstride.outbound.feature.community.planning.PlannerCandidate
import com.plainstride.outbound.feature.community.planning.PlannerSource
import com.plainstride.outbound.feature.community.planning.plannerActivity
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch

enum class RouteFindFilter { ALL, SAVED, RACES }

enum class RouteFinderEntry(val importFeature: String) {
    TODAY("today_route_import"),
    SOCIAL("social_route_import"),
    PLANNED_ACTIVITY("planned_activity_route_import"),
    SAVED_LIBRARY("my_routes_file_import"),
}

data class FindRoutesState(val ownerId: String? = null, val presentationId: String? = null, val query: String = "", val saved: Boolean = false, val races: Boolean = false,
    val routes: List<FindRouteSummary> = emptyList(), val loading: Boolean = false, val failed: Boolean = false,
    val selected: FindRouteSummary? = null, val preview: PlannerCandidate? = null, val resolving: Boolean = false,
    val changing: Boolean = false, val nextCursor: String? = null,
    val privateRoutes: List<FindRouteSummary> = emptyList(),
    val importDraft: CommunityRoute? = null, val importing: Boolean = false,
) {
    val filter: RouteFindFilter get() = when {
        saved -> RouteFindFilter.SAVED
        races -> RouteFindFilter.RACES
        else -> RouteFindFilter.ALL
    }
    val visibleRoutes: List<FindRouteSummary> get() =
        if (saved) mergeFindRoutes(mergeFindRoutes(emptyList(), privateRoutes, query, true, false), routes, "", true, false)
        else mergeFindRoutes(routes, privateRoutes, query, false, races)
}

/** A completed bookmark changes membership without reviving a departed preview. */
internal fun FindRoutesState.bookmarkCompleted(changed: FindRouteSummary, updateSelected: Boolean): FindRoutesState {
    val ownsPreview=updateSelected && selected?.identity==changed.identity
    return copy(changing=false,
        selected=if(ownsPreview)changed else selected,
        preview=if(ownsPreview)preview?.copy(isSaved=changed.isSaved) else preview,
        routes=routes.map { if(it.identity==changed.identity)it.copy(isSaved=changed.isSaved) else it }.filter { !saved || it.isSaved })
}

@HiltViewModel class FindRoutesViewModel @Inject constructor(
    private val repository: FindRouteRepository,
    private val services: AndroidPlannerServices,
    private val analytics: ProductAnalytics,
) : ViewModel() {
    private val mutable = MutableStateFlow(FindRoutesState())
    val state = mutable.asStateFlow()
    private var account: String? = null
    private var activity = PlannerActivity.RUNNING
    private var activityFilter: PlannerActivity? = null
    private var entry = RouteFinderEntry.TODAY
    private var guard: () -> Boolean = { false }
    private var job: Job? = null
    private var detail: Job? = null
    private var privateRoutesJob: Job? = null
    private var importRead: Job? = null
    private var revision = 0L
    private var detailRevision = 0L
    private var presentationRevision = 0L
    private val feedbackFlow = MutableSharedFlow<Int>(extraBufferCapacity = 1)
    val feedback = feedbackFlow.asSharedFlow()
    fun configure(accountId: String, sport: PlannerActivity?, initialFilter: RouteFindFilter, source: RouteFinderEntry, presentationId: String) {
        if (account == accountId && activityFilter == sport && entry == source && state.value.presentationId == presentationId && guard()) return
        close()
        account = accountId
        activityFilter = sport
        activity = sport ?: PlannerActivity.RUNNING
        entry = source
        guard = services.accountGuard(accountId)
        mutable.value = FindRoutesState(ownerId = accountId, presentationId = presentationId,
            saved = initialFilter == RouteFindFilter.SAVED, races = initialFilter == RouteFindFilter.RACES)
        privateRoutesJob = viewModelScope.launch {
            repository.observePrivate(accountId).collect { routes ->
                if (account == accountId && guard()) {
                    mutable.value = state.value.copy(privateRoutes = routes.filter {
                        it.source == "imported" || sport == null || plannerActivity(it.activityType) == sport
                    })
                }
            }
        }
        intent("find_opened")
        refresh()
    }
    fun query(value: String) {
        mutable.value = state.value.copy(query = value.take(200), routes = emptyList(), nextCursor = null)
        refresh(debounce = true)
    }
    fun submit() { intent("find_search_submitted"); refresh() }
    fun intent(result: String) { services.event(result, activity) }
    fun setFilter(filter: RouteFindFilter, clearQuery: Boolean = false) {
        if (state.value.filter == filter && !clearQuery) return
        mutable.value = state.value.copy(
            query = if (clearQuery) "" else state.value.query, saved = filter == RouteFindFilter.SAVED,
            races = filter == RouteFindFilter.RACES, routes = emptyList(), nextCursor = null,
        )
        intent(when (filter) {
            RouteFindFilter.ALL -> "find_all_filter"
            RouteFindFilter.SAVED -> "find_saved_filter"
            RouteFindFilter.RACES -> "find_race_filter"
        })
        refresh()
    }
    fun refresh(debounce: Boolean = false, more: Boolean = false) {
        val owner=account ?: return
        job?.cancel(); detail?.cancel(); val token=++revision; val value=state.value
        mutable.value=value.copy(loading=true,failed=false,resolving=false)
        job=viewModelScope.launch {
            if (debounce) delay(300)
            try {
                val request=FindRoutesRequest(q=value.query.trim().takeIf { it.isNotBlank() },activityType=activityFilter?.name?.lowercase(),
                    savedOnly=value.saved,raceOnly=value.races,cursor=value.nextCursor.takeIf { more })
                if (!more && value.routes.isEmpty()) {
                    val saved = repository.cachedSaved(owner, request)
                    if (token == revision && guard() && saved.isNotEmpty()) {
                        mutable.value = state.value.copy(routes = saved)
                    }
                }
                val response=repository.find(owner,request)
                if (token==revision && guard()) mutable.value=state.value.copy(routes=(if(more)value.routes+response.routes else response.routes).distinctBy { it.identity },loading=false,failed=response.refreshFailed,nextCursor=response.nextCursor)
                intent(if (response.refreshFailed) "find_failure" else "find_success")
            } catch (error: CancellationException) { throw error } catch (error: Exception) {
                Log.w("PlainstrideRoutes","find_search failed type=${error.javaClass.simpleName}")
                if(token==revision && guard())mutable.value=state.value.copy(loading=false,failed=true)
                services.event("find_failure",activity)
            }
        }
    }
    fun select(summary: FindRouteSummary) {
        val owner=account ?: return
        detail?.cancel();val token=revision;val selectionToken=++detailRevision
        mutable.value=state.value.copy(selected=summary,preview=null,resolving=true)
        detail=viewModelScope.launch {
            try {
                val resolved=repository.resolve(owner,summary)
                if(token==revision && selectionToken==detailRevision && guard())mutable.value=state.value.copy(selected=resolved.summary,preview=resolved.candidate?.let { candidate ->
                    if (candidate.source == PlannerSource.IMPORTED && activityFilter != null) candidate.copy(activity = activity)
                    else candidate.takeIf { activityFilter == null || it.activity == activity }
                },resolving=false)
                services.event("find_preview",activity)
            } catch(error: CancellationException){throw error} catch(error: Exception){
                Log.w("PlainstrideRoutes","find_detail failed type=${error.javaClass.simpleName} status=${(error as? RouteRequestException)?.status}")
                if(token==revision && selectionToken==detailRevision && guard()){mutable.value=state.value.copy(resolving=false);feedbackFlow.tryEmit(R.string.route_action_failed)}
            }
        }
    }
    fun back() {
        if (state.value.importDraft != null || state.value.importing) {
            if (state.value.changing) return
            importRead?.cancel()
            mutable.value = state.value.copy(importDraft = null, importing = false)
            importEvent("preview_cancelled")
            return
        }
        detail?.cancel()
        ++detailRevision
        mutable.value = state.value.copy(selected = null, preview = null, resolving = false)
    }
    fun use(candidate: PlannerCandidate, reverse: Boolean, onUse: (AcceptedPlannerRoute) -> Boolean) {
        val owner = account ?: return
        if (state.value.preview != candidate || state.value.resolving || state.value.changing || !guard()) return
        if (onUse(AcceptedPlannerRoute(owner, candidate, reverse))) {
            services.event("find_used", candidate.activity, candidate.source)
            services.event("accepted", candidate.activity, candidate.source)
        }
    }
    fun importEvent(result: String) {
        analytics.record(AnalyticsEvent("feature_exposed", mapOf(
            AnalyticsProperty.Feature to entry.importFeature, AnalyticsProperty.Result to result,
        )))
    }
    fun openFile(accountId: String, presentationId: String, resolver: ContentResolver, uri: Uri?, fallbackName: String) {
        if (account != accountId || state.value.presentationId != presentationId || !guard() || state.value.changing) return
        if (uri == null) { importEvent("picker_cancelled"); return }
        importRead?.cancel()
        val presentation = presentationRevision
        val sport = activity
        val isCurrent = guard
        mutable.value = state.value.copy(importing = true)
        importRead = viewModelScope.launch {
            try {
                val route = readRouteFile(resolver, uri, sport, fallbackName)
                if (presentation == presentationRevision && isCurrent()) {
                    mutable.value = state.value.copy(importDraft = route, importing = false)
                    importEvent("previewed")
                }
            } catch (error: CancellationException) { throw error } catch (error: Exception) {
                Log.w("PlainstrideRoutes", "find_import_read failed type=${error.javaClass.simpleName}")
                if (presentation == presentationRevision && isCurrent()) {
                    mutable.value = state.value.copy(importing = false)
                    importEvent("file_failed")
                    recordImportOutcome("failure")
                    feedbackFlow.tryEmit(R.string.finder_import_invalid)
                }
            }
        }
    }
    private fun recordImportOutcome(result: String) {
        analytics.record(AnalyticsEvent("route_imported", mapOf(
            AnalyticsProperty.Result to result, AnalyticsProperty.Source to "document_picker",
        )))
    }
    fun saveFile() {
        val draft = state.value.importDraft ?: return
        change("find_import_save", onFailure = { importEvent("save_failed"); recordImportOutcome("failure") }) { owner ->
            repository.saveImport(owner, draft)
            val apply = {
                importEvent("saved")
                recordImportOutcome("success")
                mutable.value = state.value.copy(importDraft = null, selected = null, preview = null)
                setFilter(RouteFindFilter.SAVED, clearQuery = true)
                feedbackFlow.tryEmit(R.string.finder_route_saved)
                Unit
            }
            apply
        }
    }
    fun removeSelected() {
        val selected = state.value.selected?.takeIf { it.isSaved } ?: return
        if (!selected.isOwner && selected.source in setOf("community", "race_course")) {
            bookmark()
            return
        }
        change("find_remove") { owner ->
            when (selected.source) {
                "imported", "generated" -> repository.removePrivate(owner, selected.id)
                "community" -> repository.removePublication(owner, selected)
                else -> error("unsupported_route_removal")
            }
            val apply = {
                val event = if (selected.source == "community") "route_publication_removed" else "route_import_deleted"
                analytics.record(AnalyticsEvent(event, mapOf(AnalyticsProperty.Result to "deleted")))
                if (state.value.selected?.identity == selected.identity) back()
                mutable.value = state.value.copy(routes = state.value.routes.filterNot { it.identity == selected.identity },
                    privateRoutes = state.value.privateRoutes.filterNot { it.identity == selected.identity })
            }
            apply
        }
    }
    fun renameSelected(name: String) {
        val selected = state.value.selected?.takeIf { it.source == "imported" || it.source == "generated" } ?: return
        val title = name.trim().take(120).takeIf(String::isNotEmpty) ?: return
        change("find_rename", onFailure = { intent("find_rename_failed") }) { owner ->
            repository.renamePrivate(owner, selected.id, title)
            val apply = {
                intent("find_renamed")
                if (state.value.selected?.identity == selected.identity) mutable.value = state.value.copy(
                    selected = selected.copy(name = title), preview = state.value.preview?.copy(name = title),
                )
            }
            apply
        }
    }
    private fun change(operation: String, onFailure: () -> Unit = {}, perform: suspend (String) -> (() -> Unit)) {
        val owner = account ?: return
        if (state.value.changing || !guard()) return
        val presentation = presentationRevision
        val isCurrent = guard
        mutable.value = state.value.copy(changing = true)
        viewModelScope.launch {
            try {
                val apply = perform(owner)
                if (presentation == presentationRevision && isCurrent()) {
                    mutable.value = state.value.copy(changing = false)
                    apply()
                }
            } catch (error: CancellationException) { throw error } catch (error: Exception) {
                Log.w("PlainstrideRoutes", "$operation failed type=${error.javaClass.simpleName} status=${(error as? RouteRequestException)?.status}")
                if (presentation == presentationRevision && isCurrent()) {
                    mutable.value = state.value.copy(changing = false)
                    onFailure()
                    feedbackFlow.tryEmit(R.string.route_action_failed)
                }
            }
        }
    }
    fun bookmark() {
        val owner=account ?: return;val selected=state.value.selected?.takeIf { it.isSaved } ?: return
        if(state.value.changing)return
        val original=state.value
        val requestToken=revision
        val selectionToken=detailRevision
        val presentationToken=presentationRevision
        val currentAccount=guard
        val removedIndex=original.routes.indexOfFirst { it.identity==selected.identity }
        // Saved membership disappears immediately; a failed mutation restores its original row.
        mutable.value=original.copy(changing=true,routes=if(original.saved && selected.isSaved)original.routes.filterNot { it.identity==selected.identity } else original.routes)
        viewModelScope.launch {
            try {
                repository.removeBookmark(owner, selected)
                if(presentationToken==presentationRevision && account==owner && currentAccount()){
                    val changed=selected.copy(isSaved=false)
                    mutable.value=state.value.bookmarkCompleted(changed,selectionToken==detailRevision)
                }
                services.event("find_unsaved", activity)
            }catch(error: CancellationException){throw error}catch(error: Exception){
                services.event("find_bookmark_failure",activity)
                Log.w("PlainstrideRoutes","find_bookmark failed type=${error.javaClass.simpleName} status=${(error as? RouteRequestException)?.status}")
                if(presentationToken==presentationRevision && account==owner && currentAccount()){
                    val current=state.value
                    val restore=original.saved && selected.isSaved && removedIndex>=0 && requestToken==revision && current.saved && current.routes.none { it.identity==selected.identity }
                    val rows=if(restore)current.routes.toMutableList().apply { add(removedIndex.coerceAtMost(size),selected) } else current.routes
                    mutable.value=current.copy(changing=false,routes=rows);feedbackFlow.tryEmit(R.string.route_action_failed)
                }
            }
        }
    }
    fun dismiss(presentationId: String) {
        if (state.value.presentationId == presentationId) close()
    }

    override fun onCleared() { close() }

    private fun close() {
        job?.cancel()
        detail?.cancel()
        privateRoutesJob?.cancel()
        importRead?.cancel()
        ++revision
        ++presentationRevision
        account = null
        mutable.value = FindRoutesState()
    }
}
