package com.plainstride.outbound

import android.util.Log
import androidx.compose.runtime.*
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.ViewModel
import com.plainstride.outbound.feature.safety.GroupCoachEntryAction
import com.plainstride.outbound.feature.social.ActivityEventRoomService
import com.plainstride.outbound.feature.social.SocialEvent
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject

/** Resolves missing event metadata for recovered recordings without starting a map or recorder. */
@HiltViewModel
class GroupCoachEntryMetadataViewModel @Inject constructor(private val events: ActivityEventRoomService) : ViewModel() {
    var event by mutableStateOf<SocialEvent?>(null); private set
    private var generation=0L
    suspend fun load(eventId:String,accountId:String?) {
        val request=++generation
        event=null
        if(accountId==null)return
        events.detail(eventId).onSuccess { if(request==generation && it.id==eventId)event=it }
            .onFailure { Log.w("PlainstrideCoach","entry_metadata_read failed type=${it.javaClass.simpleName}") }
    }
}

@Composable
fun GroupCoachAppEntry(eventId:String?,knownEvent:SocialEvent?,accountId:String?,onOpen:(String)->Unit,continueCoaching:Boolean=false) {
    if(eventId==null)return
    val model:GroupCoachEntryMetadataViewModel=hiltViewModel(key="coachEntryMetadata:$eventId")
    val known=knownEvent?.takeIf { it.id==eventId }
    LaunchedEffect(eventId,accountId,known!=null) { if(known==null)model.load(eventId,accountId) }
    GroupCoachEntryAction(known ?: model.event?.takeIf { it.id==eventId },accountId,onOpen,continueCoaching)
}
