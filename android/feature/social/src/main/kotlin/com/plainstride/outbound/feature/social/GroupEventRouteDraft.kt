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

/** null omits the field, while JsonNull explicitly removes an attachment. */
fun eventRouteMutation(isScheduledGroupRun: Boolean, changed: Boolean, selected: ActivityEventRoute?, original: ActivityEventRoute?): JsonElement? = when {
    !isScheduledGroupRun -> if (original != null) JsonNull else null
    !changed -> null
    selected == null -> JsonNull
    else -> PlainstrideJson.encodeToJsonElement(selected)
}

/** The app supplies the route-library/planner host without a feature dependency cycle. */
typealias GroupEventRouteChooser = (GroupEventRoutePickerRequest, (ActivityEventRoute?) -> Unit) -> Unit
val LocalGroupEventRoutePicker = androidx.compose.runtime.staticCompositionLocalOf<GroupEventRouteChooser?> { null }
