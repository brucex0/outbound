package com.plainstride.outbound

import dagger.hilt.EntryPoint
import dagger.hilt.InstallIn
import dagger.hilt.components.SingletonComponent
import com.plainstride.outbound.core.auth.SessionCoordinator
import com.plainstride.outbound.core.database.PlainstrideDatabase
import com.plainstride.outbound.feature.social.*
import com.plainstride.outbound.feature.community.CommunityRouteRepository
import com.plainstride.outbound.core.data.ActivityRepository

    @EntryPoint @InstallIn(SingletonComponent::class)
    interface NavigationFixtureDependencies {
        fun session(): SessionCoordinator
        fun database(): PlainstrideDatabase
        fun recordingJournal(): com.plainstride.outbound.feature.recording.RecordingJournal
        fun social(): SocialRepository
        fun details(): SocialDestinationCache
        fun routesApi(): com.plainstride.outbound.feature.community.CommunityRoutesApi
        fun routes(): CommunityRouteRepository
        fun activities(): ActivityRepository
        fun activitiesApi(): com.plainstride.outbound.core.network.ActivitiesApiService
        fun activityMediaStore(): com.plainstride.outbound.core.data.ActivityMediaStore
        fun activityPhotos(): com.plainstride.outbound.core.data.ActivityPhotoRepository
        fun settings(): com.plainstride.outbound.feature.settings.SettingsRepository
        fun analytics(): com.plainstride.outbound.core.analytics.ProductAnalytics
        fun liveShare(): com.plainstride.outbound.feature.safety.LiveShareCoordinator
    }
