package com.plainstride.outbound.feature.safety

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.plainstride.outbound.core.model.activity.LiveSpeechArbiter
import java.io.File

/** Shared bounded capture; disposal/route interruptions cancel, never send. */
class VoiceClipRecorder(private val context: Context) {
    data class Clip(val bytes: ByteArray, val durationMs: Int)
    private var recorder: MediaRecorder? = null
    private var file: File? = null
    private var startedAt = 0L
    private var lease: Long? = null
    private var focus: AudioFocusRequest? = null
    private val manager = context.getSystemService(AudioManager::class.java)
    fun start(onLimit: () -> Unit, onCancel: () -> Unit): Boolean {
        if (recorder != null) return false
        lease = LiveSpeechArbiter.beginSocial { Handler(Looper.getMainLooper()).post { cancel(); onCancel() } } ?: return false
        return try {
            val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(attributes).setOnAudioFocusChangeListener { change ->
                if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) { cancel(); onCancel() }
            }.build()
            focus = request
            check(manager.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
            val output = File.createTempFile("plainstride-voice-", ".m4a", context.cacheDir); file = output
            val capture = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()
            recorder = capture
            capture.setAudioSource(MediaRecorder.AudioSource.MIC)
            capture.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            capture.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            capture.setAudioSamplingRate(22_050); capture.setAudioEncodingBitRate(48_000)
            capture.setOutputFile(output.absolutePath); capture.setMaxDuration(14_500)
            capture.setOnInfoListener { source, what, _ -> if (source === recorder && what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED) onLimit() }
            capture.setOnErrorListener { source, what, extra -> if (source !== recorder) return@setOnErrorListener; android.util.Log.w("PlainstrideVoice", "operation=record code=$what extra=$extra"); cancel(); onCancel() }
            capture.prepare(); capture.start(); startedAt = SystemClock.elapsedRealtime(); true
        } catch (error: Exception) {
            android.util.Log.w("PlainstrideVoice", "operation=record category=${error.javaClass.simpleName}"); cancel(); false
        }
    }
    fun finish(): Clip? {
        val capture = recorder ?: return null
        recorder = null
        val duration = (SystemClock.elapsedRealtime() - startedAt).toInt().coerceAtMost(14_500)
        val output = file; file = null
        return try {
            capture.stop()
            if (duration < 250 || output == null) null else {
                // MediaRecorder startup/final-packet timing differs from the press timer.
                // Declare the finalized presentation duration, which the server verifies
                // against AAC packets; keep the wall timer solely as the capture bound.
                val presentationMs = recordedVoiceDurationMs(output)
                Clip(output.readBytes(), presentationMs)
            }
        } catch (error: Exception) { android.util.Log.w("PlainstrideVoice", "operation=finish_record category=${error.javaClass.simpleName}"); null }
        finally { capture.release(); output?.delete(); releaseRoute() }
    }
    fun cancel() {
        val capture = recorder; recorder = null
        runCatching { capture?.stop() }; capture?.release(); file?.delete(); file = null; releaseRoute()
    }
    private fun releaseRoute() { focus?.let { manager.abandonAudioFocusRequest(it) }; focus = null; lease?.let(LiveSpeechArbiter::endSocial); lease = null }
}

/** Read after stop(): never substitute wall time when media metadata is unavailable. */
internal fun recordedVoiceDurationMs(file: File): Int {
    val metadata = MediaMetadataRetriever()
    return try {
        metadata.setDataSource(file.absolutePath)
        val duration = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toIntOrNull()
        require(duration != null && duration in 250..15_000) { "Invalid voice presentation duration" }
        duration
    } finally {
        metadata.release()
    }
}
