package com.plainstride.outbound.feature.safety

import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class RecordedVoiceDurationTest {
    @Test fun finalizedGalaxyDurationReplacesPressTimer() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        // Sanitized native MediaRecorder containers: all mdat bytes are zero.
        // Their 750/1501 ms wall declarations were rejected by AAC validation.
        for ((name, expected) in listOf("galaxy-aac-750ms.m4a" to 697, "galaxy-aac-1500ms.m4a" to 1440)) {
            val file = File.createTempFile("voice-metadata-", ".m4a", instrumentation.targetContext.cacheDir)
            try {
                instrumentation.context.assets.open(name).use { input -> file.outputStream().use(input::copyTo) }
                assertEquals(expected, recordedVoiceDurationMs(file))
            } finally { file.delete() }
        }
    }

    @Test fun unreadableMetadataDoesNotFallBackToWallTime() {
        val file = File.createTempFile("voice-invalid-", ".m4a", InstrumentationRegistry.getInstrumentation().targetContext.cacheDir)
        try {
            assertThrows(RuntimeException::class.java) { recordedVoiceDurationMs(file) }
        } finally { file.delete() }
    }
}
