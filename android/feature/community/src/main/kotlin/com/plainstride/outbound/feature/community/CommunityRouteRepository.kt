package com.plainstride.outbound.feature.community

import javax.inject.Inject
import dagger.hilt.android.qualifiers.ApplicationContext
import android.content.Context
import android.location.Geocoder
import java.util.Locale
import kotlinx.coroutines.flow.*
import com.plainstride.outbound.feature.community.planning.*
import com.plainstride.outbound.core.database.*
import com.plainstride.outbound.core.network.*
import com.plainstride.outbound.core.analytics.*

enum class RouteScope { DISCOVERY, MINE, NEARBY }
class RouteRequestException(val code: String, val status: Int?) : Exception(code)
data class RouteLibrary(val routes: List<CommunityRoute> = emptyList(), val stale: Boolean = false)
@javax.inject.Singleton
class CommunityRouteRepository @Inject constructor(
 private val api: CommunityRoutesApi,
 private val tokens: AccessTokenProvider,
 private val cache: AccountCacheDao,
 private val analytics: ProductAnalytics,
 @ApplicationContext private val context: Context,
 database: PlainstrideDatabase,
) {
 private val transactions = RoomTransactionRunner(database)
 fun observe(accountId: String, locale: String, scope: RouteScope): Flow<RouteLibrary> = cache.observe(accountId, "routes", scope.name, locale).map { row -> row?.payloadJson?.let { runCatching { com.plainstride.outbound.core.network.PlainstrideJson.decodeFromString<RoutesResponse>(it) }.getOrNull() }?.let { RouteLibrary(it.routes, row.expiresAtEpochMs?.let { expiry -> expiry < System.currentTimeMillis() } == true) } ?: RouteLibrary() }
 suspend fun refresh(accountId: String, locale: String, scope: RouteScope, query: String = "", latitude: Double? = null, longitude: Double? = null): Result<Unit> {
  val trimmed = query.trim()
  val response = when (scope) {
   RouteScope.MINE -> authenticated { apiCall { api.mine(it) } }
   RouteScope.NEARBY -> if (latitude != null && longitude != null) authenticated { apiCall { api.nearby(it, latitude, longitude) } } else Result.failure(IllegalArgumentException("missing_location"))
   RouteScope.DISCOVERY -> {
    val named = authenticated { apiCall { api.search(it, trimmed) } }
    if (trimmed.isEmpty() || named.isFailure) named else {
     val place = if (Geocoder.isPresent()) runCatching {
      @Suppress("DEPRECATION")
      Geocoder(context, Locale.forLanguageTag(locale)).getFromLocationName(trimmed, 1)?.firstOrNull()
     }.getOrNull() else null
     val nearby = place?.let { location ->
      authenticated { apiCall { api.nearby(it, location.latitude, location.longitude) } }.getOrNull()?.routes.orEmpty()
     }.orEmpty()
     named.map { RoutesResponse((it.routes + nearby).distinctBy(CommunityRoute::id)) }
    }
   }
  }
  return response.onSuccess { result ->
   val now = System.currentTimeMillis()
   cache.upsert(AccountCacheEntity(accountId, "routes", scope.name, locale, PlainstrideJson.encodeToString(result), null, now, now + 300_000))
  }.map { Unit }.also { result ->
   result.exceptionOrNull()?.let { error ->
    if(error is kotlinx.coroutines.CancellationException) throw error
    val request=error as? RouteRequestException
    android.util.Log.w("PlainstrideRoutes", "route_library_refresh failed scope=${scope.name} type=${error.javaClass.simpleName} status=${request?.status}")
   }
   analytics.record(AnalyticsEvent("route_library_refreshed", mapOf(
    AnalyticsProperty.Source to if (scope == RouteScope.DISCOVERY && trimmed.isNotEmpty()) "search" else scope.name.lowercase(),
    AnalyticsProperty.Result to if (result.isSuccess) "success" else "failure",
   )))
  }
 }
 private fun requireCurrent(owner: AccountRequestContext) {
  if (!tokens.isCurrent(owner)) throw kotlinx.coroutines.CancellationException("account_changed")
 }
 private suspend fun ownedUpsert(owner: AccountRequestContext, row: AccountCacheEntity) = kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) {
  requireCurrent(owner)
  val etag = "saved:${owner.generation}"
  cache.upsert(row.copy(etag = etag))
  if (!tokens.isCurrent(owner)) {
   cache.deleteOwned(row.accountId, row.namespace, row.cacheKey, row.localeTag, etag)
   throw kotlinx.coroutines.CancellationException("account_changed")
  }
 }
 suspend fun invalidateSaved(owner: AccountRequestContext, removed: Set<String> = emptySet()) {
  requireCurrent(owner)
  cache.entries(owner.accountId, "routes").filter { it.cacheKey == RouteScope.MINE.name }.forEach { row ->
   val previous = decodeSnapshot<RoutesResponse>(row.payloadJson) ?: return@forEach
   val remaining = previous.routes.filterNot { it.id in removed }
   if (removed.isEmpty() || remaining != previous.routes) {
    ownedUpsert(owner, row.copy(payloadJson = PlainstrideJson.encodeToString(RoutesResponse(remaining)), expiresAtEpochMs = 0))
   }
  }
 }
 /** Saved browsing binds refresh credentials and writes to the same captured account. */
 suspend fun savedRoutes(owner: AccountRequestContext, locale: String): List<CommunityRoute> {
  requireCurrent(owner)
  val accountId = owner.accountId
  val current = cache.get(accountId, "routes", RouteScope.MINE.name, locale)
  val local = observeImports(accountId).first()
  val cached = current?.let { decodeSnapshot<RoutesResponse>(it.payloadJson)?.routes }.orEmpty()
  if (current?.expiresAtEpochMs?.let { it > System.currentTimeMillis() } != true) {
   val result = authenticated(owner) { apiCall { api.mine(it) } }
   result.onSuccess { response ->
    val now = System.currentTimeMillis()
    ownedUpsert(owner, AccountCacheEntity(accountId,"routes",RouteScope.MINE.name,locale,PlainstrideJson.encodeToString(response),null,now,now+300_000))
   }.onFailure { error ->
    if (error is kotlinx.coroutines.CancellationException) throw error
    val request = error as? RouteRequestException
    android.util.Log.w("PlainstrideRoutes","saved_library_refresh failed type=${error.javaClass.simpleName} status=${request?.status}")
   }
   analytics.record(AnalyticsEvent("route_library_refreshed",mapOf(AnalyticsProperty.Source to "mine",AnalyticsProperty.Result to if(result.isSuccess) "success" else "failure")))
   if (result.isFailure && local.isEmpty() && cached.isEmpty()) throw requireNotNull(result.exceptionOrNull())
  }
  requireCurrent(owner)
  return (observeImports(accountId).first() + observe(accountId, locale, RouteScope.MINE).first().routes).distinctBy { it.id }.also { requireCurrent(owner) }
 }
 suspend fun detail(owner: AccountRequestContext, id: String) = authenticated(owner) { apiCall { api.detail(it,id) } }
 suspend fun bookmark(owner: AccountRequestContext, id: String) = authenticated(owner) { apiCall { api.bookmark(it,id) } }.also { result ->
  analytics.record(AnalyticsEvent("route_bookmark_changed",mapOf(AnalyticsProperty.Enabled to true,AnalyticsProperty.Result to if(result.isSuccess) "success" else "failure")))
 }
 private suspend fun <T:Any> authenticated(owner: AccountRequestContext, call:suspend(String)->ApiResult<T>):Result<T> {
  requireCurrent(owner)
  val token = tokens.validAccessToken(owner)
  requireCurrent(owner)
  if (token == null) return Result.failure(IllegalStateException("signed_out"))
  val result = call("Bearer $token")
  requireCurrent(owner)
  return when(result) { is ApiResult.Success -> Result.success(result.value); is ApiResult.Failure -> Result.failure(RouteRequestException(result.error.code.name,result.error.httpStatus)) }
 }
 private val importLock = kotlinx.coroutines.sync.Mutex()
 fun observeImports(accountId: String): Flow<List<CommunityRoute>> = combine(
  cache.observe(accountId, "routes.imported.v2", "library", "und"), cache.observeEntries(accountId, "route_planner.accepted.v2"),
 ) { imported, accepted ->
  val generated = accepted.mapNotNull { row -> decodeSnapshot<AcceptedPlannerRoute>(row.payloadJson)?.takeIf { it.accountId == accountId && it.candidate.source == PlannerSource.GENERATED }?.candidate?.asCommunityRoute() }
  (generated + imported?.let { decodeSnapshot<RoutesResponse>(it.payloadJson)?.routes }.orEmpty()).distinctBy { it.id }
 }
 suspend fun saveImport(owner: AccountRequestContext, route: CommunityRoute) = updateImports(owner.accountId, owner) { routes ->
  listOf(route) + routes.filterNot { it.id == route.id }
 }
 suspend fun renameImport(owner: AccountRequestContext, id: String, name: String) {
  if (id.startsWith("generated:")) {
   importLock.lock()
   try {
    requireCurrent(owner)
    val row = cache.get(owner.accountId, "route_planner.accepted.v2", id, "und") ?: error("generated_route_missing")
    val saved = decodeSnapshot<AcceptedPlannerRoute>(row.payloadJson) ?: error("generated_route_invalid")
    check(saved.accountId == owner.accountId && saved.candidate.source == PlannerSource.GENERATED)
    ownedUpsert(owner, row.copy(payloadJson = PlainstrideJson.encodeToString(saved.copy(candidate = saved.candidate.copy(name = name)))))
   } finally { importLock.unlock() }
  } else updateImports(owner.accountId, owner) { routes ->
   check(routes.any { it.id == id })
   routes.map { if (it.id == id) it.copy(name = name, plannerSnapshot = it.plannerSnapshot?.copy(name = name)) else it }
  }
 }
 suspend fun deleteImport(owner: AccountRequestContext, id: String) {
  requireCurrent(owner)
  if (id.startsWith("generated:")) {
   cache.delete(owner.accountId, "route_planner.accepted.v2", id, "und")
   requireCurrent(owner)
  } else updateImports(owner.accountId, owner) { routes -> routes.filterNot { it.id == id } }
 }
 suspend fun saveImport(accountId: String, route: CommunityRoute) = updateImports(accountId) { routes -> listOf(route) + routes.filterNot { it.id == route.id } }
 suspend fun deleteImport(accountId: String, id: String) {
  if (id.startsWith("generated:")) cache.delete(accountId, "route_planner.accepted.v2", id, "und")
  else updateImports(accountId) { routes -> routes.filterNot { it.id == id } }
 }
 private suspend fun updateImports(accountId: String, owner: AccountRequestContext? = null, update: (List<CommunityRoute>) -> List<CommunityRoute>) {
  importLock.lock()
  try {
   transactions.inTransaction {
    owner?.let(::requireCurrent)
    val routes = cache.get(accountId, "routes.imported.v2", "library", "und")
     ?.let { decodeSnapshot<RoutesResponse>(it.payloadJson)?.routes }.orEmpty()
     .filter { it.source == CommunityRouteSource.IMPORTED }.distinctBy { it.id }
    val row = AccountCacheEntity(accountId, "routes.imported.v2", "library", "und", PlainstrideJson.encodeToString(RoutesResponse(update(routes))), null, System.currentTimeMillis(), null)
    cache.upsert(row)
    // An obsolete write must roll back without deleting the account's other routes.
    owner?.let(::requireCurrent)
   }
  } finally { importLock.unlock() }
 }
 suspend fun cacheDetail(accountId: String, route: CommunityRoute) {
  if (route.id.startsWith("generated:")) return
  if (route.id.startsWith("import:")) {
   if (cachedDetail(accountId, route.id) == null) saveImport(accountId, route)
  } else {
   // Browsing a summary must not replace already cached canonical geometry.
   if (route.geometry == null && cachedDetail(accountId, route.id)?.geometry != null) return
   cache.upsert(AccountCacheEntity(accountId, "routes.detail", route.id, "und", PlainstrideJson.encodeToString(route), null, System.currentTimeMillis(), null))
  }
 }
 suspend fun deleteCachedDetail(accountId: String, id: String) = cache.delete(accountId, "routes.detail", id, "und")
 suspend fun cachedDetail(accountId: String, id: String): CommunityRoute? =
  if (id.startsWith("import:") || id.startsWith("generated:")) observeImports(accountId).first().firstOrNull { it.id == id }
  else cache.get(accountId, "routes.detail", id, "und")?.let { decodeSnapshot<CommunityRoute>(it.payloadJson) }
 private inline fun <reified T> decodeSnapshot(payload: String): T? = try {
  PlainstrideJson.decodeFromString<T>(payload)
 } catch (error: kotlinx.serialization.SerializationException) {
  android.util.Log.w("PlainstrideRoutes", "route_snapshot_decode failed type=${error.javaClass.simpleName}")
  null
 }
 suspend fun detail(id: String) = authenticated { apiCall { api.detail(it,id) } }
 suspend fun publish(activityId: String, name: String, description: String?) = authenticated { apiCall { api.publish(it,activityId,PublishRouteRequest(name,description)) } }
 suspend fun bookmark(id: String, add: Boolean) = authenticated { auth -> apiCall { if(add) api.bookmark(auth,id) else api.unbookmark(auth,id) } }.also { result->analytics.record(AnalyticsEvent("route_bookmark_changed",mapOf(AnalyticsProperty.Enabled to add,AnalyticsProperty.Result to if(result.isSuccess)"success" else "failure"))) }
 suspend fun remove(id: String) = authenticated { apiCall { api.remove(it,id) } }
 private suspend fun <T:Any> authenticated(call:suspend(String)->ApiResult<T>):Result<T>{ val token=tokens.validAccessToken()?:return Result.failure(IllegalStateException("signed_out")); return when(val result=call("Bearer $token")){ is ApiResult.Success->Result.success(result.value); is ApiResult.Failure->Result.failure(RouteRequestException(result.error.code.name, result.error.httpStatus)) } }
}
