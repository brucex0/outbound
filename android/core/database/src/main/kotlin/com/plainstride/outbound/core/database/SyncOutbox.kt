package com.plainstride.outbound.core.database

import androidx.room.Dao
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import kotlinx.coroutines.flow.Flow

@Entity(
    tableName = "sync_outbox",
    indices = [
        Index(value = ["idempotencyKey"], unique = true),
        Index(value = ["accountId", "state", "nextAttemptAtEpochMs"]),
    ],
)
data class SyncOutboxEntity(
    @androidx.room.PrimaryKey val operationId: String,
    val accountId: String,
    val aggregateType: String,
    val aggregateId: String,
    val operationType: String,
    val idempotencyKey: String,
    val payloadJson: String,
    val createdAtEpochMs: Long,
    val attemptCount: Int = 0,
    val nextAttemptAtEpochMs: Long,
    val state: String = STATE_PENDING,
    val mutationGeneration: Long = 0,
) {
    companion object {
        const val STATE_PENDING = "pending"
        const val STATE_IN_FLIGHT = "in_flight"
    }
}

data class DueSyncOperation(
    val operationId: String,
    val aggregateId: String,
    val operationType: String,
    val attemptCount: Int,
    val nextAttemptAtEpochMs: Long,
    val mutationGeneration: Long,
)

// SQLite counts Unicode code points. A chunk contains at most 512 KiB of UTF-8 text.
private const val PAYLOAD_CHUNK_CHARACTERS = 128 * 1024

@Dao
interface SyncOutboxDao {
    @Insert(onConflict = OnConflictStrategy.IGNORE)
    suspend fun enqueue(entity: SyncOutboxEntity): Long

    @Query(
        """SELECT operationId, aggregateId, operationType, attemptCount, nextAttemptAtEpochMs, mutationGeneration
           FROM sync_outbox
           WHERE accountId = :accountId AND state = 'pending' AND nextAttemptAtEpochMs <= :nowEpochMs
           ORDER BY createdAtEpochMs ASC LIMIT :limit""",
    )
    suspend fun dueOperations(accountId: String, nowEpochMs: Long, limit: Int): List<DueSyncOperation>

    @Query(
        """SELECT substr(payloadJson, :startCharacter, $PAYLOAD_CHUNK_CHARACTERS) FROM sync_outbox
           WHERE accountId = :accountId AND operationId = :operationId AND state = :state""",
    )
    suspend fun payloadChunk(accountId: String, operationId: String, state: String, startCharacter: Int): String?

    @Query(
        """SELECT length(payloadJson) FROM sync_outbox
           WHERE accountId = :accountId AND operationId = :operationId AND state = :state""",
    )
    suspend fun payloadCharacterCount(accountId: String, operationId: String, state: String): Int?

    // A photo deletion stores only the server photo ID.
    @Query("SELECT payloadJson FROM sync_outbox WHERE accountId = :accountId AND aggregateId = :activityId AND operationType = 'delete_photo'")
    suspend fun pendingPhotoDeletions(accountId: String, activityId: String): List<String>

    @Query("SELECT COUNT(*) FROM sync_outbox WHERE accountId = :accountId")
    fun observeCount(accountId: String): Flow<Int>

    @Query("SELECT COUNT(*) FROM sync_outbox WHERE accountId = :accountId AND state != 'rejected'")
    suspend fun retryableCount(accountId: String): Int

    @Query("SELECT COUNT(*) FROM sync_outbox WHERE accountId = :accountId")
    suspend fun count(accountId: String): Int

    @Query(
        """UPDATE sync_outbox SET state = 'in_flight'
           WHERE operationId = :operationId AND accountId = :accountId AND state = 'pending'
           AND attemptCount = :attemptCount AND nextAttemptAtEpochMs = :dueAtEpochMs
           AND mutationGeneration = :mutationGeneration""",
    )
    suspend fun claim(
        accountId: String, operationId: String, attemptCount: Int, dueAtEpochMs: Long, mutationGeneration: Long,
    ): Int

    @Query(
        """UPDATE sync_outbox
           SET attemptCount = attemptCount + 1, nextAttemptAtEpochMs = :nextAttemptAtEpochMs
           WHERE operationId = :operationId AND accountId = :accountId AND state = 'pending'
           AND attemptCount = :attemptCount AND nextAttemptAtEpochMs = :dueAtEpochMs
           AND mutationGeneration = :mutationGeneration""",
    )
    suspend fun retryFailedClaim(
        accountId: String, operationId: String, attemptCount: Int, dueAtEpochMs: Long,
        mutationGeneration: Long, nextAttemptAtEpochMs: Long,
    ): Int

    @Query(
        """UPDATE sync_outbox
           SET state = 'pending', attemptCount = attemptCount + 1, nextAttemptAtEpochMs = :nextAttemptAtEpochMs
           WHERE operationId = :operationId AND accountId = :accountId AND state = 'in_flight'""",
    )
    suspend fun retry(accountId: String, operationId: String, nextAttemptAtEpochMs: Long): Int

    @Query("UPDATE sync_outbox SET state = 'rejected' WHERE accountId = :accountId AND operationId = :operationId")
    suspend fun reject(accountId: String, operationId: String): Int

    @Query("UPDATE sync_outbox SET state = 'pending', nextAttemptAtEpochMs = :now WHERE accountId = :accountId AND state = 'rejected'")
    suspend fun retryRejected(accountId: String, now: Long): Int

    @Query("UPDATE sync_outbox SET state = 'pending' WHERE accountId = :accountId AND state = 'in_flight'")
    suspend fun recoverInterrupted(accountId: String): Int

    @Query("DELETE FROM sync_outbox WHERE accountId = :accountId AND aggregateId = :activityId AND operationType = 'upsert' AND state != 'in_flight'")
    suspend fun supersedeUnsent(accountId: String, activityId: String)

    @Query("SELECT DISTINCT aggregateId FROM sync_outbox WHERE accountId = :accountId AND operationType IN ('upsert', 'delete')")
    suspend fun activityMutationIds(accountId: String): List<String>

    @Query("SELECT EXISTS(SELECT 1 FROM sync_outbox WHERE accountId = :accountId AND aggregateId = :activityId AND operationType IN ('upsert', 'delete'))")
    suspend fun hasActivityMutation(accountId: String, activityId: String): Boolean

    @Query("DELETE FROM sync_outbox WHERE operationId = :operationId AND accountId = :accountId")
    suspend fun acknowledge(accountId: String, operationId: String): Int

    @Query("DELETE FROM sync_outbox WHERE accountId = :accountId")
    suspend fun deleteForAccount(accountId: String)
}

/** Read one immutable outbox body without returning a wide row through Android's CursorWindow. */
suspend fun SyncOutboxDao.readPayload(accountId: String, operationId: String, state: String): String? {
    val first = payloadChunk(accountId, operationId, state, startCharacter = 1) ?: return null
    if (first.length < PAYLOAD_CHUNK_CHARACTERS ||
        first.codePointCount(0, first.length) < PAYLOAD_CHUNK_CHARACTERS
    ) return first

    val characterCount = payloadCharacterCount(accountId, operationId, state) ?: return null
    if (characterCount == PAYLOAD_CHUNK_CHARACTERS) return first
    val payload = StringBuilder(characterCount).append(first)
    var startCharacter = PAYLOAD_CHUNK_CHARACTERS + 1
    while (startCharacter <= characterCount) {
        val chunk = payloadChunk(accountId, operationId, state, startCharacter) ?: return null
        payload.append(chunk)
        startCharacter += PAYLOAD_CHUNK_CHARACTERS
    }
    return payload.toString()
}
