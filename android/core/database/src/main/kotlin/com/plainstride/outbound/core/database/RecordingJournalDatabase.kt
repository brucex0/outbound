package com.plainstride.outbound.core.database

import android.content.Context
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.Insert
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Upsert
import androidx.room.withTransaction
import java.util.concurrent.ConcurrentHashMap

private const val RECORDING_JOURNAL_SCHEMA_VERSION = 1

@Database(
    entities = [RecordingCheckpointEntity::class, RecordingJournalChunkEntity::class],
    version = RECORDING_JOURNAL_SCHEMA_VERSION,
    exportSchema = true,
)
abstract class RecordingJournalDatabase : RoomDatabase() {
    abstract fun journalDao(): RecordingJournalDao

    // Account deletion is permanent, but the old recorder can still own a
    // queued retry in this process. Fence that writer when deleting its rows.
    private val clearedAccounts = ConcurrentHashMap.newKeySet<String>()

    fun isAccountCleared(accountId: String): Boolean = accountId in clearedAccounts

    suspend fun clearAccount(accountId: String) = withTransaction {
        clearedAccounts.add(accountId)
        journalDao().deleteForAccount(accountId)
    }

    companion object {
        const val DATABASE_NAME = "plainstride-recording-v$RECORDING_JOURNAL_SCHEMA_VERSION.db"

        fun create(context: Context): RecordingJournalDatabase =
            Room.databaseBuilder(context.applicationContext, RecordingJournalDatabase::class.java, DATABASE_NAME)
                .build()
    }
}

@Entity(
    tableName = "recording_checkpoint",
    primaryKeys = ["accountId", "sessionId"],
    indices = [Index(value = ["accountId", "updatedAtEpochMs"])],
)
data class RecordingCheckpointEntity(
    val accountId: String,
    val sessionId: String,
    val updatedAtEpochMs: Long,
    val stateJson: String,
    val trackCount: Int,
    val cadenceCount: Int,
    val simulationRouteCount: Int,
    val hasTrailingSegmentStart: Boolean,
)

@Entity(
    tableName = "recording_journal_chunk",
    primaryKeys = ["accountId", "sessionId", "stream", "startIndex"],
    foreignKeys = [ForeignKey(
        entity = RecordingCheckpointEntity::class,
        parentColumns = ["accountId", "sessionId"],
        childColumns = ["accountId", "sessionId"],
        onDelete = ForeignKey.CASCADE,
    )],
)
data class RecordingJournalChunkEntity(
    val accountId: String,
    val sessionId: String,
    val stream: String,
    val startIndex: Int,
    val samplesJson: String,
)

@Dao
interface RecordingJournalDao {
    @Query("SELECT * FROM recording_checkpoint WHERE accountId = :accountId ORDER BY updatedAtEpochMs DESC LIMIT 1")
    suspend fun recoverable(accountId: String): RecordingCheckpointEntity?

    @Query("SELECT * FROM recording_checkpoint WHERE accountId = :accountId AND sessionId = :sessionId")
    suspend fun checkpoint(accountId: String, sessionId: String): RecordingCheckpointEntity?

    @Upsert
    suspend fun upsertCheckpoint(checkpoint: RecordingCheckpointEntity)

    @Insert
    suspend fun insertChunk(chunk: RecordingJournalChunkEntity)

    @Query(
        """SELECT * FROM recording_journal_chunk
           WHERE accountId = :accountId AND sessionId = :sessionId AND stream = :stream AND startIndex >= :startIndex
           ORDER BY startIndex LIMIT :pageSize""",
    )
    suspend fun readChunks(
        accountId: String,
        sessionId: String,
        stream: String,
        startIndex: Int,
        pageSize: Int,
    ): List<RecordingJournalChunkEntity>

    @Query("DELETE FROM recording_checkpoint WHERE accountId = :accountId AND sessionId = :sessionId")
    suspend fun delete(accountId: String, sessionId: String)

    @Query("DELETE FROM recording_checkpoint WHERE accountId = :accountId")
    suspend fun deleteForAccount(accountId: String)
}
