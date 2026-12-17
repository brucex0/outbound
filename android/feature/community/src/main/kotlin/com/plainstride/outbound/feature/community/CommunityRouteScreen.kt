package com.plainstride.outbound.feature.community
import com.plainstride.outbound.core.designsystem.*
import kotlinx.serialization.json.*
import com.plainstride.outbound.feature.community.planning.*

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.background
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.clickable
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.DirectionsRun
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import android.content.Intent
import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
import java.io.File
import java.util.UUID
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.put
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import androidx.lifecycle.compose.collectAsStateWithLifecycle

/** One route page with substantive content supplied by its existing features. */
@Composable fun UnifiedRouteScreen(mode:String,onMode:(String)->Unit,onBack:()->Unit,content:@Composable ()->Unit) {
 Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
  Row(Modifier.fillMaxWidth().padding(horizontal=8.dp),verticalAlignment=Alignment.CenterVertically) {
   IconButton(onClick=onBack){Icon(Icons.AutoMirrored.Outlined.ArrowBack,stringResource(R.string.planner_back))}
   Text(stringResource(R.string.route_mode_title),Modifier.weight(1f),style=MaterialTheme.typography.titleLarge)
  }
  Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal=16.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
   listOf("generate" to R.string.route_mode_generate,"nearby" to R.string.routes_nearby,"saved" to R.string.route_discovery_saved).forEach { (value,label) ->
    FilterChip(selected=mode==value,onClick={onMode(value)},label={Text(stringResource(label))})
   }
  }
  Box(Modifier.weight(1f)) { content() }
 }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable fun CommunityRouteScreen(
 accountId:String, onOpenRoute:(CommunityRoute)->Unit,
 library:RouteLibrary, scope:RouteScope, onScope:(RouteScope)->Unit, onRefresh:()->Job?, onSearch:(String)->Unit,
 onImport:(Boolean)->Unit={}, bottomContentPadding:androidx.compose.ui.unit.Dp=0.dp, routeDetail:CommunityRoute?=null,
 routeDetailLoading:Boolean=false, onLoadDetail:(String)->Unit={},
 unitSystem:com.plainstride.outbound.core.model.activity.MeasurementUnitSystem=com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric,
 onImportedDelete:()->Unit={}, importRequest:Int=0, searchQuery:String="", selectionMode:Boolean=false,
 initialSelection:CommunityRoute?=null, initialSelectionReverse:Boolean=false,
 onSelectRoute:(CommunityRoute?,Boolean)->Unit={_,_->}, onDismissSelection:()->Unit={}, onFindLoop:(()->Unit)?=null,
 loading:Boolean=false, loadFailed:Boolean=false, embeddedSelection:Boolean=false,
 publicRoutesStart:PlannerCoordinate?=null, publicRoutesActivity:PlannerActivity=PlannerActivity.RUNNING,
 enableUnifiedFind:Boolean=false,
) {
 var findSheet by rememberSaveable(accountId) { mutableStateOf(false) }
 var customize by remember(accountId) { mutableStateOf<PlannerCandidate?>(null) }
 Column(Modifier.fillMaxSize()) {
  if(enableUnifiedFind)OutlinedButton(onClick={findSheet=true},modifier=Modifier.padding(horizontal=16.dp)) { Icon(Icons.Outlined.Search,null);Spacer(Modifier.width(8.dp));Text(stringResource(R.string.finder_search_routes)) }
  SharedCommunityRouteLibrary(accountId,onOpenRoute,library,scope,onScope,onRefresh,onSearch,onImport,routeDetail,routeDetailLoading,onLoadDetail,unitSystem,onImportedDelete,bottomContentPadding,importRequest,searchQuery,selectionMode,initialSelection,initialSelectionReverse,onSelectRoute,onDismissSelection,onFindLoop,loading,loadFailed,embeddedSelection,publicRoutesStart,publicRoutesActivity)
 }
 if(findSheet)FindRoutesSheet(accountId,publicRoutesActivity,publicRoutesStart,unitSystem,onClose={findSheet=false},onUse=if(selectionMode)({candidate->findSheet=false;onSelectRoute(candidate.asCommunityRoute(),false)})else null,
  onCustomize={candidate->customize=candidate;findSheet=false})
 customize?.let { candidate ->
  Dialog(onDismissRequest={customize=null},properties=DialogProperties(usePlatformDefaultWidth=false,decorFitsSystemWindows=false)) {
   val planner:RoutePlannerViewModel=androidx.hilt.navigation.compose.hiltViewModel(key="find_customize_${candidate.source}_${candidate.id}")
   val start=PlannerPlace(candidate.points.first())
   val session=remember(accountId,candidate,planner){planner.session(accountId,candidate.activity,candidate.distanceM.coerceIn(1000.0,50000.0),null,mapFirst=true,initialStart=start)}
   LaunchedEffect(session){session.customize(candidate)}
   Surface(Modifier.fillMaxSize()) {
    RoutePlannerScreen(accountId,candidate.activity,candidate.distanceM.coerceIn(1000.0,50000.0),unitSystem,
     onAccepted={accepted->customize=null;if(selectionMode)onSelectRoute(accepted.candidate.asCommunityRoute(),accepted.reverse)},
     onCancel={customize=null},mapFirst=true,viewModel=planner,initialStart=start,saveOnly=!selectionMode)
   }
  }
 }
}

@Composable
private fun SharedCommunityRouteLibrary(
 accountId:String, onOpenRoute:(CommunityRoute)->Unit,
 library:RouteLibrary,
 scope:RouteScope,
 onScope:(RouteScope)->Unit,
 onRefresh:()->Job?,
 onSearch:(String)->Unit,
 onImport:(Boolean)->Unit,
 routeDetail:CommunityRoute?,
 routeDetailLoading:Boolean,
 onLoadDetail:(String)->Unit,
 unitSystem:com.plainstride.outbound.core.model.activity.MeasurementUnitSystem,
 onImportedDelete:()->Unit,
 bottomContentPadding:androidx.compose.ui.unit.Dp,
 importRequest:Int,
 searchQuery:String, selectionMode:Boolean, initialSelection:CommunityRoute?, initialSelectionReverse:Boolean,
 onSelectRoute:(CommunityRoute?,Boolean)->Unit, onDismissSelection:()->Unit, onFindLoop:(()->Unit)?,
 loading:Boolean, loadFailed:Boolean, embeddedSelection:Boolean,
 publicRoutesStart:PlannerCoordinate?, publicRoutesActivity:PlannerActivity,
) {
 val publicRoutes: PublicRoutesViewModel = androidx.hilt.navigation.compose.hiltViewModel(key = "public_routes")
 val publicState by publicRoutes.state.collectAsStateWithLifecycle()
 LaunchedEffect(accountId, publicRoutesStart, publicRoutesActivity, scope, selectionMode) {
  publicRoutes.configure(accountId,publicRoutesStart,publicRoutesActivity,selectionMode && scope==RouteScope.NEARBY)
 }
 DisposableEffect(publicRoutes) { onDispose { publicRoutes.deactivate() } }
 BackHandler(enabled=selectionMode && !publicState.open,onBack=onDismissSelection)
 val context=LocalContext.current
 val navigationViewModel: RouteDestinationViewModel = androidx.hilt.navigation.compose.hiltViewModel(key = "route_library_navigation")
 val importedRoutes by navigationViewModel.imports.collectAsStateWithLifecycle()
 LaunchedEffect(accountId) { navigationViewModel.startLibrary(accountId, initialSelection) }
 RouteFeedback(navigationViewModel)
 LaunchedEffect(publicRoutes) { publicRoutes.feedback.collect {
  android.widget.Toast.makeText(context,R.string.route_action_failed,android.widget.Toast.LENGTH_SHORT).show()
 } }
 val openRoute: (CommunityRoute) -> Unit = { navigationViewModel.open(accountId, it, onOpenRoute) }
 val keyboardController=LocalSoftwareKeyboardController.current
 val coroutineScope=rememberCoroutineScope()
 var query by rememberSaveable { mutableStateOf(searchQuery) }
 var refreshing by remember { mutableStateOf(false) }
 LaunchedEffect(Unit) { if(scope==RouteScope.DISCOVERY && searchQuery.isBlank()) onScope(RouteScope.NEARBY) }
 var confirmDeleteImported by remember { mutableStateOf<CommunityRoute?>(null) }
 var pendingNearby by remember { mutableStateOf(false) }
 var submittedQuery by rememberSaveable { mutableStateOf(searchQuery.isNotBlank()) }
 val displayedRoutes = if(scope==RouteScope.MINE&&query.isNotBlank())library.routes.filter { it.name.contains(query.trim(),ignoreCase=true)||it.owner.displayName.contains(query.trim(),ignoreCase=true) } else if(scope==RouteScope.DISCOVERY&&searchQuery.isBlank())emptyList() else library.routes
 var handledImportRequest by rememberSaveable { mutableStateOf(0) }
 val locationPermission=rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()){granted->pendingNearby=false;if(granted){query="";submittedQuery=false;onScope(RouteScope.NEARBY)}}
 val importFile=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
  uri ?: return@rememberLauncherForActivityResult
  val route=runCatching{context.contentResolver.openInputStream(uri)?.bufferedReader()?.use{reader->importRoute(reader.readText(),uri.lastPathSegment)}}.getOrNull()
  if(route!=null){
   navigationViewModel.saveImport(accountId,route) { saved ->
    onImport(saved)
    if(saved) {
     openRoute(route)
    }
   }
  }else onImport(false)
 }
 LaunchedEffect(searchQuery) { query=searchQuery;submittedQuery=searchQuery.isNotBlank() }
 LaunchedEffect(importRequest) { if (importRequest > handledImportRequest) { handledImportRequest = importRequest; importFile.launch(arrayOf("application/gpx+xml","application/geo+json","application/json","text/xml","text/plain")) } }
 if(publicState.open) {
  PublicRoutesBrowser(publicState,publicRoutesStart!=null,unitSystem,publicRoutes::close,publicRoutes::preview,publicRoutes::load) {
   publicRoutes.use { route -> onSelectRoute(route,false) }
  }
  return
 }
 PullToRefreshBox(isRefreshing=refreshing||loading,onRefresh={refreshing=true;coroutineScope.launch { try { onRefresh()?.join() } finally { refreshing=false } }},modifier=Modifier.fillMaxSize()) {
 LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(bottom=16.dp+bottomContentPadding),verticalArrangement=Arrangement.spacedBy(0.dp)) {
  if (BuildConfig.DEBUG) item {
   val testModeLabel = stringResource(R.string.route_library_test_mode)
   Row(Modifier.fillMaxWidth().padding(horizontal=16.dp), verticalAlignment=Alignment.CenterVertically) {
    Text(testModeLabel, Modifier.weight(1f))
    Switch(modifier=Modifier.semantics { contentDescription=testModeLabel },
     checked=com.plainstride.outbound.feature.recording.RouteTestMode.enabled,
     onCheckedChange={com.plainstride.outbound.feature.recording.RouteTestMode.enabled=it})
   }
  }
  item {
   if(selectionMode && !embeddedSelection) Row(Modifier.fillMaxWidth().heightIn(min=56.dp).padding(horizontal=8.dp),verticalAlignment=Alignment.CenterVertically) {
    androidx.compose.material3.IconButton(onClick=onDismissSelection){Icon(Icons.AutoMirrored.Outlined.ArrowBack,stringResource(R.string.routes_close))}
    Text(stringResource(R.string.route_library_title_select),Modifier.weight(1f),style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.SemiBold)
   }
   if(!embeddedSelection) Row(Modifier.fillMaxWidth().padding(horizontal=16.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
    FilterChip(selected=scope!=RouteScope.MINE,onClick={navigationViewModel.trackLibraryTab("nearby");query="";submittedQuery=false;onScope(RouteScope.NEARBY)},label={Text(stringResource(R.string.routes_nearby))})
    FilterChip(selected=scope==RouteScope.MINE,onClick={navigationViewModel.trackLibraryTab("saved");query="";submittedQuery=false;onScope(RouteScope.MINE)},label={Text(stringResource(R.string.route_discovery_saved))})
   }
   Row(Modifier.fillMaxWidth().heightIn(min=52.dp).padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
    TextField(query,{value->query=value;if(value.isBlank()&&submittedQuery){submittedQuery=false;if(scope!=RouteScope.MINE)onScope(RouteScope.NEARBY)}},Modifier.weight(1f),singleLine=true,shape=RoundedCornerShape(28.dp),placeholder={Text(stringResource(R.string.route_library_search_prompt))},leadingIcon={Icon(Icons.Outlined.Search,null)},keyboardOptions=androidx.compose.foundation.text.KeyboardOptions(imeAction=androidx.compose.ui.text.input.ImeAction.Search),keyboardActions=androidx.compose.foundation.text.KeyboardActions(onSearch={submittedQuery=query.isNotBlank();if(scope!=RouteScope.MINE){if(query.isBlank())onScope(RouteScope.NEARBY) else onSearch(query)};keyboardController?.hide()}),trailingIcon={if(query.isNotEmpty())IconButton({query="";submittedQuery=false;if(scope!=RouteScope.MINE)onScope(RouteScope.NEARBY)}){Icon(Icons.Outlined.Close,stringResource(R.string.route_library_action_clear_search))}},colors=TextFieldDefaults.colors(focusedIndicatorColor=Color.Transparent,unfocusedIndicatorColor=Color.Transparent))
   }
  }
  if(scope==RouteScope.NEARBY && publicState.enabled)item {
   FilledTonalButton(publicRoutes::open,Modifier.padding(horizontal=16.dp,vertical=8.dp)) {
    Icon(PlainstrideIcons.RoutePath,null)
    Spacer(Modifier.width(8.dp))
    Text(stringResource(R.string.public_routes_title))
   }
  }
  if(scope!=RouteScope.MINE)item {
   Column(Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=6.dp)) {
    RouteLibraryAction(stringResource(R.string.route_library_action_find_nearby),Icons.Outlined.MyLocation){if(context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION)!=PackageManager.PERMISSION_GRANTED)pendingNearby=true else{query="";submittedQuery=false;onScope(RouteScope.NEARBY)}}
    onFindLoop?.let { findLoop -> RouteLibraryAction(stringResource(R.string.route_entry_generate),PlainstrideIcons.RoutePath,findLoop) }
    RouteLibraryAction(stringResource(R.string.route_library_action_import),Icons.Outlined.FileDownload){importFile.launch(arrayOf("application/gpx+xml","application/geo+json","application/json","text/xml","text/plain"))}
   }
  }
  if(scope==RouteScope.MINE) item {
   Column(Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=6.dp)) {
    RouteLibraryAction(stringResource(R.string.route_library_action_import),Icons.Outlined.FileDownload){importFile.launch(arrayOf("application/gpx+xml","application/geo+json","application/json","text/xml","text/plain"))}
   }
  }
  if(loadFailed)item { Text(stringResource(R.string.route_discovery_load_failed),Modifier.padding(16.dp),style=MaterialTheme.typography.bodyMedium,color=MaterialTheme.colorScheme.onSurfaceVariant) }
  if(library.stale)item{Text(stringResource(R.string.routes_offline),Modifier.padding(horizontal=16.dp),style=MaterialTheme.typography.labelMedium)}
  if(scope==RouteScope.MINE && importedRoutes.isNotEmpty()) {
   item { RouteLibrarySectionLabel(stringResource(R.string.planner_device_routes)) }
   items(importedRoutes.filter { query.isBlank() || it.name.contains(query.trim(),ignoreCase=true) },key=CommunityRoute::id){route->
    Row(Modifier.fillMaxWidth().heightIn(min=64.dp).clickable{
     openRoute(route)
    }.padding(horizontal=16.dp,vertical=8.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
     RouteLibraryGlyph(if(route.source==CommunityRouteSource.GENERATED)PlainstrideIcons.RoutePath else Icons.Outlined.FileDownload)
     Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(3.dp)) {Text(route.name,style=MaterialTheme.typography.titleSmall,fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis);Text(stringResource(if(route.source==CommunityRouteSource.GENERATED)R.string.planner_generated_private else R.string.route_library_imported_device_private),style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)}
     if(selectionMode&&initialSelection?.id==route.id)Icon(Icons.Outlined.Check,stringResource(R.string.route_library_accessibility_selected),tint=MaterialTheme.colorScheme.primary)
     else if(!selectionMode)IconButton({confirmDeleteImported=route},modifier=Modifier.sizeIn(minWidth=48.dp,minHeight=48.dp)){Icon(Icons.Outlined.Delete,stringResource(R.string.route_library_action_delete))}
    }
   }
  }
  if(displayedRoutes.isEmpty()&&loading) item { Box(Modifier.fillMaxWidth().padding(vertical=28.dp),contentAlignment=Alignment.Center){CircularProgressIndicator(Modifier.size(28.dp));Text(stringResource(R.string.route_library_loading),Modifier.padding(top=44.dp),style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)} }
  else if(displayedRoutes.isEmpty()&&(scope!=RouteScope.MINE||importedRoutes.none { query.isBlank()||it.name.contains(query.trim(),ignoreCase=true) })) item {
   Column(Modifier.fillMaxWidth().padding(horizontal=32.dp,vertical=28.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(8.dp)) {
    Icon(Icons.Outlined.Map,null,Modifier.size(30.dp),tint=MaterialTheme.colorScheme.onSurfaceVariant)
    Text(stringResource(if(scope==RouteScope.MINE)R.string.route_discovery_saved_empty_title else R.string.route_library_empty_community_title),style=MaterialTheme.typography.titleMedium,fontWeight=FontWeight.SemiBold)
    Text(stringResource(if(scope==RouteScope.MINE)R.string.route_discovery_saved_empty else R.string.route_discovery_empty),style=MaterialTheme.typography.bodyMedium,color=MaterialTheme.colorScheme.onSurfaceVariant)
   }
  } else items(displayedRoutes,key=CommunityRoute::id){route->
   Row(Modifier.fillMaxWidth().heightIn(min=68.dp).clickable{
    openRoute(route)
   }.padding(horizontal=16.dp,vertical=8.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
    RouteLibraryGlyph(if(route.routeShape=="loop")Icons.Outlined.Cached else PlainstrideIcons.RoutePath)
    Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(3.dp)) {
     Text(route.name,style=MaterialTheme.typography.titleSmall,fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis)
     Text(stringResource(R.string.route_library_row_summary_format,routeDistanceLabel(route.distanceM,unitSystem),route.owner.displayName),style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant,maxLines=1,overflow=TextOverflow.Ellipsis)
     Text(stringResource(R.string.route_library_detail_stats_format,route.bookmarkCount,route.completionCount),style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)
    }
    if(selectionMode&&initialSelection?.id==route.id)Icon(Icons.Outlined.Check,stringResource(R.string.route_library_accessibility_selected),tint=MaterialTheme.colorScheme.primary)
    else if(route.isBookmarked&&!route.isOwner)Icon(Icons.Outlined.Bookmark,stringResource(R.string.route_library_accessibility_saved),tint=MaterialTheme.colorScheme.primary)
   }
  }
 }
 }
 if(pendingNearby)AlertDialog(onDismissRequest={pendingNearby=false},title={Text(stringResource(R.string.routes_location_title))},text={Text(stringResource(R.string.routes_location_body))},confirmButton={TextButton({locationPermission.launch(Manifest.permission.ACCESS_COARSE_LOCATION)}){Text(stringResource(R.string.routes_location_allow))}},dismissButton={TextButton({pendingNearby=false}){Text(stringResource(R.string.routes_close))}})
 confirmDeleteImported?.let { route ->
  AlertDialog(onDismissRequest={confirmDeleteImported=null},title={Text(stringResource(R.string.route_import_delete_confirmation_title))},text={Text(stringResource(R.string.route_import_delete_confirmation_message))},confirmButton={TextButton({confirmDeleteImported=null;navigationViewModel.deleteImport(accountId,route.id,onImportedDelete)},colors=ButtonDefaults.textButtonColors(contentColor=MaterialTheme.colorScheme.error)){Text(stringResource(R.string.route_import_action_delete))}},dismissButton={TextButton({confirmDeleteImported=null}){Text(stringResource(R.string.routes_close))}})
 }
}

@Composable
fun CommunityRouteDetailDestination(
 accountId: String, routeId: String,
 unitSystem: com.plainstride.outbound.core.model.activity.MeasurementUnitSystem,
 onFollow: (CommunityRoute, Boolean) -> Unit,
 onBack: () -> Unit, onChanged: () -> Unit, onImportedDelete: () -> Unit,
 selectionMode: Boolean = false, initialReverse: Boolean = false,
 viewModel: RouteDestinationViewModel = androidx.hilt.navigation.compose.hiltViewModel(),
) {
 val route by viewModel.detail.collectAsStateWithLifecycle()
 val loading by viewModel.loading.collectAsStateWithLifecycle()
 var confirmDelete by remember { mutableStateOf(false) }
 LaunchedEffect(accountId, routeId) { viewModel.load(accountId, routeId) }
 RouteFeedback(viewModel)
 val detail = route
 if (detail == null) {
  Column(Modifier.fillMaxSize().padding(16.dp), verticalArrangement=Arrangement.spacedBy(16.dp)) {
   Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
   IconButton(onBack) { Icon(Icons.AutoMirrored.Outlined.ArrowBack,stringResource(R.string.routes_close)) }
       Spacer(Modifier.weight(1f))
   }
   if (loading) CircularProgressIndicator() else {
    Text(stringResource(R.string.route_library_detail_unavailable_title))
    TextButton({viewModel.load(accountId,routeId,force=true)}) { Text(stringResource(R.string.route_library_detail_retry)) }
   }
  }
 } else if ((routeId.startsWith("import:") || routeId.startsWith("generated:"))) {
  ImportedRoutePreview(detail,onBack,{reverse->onFollow(detail,reverse)},{confirmDelete=true},selectionMode,initialReverse,unitSystem)
 } else {
  EmbeddedCommunityRouteDetail(detail,loading,unitSystem,onBack,{viewModel.load(accountId,routeId,force=true)},
   {reverse->onFollow(detail,reverse)},
   {viewModel.bookmark(accountId,detail,onChanged)}, {viewModel.remove(accountId,detail){onChanged();onBack()}},selectionMode,initialReverse)
 }
 if(confirmDelete) AlertDialog(onDismissRequest={confirmDelete=false},
  title={Text(stringResource(R.string.route_import_delete_confirmation_title))},
  text={Text(stringResource(R.string.route_import_delete_confirmation_message))},
  confirmButton={TextButton({confirmDelete=false;viewModel.deleteImport(accountId,routeId){onImportedDelete();onBack()}}){Text(stringResource(R.string.route_import_action_delete))}},
  dismissButton={TextButton({confirmDelete=false}){Text(stringResource(R.string.routes_close))}})
}

@Composable
private fun RouteFeedback(viewModel: RouteDestinationViewModel) {
 val context=LocalContext.current
 LaunchedEffect(viewModel) { viewModel.feedback.collect { success ->
  android.widget.Toast.makeText(context,if(success) R.string.route_action_saved else R.string.route_action_failed,android.widget.Toast.LENGTH_SHORT).show()
 } }
}

@Composable private fun ImportedRoutePreview(route:CommunityRoute,onClose:()->Unit,onUse:(Boolean)->Unit,onDelete:()->Unit,selectionMode:Boolean=false,initialReverse:Boolean=false,unitSystem:com.plainstride.outbound.core.model.activity.MeasurementUnitSystem=com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric){
 var reverse by rememberSaveable(route.id) { mutableStateOf(initialReverse) }
 val context=LocalContext.current
 Box(Modifier.fillMaxSize()) {
  Surface(Modifier.fillMaxSize(),color=MaterialTheme.colorScheme.background) {
   Column(Modifier.fillMaxSize()) {
    Row(Modifier.fillMaxWidth().heightIn(min=56.dp).padding(horizontal=8.dp),verticalAlignment=Alignment.CenterVertically){IconButton(onClose){Icon(Icons.AutoMirrored.Outlined.ArrowBack,stringResource(R.string.routes_close))};Text(stringResource(R.string.route_import_preview_title),Modifier.weight(1f),style=MaterialTheme.typography.titleMedium,fontWeight=FontWeight.SemiBold);}
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),verticalArrangement=Arrangement.spacedBy(20.dp),horizontalAlignment=Alignment.CenterHorizontally) {
     val points=route.coordinates()
     if(points.size>1)PlainstrideRouteMap(if(reverse)points.reversed() else points,Modifier.fillMaxWidth().height(280.dp).clip(RoundedCornerShape(18.dp)))
     Column(horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(5.dp)) {Text(route.name,style=MaterialTheme.typography.headlineSmall,fontWeight=FontWeight.Bold);Text(stringResource(R.string.route_import_preview_privacy),style=MaterialTheme.typography.bodyMedium,color=MaterialTheme.colorScheme.onSurfaceVariant,textAlign=androidx.compose.ui.text.style.TextAlign.Center)}
     Text(routeDistanceLabel(route.distanceM,unitSystem),style=MaterialTheme.typography.titleSmall)
     Row(Modifier.fillMaxWidth(), verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.routes_reverse),Modifier.weight(1f));Switch(reverse,{reverse=it}, modifier=Modifier.semantics { contentDescription=context.getString(R.string.routes_reverse) })}
     Button({onUse(reverse)},Modifier.heightIn(min=48.dp)){Icon(Icons.AutoMirrored.Outlined.DirectionsRun,null);Spacer(Modifier.width(8.dp));Text(stringResource(if(selectionMode)R.string.route_library_action_use_selection else R.string.route_import_action_use))}

     OutlinedButton(onDelete,Modifier.heightIn(min=48.dp),colors=ButtonDefaults.outlinedButtonColors(contentColor=MaterialTheme.colorScheme.error)){Icon(Icons.Outlined.Delete,null);Spacer(Modifier.width(8.dp));Text(stringResource(R.string.route_import_action_delete))}
    }
   }
  }
 }
}

@Composable private fun RouteLibraryAction(label:String,icon:androidx.compose.ui.graphics.vector.ImageVector,onClick:()->Unit){TextButton(onClick,Modifier.fillMaxWidth().heightIn(min=48.dp),contentPadding=PlainstrideButtonDefaults.CompactContentPadding){Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){Icon(icon,null);Text(label,style=MaterialTheme.typography.bodyMedium)}}}
@Composable private fun RouteLibrarySectionLabel(label:String){Text(label.uppercase(),Modifier.fillMaxWidth().padding(start=16.dp,end=16.dp,top=18.dp,bottom=7.dp),style=MaterialTheme.typography.labelMedium,fontWeight=FontWeight.SemiBold,color=MaterialTheme.colorScheme.onSurfaceVariant)}
@Composable private fun RouteLibraryGlyph(icon:androidx.compose.ui.graphics.vector.ImageVector){Surface(Modifier.size(34.dp),shape=CircleShape,color=MaterialTheme.colorScheme.primary.copy(alpha=.12f)){Box(contentAlignment=Alignment.Center){Icon(icon,null,tint=MaterialTheme.colorScheme.primary,modifier=Modifier.size(18.dp))}}}
private fun routeDistanceLabel(meters:Double,unitSystem:com.plainstride.outbound.core.model.activity.MeasurementUnitSystem):String{val distance=com.plainstride.outbound.core.model.activity.SessionFormatting.distance(meters,unitSystem);val unit=if(unitSystem==com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric)"km" else "mi";return "%.1f %s".format(java.util.Locale.getDefault(),distance.value,unit)}

@Composable private fun EmbeddedCommunityRouteDetail(route:CommunityRoute,loading:Boolean,unitSystem:com.plainstride.outbound.core.model.activity.MeasurementUnitSystem,onClose:()->Unit,onRetry:()->Unit,onFollow:(Boolean)->Unit,onBookmark:()->Unit,onRemovePublished:()->Unit,selectionMode:Boolean=false,initialReverse:Boolean=false){
 val context=LocalContext.current
 val bookmarked = route.isBookmarked
 var reverse by rememberSaveable(route.id){mutableStateOf(initialReverse)}
 var confirmRemove by remember{mutableStateOf(false)}
 Box(Modifier.fillMaxSize()) {
  Surface(Modifier.fillMaxSize(),color=MaterialTheme.colorScheme.background) {
   Column(Modifier.fillMaxSize()) {
    Row(Modifier.fillMaxWidth().heightIn(min=56.dp).padding(horizontal=8.dp),verticalAlignment=Alignment.CenterVertically){IconButton(onClose){Icon(Icons.AutoMirrored.Outlined.ArrowBack,stringResource(R.string.routes_close))};Text(route.name,Modifier.weight(1f),style=MaterialTheme.typography.titleMedium,fontWeight=FontWeight.SemiBold,maxLines=1,overflow=TextOverflow.Ellipsis);}
    LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(16.dp),verticalArrangement=Arrangement.spacedBy(16.dp)) {
     item {
      Box(Modifier.fillMaxWidth().height(310.dp).clip(RoundedCornerShape(18.dp)).background(MaterialTheme.colorScheme.surfaceVariant),contentAlignment=Alignment.Center){
       val points=route.coordinates()
       if(points.size>1)PlainstrideRouteMap(if(reverse)points.reversed() else points,Modifier.fillMaxSize()) else if(loading)CircularProgressIndicator() else Column(horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(8.dp)){Icon(Icons.Outlined.WifiOff,null);Text(stringResource(R.string.route_library_detail_unavailable_title),style=MaterialTheme.typography.titleSmall);TextButton(onRetry){Text(stringResource(R.string.route_library_detail_retry))}}
      }
     }
     item { Column(verticalArrangement=Arrangement.spacedBy(6.dp)) {
      Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){Text(route.name,Modifier.weight(1f),style=MaterialTheme.typography.headlineSmall,fontWeight=FontWeight.Bold)}
      Text(stringResource(R.string.route_library_detail_creator_format,route.owner.displayName),style=MaterialTheme.typography.bodyMedium,color=MaterialTheme.colorScheme.onSurfaceVariant)
      val distance=routeDistanceLabel(route.distanceM,unitSystem)
      val elevation=route.elevationGainM?.let{meters->val unit=if(unitSystem==com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric)"m" else "ft";" · ${"%.0f".format(java.util.Locale.getDefault(),if(unitSystem==com.plainstride.outbound.core.model.activity.MeasurementUnitSystem.metric)meters else meters*3.28084)} $unit"}.orEmpty()
      Text(distance+elevation,style=MaterialTheme.typography.titleSmall,fontWeight=FontWeight.SemiBold)
      Text(stringResource(R.string.route_library_detail_stats_format,route.bookmarkCount,route.completionCount),style=MaterialTheme.typography.bodySmall,color=MaterialTheme.colorScheme.onSurfaceVariant)
      route.description?.takeIf(String::isNotBlank)?.let{Text(it,Modifier.padding(top=4.dp),style=MaterialTheme.typography.bodyMedium)}
     } }
     item { Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.routes_reverse),Modifier.weight(1f));Switch(reverse,{reverse=it}, modifier=Modifier.semantics { contentDescription=context.getString(R.string.routes_reverse) })} }
     item { Button({onFollow(reverse)},Modifier.heightIn(min=48.dp),enabled=route.guidancePoints().size>1){Text(stringResource(if(selectionMode)R.string.route_library_action_use_selection else R.string.route_library_action_start))} }
     item { TextButton({shareRoute(context,route)},Modifier.fillMaxWidth(),enabled=route.guidancePoints().size>1){Text(stringResource(R.string.routes_export))} }
     item {
      if(route.isOwner)OutlinedButton({confirmRemove=true},Modifier.fillMaxWidth(),enabled=!loading){Icon(Icons.Outlined.Delete,null);Spacer(Modifier.width(8.dp));Text(stringResource(R.string.route_library_remove_published_action))}
      else OutlinedButton({onBookmark()},Modifier.fillMaxWidth(),enabled=!loading){Icon(if(bookmarked)Icons.Outlined.BookmarkRemove else Icons.Outlined.Bookmark,null);Spacer(Modifier.width(8.dp));Text(stringResource(if(bookmarked)R.string.library_my_routes_remove else R.string.library_my_routes_save))}
     }
    }
   }
  }
 }
 if(confirmRemove)AlertDialog(onDismissRequest={confirmRemove=false},title={Text(stringResource(R.string.route_library_remove_published_confirmation_title))},text={Text(stringResource(R.string.route_library_remove_published_confirmation_message))},confirmButton={TextButton({confirmRemove=false;onRemovePublished()},colors=ButtonDefaults.textButtonColors(contentColor=MaterialTheme.colorScheme.error)){Text(stringResource(R.string.route_library_remove_published_confirm))}},dismissButton={TextButton({confirmRemove=false}){Text(stringResource(R.string.routes_close))}})
}

private fun shareRoute(context:android.content.Context,route:CommunityRoute){val points=route.guidancePoints();if(points.size<2)return;val directory=File(context.cacheDir,"activity_exports").apply{mkdirs()};val file=File(directory,"route-${route.id.filter(Char::isLetterOrDigit).take(48)}.gpx");file.writeBytes(OfflineRouteExporter.gpx(route.name,points));val uri=FileProvider.getUriForFile(context,"${context.packageName}.activityphotos",file);context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("application/gpx+xml").putExtra(Intent.EXTRA_STREAM,uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),null))}

private fun CommunityRoute.coordinates(): List<MapCoordinate> {
  val coordinates = geometry?.get("coordinates") as? JsonArray ?: return emptyList()
  val line = if (coordinates.firstOrNull() is JsonPrimitive) listOf(coordinates) else coordinates.mapNotNull { it as? JsonArray }
  return line.mapNotNull { pair -> val lon=(pair.getOrNull(0) as? JsonPrimitive)?.doubleOrNull; val lat=(pair.getOrNull(1) as? JsonPrimitive)?.doubleOrNull; if(lat!=null&&lon!=null) MapCoordinate(lat,lon) else null }
}
fun CommunityRoute.guidancePoints(): List<GuidancePoint> {
    val coordinates=geometry?.get("coordinates") as? JsonArray ?: return emptyList()
    val line=if(coordinates.firstOrNull() is JsonPrimitive)listOf(coordinates) else coordinates.mapNotNull{it as? JsonArray}
    return line.mapNotNull { pair ->
        val longitude=(pair.getOrNull(0) as? JsonPrimitive)?.doubleOrNull
        val latitude=(pair.getOrNull(1) as? JsonPrimitive)?.doubleOrNull
        val altitude=(pair.getOrNull(2) as? JsonPrimitive)?.doubleOrNull?.takeIf{it.isFinite()}
        if(latitude!=null && longitude!=null && latitude.isFinite() && longitude.isFinite() && latitude in -90.0..90.0 && longitude in -180.0..180.0) GuidancePoint(latitude,longitude,altitude) else null
    }
}

private fun importRoute(text:String,fileName:String?):CommunityRoute?{
 val trimmed=text.trim()
 val points=if(trimmed.startsWith("{")){
  val root=Json.parseToJsonElement(trimmed).jsonObject
  val geometry=(root["geometry"] as? JsonObject)?:root
  val coordinates=geometry["coordinates"] as? JsonArray ?: return null
  val line=if(coordinates.firstOrNull() is JsonPrimitive) listOf(coordinates) else coordinates.mapNotNull{it as? JsonArray}
  line.mapNotNull{pair->val lon=(pair.getOrNull(0) as? JsonPrimitive)?.doubleOrNull;val lat=(pair.getOrNull(1) as? JsonPrimitive)?.doubleOrNull;if(lat!=null&&lon!=null)MapCoordinate(lat,lon)else null}
 }else Regex("<trkpt[^>]*lat=[\"']([^\"']+)[\"'][^>]*lon=[\"']([^\"']+)[\"']",RegexOption.IGNORE_CASE).findAll(trimmed).mapNotNull{match->val lat=match.groupValues[1].toDoubleOrNull();val lon=match.groupValues[2].toDoubleOrNull();if(lat!=null&&lon!=null)MapCoordinate(lat,lon)else null}.toList()
 if(points.size<2)return null
 val geometry=buildJsonObject{put("type","LineString");put("coordinates",buildJsonArray{points.forEach{point->add(buildJsonArray{add(point.longitude);add(point.latitude)})}})}
 val name=fileName?.substringAfterLast('/')?.substringBeforeLast('.')?.takeIf(String::isNotBlank)?:"Imported route"
 return CommunityRoute("import:${UUID.randomUUID()}",name,null,"run",routeDistance(points),null,"full",owner=RouteOwner("local","You"),geometry=geometry,source=CommunityRouteSource.IMPORTED)
}
private fun routeDistance(points:List<MapCoordinate>)=points.zipWithNext().sumOf{(a,b)->val radius=6371000.0;val dLat=Math.toRadians(b.latitude-a.latitude);val dLon=Math.toRadians(b.longitude-a.longitude);val x=kotlin.math.sin(dLat/2)*kotlin.math.sin(dLat/2)+kotlin.math.cos(Math.toRadians(a.latitude))*kotlin.math.cos(Math.toRadians(b.latitude))*kotlin.math.sin(dLon/2)*kotlin.math.sin(dLon/2);radius*2*kotlin.math.atan2(kotlin.math.sqrt(x),kotlin.math.sqrt(1-x))}
