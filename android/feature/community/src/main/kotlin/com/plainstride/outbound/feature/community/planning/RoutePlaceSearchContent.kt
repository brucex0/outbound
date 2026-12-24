package com.plainstride.outbound.feature.community.planning

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import com.plainstride.outbound.feature.community.R

@Composable
internal fun RoutePlaceSearchField(
    query: String,
    onQueryChange: (String) -> Unit,
    onSubmit: () -> Unit,
    label: String,
    modifier: Modifier = Modifier,
) {
    val keyboard = LocalSoftwareKeyboardController.current
    OutlinedTextField(
        value = query,
        onValueChange = onQueryChange,
        modifier = modifier.fillMaxWidth(),
        label = { Text(label) },
        singleLine = true,
        leadingIcon = { Icon(Icons.Outlined.Search, contentDescription = null) },
        trailingIcon = {
            if (query.isNotEmpty()) IconButton(onClick = { onQueryChange("") }) {
                Icon(Icons.Outlined.Close, stringResource(R.string.planner_clear_search))
            }
        },
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { keyboard?.hide(); onSubmit() }),
    )
}

@Composable
internal fun RoutePlaceSearchResults(
    state: RoutePlaceSearchState,
    onRetry: () -> Unit,
    onSelect: (PlannerPlace) -> Unit,
) {
    when (state) {
        RoutePlaceSearchState.Idle -> Unit
        RoutePlaceSearchState.Loading -> LinearProgressIndicator(Modifier.fillMaxWidth())
        is RoutePlaceSearchState.Matches -> {
            if (state.places.isEmpty()) {
                Text(stringResource(R.string.planner_no_places), style = MaterialTheme.typography.bodyMedium)
            }
            state.places.forEach { place ->
                ListItem(
                    modifier = Modifier.fillMaxWidth().clickable(role = Role.Button) { onSelect(place) },
                    headlineContent = { Text(place.name ?: stringResource(R.string.planner_map_point)) },
                    supportingContent = place.geographicContext?.let { context -> { Text(context) } },
                )
            }
        }
        RoutePlaceSearchState.Failed, RoutePlaceSearchState.Unavailable -> {
            Text(
                stringResource(if (state == RoutePlaceSearchState.Unavailable) R.string.planner_place_provider_unavailable else R.string.planner_search_failed),
                style = MaterialTheme.typography.bodyMedium,
            )
            TextButton(onClick = onRetry) { Text(stringResource(R.string.planner_retry)) }
        }
    }
}
