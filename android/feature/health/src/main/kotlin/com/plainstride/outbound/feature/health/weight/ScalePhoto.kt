package com.plainstride.outbound.feature.health.weight

import android.graphics.Bitmap
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.plainstride.outbound.core.model.weight.WeighInUnit
import com.plainstride.outbound.feature.activity.decodeActivityPhoto
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.math.BigDecimal
import java.util.Locale
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

internal class ScalePhoto(
    val clientId: UUID,
    val jpeg: ByteArray,
    val image: Bitmap,
)

internal data class ScaleSuggestion(val value: BigDecimal, val unit: WeighInUnit?)

internal suspend fun prepareScalePhoto(jpeg: ByteArray): ScalePhoto = withContext(Dispatchers.IO) {
    val image = decodeActivityPhoto(jpeg, maxPixelSize = 2_048) ?: throw IOException("invalid_photo")
    check(image.width >= 64 && image.height >= 64)
    val normalized = ByteArrayOutputStream().use { output ->
        check(image.compress(Bitmap.CompressFormat.JPEG, 90, output))
        output.toByteArray()
    }
    check(normalized.size <= 4 * 1024 * 1024)
    ScalePhoto(UUID.randomUUID(), normalized, image)
}

/** Require one plausible literal reading from the framing guide. A missing unit stays unknown. */
internal suspend fun recognizeScale(photo: ScalePhoto): ScaleSuggestion? = withContext(Dispatchers.Default) {
    val image = photo.image
    val side = (minOf(image.width, image.height) * .74f).toInt()
    val crop = Bitmap.createBitmap(image, (image.width - side) / 2, (image.height - side) / 2, side, side)
    val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
    try {
        withTimeoutOrNull(5_000) {
            val result = recognizer.process(InputImage.fromBitmap(crop, 0)).await()
            val lines = result.textBlocks.flatMap { block ->
                val blockText = block.lines.joinToString(" ") { it.text }
                if (displayReading.matches(blockText.trim().lowercase(Locale.ROOT))) listOf(blockText)
                else block.lines.map { it.text }
            }
            scaleSuggestion(lines)
        }
    } finally {
        recognizer.close()
    }
}

private val displayReading = Regex("""([0-9]{1,4}(?:[.,][0-9]{1,3})?)\s*(kg|lbs?)?""")

internal fun scaleSuggestion(lines: List<String>): ScaleSuggestion? {
    val readings = lines.mapNotNull { line ->
        val match = displayReading.matchEntire(line.trim().lowercase(Locale.ROOT)) ?: return@mapNotNull null
        val amount = match.groupValues[1].replace(',', '.').toBigDecimalOrNull()?.stripTrailingZeros() ?: return@mapNotNull null
        val unit = when (match.groupValues[2]) {
            "kg" -> WeighInUnit.KILOGRAMS
            "lb", "lbs" -> WeighInUnit.POUNDS
            else -> null
        }
        if ((unit ?: WeighInUnit.POUNDS).grams(amount) == null) return@mapNotNull null
        ScaleSuggestion(amount, unit)
    }.distinct()
    return readings.singleOrNull()
}
