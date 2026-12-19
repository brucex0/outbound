package com.plainstride.outbound.feature.recording

import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import com.plainstride.outbound.feature.activity.decodeActivityPhotoPreview
import java.io.File
import java.lang.ref.WeakReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

private val LocalRecordingPhotos = staticCompositionLocalOf<RecordingPhotoLoader> {
    error("Recording photos require a loader")
}

@Composable
internal fun RecordingPhotoContent(content: @Composable () -> Unit) {
    val photos = remember { RecordingPhotoLoader() }
    CompositionLocalProvider(LocalRecordingPhotos provides photos, content = content)
}

@Composable
internal fun RecordingPhoto(
    path: String?,
    description: String,
    modifier: Modifier,
    contentScale: ContentScale,
) {
    if (path == null) return
    val loader = LocalRecordingPhotos.current
    BoxWithConstraints(modifier) {
        if (constraints.hasBoundedWidth && constraints.hasBoundedHeight &&
            constraints.maxWidth > 0 && constraints.maxHeight > 0) {
            val request = PhotoRequest(path, constraints.maxWidth, constraints.maxHeight, contentScale == ContentScale.Crop)
            key(request) {
                val bitmap by produceState<ImageBitmap?>(loader.cached(request)) {
                    value = loader.load(request)
                }
                bitmap?.let { Image(it, description, Modifier.fillMaxSize(), contentScale = contentScale) }
            }
        }
    }
}

private data class PhotoRequest(val path: String, val width: Int, val height: Int, val crop: Boolean)

/** Share exact-size requests without keeping pixels alive after their last presentation leaves. */
private class RecordingPhotoLoader {
    private val cache = LruCache<PhotoRequest, WeakReference<ImageBitmap>>(12)
    private val decodes = Mutex()

    fun cached(request: PhotoRequest): ImageBitmap? = cache.get(request)?.get()

    suspend fun load(request: PhotoRequest): ImageBitmap? = withContext(Dispatchers.IO) {
        decodes.withLock {
            cached(request) ?: decodeActivityPhotoPreview(
                File(request.path), request.width, request.height, request.crop,
            )?.asImageBitmap()?.also { cache.put(request, WeakReference(it)) }
        }
    }
}
