package com.plainstride.outbound.feature.recording

import com.plainstride.outbound.core.database.RecordingCheckpointEntity
import com.plainstride.outbound.core.database.RecordingJournalChunkEntity
import com.plainstride.outbound.core.database.RecordingJournalDao
import com.plainstride.outbound.core.database.RecordingJournalDatabase
import com.plainstride.outbound.core.database.RoomTransactionRunner
import com.plainstride.outbound.core.database.TransactionRunner
import com.plainstride.outbound.core.model.activity.ActivityCadenceSample
import kotlinx.collections.immutable.persistentListOf
import kotlinx.collections.immutable.persistentSetOf
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Durable checkpoint for the append-only histories owned by RecordingCoordinator. */
class RecordingJournal internal constructor(
    private val dao: RecordingJournalDao,
    private val transactions: TransactionRunner,
    private val isAccountCleared: (String) -> Boolean = { false },
) {
    // Native optional sensor fields can carry non-finite values. Preserve them
    // losslessly in this private format so one fix cannot poison later checkpoints.
    private val json = Json { allowSpecialFloatingPointValues = true }

    constructor(database: RecordingJournalDatabase) : this(
        database.journalDao(), RoomTransactionRunner(database), database::isAccountCleared,
    )

    suspend fun checkpoint(snapshot: RecordingSnapshot, nowUtcMillis: Long) {
        val accountId = requireNotNull(snapshot.accountId)
        if (isAccountCleared(accountId)) return
        check(snapshot.status != RecordingStatus.IDLE)
        val sessionId = requireNotNull(snapshot.sessionId)
        val cadenceSamples = snapshot.cadenceState?.samples.orEmpty()
        val simulationPoints = snapshot.runSimulation?.route?.points.orEmpty()
        val checkpoint = RecordingCheckpointEntity(
            accountId = accountId,
            sessionId = sessionId,
            updatedAtEpochMs = nowUtcMillis,
            stateJson = json.encodeToString(snapshot.copy(
                track = emptyList(),
                trackSegmentStartIndices = emptySet(),
                cadenceState = snapshot.cadenceState?.copy(samples = emptyList()),
                runSimulation = snapshot.runSimulation?.let { it.copy(route = it.route.copy(points = emptyList())) },
            )),
            trackCount = snapshot.track.size,
            cadenceCount = cadenceSamples.size,
            simulationRouteCount = simulationPoints.size,
            hasTrailingSegmentStart = snapshot.track.size in snapshot.trackSegmentStartIndices,
        )
        transactions.inTransaction {
            if (isAccountCleared(accountId)) return@inTransaction
            val previous = dao.checkpoint(accountId, sessionId)
            dao.upsertCheckpoint(checkpoint)
            appendChunks(checkpoint, TRACK, previous?.trackCount ?: 0, checkpoint.trackCount) { index ->
                JournalTrackPoint(snapshot.track[index], index in snapshot.trackSegmentStartIndices)
            }
            appendChunks(checkpoint, CADENCE, previous?.cadenceCount ?: 0, checkpoint.cadenceCount, cadenceSamples::get)
            // Simulation input is immutable for a session. Finish removes the mode;
            // keep its chunks until the enclosing session is saved or discarded.
            if (snapshot.runSimulation != null) {
                appendChunks(checkpoint, SIMULATION_ROUTE, previous?.simulationRouteCount ?: 0,
                    checkpoint.simulationRouteCount, simulationPoints::get)
            }
        }
    }

    suspend fun recoverable(accountId: String): RecordingSnapshot? = transactions.inTransaction {
        if (isAccountCleared(accountId)) return@inTransaction null
        val checkpoint = dao.recoverable(accountId) ?: return@inTransaction null
        val snapshot = json.decodeFromString<RecordingSnapshot>(checkpoint.stateJson)
        check(snapshot.accountId == checkpoint.accountId && snapshot.sessionId == checkpoint.sessionId)
        val track = persistentListOf<RecordedLocationSample>().builder()
        val segmentStarts = persistentSetOf<Int>().builder()
        readChunks<JournalTrackPoint>(checkpoint, TRACK, checkpoint.trackCount) { point ->
            if (point.startsSegment) segmentStarts.add(track.size)
            track.add(point.sample)
        }
        if (checkpoint.hasTrailingSegmentStart) segmentStarts.add(track.size)

        snapshot.copy(
            track = track.build(),
            trackSegmentStartIndices = segmentStarts.build(),
            cadenceState = snapshot.cadenceState?.let { cadence ->
                val samples = persistentListOf<ActivityCadenceSample>().builder()
                readChunks<ActivityCadenceSample>(checkpoint, CADENCE, checkpoint.cadenceCount) { samples.add(it) }
                cadence.copy(samples = samples.build())
            },
            runSimulation = snapshot.runSimulation?.let { simulation ->
                val points = ArrayList<RecordingRoutePoint>()
                readChunks<RecordingRoutePoint>(checkpoint, SIMULATION_ROUTE, checkpoint.simulationRouteCount) { points.add(it) }
                simulation.copy(route = simulation.route.copy(points = points))
            },
        )
    }

    suspend fun delete(accountId: String, sessionId: String) = dao.delete(accountId, sessionId)

    private suspend inline fun <reified T> appendChunks(
        checkpoint: RecordingCheckpointEntity,
        stream: String,
        startIndex: Int,
        size: Int,
        itemAt: (Int) -> T,
    ) {
        check(startIndex in 0..size)
        var index = startIndex
        while (index < size) {
            val count = minOf(CHUNK_SIZE, size - index)
            val samples = List(count) { itemAt(index + it) }
            dao.insertChunk(RecordingJournalChunkEntity(
                accountId = checkpoint.accountId,
                sessionId = checkpoint.sessionId,
                stream = stream,
                startIndex = index,
                samplesJson = json.encodeToString(samples),
            ))
            index += count
        }
    }

    private suspend inline fun <reified T> readChunks(
        checkpoint: RecordingCheckpointEntity,
        stream: String,
        size: Int,
        consume: (T) -> Unit,
    ) {
        var nextIndex = 0
        while (nextIndex < size) {
            val chunks = dao.readChunks(checkpoint.accountId, checkpoint.sessionId, stream, nextIndex, READ_PAGE_SIZE)
            check(chunks.isNotEmpty()) { "Missing recording journal chunk" }
            for (chunk in chunks) {
                check(chunk.startIndex == nextIndex) { "Discontinuous recording journal chunk" }
                val samples = json.decodeFromString<List<T>>(chunk.samplesJson)
                check(samples.size in 1..minOf(CHUNK_SIZE, size - nextIndex)) { "Invalid recording journal chunk size" }
                samples.forEach(consume)
                nextIndex += samples.size
            }
        }
    }

    private companion object {
        const val CHUNK_SIZE = 128
        const val READ_PAGE_SIZE = 8
        const val TRACK = "track"
        const val CADENCE = "cadence"
        const val SIMULATION_ROUTE = "simulation_route"
    }
}

@Serializable
private data class JournalTrackPoint(val sample: RecordedLocationSample, val startsSegment: Boolean)
