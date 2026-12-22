package com.plainstride.outbound.feature.health.weight

import android.util.Log
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.plainstride.outbound.feature.health.R
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor

@Composable
internal fun ScaleCamera(onClose: () -> Unit, onFailure: () -> Unit, onCapture: (ByteArray) -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current
    val mainExecutor = remember(context) { ContextCompat.getMainExecutor(context) }
    var previewView by remember { mutableStateOf<PreviewView?>(null) }
    var ready by remember { mutableStateOf(false) }
    var takingPhoto by remember { mutableStateOf(false) }
    val capture = remember { ImageCapture.Builder().setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY).build() }
    val failure by rememberUpdatedState(onFailure)
    val captured by rememberUpdatedState(onCapture)

    DisposableEffect(previewView, lifecycle) {
        val view = previewView
        var provider: ProcessCameraProvider? = null
        var preview: Preview? = null
        var active = true
        val future = try {
            view?.let { ProcessCameraProvider.getInstance(context.applicationContext) }
        } catch (error: Exception) {
            Log.w("PlainstrideWeight", "camera_provider type=${error.javaClass.simpleName}")
            mainExecutor.execute { if (active) failure() }
            null
        }
        future?.addListener({
            if (active && view != null) {
                try {
                    val cameraProvider = future.get()
                    val cameraPreview = Preview.Builder().build().apply { surfaceProvider = view.surfaceProvider }
                    capture.targetRotation = view.display?.rotation ?: android.view.Surface.ROTATION_0
                    cameraProvider.bindToLifecycle(lifecycle, CameraSelector.DEFAULT_BACK_CAMERA, cameraPreview, capture)
                    provider = cameraProvider
                    preview = cameraPreview
                    ready = true
                } catch (error: Exception) {
                    Log.w("PlainstrideWeight", "camera_bind type=${error.javaClass.simpleName}")
                    failure()
                }
            }
        }, mainExecutor)
        onDispose {
            active = false
            ready = false
            preview?.let { provider?.unbind(it, capture); it.setSurfaceProvider(null) }
        }
    }

    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            Column(
                Modifier.fillMaxSize().safeDrawingPadding().padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                TextButton(onClick = onClose, modifier = Modifier.align(Alignment.Start)) {
                    Text(stringResource(R.string.weight_action_cancel))
                }
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    AndroidView(
                        modifier = Modifier.fillMaxSize(),
                        factory = { PreviewView(it).also { view ->
                            view.implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                            previewView = view
                        } },
                    )
                    Box(Modifier.fillMaxWidth(.74f).aspectRatio(1f).border(2.dp, MaterialTheme.colorScheme.primary))
                }
                Text(stringResource(R.string.weight_photo_guide), textAlign = TextAlign.Center)
                FilledIconButton(
                    onClick = {
                        takingPhoto = true
                        // CameraX applies capture metadata to this scratch JPEG; remove it before returning.
                        var scratch: File? = null
                        try {
                            val file = File.createTempFile("scale-capture-", ".jpg", context.cacheDir)
                            scratch = file
                            capture.targetRotation = previewView?.display?.rotation ?: android.view.Surface.ROTATION_0
                            capture.takePicture(
                                ImageCapture.OutputFileOptions.Builder(file).build(),
                                Dispatchers.IO.asExecutor(),
                                object : ImageCapture.OnImageSavedCallback {
                                    override fun onImageSaved(outputFileResults: ImageCapture.OutputFileResults) {
                                        val bytes = try {
                                            check(file.length() in 1..24_000_000)
                                            file.readBytes()
                                        } catch (error: Exception) {
                                            Log.w("PlainstrideWeight", "camera_read type=${error.javaClass.simpleName}")
                                            null
                                        } finally {
                                            file.delete()
                                        }
                                        mainExecutor.execute {
                                            if (ready) {
                                                if (bytes == null) failure() else captured(bytes)
                                            }
                                        }
                                    }

                                    override fun onError(exception: ImageCaptureException) {
                                        file.delete()
                                        mainExecutor.execute {
                                            if (ready) {
                                                Log.w("PlainstrideWeight", "camera_capture code=${exception.imageCaptureError}")
                                                failure()
                                            }
                                        }
                                    }
                                },
                            )
                        } catch (error: Exception) {
                            scratch?.delete()
                            Log.w("PlainstrideWeight", "camera_request type=${error.javaClass.simpleName}")
                            failure()
                        }
                    },
                    enabled = ready && !takingPhoto,
                    modifier = Modifier.size(64.dp),
                ) {
                    Icon(Icons.Filled.PhotoCamera, contentDescription = stringResource(R.string.weight_photo_take))
                }
            }
        }
    }
}
