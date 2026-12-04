package com.plainstride.outbound.core.database

import androidx.room.Dao
import androidx.room.Entity
import androidx.room.Index
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import kotlinx.coroutines.flow.Flow

@Entity(
    tableName = "account_cache",
    primaryKeys = ["accountId", "namespace", "cacheKey", "localeTag"],
    indices = [Index(value = ["accountId", "namespace", "expiresAtEpochMs"])],
)
data class AccountCacheEntity(
    val accountId: String,
    val namespace: String,
    val cacheKey: String,
    val localeTag: String,
    val payloadJson: String,
    val etag: String?,
    val updatedAtEpochMs: Long,
    val expiresAtEpochMs: Long?,
)

@Dao
interface AccountCacheDao {
    @Query(
        """SELECT * FROM account_cache
           WHERE accountId = :accountId AND namespace = :namespace
             AND cacheKey = :cacheKey AND localeTag = :localeTag
           LIMIT 1""",
    )
    fun observe(
        accountId: String,
        namespace: String,
        cacheKey: String,
        localeTag: String,
    ): Flow<AccountCacheEntity?>

    @Query(
        """SELECT * FROM account_cache
           WHERE accountId = :accountId AND namespace = :namespace
             AND cacheKey = :cacheKey AND localeTag = :localeTag
           LIMIT 1""",
    )
    suspend fun get(
        accountId: String,
        namespace: String,
        cacheKey: String,
        localeTag: String,
    ): AccountCacheEntity?

    @Query("SELECT * FROM account_cache WHERE accountId = :accountId AND namespace = :namespace")
    suspend fun entries(accountId: String, namespace: String): List<AccountCacheEntity>

    @Query("SELECT * FROM account_cache WHERE accountId = :accountId AND namespace = :namespace ORDER BY updatedAtEpochMs DESC")
    fun observeEntries(accountId: String, namespace: String): Flow<List<AccountCacheEntity>>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(entity: AccountCacheEntity)

    @Query("DELETE FROM account_cache WHERE accountId = :accountId AND namespace = :namespace AND expiresAtEpochMs IS NOT NULL AND expiresAtEpochMs <= :nowEpochMs")
    suspend fun deleteExpiredNamespace(accountId: String, namespace: String, nowEpochMs: Long): Int

    @Query("DELETE FROM account_cache WHERE accountId = :accountId AND expiresAtEpochMs IS NOT NULL AND expiresAtEpochMs <= :nowEpochMs")
    suspend fun deleteExpired(accountId: String, nowEpochMs: Long): Int

    @Query("DELETE FROM account_cache WHERE accountId = :accountId AND namespace = :namespace AND cacheKey = :cacheKey AND localeTag = :localeTag")
    suspend fun delete(accountId: String, namespace: String, cacheKey: String, localeTag: String)

    @Query("DELETE FROM account_cache WHERE accountId = :accountId AND namespace = :namespace AND cacheKey = :cacheKey AND localeTag = :localeTag AND etag = :etag")
    suspend fun deleteOwned(accountId: String, namespace: String, cacheKey: String, localeTag: String, etag: String)

    @Query("DELETE FROM account_cache WHERE accountId = :accountId")
    suspend fun deleteForAccount(accountId: String)
}
