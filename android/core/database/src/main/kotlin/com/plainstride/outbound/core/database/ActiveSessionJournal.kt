package com.plainstride.outbound.core.database

import androidx.room.Dao
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Query

// Remains part of the v9 activity schema, with account deletion as its only consumer.
@Entity(
    tableName = "active_session_journal",
    primaryKeys = ["accountId", "sessionId"],
    indices = [Index(value = ["accountId", "status", "updatedAtEpochMs"])],
)
data class ActiveSessionJournalEntity(
    val accountId: String,
    val sessionId: String,
    val activityType: String,
    val status: String,
    val revision: Long,
    val startedAtEpochMs: Long,
    val updatedAtEpochMs: Long,
    val stateJson: String,
)

@Dao
interface ActiveSessionJournalDao {
    @Query("DELETE FROM active_session_journal WHERE accountId = :accountId")
    suspend fun deleteForAccount(accountId: String)
}
