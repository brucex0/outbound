package com.plainstride.outbound

import android.content.Context
import android.util.Log
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.Wearable
import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.AccountApiService
import com.plainstride.outbound.feature.health.HealthConnectRepository
import com.plainstride.outbound.feature.health.HealthPermissionSnapshot
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.tasks.await
import javax.inject.Inject
import javax.inject.Singleton

internal enum class ConnectionKind { WEAR, GARMIN, HEALTH }
internal data class AppConnection(val id: String, val kind: ConnectionKind, val name: String? = null, val reachable: Boolean = false)
internal data class ConnectionsSnapshot(val accountId: String? = null, val items: List<AppConnection> = emptyList(), val lastImportedAt: String? = null, val garmin: com.plainstride.outbound.core.network.GarminConnectionStatus? = null, val garminError: Boolean = false)

/** One account-scoped cache, shared by every header. Failed reads retain useful current-account data. */
@Singleton
internal class ConnectionsRepository @Inject constructor(
    @ApplicationContext private val context: Context,
    private val api: AccountApiService,
    private val tokens: AccessTokenProvider,
    private val health: HealthConnectRepository,
) {
    private val mutableState = MutableStateFlow(ConnectionsSnapshot())
    val state = mutableState.asStateFlow()
    private val mutex = Mutex()
    private var refreshedAt = 0L
    private var account: String? = null

    suspend fun refresh(accountId: String, force: Boolean = false) = mutex.withLock {
        val request = tokens.captureAccount(accountId) ?: return@withLock
        if (!tokens.isCurrent(request)) return@withLock
        if (account != accountId) { account = accountId; refreshedAt = 0; mutableState.value = ConnectionsSnapshot(accountId) }
        if (!force && android.os.SystemClock.elapsedRealtime() - refreshedAt < 60_000 && refreshedAt != 0L) return@withLock
        var items = mutableState.value.items
        var imported = mutableState.value.lastImportedAt
        var success = true
        var garmin = mutableState.value.garmin
        var garminError = false
        suspend fun attempt(operation: String, block: suspend () -> Unit) {
            try { block() } catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { success = false; if (operation == "garmin_status") garminError = true; Log.w("Connections", "$operation failed category=${error.javaClass.simpleName}") }
        }
        attempt("wear_capabilities") {
            val capability = Wearable.getCapabilityClient(context).getCapability(CAPABILITY, CapabilityClient.FILTER_ALL).await()
            val reachable = Wearable.getNodeClient(context).connectedNodes.await().map { it.id }.toSet()
            items = items.filterNot { it.kind == ConnectionKind.WEAR } + capability.nodes.sortedBy { it.id }.map {
                AppConnection("wear:${it.id}", ConnectionKind.WEAR, it.displayName, it.id in reachable)
            }
        }
        attempt("health_permissions") {
            val permissions = health.permissionSnapshot()
            items = items.filterNot { it.kind == ConnectionKind.HEALTH } + if (permissions.grantedPermissions.any { it in permissions.requestedPermissions }) listOf(AppConnection("health", ConnectionKind.HEALTH)) else emptyList()
        }
        attempt("garmin_status") {
            val token = tokens.validAccessToken(request) ?: run { success = false; garminError = true; return@attempt }
            val response = api.garminStatus("Bearer $token")
            if (!response.isSuccessful) { success = false; garminError = true; Log.w("Connections", "garmin_status failed http=${response.code()}") }
            else {
                val body = response.body() ?: error("missing_status")
                garmin = body
                val linked = body.connected
                items = items.filterNot { it.kind == ConnectionKind.GARMIN } + if (linked) listOf(AppConnection("garmin", ConnectionKind.GARMIN)) else emptyList()
                imported = body.lastImportedAt
            }
        }
        if (account == accountId && tokens.isCurrent(request)) {
            mutableState.value = ConnectionsSnapshot(accountId, items, imported, garmin, garminError)
            if (success) refreshedAt = android.os.SystemClock.elapsedRealtime()
        }
    }
    /** Mutations share the credential generation and never publish another account's response. */
    suspend fun authorize(accountId: String): String? {
        val request = tokens.captureAccount(accountId) ?: return null
        val token = tokens.validAccessToken(request) ?: return null
        return try {
            val response = api.garminAuthorize("Bearer $token")
            if (!response.isSuccessful) { Log.w("Connections", "garmin_authorize failed http=${response.code()}"); null }
            else response.body()?.authorizationUrl?.takeIf { url ->
                val uri = java.net.URI(url)
                val valid = uri.scheme == "https" && uri.host == "connect.garmin.com" && uri.path == "/oauth2Confirm" && uri.userInfo == null && uri.fragment == null && uri.port == -1
                if (!valid) Log.w("Connections", "garmin_authorize failed category=invalid_browser_url")
                valid && tokens.isCurrent(request)
            }
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (error: Exception) { Log.w("Connections", "garmin_authorize failed category=${error.javaClass.simpleName}"); null }
    }
    suspend fun disconnect(accountId: String): Boolean {
        val request = tokens.captureAccount(accountId) ?: return false
        val token = tokens.validAccessToken(request) ?: return false
        val success = try {
            val response = api.garminDisconnect("Bearer $token")
            if (!response.isSuccessful) Log.w("Connections", "garmin_disconnect failed http=${response.code()}")
            response.isSuccessful && tokens.isCurrent(request)
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (error: Exception) { Log.w("Connections", "garmin_disconnect failed category=${error.javaClass.simpleName}"); false }
        if (tokens.isCurrent(request)) refresh(accountId, force = true)
        return success
    }
    suspend fun reconcileHealth(accountId: String, permissions: HealthPermissionSnapshot) = mutex.withLock {
        val request = tokens.captureAccount(accountId) ?: return@withLock
        if (!tokens.isCurrent(request) || account != accountId || mutableState.value.accountId != accountId) return@withLock
        val granted = permissions.grantedPermissions.any { it in permissions.requestedPermissions }
        val items = mutableState.value.items.filterNot { it.kind == ConnectionKind.HEALTH } +
            if (granted) listOf(AppConnection("health", ConnectionKind.HEALTH)) else emptyList()
        mutableState.value = mutableState.value.copy(items = items)
    }
    fun clear() { account = null; refreshedAt = 0; mutableState.value = ConnectionsSnapshot() }
    companion object { const val CAPABILITY = "plainstride_watch" }
}
