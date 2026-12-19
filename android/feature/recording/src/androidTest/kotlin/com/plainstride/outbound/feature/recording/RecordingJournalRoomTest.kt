package com.plainstride.outbound.feature.recording

import android.content.Context
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.plainstride.outbound.core.analytics.AnalyticsSink
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.analytics.SanitizedAnalyticsEvent
import com.plainstride.outbound.core.database.RecordingJournalDatabase
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class RecordingJournalRoomTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun failedAppendRollsBackAndReopenRecoversExactTrack() = runBlocking {
        val databaseName = "recording-journal-${UUID.randomUUID()}.db"
        suspend fun withDatabase(block: suspend (RecordingJournalDatabase) -> Unit) {
            val database = Room.databaseBuilder(context, RecordingJournalDatabase::class.java, databaseName).build()
            try {
                block(database)
            } finally {
                database.close()
            }
        }
        val paused = RecordingSnapshot(
            sessionId = "outdoor",
            accountId = "fixture-owner",
            revision = 1,
            status = RecordingStatus.PAUSED,
            track = List(128, ::sample),
            trackSegmentStartIndices = setOf(44, 128),
            elapsedSeconds = 900,
            distanceMeters = 2_392.0,
        )
        val finishedTrack = List(400, ::sample)
        val finished = paused.copy(
            revision = 2,
            status = RecordingStatus.AWAITING_SAVE,
            track = finishedTrack,
            latestLocation = finishedTrack.last(),
            trackSegmentStartIndices = setOf(44, 128, 312),
            distanceMeters = 3_001.0,
        )

        try {
            withDatabase { database ->
                val journal = RecordingJournal(database)
                journal.checkpoint(paused, 1)
                // Abort after SQLite has inserted the first new chunk and updated
                // its checkpoint. One transaction must roll both of those back.
                database.openHelper.writableDatabase.execSQL(
                    """CREATE TRIGGER fail_second_chunk BEFORE INSERT ON recording_journal_chunk
                       WHEN NEW.startIndex = 256
                       BEGIN SELECT RAISE(ABORT, 'fixture_write_failure'); END""",
                )
                val failure = runCatching { journal.checkpoint(finished, 2) }.exceptionOrNull()
                assertTrue(failure is android.database.sqlite.SQLiteConstraintException)
                assertEquals(paused, journal.recoverable("fixture-owner"))
                assertEquals(listOf(0), database.journalDao().readChunks("fixture-owner", "outdoor", "track", 0, 8).map { it.startIndex })
                database.openHelper.writableDatabase.execSQL("DROP TRIGGER fail_second_chunk")
                journal.checkpoint(finished, 3)
                journal.checkpoint(paused.copy(accountId = "fixture-other"), 4)
            }

            withDatabase { database ->
                val journal = RecordingJournal(database)
                assertEquals(finished, journal.recoverable("fixture-owner"))
                assertEquals(paused.copy(accountId = "fixture-other"), journal.recoverable("fixture-other"))
                journal.delete("fixture-owner", "outdoor")
                assertNull(journal.recoverable("fixture-owner"))
                assertTrue(database.journalDao().readChunks("fixture-owner", "outdoor", "track", 0, 8).isEmpty())
                database.clearAccount("fixture-other")
                journal.checkpoint(finished.copy(accountId = "fixture-other"), 5)
                assertNull(journal.recoverable("fixture-other"))
                assertTrue(database.journalDao().readChunks("fixture-other", "outdoor", "track", 0, 8).isEmpty())
            }
        } finally {
            context.deleteDatabase(databaseName)
        }
    }

    @Test
    fun recoverAndRedeliveredStartRetainSessionAndAllowFinishAndSave() = runBlocking {
        val database = Room.inMemoryDatabaseBuilder(context, RecordingJournalDatabase::class.java).build()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val journal = RecordingJournal(database)
            val simulationRoute = HarvestRunSimulation.route
            val initial = RecordingSnapshot(
                sessionId = "simulated",
                accountId = "fixture-owner",
                revision = 13,
                status = RecordingStatus.ACTIVE,
                track = listOf(sample(0), sample(1)),
                trackSegmentStartIndices = setOf(0),
                elapsedSeconds = 2,
                distanceMeters = 4.0,
                elevationGainMeters = 22.0,
                startedAtEpochMilliseconds = 1_800_000_000_000,
                runSimulation = RunSimulationState(
                    elapsedSeconds = 2,
                    distanceMeters = 4.0,
                    routeDistanceMeters = RunSimulationRouteSampler(simulationRoute.points).totalDistanceMeters,
                    route = simulationRoute,
                    isClockRunning = true,
                ),
            )
            journal.checkpoint(initial, 1)
            val recorder = coordinator(journal, scope)
            recorder.recover("fixture-owner")
            val recovered = recorder.snapshot.value
            assertEquals(RecordingStatus.PAUSED, recovered.status)
            assertEquals(initial.track, recovered.track)
            assertEquals(initial.elevationGainMeters, recovered.elevationGainMeters, 0.0)
            assertEquals(initial.runSimulation, recovered.runSimulation)

            recorder.resume("resume")
            assertEquals(RecordingStatus.ACTIVE, recorder.snapshot.value.status)
            assertEquals(setOf(0, 2), recorder.snapshot.value.trackSegmentStartIndices)
            recorder.advanceRunSimulation(7)
            val live = recorder.snapshot.value
            recorder.recover("fixture-owner")
            assertEquals(live, recorder.snapshot.value)
            recorder.recover("another-account")
            assertEquals(live, recorder.snapshot.value)
            assertTrue(recorder.snapshot.value.track.size > initial.track.size)
            assertTrue(recorder.snapshot.value.elevationGainMeters >= initial.elevationGainMeters)
            recorder.finish("finish")
            val finished = recorder.snapshot.value
            assertEquals(RecordingStatus.AWAITING_SAVE, finished.status)
            assertNull(finished.runSimulation)

            val restarted = coordinator(journal, scope)
            restarted.start("redelivered", "fixture-owner", ActivityKind.RUNNING, sessionId = "simulated")
            assertEquals(finished.copy(
                recovered = true,
                latestLocation = finished.latestLocation?.copy(liveDeliveryEpochMilliseconds = null),
                track = finished.track.map { it.copy(liveDeliveryEpochMilliseconds = null) },
            ), restarted.snapshot.value)
            restarted.markSaved("saved")
            assertEquals(RecordingStatus.IDLE, restarted.snapshot.value.status)
            assertNull(journal.recoverable("fixture-owner"))

            journal.checkpoint(initial.copy(
                sessionId = "watch",
                watchOwned = true,
                autoPauseEnabled = false,
                runSimulation = null,
                track = emptyList(),
                trackSegmentStartIndices = emptySet(),
            ), 2)
            val watch = coordinator(journal, scope)
            watch.recover("fixture-owner")
            assertTrue(watch.snapshot.value.watchOwned)
            assertFalse(watch.snapshot.value.effectiveAutoPauseEnabled)
            assertEquals(RecordingStatus.ACTIVE, watch.snapshot.value.status)
            assertNotNull(journal.recoverable("fixture-owner"))
        } finally {
            scope.cancel()
            database.close()
        }
    }

    private fun coordinator(journal: RecordingJournal, scope: CoroutineScope): RecordingCoordinator {
        val permission = MutableStateFlow(LocationPermissionState.NOT_REQUESTED)
        return RecordingCoordinator(
            journal = journal,
            locationSource = FusedRecordingLocationSource(context, permission, scope),
            autoPauseProbe = AutoPauseProbeSpool(File(context.noBackupFilesDir, "journal-test-probes")) { operation, error ->
                throw AssertionError(operation, error)
            },
            permissionState = permission,
            scope = scope,
            analytics = ProductAnalytics(object : AnalyticsSink {
                override fun setUserId(userId: String?) = Unit
                override fun record(event: SanitizedAnalyticsEvent) = Unit
            }),
            onRunningStartCommitted = { _, _ -> error("A redelivered start started a new recording") },
            clock = object : RecordingClock {
                override fun utcMillis() = 1_800_000_150_000L
                override fun elapsedRealtimeNanos() = 150_000_000_000L
            },
        )
    }

    private fun sample(index: Int) = RecordedLocationSample(
        latitude = 47.67 + index * 0.00001,
        longitude = -122.12,
        altitudeMeters = 80.0,
        horizontalAccuracyMeters = 5.0,
        verticalAccuracyMeters = 6.0,
        speedMetersPerSecond = 2.0,
        speedAccuracyMetersPerSecond = 0.5,
        capturedAtEpochMilliseconds = 1_800_000_000_000 + index * 1_000,
        capturedAtElapsedRealtimeNanos = index * 1_000_000_000L,
    )
}
