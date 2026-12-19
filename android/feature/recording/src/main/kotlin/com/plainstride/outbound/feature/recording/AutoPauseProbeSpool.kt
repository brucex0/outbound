package com.plainstride.outbound.feature.recording

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.util.concurrent.atomic.AtomicBoolean

@Serializable
internal data class AutoPauseProbePoint(
    val sample: RecordedLocationSample,
    val distanceIncrementMeters: Double,
    val paceSecondsPerKilometer: Double?,
)

/** One coordinator owns this temporary, non-recoverable probe for a paused segment. */
internal class AutoPauseProbeSpool(
    private val directory: File,
    private val reportFailure: (operation: String, error: Exception) -> Unit,
) {
    private val tail = ArrayList<AutoPauseProbePoint>(CHUNK_SIZE)
    private var file: File? = null
    private var committedBytes = 0L
    private var writeFailed = false
    private val json = Json { allowSpecialFloatingPointValues = true }

    suspend fun pruneStaleFiles() = withContext(Dispatchers.IO) {
        // Only the first service instance in the process prunes abandoned files.
        // A service restart in this process can overlap an old instance's teardown.
        if (prunedThisProcess.compareAndSet(false, true) && directory.exists()) {
            try {
                val files = directory.listFiles() ?: throw IOException("Probe directory could not be listed")
                files.filter { it.name.startsWith(FILE_PREFIX) }.forEach(::remove)
            } catch (error: IOException) {
                reportFailure("prune", error)
            } catch (error: SecurityException) {
                reportFailure("prune", error)
            }
        }
    }

    suspend fun append(point: AutoPauseProbePoint) {
        if (writeFailed) return
        if (tail.size == CHUNK_SIZE) {
            withContext(Dispatchers.IO) {
                try {
                    flushTail()
                } catch (error: IOException) {
                    writeFailed = true
                    reportFailure("append", error)
                } catch (error: SecurityException) {
                    writeFailed = true
                    reportFailure("append", error)
                }
            }
        }
        // On disk failure keep the last complete prefix, including the bounded tail.
        // Speed observations can still trigger a resume.
        if (!writeFailed) tail.add(point)
    }

    suspend fun replay(consume: (AutoPauseProbePoint) -> Unit) = withContext(Dispatchers.IO) {
        try {
            file?.takeIf { committedBytes > 0 }?.let { input ->
                RandomAccessFile(input, "r").use { reader ->
                    while (reader.filePointer < committedBytes) {
                        ensureActive()
                        val byteCount = reader.readInt()
                        if (byteCount !in 1..MAX_FRAME_BYTES || reader.filePointer + byteCount > committedBytes) {
                            throw IOException("Invalid probe frame")
                        }
                        val bytes = ByteArray(byteCount)
                        reader.readFully(bytes)
                        val points = json.decodeFromString<List<AutoPauseProbePoint>>(bytes.decodeToString())
                        if (points.size != CHUNK_SIZE) throw IOException("Invalid probe point count")
                        points.forEach(consume)
                    }
                }
            }
        } catch (error: IOException) {
            reportFailure("replay", error)
            return@withContext
        } catch (error: IllegalArgumentException) {
            reportFailure("replay", error)
            return@withContext
        } catch (error: SecurityException) {
            reportFailure("replay", error)
            return@withContext
        }
        tail.forEach(consume)
    }

    suspend fun clear() = withContext(Dispatchers.IO) {
        tail.clear()
        file?.let(::remove)
        file = null
        committedBytes = 0L
        writeFailed = false
    }

    private fun flushTail() {
        val bytes = json.encodeToString(tail).encodeToByteArray()
        if (bytes.size > MAX_FRAME_BYTES) throw IOException("Probe frame exceeds limit")
        val output = file ?: run {
            if (!directory.isDirectory && !directory.mkdirs()) throw IOException("Probe directory is unavailable")
            File.createTempFile(FILE_PREFIX, ".tmp", directory).also { file = it }
        }
        val frameEnd = RandomAccessFile(output, "rw").use { writer ->
            writer.seek(committedBytes)
            writer.writeInt(bytes.size)
            writer.write(bytes)
            writer.filePointer
        }
        committedBytes = frameEnd
        tail.clear()
    }

    private fun remove(file: File) {
        try {
            if (file.exists() && !file.delete()) throw IOException("Probe file could not be removed")
        } catch (error: IOException) {
            reportFailure("remove", error)
        } catch (error: SecurityException) {
            reportFailure("remove", error)
        }
    }

    private companion object {
        const val CHUNK_SIZE = 128
        const val MAX_FRAME_BYTES = 128 * 1_024
        const val FILE_PREFIX = "auto-pause-"
        val prunedThisProcess = AtomicBoolean(false)
    }
}
