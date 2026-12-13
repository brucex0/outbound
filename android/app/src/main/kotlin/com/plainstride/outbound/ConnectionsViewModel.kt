package com.plainstride.outbound

import android.content.Context
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.Wearable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.plainstride.outbound.core.analytics.*
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.launch
import javax.inject.Inject

@HiltViewModel
internal class ConnectionsViewModel @Inject constructor(
    private val repository: ConnectionsRepository,
    private val analytics: ProductAnalytics,
    private val activities: com.plainstride.outbound.core.data.ActivityRepository,
    @ApplicationContext private val context: Context,
) : ViewModel() {
    val state = repository.state
    val busy = kotlinx.coroutines.flow.MutableStateFlow(false)
    val messages = kotlinx.coroutines.flow.MutableSharedFlow<Boolean>(extraBufferCapacity = 1)
    private var accountId: String? = null
    private var listening = false
    private val listener = CapabilityClient.OnCapabilityChangedListener { refresh(force = true) }
    fun start(account: String?) {
        if (accountId != account) { accountId = account; repository.clear() }
        if (account == null) return
        refresh()
    }
    fun foreground(active: Boolean) {
        val client = Wearable.getCapabilityClient(context)
        if (active && !listening) {
            listening = true
            client.addListener(listener, ConnectionsRepository.CAPABILITY).addOnFailureListener { error ->
                android.util.Log.w("Connections", "wear_listener_add failed category=${error.javaClass.simpleName}")
            }
            refresh(force = true)
        } else if (!active && listening) {
            listening = false
            client.removeListener(listener, ConnectionsRepository.CAPABILITY).addOnFailureListener { error ->
                android.util.Log.w("Connections", "wear_listener_remove failed category=${error.javaClass.simpleName}")
            }
        }
    }
    private fun refresh(force: Boolean = false) { accountId?.let { account -> viewModelScope.launch { repository.refresh(account, force); if (repository.state.value.garmin?.connected == true) activities.synchronize(account) } } }
    fun authorize(onUrl: (String) -> Unit) {
        val account = accountId ?: return
        if (busy.value) return
        viewModelScope.launch {
            busy.value = true
            try {
                val url = repository.authorize(account)
                if (accountId == account) {
                    record(if (url != null) "garmin_authorize_started" else "garmin_authorize_failed", ConnectionKind.GARMIN)
                    if (url != null) onUrl(url) else messages.tryEmit(false)
                }
            } finally { busy.value = false }
        }
    }
    fun disconnect() {
        val account = accountId ?: return
        if (busy.value) return
        viewModelScope.launch {
            busy.value = true
            try {
                val success = repository.disconnect(account)
                if (accountId == account) { record(if (success) "garmin_disconnected" else "garmin_disconnect_failed", ConnectionKind.GARMIN); messages.tryEmit(success) }
            } finally { busy.value = false }
        }
    }
    fun retry() = refresh(force = true)
    fun healthPermissionsChanged(account: String?, permissions: com.plainstride.outbound.feature.health.HealthPermissionSnapshot?) {
        if (account != null && permissions != null) viewModelScope.launch { repository.reconcileHealth(account, permissions) }
    }
    fun record(action: String, kind: ConnectionKind? = null) {
        analytics.record(AnalyticsEvent("connections_action", buildMap {
            put(AnalyticsProperty.Control, action)
            kind?.let { put(AnalyticsProperty.SourceType, it.name.lowercase()) }
        }))
    }
    override fun onCleared() { foreground(false) }
}
