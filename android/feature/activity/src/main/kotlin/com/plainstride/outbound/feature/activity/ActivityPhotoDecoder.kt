package com.plainstride.outbound.feature.activity

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Matrix
import android.graphics.Rect
import android.media.ExifInterface
import android.util.Log
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import kotlin.math.roundToInt

/** BitmapFactory returns raw pixels; Compose does not apply the JPEG EXIF orientation. */
fun decodeActivityPhoto(bytes: ByteArray, maxPixelSize: Int = Int.MAX_VALUE): Bitmap? {
    val options = BitmapFactory.Options().apply { inSampleSize = 1 }
    if (maxPixelSize < Int.MAX_VALUE) {
        require(maxPixelSize > 0)
        options.inJustDecodeBounds = true
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > maxPixelSize * 2L) options.inSampleSize *= 2
        options.inJustDecodeBounds = false
    }
    val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: run {
        Log.w("ActivityPhoto", "decode: unsupported or invalid image bytes")
        return null
    }
    val largestEdge = maxOf(decoded.width, decoded.height)
    val bitmap = if (largestEdge > maxPixelSize) {
        val ratio = maxPixelSize.toDouble() / largestEdge
        Bitmap.createScaledBitmap(decoded, (decoded.width * ratio).toInt().coerceAtLeast(1), (decoded.height * ratio).toInt().coerceAtLeast(1), true).also {
            if (it !== decoded) decoded.recycle()
        }
    } else decoded
    val orientation = try {
        ByteArrayInputStream(bytes).use {
            ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        }
    } catch (error: java.io.IOException) {
        Log.w("ActivityPhoto", "read orientation: metadata unavailable (${error.javaClass.simpleName})")
        ExifInterface.ORIENTATION_NORMAL
    }
    val transform = activityPhotoOrientation(orientation)
    if (transform.isIdentity) return bitmap
    // Normalize only in-memory pixels, retaining full resolution and original file/metadata.
    return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, transform, true).also {
        if (it !== bitmap) bitmap.recycle()
    }
}

/** Decode only the pixels needed for a centered Crop or Fit preview. Call off the main thread. */
fun decodeActivityPhotoPreview(file: File, width: Int, height: Int, crop: Boolean): Bitmap? {
    require(width > 0 && height > 0)
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(file.path, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
        Log.w("ActivityPhoto", "preview bounds unavailable")
        return null
    }
    val orientation = try {
        ExifInterface(file).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    } catch (error: IOException) {
        Log.w("ActivityPhoto", "preview orientation unavailable type=${error.javaClass.simpleName}")
        ExifInterface.ORIENTATION_NORMAL
    }
    val swapAxes = orientation in ExifInterface.ORIENTATION_TRANSPOSE..ExifInterface.ORIENTATION_ROTATE_270
    val targetWidth = if (swapAxes) height else width
    val targetHeight = if (swapAxes) width else height
    val sourceWidth = bounds.outWidth
    val sourceHeight = bounds.outHeight
    val fit = minOf(targetWidth.toDouble() / sourceWidth, targetHeight.toDouble() / sourceHeight, 1.0)
    val region = if (crop) {
        val cropScale = minOf(sourceWidth.toDouble() / targetWidth, sourceHeight.toDouble() / targetHeight)
        val regionWidth = (targetWidth * cropScale).roundToInt().coerceIn(1, sourceWidth)
        val regionHeight = (targetHeight * cropScale).roundToInt().coerceIn(1, sourceHeight)
        val left = (sourceWidth - regionWidth) / 2
        val top = (sourceHeight - regionHeight) / 2
        Rect(left, top, left + regionWidth, top + regionHeight)
    } else {
        Rect(0, 0, sourceWidth, sourceHeight)
    }
    val outputWidth = if (crop) targetWidth else (sourceWidth * fit).roundToInt().coerceAtLeast(1)
    val outputHeight = if (crop) targetHeight else (sourceHeight * fit).roundToInt().coerceAtLeast(1)
    val options = BitmapFactory.Options().apply {
        inSampleSize = 1
        while (region.width() / (inSampleSize * 2L) >= outputWidth &&
            region.height() / (inSampleSize * 2L) >= outputHeight) {
            inSampleSize *= 2
        }
    }
    val decoded = if (region.width() == sourceWidth && region.height() == sourceHeight) {
        BitmapFactory.decodeFile(file.path, options)
    } else {
        try {
            // This overload also supports the API 26 photo preview path.
            @Suppress("DEPRECATION")
            val decoder = BitmapRegionDecoder.newInstance(file.path, false)
            try {
                decoder.decodeRegion(region, options)
            } finally {
                decoder.recycle()
            }
        } catch (error: IOException) {
            Log.w("ActivityPhoto", "preview crop failed type=${error.javaClass.simpleName}")
            return null
        }
    } ?: run {
        Log.w("ActivityPhoto", "preview pixels unavailable")
        return null
    }
    val scale = minOf(outputWidth.toFloat() / decoded.width, outputHeight.toFloat() / decoded.height, 1f)
    val scaleX = scale.coerceAtLeast(1f / decoded.width)
    val scaleY = scale.coerceAtLeast(1f / decoded.height)
    val transform = activityPhotoOrientation(orientation).apply {
        if (swapAxes) postScale(scaleY, scaleX) else postScale(scaleX, scaleY)
    }
    if (transform.isIdentity) return decoded
    return Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, transform, true).also {
        if (it !== decoded) decoded.recycle()
    }
}

private fun activityPhotoOrientation(orientation: Int): Matrix = Matrix().apply {
    when (orientation) {
        ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> setScale(-1f, 1f)
        ExifInterface.ORIENTATION_ROTATE_180 -> setRotate(180f)
        ExifInterface.ORIENTATION_FLIP_VERTICAL -> setScale(1f, -1f)
        ExifInterface.ORIENTATION_TRANSPOSE -> {
            setRotate(90f)
            postScale(-1f, 1f)
        }
        ExifInterface.ORIENTATION_ROTATE_90 -> setRotate(90f)
        ExifInterface.ORIENTATION_TRANSVERSE -> {
            setRotate(90f)
            postScale(1f, -1f)
        }
        ExifInterface.ORIENTATION_ROTATE_270 -> setRotate(270f)
    }
}
