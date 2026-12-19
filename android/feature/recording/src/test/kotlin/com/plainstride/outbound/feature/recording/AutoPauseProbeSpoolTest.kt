package com.plainstride.outbound.feature.recording

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class AutoPauseProbeSpoolTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun longPauseReplaysEveryPointInOrderAndClearsOnReset() = runBlocking {
        val directory = temporary.newFolder()
        val failures = mutableListOf<String>()
        val spool = AutoPauseProbeSpool(directory) { operation, _ -> failures.add(operation) }
        val input = List(4_500, ::sample)
        input.forEach { spool.append(it) }

        assertTrue(directory.listFiles().orEmpty().single().length() > 0)
        val replay = mutableListOf<AutoPauseProbePoint>()
        spool.replay { replay.add(it) }
        assertEquals(input, replay)
        spool.clear()
        assertTrue(directory.listFiles().orEmpty().isEmpty())
        spool.replay { throw AssertionError("Replayed a sample after clearing") }
        spool.append(input.last())
        spool.replay { assertEquals(input.last(), it) }
        assertTrue(failures.isEmpty())
    }

    @Test fun unavailableDiskRetainsOnlyTheIntactBoundedPrefix() = runBlocking {
        val inaccessibleDirectory = temporary.newFile()
        val failures = mutableListOf<String>()
        val spool = AutoPauseProbeSpool(inaccessibleDirectory) { operation, _ -> failures.add(operation) }
        val input = List(1_000, ::sample)
        input.forEach { spool.append(it) }

        val replay = mutableListOf<AutoPauseProbePoint>()
        spool.replay { replay.add(it) }
        assertEquals(input.take(128), replay)
        assertEquals(listOf("append"), failures)
    }

    @Test fun freshStartPrunesAnAbandonedProbeFile() = runBlocking {
        val directory = temporary.newFolder()
        val abandoned = directory.resolve("auto-pause-abandoned.tmp").apply { writeText("stale") }
        val spool = AutoPauseProbeSpool(directory) { operation, error -> throw AssertionError(operation, error) }
        spool.pruneStaleFiles()
        assertTrue(!abandoned.exists())
    }

    @Test fun truncatedFrameStopsReplayAtTheLastCompleteChunk() = runBlocking {
        val directory = temporary.newFolder()
        val failures = mutableListOf<String>()
        val spool = AutoPauseProbeSpool(directory) { operation, _ -> failures.add(operation) }
        val input = List(300, ::sample)
        input.forEach { spool.append(it) }

        val file = directory.listFiles().orEmpty().single()
        val truncated = file.readBytes().dropLast(10).toByteArray()
        file.writeBytes(truncated)
        val replay = mutableListOf<AutoPauseProbePoint>()
        spool.replay { replay.add(it) }
        assertEquals(input.take(128), replay)
        assertEquals(listOf("replay"), failures)
        spool.clear()
        assertTrue(directory.listFiles().orEmpty().isEmpty())
    }

    private fun sample(index: Int) = AutoPauseProbePoint(
        sample = RecordedLocationSample(
            latitude = 47.67 + index * 0.00001,
            longitude = -122.12,
            altitudeMeters = if (index == 3) Double.NaN else 20.0,
            horizontalAccuracyMeters = 3.0,
            verticalAccuracyMeters = 5.0,
            speedMetersPerSecond = 2.5,
            speedAccuracyMetersPerSecond = 0.3,
            capturedAtEpochMilliseconds = 1_800_000_000_000L + index * 1_000,
            capturedAtElapsedRealtimeNanos = index * 1_000_000_000L,
        ),
        distanceIncrementMeters = if (index == 0) 0.0 else 2.5,
        paceSecondsPerKilometer = if (index % 5 == 0) null else 400.0,
    )
}
