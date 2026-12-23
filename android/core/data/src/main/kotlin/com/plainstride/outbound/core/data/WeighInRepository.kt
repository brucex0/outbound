package com.plainstride.outbound.core.data

import android.content.Context
import android.content.SharedPreferences
import android.os.SystemClock
import android.util.Base64
import android.util.Log
import com.plainstride.outbound.core.database.AccountCacheDao
import com.plainstride.outbound.core.database.AccountCacheEntity
import com.plainstride.outbound.core.model.weight.WeighIn
import com.plainstride.outbound.core.model.weight.WeighInPage
import com.plainstride.outbound.core.model.weight.WeighInUnit
import com.plainstride.outbound.core.network.AccessTokenProvider
import com.plainstride.outbound.core.network.AccountRequestContext
import com.plainstride.outbound.core.network.ApiFailure
import com.plainstride.outbound.core.network.ApiResult
import com.plainstride.outbound.core.network.MeasurementPhotoUpload
import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.core.network.WeighInApi
import com.plainstride.outbound.core.network.WeighInDto
import com.plainstride.outbound.core.network.WeighInPageDto
import com.plainstride.outbound.core.network.apiCall
import java.io.IOException
import java.time.LocalDate
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import retrofit2.Response

class WeighInRepository(
    context: Context,
    private val api: WeighInApi,
    private val tokens: AccessTokenProvider,
    private val cache: AccountCacheDao,
) {
    private val unitPreferences = context.getSharedPreferences("private_weigh_in_units_v1", Context.MODE_PRIVATE)
    private var active: AccountWeighIns? = null

    @Synchronized
    fun account(accountId: String?): AccountWeighIns? {
        val context = accountId?.let(tokens::captureAccount)
        if (context != active?.owner) {
            active?.close()
            active = context?.let { AccountWeighIns(it, api, tokens, cache, unitPreferences) }
        }
        return active
    }

    @Synchronized
    fun clearUnitPreference(accountId: String) {
        if (active?.owner?.accountId == accountId) {
            active?.close()
            active = null
        }
        unitPreferences.edit().remove(accountId).apply()
    }
}

data class WeighInHistory(
    val page: WeighInPage? = null,
    val loading: Boolean = false,
    val failure: Failure? = null,
    internal val refreshedAt: Long? = null,
) {
    enum class Failure { HISTORY, OLDER }
}

sealed interface WeighInPhotoChange {
    data object Unchanged : WeighInPhotoChange
    data object Remove : WeighInPhotoChange
    data class Attach(val uploadId: UUID) : WeighInPhotoChange
}

class WeighInRequestException(val failure: ApiFailure) : IOException()

class AccountWeighIns internal constructor(
    internal val owner: AccountRequestContext,
    private val api: WeighInApi,
    private val tokens: AccessTokenProvider,
    private val cache: AccountCacheDao,
    private val unitPreferences: SharedPreferences,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val stateLock = Mutex()
    private val mutationLock = Mutex()
    private val mutableHistory = MutableStateFlow(WeighInHistory())
    val history = mutableHistory.asStateFlow()
    private var read: Job? = null
    private var readVersion = 0L
    private var hydrated = false

    val isCurrent: Boolean get() = scope.isActive && tokens.isCurrent(owner)

    fun selectedUnit(): WeighInUnit? {
        if (!isCurrent) return null
        val saved = unitPreferences.getString(owner.accountId, null)
        return WeighInUnit.entries.firstOrNull { it.name == saved }
    }

    fun rememberUnit(unit: WeighInUnit) {
        if (isCurrent) unitPreferences.edit().putString(owner.accountId, unit.name).apply()
    }

    fun requestHistory(force: Boolean = false, older: Boolean = false) {
        scope.launch { startHistoryRead(older) { force || older || it.freshExpiry() == null } }
    }

    /** Use the journal's shared refresh. Hydrated rows alone cannot confirm an empty day. */
    suspend fun confirmNoEntry(day: LocalDate): Long? {
        stateLock.withLock { read }?.join()
        startHistoryRead(older = false) { it.coverageExpiry(day) == null }?.join()
        validateOwner()
        return confirmedEmptyDayExpiry(day)
    }

    fun confirmedEmptyDayExpiry(day: LocalDate): Long? =
        history.value.emptyDayExpiry(day, SystemClock.elapsedRealtime()).takeIf { isCurrent }

    private suspend fun startHistoryRead(older: Boolean, needsRead: (WeighInHistory) -> Boolean): Job? =
        stateLock.withLock {
            validateOwner()
            read?.takeIf(Job::isActive)?.let { return@withLock it }
            val previous = mutableHistory.value
            if ((older && previous.page?.nextBefore == null) || !needsRead(previous)) return@withLock null
            mutableHistory.value = previous.copy(loading = true, failure = null)
            val version = ++readVersion
            scope.launch { readHistory(version, older) }.also { read = it }
        }

    private fun WeighInHistory.freshExpiry(): Long? = freshExpiry(SystemClock.elapsedRealtime())

    private fun WeighInHistory.coverageExpiry(day: LocalDate): Long? =
        coverageExpiry(day, SystemClock.elapsedRealtime())

    private suspend fun readHistory(version: Long, older: Boolean) {
        try {
            val previous = stateLock.withLock {
                hydrate()
                mutableHistory.value.page
            }
            var cursor = if (older) previous?.nextBefore else null
            val entries = if (older) previous?.entries.orEmpty().toMutableList() else mutableListOf()
            val oldest = previous?.entries?.lastOrNull()?.day
            do {
                val previousCursor = cursor
                val page = authorized("history") { api.list(it, before = cursor?.toString()) }.domain()
                cursor = page.nextBefore
                if (cursor != null && (page.entries.lastOrNull()?.day != cursor || previousCursor?.let { cursor >= it } == true)) {
                    throw IOException("invalid_history_cursor")
                }
                entries += page.entries
            } while (!older && cursor != null && oldest != null && cursor > oldest)
            stateLock.withLock {
                validateOwner()
                if (readVersion != version) return@withLock
                val page = WeighInPage(entries.newestFirst(), cursor)
                val refreshedAt = if (older) mutableHistory.value.refreshedAt else SystemClock.elapsedRealtime()
                mutableHistory.value = WeighInHistory(page, refreshedAt = refreshedAt)
                persist(page)
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            diagnose(if (older) "older" else "history", error)
            stateLock.withLock {
                if (readVersion != version || !tokens.isCurrent(owner)) return@withLock
                val failure = if (older) WeighInHistory.Failure.OLDER else WeighInHistory.Failure.HISTORY
                val state = mutableHistory.value
                mutableHistory.value = state.copy(
                    loading = false,
                    failure = failure,
                    refreshedAt = state.refreshedAt.takeIf { older },
                )
            }
        }
    }

    suspend fun entry(id: UUID): WeighIn = authorized("entry") { api.entry(it, id.toString()) }.domain()

    suspend fun entry(day: LocalDate): WeighIn? = authorized("day") {
        api.list(it, from = day.toString(), to = day.plusDays(1).toString(), limit = 1)
    }.domain().entries.singleOrNull()?.takeIf { it.day == day }

    suspend fun save(
        id: UUID,
        current: WeighIn?,
        day: LocalDate,
        grams: Int,
        photo: WeighInPhotoChange,
    ): WeighIn = mutationLock.withLock {
        withContext(Dispatchers.IO) {
            stateLock.withLock { hydrate() }
            val body = buildJsonObject {
                if (current == null) put("id", id.toString())
                put("measuredOn", day.toString())
                put("weightGrams", grams)
                when (photo) {
                    WeighInPhotoChange.Unchanged -> Unit
                    WeighInPhotoChange.Remove -> if (current != null) put("photoUploadId", JsonNull)
                    is WeighInPhotoChange.Attach -> put("photoUploadId", photo.uploadId.toString())
                }
            }
            val saved = authorized("save") {
                if (current == null) api.create(it, body) else api.update(it, current.id.toString(), current.ifMatch(), body)
            }.domain()
            updateCache { page ->
                val remaining = page?.entries.orEmpty().filter { it.id != saved.id && it.day != saved.day }
                WeighInPage((remaining + saved).newestFirst(), page?.nextBefore)
            }
            saved
        }
    }

    suspend fun delete(entry: WeighIn) = mutationLock.withLock {
        withContext(Dispatchers.IO) {
            stateLock.withLock { hydrate() }
            authorized("delete") {
                val response = api.delete(it, entry.id.toString(), entry.ifMatch())
                if (response.isSuccessful) Response.success(Unit) else response
            }
            updateCache { page -> page?.copy(entries = page.entries.filterNot { it.id == entry.id }) }
        }
    }

    suspend fun upload(clientId: UUID, jpeg: ByteArray): UUID = withContext(Dispatchers.IO) {
        require(jpeg.size in 1..MAX_PHOTO_BYTES)
        val request = MeasurementPhotoUpload(clientId.toString(), "scale_reading", Base64.encodeToString(jpeg, Base64.NO_WRAP))
        UUID.fromString(authorized("photo_upload") { api.upload(it, request) }.photoId)
    }

    suspend fun photo(id: UUID): ByteArray = withContext(Dispatchers.IO) {
        val bytes = authorized("photo_read", validateAfter = false) { api.photo(it, id.toString()) }.use { body ->
            validateOwner()
            check(body.contentType()?.let { it.type == "image" && it.subtype == "jpeg" } == true)
            val source = body.source()
            if (source.request(MAX_PHOTO_BYTES + 1L)) throw IOException("photo_too_large")
            source.readByteArray()
        }
        validateOwner()
        bytes
    }

    private suspend fun updateCache(update: (WeighInPage?) -> WeighInPage?) {
        val refreshAfterMutation = stateLock.withLock {
            validateOwner()
            val refreshAfterMutation = read?.isActive == true
            readVersion++
            read?.cancel()
            read = null
            val updated = update(mutableHistory.value.page)
            mutableHistory.value = WeighInHistory(updated)
            if (updated != null) persist(updated)
            refreshAfterMutation
        }
        if (refreshAfterMutation) requestHistory(force = true)
    }

    private suspend fun hydrate() {
        if (hydrated) return
        validateOwner()
        val cached = try {
            cache.get(owner.accountId, NAMESPACE, "history", "und")?.payloadJson?.let {
                PlainstrideJson.decodeFromString<WeighInPageDto>(it).domain()
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            diagnose("cache_read", error)
            null
        }
        validateOwner()
        hydrated = true
        if (cached != null && mutableHistory.value.page == null) {
            mutableHistory.value = mutableHistory.value.copy(page = cached)
        }
    }

    private suspend fun persist(page: WeighInPage) {
        try {
            validateOwner()
            val payload = WeighInPageDto(page.entries.map { it.dto() }, page.nextBefore?.toString())
            cache.upsert(AccountCacheEntity(
                owner.accountId, NAMESPACE, "history", "und",
                PlainstrideJson.encodeToString(WeighInPageDto.serializer(), payload),
                null, System.currentTimeMillis(), null,
            ))
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            diagnose("cache_write", error)
        }
    }

    private suspend fun <T : Any> authorized(
        operation: String,
        validateAfter: Boolean = true,
        call: suspend (String) -> Response<T>,
    ): T {
        validateOwner()
        val token = tokens.validAccessToken(owner) ?: throw IOException("authentication_unavailable").also {
            diagnose(operation, it)
        }
        val result = apiCall { call("Bearer $token") }
        if (validateAfter) validateOwner()
        return when (result) {
            is ApiResult.Success -> result.value
            is ApiResult.Failure -> throw WeighInRequestException(result.error).also { diagnose(operation, it) }
        }
    }

    private suspend fun validateOwner() {
        currentCoroutineContext().ensureActive()
        if (!isCurrent) throw CancellationException("Weigh-in account changed")
    }

    internal fun close() {
        scope.coroutineContext[Job]?.cancel()
        mutableHistory.value = WeighInHistory()
    }

    private fun List<WeighIn>.newestFirst() = distinctBy(WeighIn::id).sortedByDescending(WeighIn::day)

    private fun WeighIn.ifMatch() = "\"$revision\""
    private fun WeighIn.dto() = WeighInDto(id.toString(), day.toString(), grams, revision, hasPhoto)
    private fun WeighInDto.domain() = WeighIn(UUID.fromString(id), LocalDate.parse(measuredOn), weightGrams, revision, hasPhoto)
    private fun WeighInPageDto.domain() = WeighInPage(entries.map { it.domain() }.newestFirst(), nextBefore?.let(LocalDate::parse))

    private companion object {
        const val NAMESPACE = "private-weigh-ins-v1"
        const val MAX_PHOTO_BYTES = 4 * 1024 * 1024

        fun diagnose(operation: String, error: Exception) {
            val failure = (error as? WeighInRequestException)?.failure
            Log.w("PlainstrideWeight", "operation=$operation type=${error.javaClass.simpleName} status=${failure?.httpStatus} category=${failure?.code}")
        }
    }
}

private const val HISTORY_FRESHNESS_MS = 60_000L

private fun WeighInHistory.freshExpiry(now: Long): Long? =
    refreshedAt?.takeIf { now - it in 0L until HISTORY_FRESHNESS_MS }?.plus(HISTORY_FRESHNESS_MS)

private fun WeighInHistory.coverageExpiry(day: LocalDate, now: Long): Long? {
    val page = page ?: return null
    if (failure == WeighInHistory.Failure.HISTORY || page.nextBefore?.let { day < it } == true) return null
    return freshExpiry(now)
}

internal fun WeighInHistory.emptyDayExpiry(day: LocalDate, now: Long): Long? =
    coverageExpiry(day, now)?.takeIf { page?.entries?.none { it.day == day } == true }
