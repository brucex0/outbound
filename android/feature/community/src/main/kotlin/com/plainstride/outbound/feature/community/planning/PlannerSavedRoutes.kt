package com.plainstride.outbound.feature.community.planning

import android.util.Log
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.hilt.navigation.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.plainstride.outbound.feature.community.*
import com.plainstride.outbound.feature.community.R
import com.plainstride.outbound.core.model.activity.MeasurementUnitSystem
import dagger.hilt.android.lifecycle.HiltViewModel
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import javax.inject.Inject

@HiltViewModel class PlannerSavedRoutesViewModel @Inject constructor(
    private val repository: CommunityRouteRepository, private val services: AndroidPlannerServices,
) : ViewModel() {
    private val mutableLibrary = MutableStateFlow(RouteLibrary())
    val library = mutableLibrary.asStateFlow()
    private val mutableScope = MutableStateFlow(RouteScope.MINE)
    val routeScope = mutableScope.asStateFlow()
    private var account: String? = null
    private var locale = "und"
    private var startOverride: PlannerCoordinate? = null
    var query by mutableStateOf("")
        private set
    private var observer: Job? = null
    fun configure(accountId: String, localeTag: String, start: PlannerCoordinate? = null) {
        if (account == accountId && locale == localeTag && startOverride == start) return
        account = accountId; locale = localeTag; startOverride = start; observe(); refresh()
    }
    private fun observe() {
        val owner = account ?: return
        observer?.cancel()
        observer = viewModelScope.launch { repository.observe(owner, locale, mutableScope.value).collect { mutableLibrary.value = it } }
    }
    fun scope(value: RouteScope) { mutableScope.value = value; query = ""; observe(); refresh() }
    fun search(value: String) { query = value; refresh() }
    fun refresh(): Job = viewModelScope.launch {
        val owner = account ?: return@launch
        try {
            val location = if (mutableScope.value == RouteScope.NEARBY) startOverride ?: services.currentLocation()?.coordinate else null
            repository.refresh(owner, locale, mutableScope.value, query, location?.latitude, location?.longitude).onFailure {
                if (it is CancellationException) throw it
                Log.w("PlainstridePlanner", "saved_library_refresh failed type=${it.javaClass.simpleName}")
            }
        } catch (error: CancellationException) { throw error }
        catch (error: Exception) { Log.w("PlainstridePlanner", "saved_library_refresh failed type=${error.javaClass.simpleName}") }
    }
}

/** The actual route library, with its discovery/import/detail actions and no nested planner. */
@Composable internal fun PlannerSavedRoutes(
    accountId: String, units: MeasurementUnitSystem, accepting: Boolean,
    initialSelection: CommunityRoute?, initialReverse: Boolean,
    onUse: (CommunityRoute?, Boolean) -> Unit, onClose: () -> Unit,
    viewModel: PlannerSavedRoutesViewModel = hiltViewModel(),
) {
    val library by viewModel.library.collectAsStateWithLifecycle()
    val scope by viewModel.routeScope.collectAsStateWithLifecycle()
    val detailViewModel: RouteDestinationViewModel = hiltViewModel(key = "planner_saved_library_detail")
    val detail by detailViewModel.detail.collectAsStateWithLifecycle()
    val loading by detailViewModel.loading.collectAsStateWithLifecycle()
    var detailId by rememberSaveable(accountId) { mutableStateOf<String?>(null) }
    LaunchedEffect(accountId) { viewModel.configure(accountId, java.util.Locale.getDefault().toLanguageTag()) }
    Dialog(onDismissRequest = { if (!accepting) { if (detailId != null) detailId = null else onClose() } }, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Surface(Modifier.fillMaxSize().safeDrawingPadding(), color = MaterialTheme.colorScheme.background) {
            val selectedId = detailId
            if (selectedId != null) {
                CommunityRouteDetailDestination(accountId, selectedId, units,
                    onFollow = { route, reverse -> if (!accepting) onUse(route, reverse) },
                    onBack = { if (!accepting) detailId = null }, onChanged = { viewModel.refresh() },
                    onImportedDelete = { viewModel.refresh() }, selectionMode = true,
                    initialReverse = initialReverse && initialSelection?.id == selectedId, viewModel = detailViewModel)
            } else Column(Modifier.fillMaxSize()) {
                CommunityRouteScreen(accountId = accountId, onOpenRoute = { detailId = it.id },
                    library = library, scope = scope, onScope = viewModel::scope,
                    onRefresh = viewModel::refresh, onSearch = viewModel::search,
                    routeDetail = detail, routeDetailLoading = loading,
                    onLoadDetail = { detailViewModel.load(accountId, it) }, unitSystem = units,
                    searchQuery = viewModel.query, onFindLoop = null, selectionMode = true,
                    initialSelection = initialSelection, initialSelectionReverse = initialReverse,
                    onSelectRoute = { route, reverse -> if (!accepting) onUse(route, reverse) },
                    onDismissSelection = { if (!accepting) onClose() })
            }
        }
    }
}
