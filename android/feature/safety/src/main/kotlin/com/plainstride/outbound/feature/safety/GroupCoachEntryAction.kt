package com.plainstride.outbound.feature.safety

import android.widget.Toast
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.plainstride.outbound.feature.social.SocialEvent
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.launch

/** Continue-coaching affordance requires fresh server authorization, including again on tap. */
@Composable
fun GroupCoachEntryAction(
    event: SocialEvent?, accountId: String?, onOpen: (String) -> Unit,
    continueCoaching: Boolean = false,
    model: GroupCoachViewModel = hiltViewModel(key = "groupCoachEntry:${event?.id}"),
) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val eligible = groupCoachEligible(event, accountId)
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var checking by remember { mutableStateOf(false) }
    LaunchedEffect(event?.id, accountId, eligible, lifecycle) {
        model.bind(event?.id.orEmpty(), if (eligible) accountId else null)
        if (eligible) lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            model.refresh(true)
            awaitCancellation()
        }
    }
    if (eligible && model.snapshotFor(event!!.id, accountId) != null && !model.terminal && !model.failed) {
        TextButton({
            if (!checking) {
                checking = true
                scope.launch {
                    try {
                        val authorized = model.refresh(true)
                        if (authorized && model.snapshotFor(event.id, accountId) != null && !model.terminal && !model.failed) onOpen(event.id)
                        else Toast.makeText(context, R.string.coach_unavailable, Toast.LENGTH_SHORT).show()
                    } finally { checking = false }
                }
            }
        }, enabled = !checking) { Text(stringResource(if (continueCoaching) R.string.coach_continue else R.string.coach_title)) }
    }
}
