package com.plainstride.outbound.feature.community

import android.util.Log
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.core.designsystem.*
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import com.plainstride.outbound.feature.community.planning.*
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import javax.inject.Inject

data class FindRoutesState(val ownerId: String? = null, val query: String = "", val saved: Boolean = false, val races: Boolean = false,
    val routes: List<FindRouteSummary> = emptyList(), val loading: Boolean = false, val failed: Boolean = false,
    val selected: FindRouteSummary? = null, val preview: PlannerCandidate? = null, val resolving: Boolean = false,
    val changing: Boolean = false, val nextCursor: String? = null)

/** A completed bookmark changes membership without reviving a departed preview. */
internal fun FindRoutesState.bookmarkCompleted(changed: FindRouteSummary, updateSelected: Boolean): FindRoutesState {
    val ownsPreview=updateSelected && selected?.identity==changed.identity
    return copy(changing=false,
        selected=if(ownsPreview)changed else selected,
        preview=if(ownsPreview)preview?.copy(isSaved=changed.isSaved) else preview,
        routes=routes.map { if(it.identity==changed.identity)it.copy(isSaved=changed.isSaved) else it }.filter { !saved || it.isSaved })
}

@HiltViewModel class FindRoutesViewModel @Inject constructor(private val repository: FindRouteRepository, private val services: AndroidPlannerServices) : ViewModel() {
    private val mutable = MutableStateFlow(FindRoutesState())
    val state = mutable.asStateFlow()
    private var account: String? = null
    private var activity = PlannerActivity.RUNNING
    private var near: PlannerCoordinate? = null
    private var guard: () -> Boolean = { false }
    private var job: Job? = null
    private var detail: Job? = null
    private var revision = 0L
    private var detailRevision = 0L
    private var presentationRevision = 0L
    private val feedbackFlow = MutableSharedFlow<Unit>(extraBufferCapacity=1)
    val feedback = feedbackFlow.asSharedFlow()
    fun configure(accountId: String, sport: PlannerActivity, start: PlannerCoordinate?, saved: Boolean, races: Boolean) {
        if (account == accountId && activity == sport && near == start) return
        close(); account=accountId; activity=sport; near=start; guard=services.accountGuard(accountId)
        mutable.value=FindRoutesState(ownerId=accountId,saved=saved,races=races); services.event("find_opened",activity); refresh()
    }
    fun query(value: String) { mutable.value=state.value.copy(query=value, routes=emptyList(), selected=null,preview=null); refresh(debounce=true) }
    fun submit() { services.event("find_search_submitted",activity); refresh() }
    fun intent(result: String) { services.event(result,activity) }
    fun saved() { mutable.value=state.value.copy(saved=!state.value.saved, routes=emptyList(), selected=null,preview=null); services.event("find_saved_filter",activity); refresh() }
    fun races() { mutable.value=state.value.copy(races=!state.value.races, routes=emptyList(), selected=null,preview=null); services.event("find_race_filter",activity); refresh() }
    fun refresh(debounce: Boolean = false, more: Boolean = false) {
        val owner=account ?: return
        job?.cancel(); detail?.cancel(); val token=++revision; val value=state.value
        mutable.value=value.copy(loading=true,failed=false,resolving=false)
        job=viewModelScope.launch {
            if (debounce) delay(300)
            try {
                val request=FindRoutesRequest(q=value.query.trim().takeIf { it.isNotBlank() },activityType=activity.name.lowercase(),savedOnly=value.saved,raceOnly=value.races,
                    near=near?.takeIf { value.query.isBlank() && !value.saved && !value.races }?.let { FindRoutesNear(it.latitude,it.longitude) },cursor=value.nextCursor.takeIf { more })
                val response=repository.find(owner,request)
                if (token==revision && guard()) mutable.value=state.value.copy(routes=(if(more)value.routes+response.routes else response.routes).distinctBy { it.identity },loading=false,failed=response.refreshFailed,nextCursor=response.nextCursor)
                services.event("find_success",activity)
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
                if(token==revision && selectionToken==detailRevision && guard())mutable.value=state.value.copy(selected=resolved.summary,preview=resolved.candidate?.takeIf { it.activity==activity },resolving=false)
                services.event("find_preview",activity)
            } catch(error: CancellationException){throw error} catch(error: Exception){
                Log.w("PlainstrideRoutes","find_detail failed type=${error.javaClass.simpleName} status=${(error as? RouteRequestException)?.status}")
                if(token==revision && selectionToken==detailRevision && guard()){mutable.value=state.value.copy(resolving=false);feedbackFlow.tryEmit(Unit)}
            }
        }
    }
    fun back() { detail?.cancel();++detailRevision; mutable.value=state.value.copy(selected=null,preview=null,resolving=false) }
    fun bookmark() {
        val owner=account ?: return;val selected=state.value.selected ?: return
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
                repository.bookmark(owner,selected,!selected.isSaved)
                if(presentationToken==presentationRevision && account==owner && currentAccount()){
                    val changed=selected.copy(isSaved=!selected.isSaved)
                    mutable.value=state.value.bookmarkCompleted(changed,selectionToken==detailRevision)
                }
                services.event(if(selected.isSaved)"find_unsaved" else "find_saved",activity)
            }catch(error: CancellationException){throw error}catch(error: Exception){
                services.event("find_bookmark_failure",activity)
                Log.w("PlainstrideRoutes","find_bookmark failed type=${error.javaClass.simpleName} status=${(error as? RouteRequestException)?.status}")
                if(presentationToken==presentationRevision && account==owner && currentAccount()){
                    val current=state.value
                    val restore=original.saved && selected.isSaved && removedIndex>=0 && requestToken==revision && current.saved && current.routes.none { it.identity==selected.identity }
                    val rows=if(restore)current.routes.toMutableList().apply { add(removedIndex.coerceAtMost(size),selected) } else current.routes
                    mutable.value=current.copy(changing=false,routes=rows);feedbackFlow.tryEmit(Unit)
                }
            }
        }
    }
    fun close() { job?.cancel();detail?.cancel();++revision;++presentationRevision;account=null }
}

/** Shared native search/preview for the map-first host and the normal list fallback. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable fun FindRoutesSheet(accountId: String, activity: PlannerActivity, start: PlannerCoordinate?, units: MeasurementUnitSystem,
    onClose: () -> Unit, onPreview: ((PlannerCandidate) -> Unit)? = null, onUse: ((PlannerCandidate) -> Unit)? = null,
    onCustomize: ((PlannerCandidate) -> Unit)? = null, initialSaved: Boolean = false, initialRaces: Boolean = false, viewModel: FindRoutesViewModel = hiltViewModel(key="unified_find_routes")) {
    val observed by viewModel.state.collectAsStateWithLifecycle()
    val state=observed.takeIf { it.ownerId==accountId } ?: FindRoutesState(loading=true)
    val context=LocalContext.current
    val uri=androidx.compose.ui.platform.LocalUriHandler.current
    val focus=androidx.compose.ui.platform.LocalFocusManager.current
    LaunchedEffect(accountId,activity,start){viewModel.configure(accountId,activity,start,initialSaved,initialRaces)}
    DisposableEffect(viewModel){onDispose{viewModel.close()}}
    LaunchedEffect(viewModel){viewModel.feedback.collect{Toast.makeText(context,R.string.route_action_failed,Toast.LENGTH_SHORT).show()}}
    ModalBottomSheet(onDismissRequest=onClose,sheetState=rememberModalBottomSheetState(skipPartiallyExpanded=true),
        properties=ModalBottomSheetProperties(shouldDismissOnBackPress=false)) {
        // The sheet owns a separate dialog dispatcher, just like Today options.
        BackHandler { if(state.selected!=null)viewModel.back() else onClose() }
        Column(Modifier.testTag("find.routes.sheet").fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).padding(horizontal=20.dp).padding(bottom=24.dp),verticalArrangement=Arrangement.spacedBy(12.dp)) {
            val selected=state.selected
            if(selected==null){
                Text(stringResource(R.string.finder_find),style=MaterialTheme.typography.titleLarge)
                OutlinedTextField(value=state.query,onValueChange=viewModel::query,modifier=Modifier.fillMaxWidth().testTag("find.routes.search"),singleLine=true,
                    label={Text(stringResource(R.string.finder_search_routes))},leadingIcon={Icon(Icons.Outlined.Search,null)},
                    keyboardOptions=KeyboardOptions(imeAction=ImeAction.Search),keyboardActions=KeyboardActions(onSearch={focus.clearFocus();viewModel.submit()}))
                FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                    FilterChip(selected=state.saved,onClick=viewModel::saved,label={Text(stringResource(R.string.route_discovery_saved))})
                    FilterChip(selected=state.races,onClick=viewModel::races,label={Text(stringResource(R.string.finder_race_courses))})
                }
                if(state.loading)LinearProgressIndicator(Modifier.fillMaxWidth())
                if(state.failed){Text(stringResource(R.string.finder_search_failed));OutlinedButton(onClick={viewModel.refresh()}){Text(stringResource(R.string.planner_retry))}}
                else if(!state.loading && state.routes.isEmpty())Text(stringResource(R.string.finder_search_empty))
                state.routes.forEach { route ->
                    Column(Modifier.fillMaxWidth().clickable{focus.clearFocus();viewModel.select(route)}.heightIn(min=48.dp).padding(vertical=8.dp),verticalArrangement=Arrangement.spacedBy(4.dp)) {
                        Text(route.name,style=MaterialTheme.typography.titleMedium)
                        Text(findRouteMetadata(route,units),style=MaterialTheme.typography.bodyMedium,color=MaterialTheme.colorScheme.onSurfaceVariant)
                        if(route.isSaved)Text(stringResource(R.string.route_discovery_saved),style=MaterialTheme.typography.labelMedium)
                    }
                }
                if(state.nextCursor!=null)OutlinedButton(onClick={viewModel.refresh(more=true)},enabled=!state.loading){Text(stringResource(R.string.planner_more))}
            } else {
                TextButton(onClick=viewModel::back){Text(stringResource(R.string.planner_back))}
                Text(selected.name,style=MaterialTheme.typography.titleLarge)
                Text(findRouteMetadata(selected,units),style=MaterialTheme.typography.bodyMedium)
                if(state.resolving)LinearProgressIndicator(Modifier.fillMaxWidth())
                val previewPoints=state.preview?.points ?: selected.previewCoordinates()
                if(previewPoints.isNotEmpty())PlainstrideRouteMap(previewPoints.map{MapCoordinate(it.latitude,it.longitude)},Modifier.fillMaxWidth().height(240.dp))
                if(selected.race!=null && previewPoints.isEmpty() && !state.resolving)Text(stringResource(R.string.finder_geometry_unavailable),style=MaterialTheme.typography.bodyMedium)
                selected.race?.let { race ->
                    Text(stringResource(when(race.access){"verified_public"->R.string.finder_public_access;"race_day_only"->R.string.finder_race_day_access;else->R.string.finder_unknown_access}),style=MaterialTheme.typography.bodyMedium)
                    race.attribution?.let { Text(it,style=MaterialTheme.typography.bodySmall) }
                    OutlinedButton(onClick={runCatching { uri.openUri(race.sourceUrl) }.onFailure { Log.w("PlainstrideRoutes","race_source_link failed type=${it.javaClass.simpleName}");Toast.makeText(context,R.string.route_action_failed,Toast.LENGTH_SHORT).show() }}){Text(stringResource(R.string.finder_organizer_map))}
                }
                if(!state.resolving && state.preview==null && selected.source!="race_course")Text(stringResource(R.string.route_library_detail_unavailable_title))
                FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp),verticalArrangement=Arrangement.spacedBy(4.dp)) {
                    val preview=state.preview
                    if(preview!=null && onPreview!=null)Button(onClick={viewModel.intent("find_preview_map");onPreview(preview)}){Text(stringResource(R.string.finder_preview_map))}
                    if(preview!=null && onUse!=null)Button(onClick={viewModel.intent("find_used");onUse(preview)}){Text(stringResource(R.string.planner_use_route))}
                    if(selected.source in setOf("race_course","community"))OutlinedButton(onClick=viewModel::bookmark,enabled=!state.changing){Text(stringResource(if(selected.isSaved)R.string.finder_unsave else R.string.finder_save))}
                    if(preview!=null && onCustomize!=null && preview.activity!=PlannerActivity.CYCLING)OutlinedButton(onClick={viewModel.intent("find_customize");onCustomize(preview)}){Text(stringResource(R.string.finder_customize))}
                }
            }
        }
    }
}
@Composable private fun findRouteMetadata(route: FindRouteSummary, units: MeasurementUnitSystem): String = listOfNotNull(
    route.distanceM?.let { String.format(java.util.Locale.getDefault(),"%.2f %s",it/if(units==MeasurementUnitSystem.metric)1000.0 else 1609.344,if(units==MeasurementUnitSystem.metric)"km" else "mi") }, route.race?.city,
    route.race?.year?.toString(), route.race?.let{stringResource(if(it.distanceCategory=="marathon")R.string.finder_marathon else R.string.finder_half_marathon)},
).joinToString(" · ")
