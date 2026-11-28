package com.plainstride.outbound.feature.social

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.sizeIn
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.android.EntryPointAccessors
import dagger.hilt.components.SingletonComponent
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import javax.inject.Named

private object AvatarCache {
    val bitmaps = LruCache<String, Bitmap>(8 * 1024 * 1024)
    val requests = ConcurrentHashMap<String, Deferred<Bitmap?>>()
}

@EntryPoint
@InstallIn(SingletonComponent::class)
internal interface SocialAvatarDependencies {
    fun httpClient(): OkHttpClient
    @Named("apiBaseUrl") fun apiBaseUrl(): String
}

@Composable
fun SocialAvatar(person: SocialPerson, size: Dp = 42.dp, modifier: Modifier = Modifier) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val dependencies = EntryPointAccessors.fromApplication(
        context.applicationContext,
        SocialAvatarDependencies::class.java,
    )
    val source = normalizedAvatarUrl(person.avatarUrl, dependencies.apiBaseUrl())
    val cachedBitmap = source?.let(AvatarCache.bitmaps::get)
    val bitmap by produceState<Bitmap?>(cachedBitmap, source) {
        source ?: return@produceState
        if (value == null) value = coroutineScope {
            AvatarCache.requests[source] ?: async(Dispatchers.IO) {
                val client = dependencies.httpClient()
                runCatching {
                    client.newCall(Request.Builder().url(source).build()).execute().use { response ->
                        if (!response.isSuccessful) return@use null
                        response.body?.bytes()?.let {
                            bytes -> BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        }
                    }
                }.getOrNull()?.also { AvatarCache.bitmaps.put(source, it) }
            }.also { AvatarCache.requests[source] = it }
        }.await().also {
            AvatarCache.requests.remove(source)
        }
    }
    Box(modifier.size(size).clip(CircleShape).background(MaterialTheme.colorScheme.secondaryContainer), contentAlignment = Alignment.Center) {
        if (bitmap != null) Image(bitmap!!.asImageBitmap(), person.displayName, Modifier.matchParentSize(), contentScale = ContentScale.Crop)
        else Text(
            person.displayName.trim().split(Regex("\\s+")).take(2).mapNotNull { it.firstOrNull() }.joinToString("").uppercase(),
            color = MaterialTheme.colorScheme.onSecondaryContainer,
        )
    }
}

private fun normalizedAvatarUrl(value: String?, baseUrl: String): String? {
    val trimmed = value?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    val url = trimmed.toHttpUrlOrNull()
    if (url != null) {
        if (url.isHttps || url.host in LocalDevelopmentHosts) return url.toString()
        return url.newBuilder().scheme("https").build().toString()
    }
    val base = baseUrl.toHttpUrlOrNull() ?: return null
    val apiPath = if (base.encodedPath.trimEnd('/').endsWith("/v1")) trimmed.trimStart('/') else "v1/${trimmed.trimStart('/')}"
    return base.resolve(apiPath)?.toString()
}

private val LocalDevelopmentHosts = setOf("localhost", "127.0.0.1", "10.0.2.2")

/** Shared standalone profile action. Embedded row profile controls use SocialAvatar as label content. */
@Composable
fun SocialProfileAvatar(
    person: SocialPerson,
    openProfile: ((SocialPerson) -> Unit)? = null,
    entrySource: String = "member_avatar",
    onLeaveSource: () -> Unit = {},
    size: Dp = 42.dp,
    modifier: Modifier = Modifier,
) {
    if (person.id.isBlank() || person.id == "system") {
        SocialAvatar(person, size, modifier)
        return
    }
    val dialogContent = LocalMemberProfileDialog.current
    var showsProfile by remember(person.id) { mutableStateOf(false) }
    val open = {
        when {
            openProfile != null -> openProfile(person)
            else -> showsProfile = true
        }
    }
    if (showsProfile && dialogContent != null) {
        androidx.compose.ui.window.Dialog(
            onDismissRequest = { showsProfile = false },
            properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false),
        ) {
            androidx.compose.material3.Surface(Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)) {
                dialogContent(person, entrySource, { showsProfile = false }, onLeaveSource)
            }
        }
    }
    val label = stringResource(R.string.social_profile_view_person, person.displayName)
    Box(
        modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp)
            .clickable(role = Role.Button, onClickLabel = label) { open() }
            .clearAndSetSemantics {
                contentDescription = label
                role = Role.Button
                onClick(label) { open(); true }
            },
        contentAlignment = Alignment.Center,
    ) { SocialAvatar(person, size) }
}


/** Installed by the signed-in app; content is rendered inside the active dialog's window. */
val LocalMemberProfileDialog = staticCompositionLocalOf<(@Composable (SocialPerson, String, () -> Unit, () -> Unit) -> Unit)?> { null }
