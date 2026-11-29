package com.plainstride.outbound

import androidx.lifecycle.ViewModel
import dagger.hilt.android.lifecycle.HiltViewModel
import javax.inject.Inject
import com.plainstride.outbound.sync.AccountRepositoryCoordinator

@HiltViewModel
class LaunchReadinessViewModel @Inject constructor(coordinator: AccountRepositoryCoordinator) : ViewModel() {
    val state = coordinator.launchState
}
