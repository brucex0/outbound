package com.plainstride.outbound.feature.recording

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dagger.hilt.android.lifecycle.HiltViewModel
import dagger.hilt.android.qualifiers.ApplicationContext
import javax.inject.Inject
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import java.util.UUID

@HiltViewModel class ActiveRecordingViewModel @Inject constructor(@ApplicationContext context:Context):ViewModel(){
 private val client=RecordingSessionClient(context).apply{connect()}
 // A bound service can retain another signed-out account's session. Expose its
 // owner so navigation never treats that session as the current account's work.
 val activeAccountId=client.snapshots.map { snapshot ->
     snapshot.accountId.takeIf { snapshot.status in setOf(RecordingStatus.ACTIVE, RecordingStatus.PAUSED, RecordingStatus.AWAITING_SAVE) }
 }.stateIn(viewModelScope,SharingStarted.Eagerly,null)
 fun recover(accountId:String,permission:LocationPermissionState)=client.recover(accountId,permission,UUID.randomUUID().toString())
 override fun onCleared(){client.close();super.onCleared()}
}
