package com.plainstride.outbound

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.core.content.IntentCompat
import androidx.core.view.WindowCompat
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dagger.hilt.android.AndroidEntryPoint
import com.plainstride.outbound.core.designsystem.PlainstrideTheme
import com.plainstride.outbound.feature.community.SharedRouteFileType
import com.plainstride.outbound.feature.settings.AppearanceMode
import com.plainstride.outbound.feature.settings.SettingsViewModel
import com.plainstride.outbound.di.SpotifyOAuthClient

@AndroidEntryPoint
class MainActivity : ComponentActivity() {
    @javax.inject.Inject lateinit var configurationSync: com.plainstride.outbound.preferences.AccountConfigurationSync
    private val sharedRoutes: SharedRouteViewModel by viewModels()
    override fun onResume() {
        super.onResume()
        configurationSync.refresh()
    }

    private var transferCode by mutableStateOf<String?>(null)
    private var navigationUri by mutableStateOf<Uri?>(null)
    private var connectionCode by mutableStateOf<String?>(null)
    private var groupInviteToken by mutableStateOf<String?>(null)

    private var launchReady = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Retain the existing system/window landing artwork until the first resolved frame.
        val content = findViewById<android.view.View>(android.R.id.content)
        content.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                if (launchReady) content.viewTreeObserver.removeOnPreDrawListener(this)
                return launchReady
            }
        })
        launchReady = BuildConfig.DEBUG && listOf("debug_activity_repository", "debug_session_effort", "debug_running_plan", "debug_connections")
            .any { intent.getBooleanExtra(it, false) }
        val sharedRoute = savedInstanceState == null && receiveSharedRoute(intent)
        transferCode = if (sharedRoute) null else intent.transferCode()
        if (intent.action == SpotifyOAuthClient.CALLBACK) SpotifyOAuthClient.complete(intent)
        // Navigation restores its own stack. Replaying a consumed launch link would
        // insert its destination again above whichever nested page was restored.
        if (savedInstanceState != null) {
            navigationUri = savedInstanceState.getString(PENDING_NAVIGATION)?.let(Uri::parse)
            connectionCode = savedInstanceState.getString(PENDING_CONNECTION)
            groupInviteToken = savedInstanceState.getString(PENDING_GROUP_INVITE)
        } else if (!sharedRoute) {
            navigationUri = intent.navigationUri()
            connectionCode = intent.connectionCode()
            groupInviteToken = intent.groupInviteToken()
        }
        enableEdgeToEdge()
        setContent {
            val settingsViewModel: SettingsViewModel = hiltViewModel()
            val settings by settingsViewModel.state.collectAsStateWithLifecycle()
            val darkTheme = when (settings.preferences.appearance) {
                AppearanceMode.System -> isSystemInDarkTheme()
                AppearanceMode.Light -> false
                AppearanceMode.Dark -> true
            }
            SideEffect {
                val insetsController = WindowCompat.getInsetsController(window, window.decorView)
                insetsController.isAppearanceLightStatusBars = !darkTheme
                insetsController.isAppearanceLightNavigationBars = !darkTheme
            }
            PlainstrideTheme(theme = settings.preferences.theme, darkTheme = darkTheme) {
                if (BuildConfig.DEBUG && intent.getBooleanExtra("debug_connections", false)) DebugConnectionsHarness()
                else if (BuildConfig.DEBUG && intent.getBooleanExtra("debug_activity_repository", false)) DebugActivityRepositoryHarness(settingsViewModel)
                else if (BuildConfig.DEBUG && intent.getBooleanExtra("debug_session_effort", false)) DebugSessionEffortHarness()
                else if (BuildConfig.DEBUG && intent.getBooleanExtra("debug_running_plan", false)) DebugRunningPlanHarness() else PlainstrideApp(
                    settingsViewModel = settingsViewModel,
                    onStartupReady = { launchReady = it },
                    transferCode = transferCode,
                    onTransferCodeConsumed = { transferCode = null },
                    navigationUri = navigationUri,
                    onNavigationUriConsumed = { navigationUri = null },
                    connectionCode = connectionCode,
                    onConnectionCodeConsumed = { connectionCode = null },
                    groupInviteToken = groupInviteToken,
                    onGroupInviteConsumed = { groupInviteToken = null },
                    sharedRoutes = sharedRoutes,
                )
            }
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString(PENDING_NAVIGATION, navigationUri?.toString())
        outState.putString(PENDING_CONNECTION, connectionCode)
        outState.putString(PENDING_GROUP_INVITE, groupInviteToken)
    }

    private companion object {
        const val PENDING_NAVIGATION = "pending_navigation_uri"
        const val PENDING_CONNECTION = "pending_connection_code"
        const val PENDING_GROUP_INVITE = "pending_group_invite"
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // A share is independent of pending invitation and notification links.
        if (receiveSharedRoute(intent)) return
        setIntent(intent)
        transferCode = intent.transferCode()
        if (intent.action == SpotifyOAuthClient.CALLBACK) SpotifyOAuthClient.complete(intent)
        navigationUri = intent.navigationUri()
        connectionCode = intent.connectionCode()
        groupInviteToken = intent.groupInviteToken()
    }

    private fun receiveSharedRoute(intent: Intent): Boolean {
        val mime = intent.type?.substringBefore(';')?.trim()?.lowercase()
        val fileType = SharedRouteFileType.fromMimeType(mime)
        val sendsText = intent.action == Intent.ACTION_SEND && mime == "text/plain"
        val opensFile = fileType != null &&
            (intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_VIEW && mime != "application/json")
        if (!sendsText && !opensFile) return false
        val input = try {
            val clip = intent.clipData
            val item = clip?.takeIf { it.itemCount == 1 }?.getItemAt(0)
            if (clip != null && item == null) null
            else if (sendsText) {
                val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT) ?: item?.text
                text?.takeIf { it.length in 1..32_768 }?.let { SharedRouteInput.MapsText(it.toString()) }
            } else {
                val uri = if (intent.action == Intent.ACTION_VIEW) intent.data else {
                    IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java) ?: item?.uri
                }
                uri?.takeIf { it.scheme == "content" && !it.authority.isNullOrBlank() && it.toString().length <= 16_384 }
                    ?.let { SharedRouteInput.Document(it, requireNotNull(fileType)) }
            }
        } catch (error: RuntimeException) {
            Log.w("PlainstrideRouteShare", "read_intent failed type=${error.javaClass.simpleName}")
            null
        }
        if (input != null) sharedRoutes.receive(input) else sharedRoutes.invalidInput(sendsText)
        return true
    }

    private fun Intent.transferCode(): String? {
        val uri: Uri = data ?: return null
        if (uri.scheme != "https" || uri.host != "plainstride.ai" || uri.path != "/account-link") return null
        return uri.getQueryParameter("code")?.take(32)
    }

    private fun Intent.navigationUri(): Uri? {
        data?.takeIf { it.scheme == "https" && it.host == "plainstride.ai" && it.pathSegments.size == 4 && it.pathSegments.take(2) == listOf("invite", "activity") && it.pathSegments.last() == "review" }?.let { return it.buildUpon().path("/invite/activity/${it.pathSegments[2]}").build() }
        data?.takeIf { it.scheme == "https" && it.host == "plainstride.ai" && it.pathSegments.size == 3 && it.pathSegments.take(2) == listOf("invite", "activity") }?.let { return it }
        data?.takeIf { it.scheme == "plainstride" && it.host == "notification" }?.let { return it }
        // Background FCM notification messages launch the activity with data extras.
        val type = getStringExtra("type")?.take(48) ?: return null
        val objectId = getStringExtra("objectId")?.take(160).orEmpty()
        val notificationId = getStringExtra("notificationId")?.take(160).orEmpty()
        val destination = com.plainstride.outbound.feature.safety.NotificationPresentationPolicy.deepLinkDestination(type, objectId)
        return Uri.Builder().scheme("plainstride").authority("notification")
            .appendPath(destination).appendQueryParameter("id", objectId)
            .appendQueryParameter("notification", notificationId).appendQueryParameter("type", type).build()
    }

    private fun Intent.connectionCode(): String? {
        val uri = data ?: return null
        val segments = uri.pathSegments
        if (uri.scheme != "https" || uri.host != "plainstride.ai") return null
        val code = when {
            segments.size == 2 && segments[0] == "connect" -> segments[1]
            segments.size == 3 && segments[0] == "invite" && segments[1] == "r" -> segments[2]
            else -> return null
        }
        return code.lowercase().takeIf { it.matches(Regex("[a-z0-9]{8}")) }
    }

    private fun Intent.groupInviteToken(): String? {
        val uri = data ?: return null
        val segments = uri.pathSegments
        if (uri.scheme != "https" || uri.host != "plainstride.ai" || segments.size != 3 || segments[0] != "invite" || segments[1] !in setOf("group", "community")) return null
        return segments[2].takeIf { it.isNotBlank() }?.let { if(segments[1]=="community") "community:$it" else it }
    }
}
