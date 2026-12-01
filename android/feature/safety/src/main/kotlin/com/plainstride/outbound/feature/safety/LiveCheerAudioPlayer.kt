package com.plainstride.outbound.feature.safety

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import com.plainstride.outbound.core.model.activity.LiveSpeechArbiter
import dagger.hilt.android.qualifiers.ApplicationContext
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean
import javax.inject.Inject
import javax.inject.Singleton
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlin.coroutines.resume

/** Authenticated original speech, serialized with guide/recording and ducking only while audible. */
@Singleton
class LiveCheerAudioPlayer @Inject constructor(@param:ApplicationContext private val context: Context) {
    suspend fun play(bytes: ByteArray, onPlaybackStarted: () -> Unit = {}): Boolean = withContext(Dispatchers.Main) {
        val job = currentCoroutineContext()[Job]
        val lease = LiveSpeechArbiter.beginSocial { job?.cancel() } ?: return@withContext false
        var file: File? = null
        try {
            file = withContext(Dispatchers.IO) { File.createTempFile("plainstride-voice-", ".m4a", context.cacheDir).apply { writeBytes(bytes) } }
            val source = file
            suspendCancellableCoroutine { continuation ->
                val player = MediaPlayer()
                val done = AtomicBoolean()
                val manager = context.getSystemService(AudioManager::class.java)
                val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
                var focus: AudioFocusRequest? = null
                fun finish(result: Boolean) {
                    if (!done.compareAndSet(false, true)) return
                    runCatching { player.stop() }; player.release()
                    focus?.let { manager.abandonAudioFocusRequest(it) }
                    if (continuation.isActive) continuation.resume(result)
                }
                focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).setAudioAttributes(attributes).setOnAudioFocusChangeListener { change ->
                    if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) finish(false)
                }.build()
                continuation.invokeOnCancellation { Handler(Looper.getMainLooper()).post { finish(false) } }
                if (manager.requestAudioFocus(focus!!) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                    android.util.Log.w("PlainstrideVoice", "operation=focus result=denied"); finish(false)
                } else runCatching {
                    player.setAudioAttributes(attributes)
                    player.setOnCompletionListener { finish(true) }
                    player.setOnErrorListener { _, what, extra -> android.util.Log.w("PlainstrideVoice", "operation=play code=$what extra=$extra"); finish(false); true }
                    player.setDataSource(source!!.absolutePath)
                    player.setOnPreparedListener { if (continuation.isActive) { it.start(); onPlaybackStarted() } else finish(false) }
                    player.prepareAsync()
                }.onFailure { android.util.Log.w("PlainstrideVoice", "operation=play category=${it.javaClass.simpleName}"); finish(false) }
            }
        } finally {
            file?.delete(); LiveSpeechArbiter.endSocial(lease)
        }
    }
}
