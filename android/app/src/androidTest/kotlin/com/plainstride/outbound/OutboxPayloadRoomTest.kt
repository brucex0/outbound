package com.plainstride.outbound

import androidx.room.Room
import androidx.room.withTransaction
import androidx.test.platform.app.InstrumentationRegistry
import com.plainstride.outbound.core.database.PlainstrideDatabase
import com.plainstride.outbound.core.database.SyncOutboxEntity
import com.plainstride.outbound.core.database.readPayload
import com.plainstride.outbound.core.network.ActivityRouteDto
import com.plainstride.outbound.core.network.ActivityRoutePointDto
import com.plainstride.outbound.core.network.ActivityUploadRequest
import com.plainstride.outbound.core.network.PlainstrideJson
import java.time.Instant
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class OutboxPayloadRoomTest {
    private lateinit var database: PlainstrideDatabase

    @Before
    fun openDatabase() {
        database = Room.inMemoryDatabaseBuilder(
            InstrumentationRegistry.getInstrumentation().targetContext, PlainstrideDatabase::class.java,
        ).build()
    }

    @After
    fun closeDatabase() {
        if (::database.isInitialized) database.close()
    }

    @Test
    fun claimedLongRouteKeepsExactUnicodeAndGeneration() = runBlocking {
        val outbox = database.syncOutboxDao()
        val start = Instant.parse("2026-12-18T00:00:00Z")
        val title = "é路🏃".repeat(44_000) + " \"escape\" \\ \u0000"
        val points = List(30_001) { index ->
            ActivityRoutePointDto(
                timestamp = start.plusSeconds(index.toLong()).toString(),
                latitude = 47.123456789012 + index / 100_000_000.0,
                longitude = -122.123456789012,
                startsNewSegment = index == 15_000,
            )
        }
        val payload = PlainstrideJson.encodeToString(ActivityUploadRequest(
            clientActivityId = "activity", type = "running", title = title,
            startedAt = points.first().timestamp, endedAt = points.last().timestamp,
            durationSecs = 30_000, distanceM = 50_000.0, route = ActivityRouteDto(points),
            clientData = JsonObject(emptyMap()), clientUpdatedAt = points.last().timestamp,
        ))
        assertTrue(payload.toByteArray().size > 2 * 1024 * 1024)
        outbox.enqueue(operation("long-upload", payload, generation = 1))
        val selected = outbox.dueOperations(ACCOUNT, nowEpochMs = 0, limit = 1).single()
        assertEquals(1, outbox.claim(ACCOUNT, selected.operationId, selected.attemptCount,
            selected.nextAttemptAtEpochMs, selected.mutationGeneration))

        outbox.supersedeUnsent(ACCOUNT, "activity")
        val newPayload = "{\"title\":\"更快 🏃\"}"
        outbox.enqueue(operation("new-upload", newPayload, generation = 2))

        assertNull(outbox.readPayload("different-account", selected.operationId, SyncOutboxEntity.STATE_IN_FLIGHT))
        assertNull(outbox.readPayload(ACCOUNT, selected.operationId, SyncOutboxEntity.STATE_PENDING))
        val body = checkNotNull(outbox.readPayload(ACCOUNT, selected.operationId, SyncOutboxEntity.STATE_IN_FLIGHT))
        assertTrue("Durable JSON changed during chunking", body == payload)
        val restored = PlainstrideJson.decodeFromString<ActivityUploadRequest>(body)
        assertTrue("Unicode title changed during chunking", restored.title == title)
        assertEquals(points.size, restored.route?.points?.size)
        assertEquals(points[15_000], restored.route?.points?.get(15_000))
        assertEquals(newPayload, outbox.readPayload(ACCOUNT, "new-upload", SyncOutboxEntity.STATE_PENDING))
    }

    @Test
    fun failedClaimBackoffDefersOnlyTheOriginalPendingAttempt() = runBlocking {
        val outbox = database.syncOutboxDao()
        outbox.enqueue(operation("first", "{}", generation = 1))
        outbox.enqueue(operation("unselected", "{}", generation = 2).copy(createdAtEpochMs = 1))
        val failed = outbox.dueOperations(ACCOUNT, nowEpochMs = 0, limit = 1).single()
        try {
            database.withTransaction {
                assertEquals(1, outbox.claim(ACCOUNT, failed.operationId, failed.attemptCount,
                    failed.nextAttemptAtEpochMs, failed.mutationGeneration))
                throw SimulatedClaimFailure()
            }
        } catch (_: SimulatedClaimFailure) {
            assertEquals(0, outbox.retry(ACCOUNT, failed.operationId, nextAttemptAtEpochMs = 100))
            assertEquals(1, outbox.retryFailedClaim(ACCOUNT, failed.operationId, failed.attemptCount,
                failed.nextAttemptAtEpochMs, failed.mutationGeneration, nextAttemptAtEpochMs = 100))
            assertEquals(0, outbox.retryFailedClaim(ACCOUNT, failed.operationId, failed.attemptCount,
                failed.nextAttemptAtEpochMs, failed.mutationGeneration, nextAttemptAtEpochMs = 200))
        }
        assertEquals(listOf("unselected"), outbox.dueOperations(ACCOUNT, nowEpochMs = 99, limit = 10).map { it.operationId })
        val rescheduled = outbox.dueOperations(ACCOUNT, nowEpochMs = 100, limit = 10).first { it.operationId == failed.operationId }
        assertEquals(1, rescheduled.attemptCount)
        assertEquals(0, outbox.claim(ACCOUNT, failed.operationId, failed.attemptCount,
            failed.nextAttemptAtEpochMs, failed.mutationGeneration))
        assertEquals(1, outbox.claim(ACCOUNT, rescheduled.operationId, rescheduled.attemptCount,
            rescheduled.nextAttemptAtEpochMs, rescheduled.mutationGeneration))
        assertEquals(1, outbox.retry(ACCOUNT, rescheduled.operationId, nextAttemptAtEpochMs = 200))
    }

    private fun operation(id: String, payload: String, generation: Long) = SyncOutboxEntity(
        operationId = id, accountId = ACCOUNT, aggregateType = "activity", aggregateId = "activity",
        operationType = "upsert", idempotencyKey = "activity:$generation", payloadJson = payload,
        createdAtEpochMs = 0, nextAttemptAtEpochMs = 0, mutationGeneration = generation,
    )

    private class SimulatedClaimFailure : RuntimeException()

    private companion object {
        const val ACCOUNT = "isolated-outbox-fixture"
    }
}
