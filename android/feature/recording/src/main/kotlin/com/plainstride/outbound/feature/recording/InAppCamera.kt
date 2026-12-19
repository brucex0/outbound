package com.plainstride.outbound.feature.recording

import android.content.Context
import android.util.Log
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import java.io.File
import java.util.UUID

@Composable
internal fun InAppCamera(
    capturePending: Boolean,
    onBeginCapture: () -> Boolean,
    onCaptured: (String) -> Unit,
    onUnavailable: () -> Unit,
    onCancelled: () -> Unit,
    modifier: Modifier = Modifier,
    captureBottomInset: androidx.compose.ui.unit.Dp? = null,
) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val capture = remember { ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY).build() }
    var previewView by remember { mutableStateOf<PreviewView?>(null) }
    var bound by remember(previewView, owner) { mutableStateOf(false) }
    val unavailable by rememberUpdatedState(onUnavailable)
    DisposableEffect(previewView, owner) {
        val view = previewView
        var preview: Preview? = null
        var provider: ProcessCameraProvider? = null
        var completeBinding: (() -> Unit)? = null
        if (view != null) {
            try {
                val future = ProcessCameraProvider.getInstance(context.applicationContext)
                completeBinding = {
                    try {
                        val readyProvider = future.get()
                        val useCase = Preview.Builder().build().apply { surfaceProvider = view.surfaceProvider }
                        provider = readyProvider
                        preview = useCase
                        readyProvider.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, useCase, capture)
                        bound = true
                    } catch (error: Exception) {
                        Log.w("RecordingCamera", "bind failed type=${error.javaClass.simpleName}")
                        unavailable()
                    }
                }
                // The process-wide future can outlive this view. Keep only a clearable callback in its listener.
                future.addListener({
                    val bind = completeBinding
                    completeBinding = null
                    bind?.invoke()
                }, ContextCompat.getMainExecutor(context))
            } catch (error: Exception) {
                Log.w("RecordingCamera", "provider failed type=${error.javaClass.simpleName}")
                unavailable()
            }
        }
        onDispose {
            completeBinding = null
            bound = false
            preview?.let { useCase ->
                try {
                    provider?.unbind(useCase, capture)
                } finally {
                    useCase.setSurfaceProvider(null)
                }
            }
        }
    }
    Box(modifier) {
        AndroidView(factory = { PreviewView(it).also { view -> view.scaleType = PreviewView.ScaleType.FILL_CENTER; previewView = view } }, modifier = Modifier.fillMaxSize())
        FilledIconButton(
            enabled = bound && !capturePending,
            onClick = capturePhoto@{
                if (!bound || !onBeginCapture()) return@capturePhoto
                try {
                    capture(context, capture, onCaptured) { error ->
                        // Lifecycle teardown can close CameraX after losing this composition.
                        if (bound || error.imageCaptureError != ImageCapture.ERROR_CAMERA_CLOSED) {
                            Log.w("RecordingCamera", "capture failed code=${error.imageCaptureError}")
                        }
                        if (bound) unavailable() else onCancelled()
                    }
                } catch (error: RuntimeException) {
                    Log.w("RecordingCamera", "capture request failed type=${error.javaClass.simpleName}")
                    unavailable()
                }
            },
            modifier = if (captureBottomInset == null) Modifier.align(Alignment.CenterEnd).padding(24.dp).size(64.dp)
            else Modifier.align(Alignment.BottomEnd).padding(end = 16.dp, bottom = captureBottomInset).size(48.dp),
        ) {
            Icon(Icons.Default.CameraAlt, stringResource(R.string.recording_capture_photo))
        }
    }
}

private fun capture(
    context: Context,
    capture: ImageCapture,
    success: (String) -> Unit,
    failure: (ImageCaptureException) -> Unit,
) {
    val directory = File(context.filesDir, "activity_photos").apply { mkdirs() }
    val file = File(directory, "${UUID.randomUUID()}.jpg")
    capture.takePicture(ImageCapture.OutputFileOptions.Builder(file).build(), ContextCompat.getMainExecutor(context), object : ImageCapture.OnImageSavedCallback {
        override fun onImageSaved(output: ImageCapture.OutputFileResults) = success(file.absolutePath)
        override fun onError(exception: ImageCaptureException) {
            file.delete()
            failure(exception)
        }
    })
}
