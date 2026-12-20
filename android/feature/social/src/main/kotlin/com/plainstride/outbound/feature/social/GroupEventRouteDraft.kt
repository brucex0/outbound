package com.plainstride.outbound.feature.social

import com.plainstride.outbound.core.network.PlainstrideJson
import kotlinx.serialization.json.*

/** The picker owns only its local draft. Cancel never invokes onSelect. */
data class GroupEventRoutePickerRequest(
    val selectedRoute: ActivityEventRoute?,
    val latitude: Double? = null,
    val longitude: Double? = null,
    val locationName: String? = null,
)

/** Group linkage is access context, independent from scheduled-run route support. */
fun supportsEventRoute(activityType: String, kind: String): Boolean = activityType == "running" && kind == "scheduled"

/** null omits the field, while JsonNull explicitly removes an attachment. */
fun eventRouteMutation(isScheduledRun: Boolean, changed: Boolean, selected: ActivityEventRoute?, original: ActivityEventRoute?): JsonElement? = when {
    !isScheduledRun -> if (original != null) JsonNull else null
    !changed -> null
    selected == null -> JsonNull
    else -> PlainstrideJson.encodeToJsonElement(selected)
}

/** The app supplies the route-library/planner host without a feature dependency cycle. */
typealias GroupEventRouteChooser = @androidx.compose.runtime.Composable (GroupEventRoutePickerRequest, (ActivityEventRoute?) -> Unit, () -> Unit) -> Unit
val LocalGroupEventRoutePicker = androidx.compose.runtime.staticCompositionLocalOf<GroupEventRouteChooser?> { null }
