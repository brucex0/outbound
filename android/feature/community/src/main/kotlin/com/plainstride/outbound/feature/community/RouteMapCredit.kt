package com.plainstride.outbound.feature.community

import android.util.Log
import android.widget.Toast
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Surface
import androidx.compose.material3.ButtonDefaults
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.designsystem.PlainstrideButtonDefaults
import com.plainstride.outbound.feature.community.planning.PlannerCandidate
import com.plainstride.outbound.feature.community.planning.PlannerSource

/** Credits for route data drawn over the native map. Native basemap attribution belongs to Maps. */
@Composable
internal fun RouteMapCredit(candidate: PlannerCandidate, modifier: Modifier = Modifier, onOpen: () -> Unit) {
    if (candidate.points.size < 2) return
    val provenance = candidate.provenance
    val credit = provenance?.attribution?.takeIf(String::isNotBlank)
        ?: candidate.attribution?.takeIf {
            it.isNotBlank() && (candidate.source == PlannerSource.GENERATED ||
                candidate.source == PlannerSource.IMPORTED && it.creditsOsm())
        }
    val needsOsm = provenance?.provider in setOf("osm", "ors", "trailrouter", "waymarked") || credit?.creditsOsm() == true
    val osmCredit = stringResource(R.string.finder_osm_credit)
    val label = when {
        !needsOsm -> credit ?: return
        credit == null || credit.equals("OpenStreetMap contributors", ignoreCase = true) -> osmCredit
        credit.contains("OpenStreetMap", ignoreCase = true) -> credit
        else -> stringResource(R.string.finder_route_credit_with_osm, credit, osmCredit)
    }
    if (!needsOsm) {
        Surface(modifier, color = MaterialTheme.colorScheme.surfaceContainerHigh, shape = MaterialTheme.shapes.small) {
            Text(label, Modifier.padding(horizontal = 8.dp, vertical = 4.dp), style = MaterialTheme.typography.labelSmall)
        }
        return
    }
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    FilledTonalButton(
        onClick = {
            onOpen()
            runCatching { uriHandler.openUri("https://www.openstreetmap.org/copyright") }.onFailure {
                Log.w("PlainstrideRoutes", "route_attribution_link failed type=${it.javaClass.simpleName}")
                Toast.makeText(context, R.string.route_action_failed, Toast.LENGTH_SHORT).show()
            }
        },
        modifier = modifier.then(PlainstrideButtonDefaults.CompactModifier).testTag("route.map_attribution"),
        contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
        colors = ButtonDefaults.filledTonalButtonColors(
            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
            contentColor = MaterialTheme.colorScheme.onSurface,
        ),
    ) { Text(label, style = MaterialTheme.typography.labelSmall) }
}

private fun String.creditsOsm(): Boolean =
    contains("OpenStreetMap", ignoreCase = true) || contains("openrouteservice", ignoreCase = true)
