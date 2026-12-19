package com.plainstride.outbound.feature.recording

import com.plainstride.outbound.core.database.RecordingCheckpointEntity
import com.plainstride.outbound.core.database.RecordingJournalChunkEntity
import com.plainstride.outbound.core.database.RecordingJournalDao
import com.plainstride.outbound.core.database.TransactionRunner
import com.plainstride.outbound.core.model.activity.ActivityCadenceSample
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RecordingJournalTest {
    @Test
    fun longRecordingCheckpointsOnlyAppendNewSamplesAndRestoreExactly() = runBlocking {
        val dao = TestJournalDao()
        val journal = RecordingJournal(dao, TestTransactions)
        val track = List(36_000) { index ->
            RecordedLocationSample(
                latitude = 47.67 + index * 0.00001,
                longitude = -122.12,
                altitudeMeters = if (index == 0) Double.NaN else 80.0 + index / 100.0,
                horizontalAccuracyMeters = 4.0,
                verticalAccuracyMeters = 7.0,
                speedMetersPerSecond = 2.3,
                speedAccuracyMetersPerSecond = if (index == 2) Double.POSITIVE_INFINITY else 0.4,
                capturedAtEpochMilliseconds = 1_800_000_000_000L + index * 1_000,
                capturedAtElapsedRealtimeNanos = 60_000_000_000 + index * 1_000_000_000L,
            )
        }
        val route = HarvestRunSimulation.route.copy(points = track.take(4_000).map {
            RecordingRoutePoint(it.latitude, it.longitude, it.altitudeMeters)
        }, reverse = true)
        val cadenceSamples = List(7_000) { ActivityCadenceSample(it * 5, 160 + it % 10, 1 + it / 250) }
        val boundaries = (track.indices step 20).toSet() + track.size
        val snapshot = RecordingSnapshot(
            accountId = "fixture-account",
            sessionId = "fixture-long",
            status = RecordingStatus.ACTIVE,
            track = track,
            trackSegmentStartIndices = boundaries,
            latestLocation = track.last(),
            elapsedSeconds = 36_000,
            distanceMeters = 83_121.1,
            elevationGainMeters = 194.5,
            movingTimeTracker = MovingTimeTracker(stoppedSeconds = 77),
            cadenceState = RunningCadenceState(100.0, 50.0, 170, 28, cadenceSamples),
            runSimulation = RunSimulationState(elapsedSeconds = 25, routeDistanceMeters = 12_345.0, route = route),
            liveVoiceGuideEnabled = false,
        )
        val earlierTrack = track.dropLast(3)
        val earlier = snapshot.copy(
            track = earlierTrack,
            trackSegmentStartIndices = boundaries.filter { it <= earlierTrack.size }.toSet() + earlierTrack.size,
            latestLocation = earlierTrack.last(),
            cadenceState = snapshot.cadenceState?.copy(samples = cadenceSamples.dropLast(1)),
        )
        journal.checkpoint(earlier, 1)
        assertEquals(earlier, journal.recoverable("fixture-account"))
        val previousCount = dao.chunks.size
        val previousMetadataSize = requireNotNull(dao.header).stateJson.length

        val latest = snapshot.copy(trackSegmentStartIndices = boundaries + earlierTrack.size, revision = 2)
        journal.checkpoint(latest, 2)
        assertEquals(previousCount + 2, dao.chunks.size)
        val metadata = requireNotNull(dao.header).stateJson
        assertTrue(metadata.length < 2_000)
        assertTrue(metadata.length <= previousMetadataSize + 100)
        assertFalse(metadata.contains("\"track\"") || metadata.contains("\"samples\"") || metadata.contains("\"points\""))
        assertTrue(dao.chunks.maxOf { it.samplesJson.length } < 50_000)
        assertEquals(latest, journal.recoverable("fixture-account"))
        assertNull(journal.recoverable("another-account"))

        val finished = latest.copy(status = RecordingStatus.AWAITING_SAVE, revision = 3, runSimulation = null)
        journal.checkpoint(finished, 3)
        assertEquals(previousCount + 2, dao.chunks.size)
        assertEquals(finished, journal.recoverable("fixture-account"))
    }

    @Test
    fun indoorLocationAndModeSurviveACompactCheckpoint() = runBlocking {
        val journal = RecordingJournal(TestJournalDao(), TestTransactions)
        val original = RecordingSnapshot(
            accountId = "fixture-account",
            sessionId = "fixture-indoor",
            activityKind = ActivityKind.RUNNING,
            status = RecordingStatus.PAUSED,
            isIndoor = true,
            autoPauseEnabled = false,
            movingTimeTracker = MovingTimeTracker(enabled = false),
            indoorWorkoutLocation = com.plainstride.outbound.core.model.activity.IndoorWorkoutLocation(
                47.67, -122.12, 50.0, "2026-12-10T12:00:00Z",
            ),
        )
        journal.checkpoint(original, 1)
        val recovered = requireNotNull(journal.recoverable("fixture-account"))
        assertEquals(original, recovered)
        assertFalse(recovered.effectiveAutoPauseEnabled)
    }

    private object TestTransactions : TransactionRunner {
        override suspend fun <T> inTransaction(block: suspend () -> T): T = block()
    }

    private class TestJournalDao : RecordingJournalDao {
        var header: RecordingCheckpointEntity? = null
        val chunks = mutableListOf<RecordingJournalChunkEntity>()

        override suspend fun recoverable(accountId: String): RecordingCheckpointEntity? =
            header?.takeIf { it.accountId == accountId }

        override suspend fun checkpoint(accountId: String, sessionId: String): RecordingCheckpointEntity? =
            recoverable(accountId)?.takeIf { it.sessionId == sessionId }

        override suspend fun upsertCheckpoint(checkpoint: RecordingCheckpointEntity) {
            header = checkpoint
        }

        override suspend fun insertChunk(chunk: RecordingJournalChunkEntity) {
            check(chunks.none { it.stream == chunk.stream && it.startIndex == chunk.startIndex })
            chunks.add(chunk)
        }

        override suspend fun readChunks(
            accountId: String,
            sessionId: String,
            stream: String,
            startIndex: Int,
            pageSize: Int,
        ): List<RecordingJournalChunkEntity> = chunks.asSequence()
            .filter { it.accountId == accountId && it.sessionId == sessionId && it.stream == stream && it.startIndex >= startIndex }
            .take(pageSize)
            .toList()

        override suspend fun delete(accountId: String, sessionId: String) = error("Not used")

        override suspend fun deleteForAccount(accountId: String) = error("Not used")
    }
}
