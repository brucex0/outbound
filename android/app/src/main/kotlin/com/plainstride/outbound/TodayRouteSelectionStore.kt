package com.plainstride.outbound

import android.content.Context
import android.util.AtomicFile
import android.util.Log
import com.plainstride.outbound.core.network.PlainstrideJson
import com.plainstride.outbound.feature.community.CommunityRoute
import com.plainstride.outbound.feature.community.planning.AcceptedPlannerRoute
import java.io.File
import java.security.MessageDigest
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

/** Committed launch selection only. Browsing and suggestion caching never write this snapshot. */
@Serializable internal data class TodayRouteSelectionSnapshot(
    val route: CommunityRoute? = null,
    val planned: AcceptedPlannerRoute? = null,
    val reverse: Boolean = false,
)
internal class TodayRouteSelectionStore(context: Context, private val accountId: String?) {
    private val directory = File(context.noBackupFilesDir, "SelectedRoute-v1")
    private val file = accountId?.let { owner ->
        val hash = MessageDigest.getInstance("SHA-256").digest(owner.toByteArray()).joinToString("") { "%02x".format(it) }
        AtomicFile(File(directory, "$hash.json"))
    }
    init {
        // Account switches discard the departing account's attachment, including after a cold launch.
        directory.listFiles()?.filter { it.name != file?.baseFile?.name && it.name != "${file?.baseFile?.name}.bak" }?.forEach { stale ->
            if (!stale.delete()) Log.w("PlainstridePlanner", "selected_route_purge failed category=filesystem")
        }
    }
    fun read(): TodayRouteSelectionSnapshot = try {
        file?.takeIf { it.baseFile.exists() }?.openRead()?.use {
            PlainstrideJson.decodeFromString<TodayRouteSelectionSnapshot>(it.bufferedReader().readText())
        }?.takeIf { it.planned == null || it.planned.accountId == accountId } ?: TodayRouteSelectionSnapshot()
    } catch (error: Exception) {
        Log.w("PlainstridePlanner", "selected_route_read failed type=${error.javaClass.simpleName}")
        TodayRouteSelectionSnapshot()
    }
    fun write(value: TodayRouteSelectionSnapshot): Boolean {
        val target = file ?: return false
        if (value.planned != null && value.planned.accountId != accountId) return false
        var stream: java.io.FileOutputStream? = null
        return try {
            if (!directory.exists() && !directory.mkdirs()) error("directory_unavailable")
            stream = target.startWrite()
            stream.write(PlainstrideJson.encodeToString(value).toByteArray())
            target.finishWrite(stream)
            true
        } catch (error: Exception) {
            target.failWrite(stream)
            Log.w("PlainstridePlanner", "selected_route_write failed type=${error.javaClass.simpleName}")
            false
        }
    }
    companion object {
        fun clear(context: Context) {
            File(context.noBackupFilesDir, "SelectedRoute-v1").listFiles()?.forEach {
                if (!it.delete()) Log.w("PlainstridePlanner", "selected_route_purge failed category=filesystem")
            }
        }
    }
}
