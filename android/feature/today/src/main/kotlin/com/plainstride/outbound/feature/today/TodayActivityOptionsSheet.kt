package com.plainstride.outbound.feature.today

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.unit.dp
import com.plainstride.outbound.core.designsystem.PlainstrideButtonDefaults

/** Today-only presenter; preference values and mutations remain owned by Today. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun TodayActivityOptionsSheet(
    indoor: Boolean, onIndoorChanged: (Boolean) -> Unit,
    pauseAtGoalAvailable: Boolean, autoStopAtGoal: Boolean, onAutoStopAtGoalChanged: (Boolean) -> Unit,
    supportsCoach: Boolean, aiCoachEnabled: Boolean, onAICoachChanged: (Boolean) -> Unit,
    companionEligible: Boolean, withDog: Boolean, onCompanionChanged: (Boolean) -> Unit,
    shoes: List<TodayShoeOption>, selectedShoeId: String?, onSelectShoe: (TodayShoeOption) -> Unit,
    onAddShoe: () -> Unit, onOpenRunTogether: (() -> Unit)?, onDismiss: () -> Unit,
) {
    var showingShoes by remember { mutableStateOf(false) }
    fun back() { if (showingShoes) showingShoes = false else onDismiss() }
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        sheetGesturesEnabled = true,
        dragHandle = null,
        properties = ModalBottomSheetProperties(shouldDismissOnBackPress = false, shouldDismissOnClickOutside = true),
    ) {
        // Handle contextual Back in the dialog's separate dispatcher.
        BackHandler(onBack = ::back)
        Row(
            Modifier.fillMaxWidth().padding(start = if (showingShoes) 4.dp else 20.dp, end = 8.dp, top = 8.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (showingShoes) IconButton(onClick = { showingShoes = false }) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.today_more_back))
            }
            Text(stringResource(if (showingShoes) R.string.today_shoes else R.string.today_activity_options), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.today_done)) }
        }
        // Natural height until window-constrained; only the body scrolls, keeping Done visible.
        Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 20.dp)) {
            if (showingShoes) {
                shoes.sortedByDescending { it.id == selectedShoeId }.forEach { shoe ->
                    TextButton(onClick = { if (shoe.id != selectedShoeId) onSelectShoe(shoe) }, modifier = Modifier.fillMaxWidth().semantics { selected = shoe.id == selectedShoeId; role = Role.RadioButton }) {
                        Text(shoe.displayName, Modifier.weight(1f))
                        RadioButton(selected = shoe.id == selectedShoeId, onClick = null)
                    }
                }
                TextButton(onClick = onAddShoe) { Text(stringResource(R.string.today_shoes_new)) }
            } else {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    SingleChoiceSegmentedButtonRow {
                        listOf(false, true).forEachIndexed { index, choice ->
                            SegmentedButton(selected = indoor == choice, onClick = { if (indoor != choice) onIndoorChanged(choice) }, shape = SegmentedButtonDefaults.itemShape(index, 2), icon = {}) {
                                Text(stringResource(if (choice) R.string.today_indoor else R.string.today_outdoor))
                            }
                        }
                    }
                    if (pauseAtGoalAvailable) OptionPill(stringResource(R.string.today_stop_at_goal), autoStopAtGoal) { onAutoStopAtGoalChanged(!autoStopAtGoal) }
                    if (supportsCoach) OptionPill(stringResource(R.string.today_ai_coach), aiCoachEnabled) { onAICoachChanged(!aiCoachEnabled) }
                    if (companionEligible) OptionPill(stringResource(R.string.today_companion_dog_title), withDog) { onCompanionChanged(!withDog) }
                }
                Spacer(Modifier.height(16.dp))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    val selectedShoe = shoes.firstOrNull { it.id == selectedShoeId }
                    DestinationPill(selectedShoe?.let { stringResource(R.string.today_shoes_selected, it.displayName) } ?: stringResource(R.string.today_shoes)) { showingShoes = true }
                    if (onOpenRunTogether != null) DestinationPill(stringResource(R.string.today_join_group_run)) { onDismiss(); onOpenRunTogether() }
                }
            }
        }
    }
}

@Composable
private fun OptionPill(label: String, enabled: Boolean, onClick: () -> Unit) {
    val state = stringResource(if (enabled) R.string.today_control_on else R.string.today_control_off)
    FilledTonalButton(
        onClick = onClick,
        modifier = PlainstrideButtonDefaults.CompactModifier.semantics { role = Role.Switch; toggleableState = ToggleableState(enabled); stateDescription = state },
        shape = RoundedCornerShape(16.dp), contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
        colors = ButtonDefaults.filledTonalButtonColors(containerColor = if (enabled) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHighest, contentColor = if (enabled) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface),
    ) { Text(label) }
}

@Composable
private fun DestinationPill(label: String, onClick: () -> Unit) {
    OutlinedButton(
        onClick = onClick, modifier = PlainstrideButtonDefaults.CompactModifier,
        shape = RoundedCornerShape(16.dp), contentPadding = PlainstrideButtonDefaults.CompactContentPadding,
        colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.onSurface),
    ) {
        Text(label, Modifier.weight(1f, fill = false))
        Spacer(Modifier.width(4.dp))
        Icon(Icons.Default.ChevronRight, null, Modifier.size(16.dp))
    }
}
