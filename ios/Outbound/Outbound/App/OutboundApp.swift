import Combine
import OSLog
import SwiftUI

@main
struct OutboundApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let analyticsManager: AnalyticsManager
    @StateObject private var authStore: AuthStore
    @StateObject private var subscriptionStore = RevenueCatSubscriptionStore.shared
    @StateObject private var guideStore = GuideStore()
    @StateObject private var guideCatalogStore = GuideCatalogStore()
    @StateObject private var activityStore: ActivityStore
    @StateObject private var activitySyncCoordinator = ActivitySyncCoordinator()
    @StateObject private var goalStore = GoalStore()
    @StateObject private var trainingPlanStore = TrainingPlanStore()
    @StateObject private var assistantStore = AssistantStore()
    @StateObject private var activityFlowStore = ActivityFlowStore.shared
    @StateObject private var appNavigationStore = AppNavigationStore()
    @StateObject private var healthAuthorizationStore = HealthAuthorizationStore()
    @StateObject private var healthImportStore = HealthImportStore()
    @StateObject private var stravaImportStore = StravaImportStore()
    @StateObject private var dailyCheckInStore = DailyCheckInStore()
    @StateObject private var musicStore = MusicStore()
    @StateObject private var recognitionStore: RecognitionStore
    @StateObject private var socialRecognitionStore = SocialRecognitionStore()
#if OUTBOUND_ENABLE_SOCIAL
    @StateObject private var socialStore = SocialStore()
#endif
    @StateObject private var measurementPreferences = MeasurementPreferences()
    @StateObject private var onboardingStore = OnboardingStore()
    @StateObject private var gearStore = GearStore()
    @StateObject private var liveShareStore = LiveShareStore()
    @StateObject private var liveGroupStore = LiveGroupStore()
    @StateObject private var safetyContactStore = SafetyContactStore()
    @StateObject private var personalizationStore = PersonalizationStore()
    @StateObject private var togetherStore: TogetherStore
    @State private var guestBrowserURL: URL?
    @State private var invitationFailureID: UUID?
    @State private var showsAcceptedRunRoom = false
    @State private var reviewedInvitation: InvitationReview?
    @State private var confirmedInvitationID: UUID?
    @State private var invitationReviewPresenter = StableSheetPresenter()
    @State private var invitationTooltipOwner = UUID()
    @StateObject private var groupStore = GroupStore()
    @StateObject private var cycleAwareStore = CycleAwareStore()
    @StateObject private var situationalWeatherStore = SituationalWeatherStore()
    @StateObject private var connectivityStore = ConnectivityStore()
    @StateObject private var appearancePreferences = AppearancePreferences()
    @StateObject private var pushNotifications = PushNotificationCoordinator.shared
    @StateObject private var workoutReminderPreferences = WorkoutReminderPreferences()
    @StateObject private var workoutNotificationScheduler = WorkoutNotificationScheduler.shared
    @StateObject private var communityRouteStore = CommunityRouteStore()
    @StateObject private var gpxShareImport = GPXShareImportCoordinator()
    @StateObject private var userPreferencesSyncStore = UserPreferencesSyncStore()
    @StateObject private var phoneWorkoutCoordinator = PhoneWorkoutSessionCoordinator.shared
    @StateObject private var tooltipCoordinator: TooltipCoordinator
    @State private var startupDestination: AppStartupDestination = .launching
    @State private var startupUsesCachedPlan = false
    @State private var resolvedStartupKey: String?
    @State private var startupBeganAt = Date()
    @State private var hasTrackedInitialStartup = false
    @State private var isConsumingPendingInvite = false
    @State private var invitationAccountRevision = 0

    init() {
        FeedbackDiagnosticHistory.shared.record(.appLaunched)
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestResetActionRailPreferences"),
           ProcessInfo.processInfo.arguments.contains("-OutboundUITestSeedData") {
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("today.action_rail.expanded.v1.") {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        if (ProcessInfo.processInfo.arguments.contains("-OutboundScreenshotCapture")
            || ProcessInfo.processInfo.arguments.contains("-OutboundUITestResetRecording")),
           ProcessInfo.processInfo.arguments.contains("-OutboundUITestSeedData") {
            // Explicit seeded scenarios start clean; recovery tests omit reset on relaunch.
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("group.recording.") {
                UserDefaults.standard.removeObject(forKey: key)
            }
            ActiveSessionJournal.clear(reason: .discarded)
            _ = ActiveSessionPhotoJournal.clear()
        }
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestSeedData"),
           let index = ProcessInfo.processInfo.arguments.firstIndex(of: "-OutboundUITestInvitationURL"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            UserDefaults.standard.set(ProcessInfo.processInfo.arguments[index + 1], forKey: "pending_plainstride_invite_v1")
        }
        WatchWorkoutFlowUITestControls.resetRecordingIfRequested()
#endif
        let isFirebaseConfigured = FirebaseBootstrap.configureIfAvailable()
        let manager = AnalyticsManager(providers: [
            isFirebaseConfigured ? FirebaseAnalyticsProvider() : NoOpAnalyticsProvider()
        ])
        analyticsManager = manager
        PhoneWorkoutSessionCoordinator.shared.configureAnalytics(manager)
        _authStore = StateObject(wrappedValue: AuthStore(analyticsManager: manager))
        _activityStore = StateObject(wrappedValue: ActivityStore(analyticsManager: manager))
        _togetherStore = StateObject(wrappedValue: TogetherStore(analyticsManager: manager))
        _recognitionStore = StateObject(wrappedValue: RecognitionStore(analyticsManager: manager))
        _tooltipCoordinator = StateObject(wrappedValue: TooltipCoordinator(analyticsManager: manager))
        Task { await manager.initialize() }
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .nutritionPresentationRoot()
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active:
                        FeedbackDiagnosticHistory.shared.record(.sceneActive)
                        Task { await PrivateMeasurementAccountCleanup.shared.retry() }
                    case .inactive: FeedbackDiagnosticHistory.shared.record(.sceneInactive)
                    case .background: FeedbackDiagnosticHistory.shared.record(.sceneBackground)
                    @unknown default: break
                    }
                }
                .tint(guideCatalogStore.selectedTheme.accentColor)
                .environment(\.outboundTheme, guideCatalogStore.selectedTheme)
                .environment(\.analyticsManager, analyticsManager)
                .environmentObject(authStore)
                .environmentObject(activityStore)
                .environmentObject(appearancePreferences)
                .environmentObject(tooltipCoordinator)
                .preferredColorScheme(effectiveColorScheme)
                .task(id: authStore.user?.id) {
                    await DogProfileStore.shared.refresh()
                    refreshDogOutingReminders()
                }
                .task(id: authStore.user?.id) {
                    await analyticsManager.setUserId(userId: authStore.user?.id)
                    subscriptionStore.activate(userID: authStore.user?.id)
                    ConnectionsStore.shared.activate(accountID: authStore.user?.id)
                    await GarminConnectionStore.shared.activate(accountID: authStore.user?.id)
                }
                .onChange(of: invitationAccountKey, initial: true) { _, account in
                    liveGroupStore.activateAccount(account)
                }
                .task(id: "\(invitationAccountKey ?? "signed-out"):\(togetherStore.homeRefreshRevision):\(togetherStore.state.upcomingRuns.map(\.id).joined(separator: ","))") {
                    liveGroupStore.activateAccount(invitationAccountKey)
                    await liveGroupStore.restoreOpenRoom(from: togetherStore.state.upcomingRuns)
                }
                .onChange(of: invitationAccountKey) { previous, _ in
                    invitationAccountRevision += 1
                    guard previous != nil else { return }
                    // A link received before sign-in belongs to the initial authenticated
                    // opening. Once classified for an account, it must not cross accounts.
                    liveGroupStore.invalidateAutomaticInvitations()
                    reviewedInvitation = nil
                    showsAcceptedRunRoom = false
                    confirmedInvitationID = nil
                    invitationReviewPresenter.dismiss()
                    tooltipCoordinator.setDiscoveryPresentationSuspended(false, owner: invitationTooltipOwner)
                    if let raw = UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1"),
                       let url = URL(string: raw),
                       PlainstrideLinks.activityEventToken(from: url) != nil || PlainstrideLinks.communityGroupToken(from: url) != nil || PlainstrideLinks.requiresInvitationReview(url) {
                        UserDefaults.standard.removeObject(forKey: "pending_plainstride_invite_v1")
                    }
                }
                .onChange(of: authStore.user?.id, initial: true) { previousID, userID in
                    if previousID != nil || userID != nil { refreshDogOutingReminders() }
                    healthImportStore.activateAccount(userID)
                    activityFlowStore.activateAccountIfNeeded()
                    safetyContactStore.activate(userID: userID)
                    groupStore.activate(userID: authStore.isAuthenticated ? (userID ?? authStore.localSessionLabel) : nil)
                }
                .onChange(of: authStore.resolutionState, initial: true) { _, state in
                    if state == .signedOut { refreshDogOutingReminders() }
                }
                .onChange(of: authStore.user, initial: true) { _, user in
                    togetherStore.activate(userID: user?.id, user: user)
                }
                .onChange(of: authStore.isAuthenticated, initial: true) { _, isAuthenticated in
                    if !isAuthenticated {
                        HomeWorkoutWidgetStore.clear()
                    }
                    togetherStore.activate(
                        userID: isAuthenticated
                            ? (authStore.user?.id ?? authStore.localSessionLabel)
                            : nil,
                        user: authStore.user
                    )
                    safetyContactStore.activate(
                        userID: isAuthenticated
                            ? (authStore.user?.id ?? authStore.localSessionLabel)
                            : nil
                    )
                    if !isAuthenticated {
                        groupStore.activate(userID: nil)
                    }
                }
        }
    }

    private var invitationAccountKey: String? {
        authStore.isAuthenticated ? (authStore.user?.id ?? authStore.localSessionLabel ?? "local") : nil
    }

    private var effectiveColorScheme: ColorScheme? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if DebugInlineVoiceFixture.isEnabled { return arguments.contains("-InlineVoiceDark") ? .dark : .light }
        if arguments.contains("-OutboundDebugLiveCheerFollower")
            || arguments.contains("-OutboundDebugCommunityRoutes") {
            return .light
        }
        #endif
        return appearancePreferences.mode.colorScheme
    }

    @ViewBuilder
    private var rootView: some View {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundDebugConnections") {
            DebugConnectionsHarness()
                .environmentObject(authStore)
                .environmentObject(activityStore)
                .environmentObject(trainingPlanStore)
                .environmentObject(recognitionStore)
                .environmentObject(onboardingStore)
                .environmentObject(appNavigationStore)
                .environmentObject(measurementPreferences)
                .environmentObject(stravaImportStore)
                .environmentObject(healthAuthorizationStore)
                .environmentObject(healthImportStore)
                .environmentObject(communityRouteStore)
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugGarminExport") {
            DebugGarminExportHarness()
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugGarminAttribution") {
            DebugGarminAttributionHarness()
                .environmentObject(authStore)
                .environmentObject(trainingPlanStore)
                .environmentObject(activityStore)
                .environmentObject(measurementPreferences)
                .environmentObject(gearStore)
                .environmentObject(onboardingStore)
                .environmentObject(recognitionStore)
                .environmentObject(communityRouteStore)
                .environmentObject(appNavigationStore)
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugGarminSettings") {
            DebugGarminSettingsHarness()
                .environmentObject(authStore)
                .environmentObject(activityStore)
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugHealthImport") {
            DebugHealthImportHarness()
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugFeedbackHistory") {
            DebugFeedbackHistoryHarness()
        } else { standardRootView }
        #else
        standardRootView
        #endif
    }

    @ViewBuilder
    private var standardRootView: some View {
        #if DEBUG
        if GroupCoachView.isFixtureLaunch {
            GroupCoachView(eventID: "coach-fixture", title: "Saturday group run")
        } else if DebugInlineVoiceFixture.isEnabled {
            DebugInlineVoiceFixture()
        } else if DebugIndoorTotalsFixture.isManualWorkout {
            ManualWorkoutEntryView()
                .environmentObject(connectivityStore)
                .environmentObject(gearStore)
                .environmentObject(measurementPreferences)
        } else if DebugIndoorTotalsFixture.enabled {
            DebugIndoorTotalsHarness()
                .environmentObject(authStore)
                .environmentObject(connectivityStore)
                .environmentObject(measurementPreferences)
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundIndoorEquipmentBenchmark") {
            DebugIndoorEquipmentBenchmarkView()
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugStretch") {
            DebugStretchHarness(voiceProfileID: guideCatalogStore.selectedVoice.id)
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugAppReview") {
            NavigationStack { DebugAppReviewView() }
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugLiveCheerFollower") {
            DebugLiveCheerFollowerHarness()
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugCommunityRoutes") {
            DebugCommunityRouteLibraryHarness()
                .environmentObject(authStore)
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugGroupMark") {
            DebugGroupMarkReviewHarness()
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugActivityRepository") {
            if ProcessInfo.processInfo.arguments.contains("-OutboundRepositorySupplemental") {
                DebugRepositorySupplementalHarness()
                    .environmentObject(appNavigationStore).environmentObject(authStore).environmentObject(recognitionStore)
                    .environmentObject(measurementPreferences).environmentObject(cycleAwareStore).environmentObject(onboardingStore)
                    .environmentObject(gearStore).environmentObject(healthAuthorizationStore).environmentObject(healthImportStore)
                    .environmentObject(togetherStore).environmentObject(situationalWeatherStore).environmentObject(guideCatalogStore)
                    .environmentObject(subscriptionStore).environmentObject(tooltipCoordinator)
            } else { DebugActivityRepositoryHarness() }
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugRunningPlan") {
            DebugRunningPlanHarness()
                .environmentObject(trainingPlanStore)
                .environmentObject(measurementPreferences)
                .environmentObject(guideCatalogStore)
        } else if ProcessInfo.processInfo.arguments.contains("-OutboundDebugPostRunSummary") {
            DebugPostRunSummaryHarness()
                .environmentObject(measurementPreferences)
                .environmentObject(personalizationStore)
                .environmentObject(onboardingStore)
                .environmentObject(togetherStore)
        } else {
            startupRoot
        }
        #else
        startupRoot
        #endif
    }

    @ViewBuilder
    private var startupRoot: some View {
        ZStack {
            Group {
                switch resolvedStartupKey == authStore.startupResolutionKey ? startupDestination : .launching {
                case .launching:
                    AppLaunchView()
                case .authentication:
                    AuthView()
                        .environmentObject(authStore)
                case .termsAcceptance:
                    TermsAcceptanceView()
                        .environmentObject(authStore)
                case .onboarding:
                    onboardingRoot
                case .main:
                    mainRoot
                }
            }
            .id(startupDestination)
        }
        .task(id: authStore.startupResolutionKey) {
            await resolveStartupDestination()
        }
        .onChange(of: onboardingStore.isPresented) { wasPresented, isPresented in
            guard startupDestination == .onboarding, wasPresented, !isPresented else { return }
            startupDestination = .main
        }
        .onOpenURL { url in
            if url.isFileURL {
                gpxShareImport.openDocument(url, analytics: analyticsManager)
            } else if GPXShareHandoff.matches(url) {
                gpxShareImport.inboxDidReceiveShare()
            } else {
                handleIncomingURL(url)
            }
        }
        .onChange(of: invitationAccountKey, initial: true) { _, account in
            gpxShareImport.accountChanged(to: account)
        }
        .task(id: gpxShareActivation) {
            let activation = gpxShareActivation
            await gpxShareImport.importIfReady(
                activation, routes: communityRouteStore, analytics: analyticsManager,
                isCurrentAccount: { invitationAccountKey == activation.account },
                canApplySaves: { gpxShareActivation.canImport && gpxShareActivation.canApplySaves }
            )
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            guard let url = activity.webpageURL else { return }
            handleIncomingURL(url)
        }
    }

    private var gpxShareActivation: GPXShareImportCoordinator.Activation {
        .init(
            authResolved: authStore.resolutionState != .resolving,
            account: invitationAccountKey,
            canImport: scenePhase == .active && startupDestination == .main
                && resolvedStartupKey == authStore.startupResolutionKey,
            canApplySaves: !activityFlowStore.hasUnfinishedSession,
            routeRemovalRevision: communityRouteStore.importedRouteRemovalRevision,
            inboxRevision: gpxShareImport.inboxRevision
        )
    }

    @ViewBuilder
    private var mainContent: some View {
#if DEBUG && targetEnvironment(simulator)
        switch ProcessInfo.processInfo.arguments.drop(while: { $0 != "-OutboundScreenshotScreen" }).dropFirst().first {
        case "progress", "records", "trends":
            NavigationStack { RunnerProgressView() }
        case "social":
            NavigationStack { SocialHomeView(isSelected: true) }
        case "detail":
            NavigationStack {
                if let activity = activityStore.activities.first {
                    ActivityDetailView(activity: activity)
                }
            }
        default:
            MainTabView()
        }
#else
        MainTabView()
#endif
    }

    private var mainRoot: some View {
        mainContent
            .environmentObject(authStore)
            .environmentObject(guideStore)
            .environmentObject(guideCatalogStore)
            .environmentObject(activityStore)
            .environmentObject(goalStore)
            .environmentObject(trainingPlanStore)
            .environmentObject(assistantStore)
            .environmentObject(appNavigationStore)
            .environmentObject(activityFlowStore)
            .environmentObject(healthAuthorizationStore)
            .environmentObject(phoneWorkoutCoordinator)
            .environmentObject(healthImportStore)
            .environmentObject(stravaImportStore)
            .environmentObject(dailyCheckInStore)
            .environmentObject(musicStore)
            .environmentObject(recognitionStore)
            .environmentObject(socialRecognitionStore)
#if OUTBOUND_ENABLE_SOCIAL
            .environmentObject(socialStore)
#endif
            .environmentObject(measurementPreferences)
            .environmentObject(onboardingStore)
            .environmentObject(gearStore)
            .environmentObject(liveShareStore)
            .environmentObject(liveGroupStore)
            .overlay(alignment: .top) {
                if authStore.isAuthenticated, startupDestination == .main {
                    LiveGroupInvitationInboxView(store: liveGroupStore) { event in
                        if event.kind == "adhoc" {
                            showsAcceptedRunRoom = true
                        } else {
                            appNavigationStore.openSharedDestination(.plannedActivity(event.activityEvent, entrySource: "activity_invitation"))
                            Task { await togetherStore.refresh(); await togetherStore.refreshNotifications() }
                        }
                    }
                    .environmentObject(measurementPreferences)
                    .environmentObject(appNavigationStore)
                    .environmentObject(activityFlowStore)
                    .environmentObject(socialRecognitionStore)
                    .id(invitationAccountKey)
                }
            }
            .onChange(of: invitationAccountKey) { _, _ in showsAcceptedRunRoom = false }
            .background {
                StableSheetPresentationHost(presenter: gpxShareImport.previewPresenter, onReady: presentSharedRoute)
                    .frame(width: 0, height: 0)
                if let scope = mapsShareArrivalScope, communityRouteStore.mapsShareArrival(scope: scope) != nil {
                    CompanionPresentationObserver { blocked in
                        if !blocked { presentSharedRoute() }
                    }
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: gpxShareImport.preview) { _, _ in presentSharedRoute() }
            .onChange(of: gpxShareActivation.canImport) { _, canImport in
                if canImport { presentSharedRoute() }
            }
            .onChange(of: activityFlowStore.hasUnfinishedSession) { _, hasSession in
                if !hasSession { presentSharedRoute() }
            }
            .overlay(alignment: .top) {
                GPXShareFeedbackToast(feedback: gpxShareImport.feedback)
            }
            .task(id: gpxShareImport.feedback?.id) {
                guard let id = gpxShareImport.feedback?.id else { return }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                if gpxShareImport.feedback?.id == id { gpxShareImport.feedback = nil }
            }
            .sheet(isPresented: $showsAcceptedRunRoom) {
                NavigationStack {
                    LiveGroupDirectInviteView(store: liveGroupStore, intent: nil)
                        .navigationTitle(String(localized: "run_together.join_title", defaultValue: "Join a run"))
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .confirmationDialog(String(localized: "activity.share.browser_title", table: "WeeklyRunGuests"), isPresented: Binding(get: { guestBrowserURL != nil }, set: { if !$0 { guestBrowserURL = nil } }), titleVisibility: .visible) {
                if let guestBrowserURL {
                    Button(String(localized: "activity.share.open_browser", table: "WeeklyRunGuests")) {
                        UIApplication.shared.open(guestBrowserURL)
                        self.guestBrowserURL = nil
                    }
                }
                Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) { guestBrowserURL = nil }
            }
            .overlay(alignment: .top) {
                if invitationFailureID != nil {
                    LiveGroupToast(message: String(localized: "activity.invitation.open_failed", table: "GroupActivity"))
                        .padding(OutboundSpacing.screen)
                        .accessibilityIdentifier("activity.invitation.failure")
                }
            }
            .background {
                StableSheetPresentationHost(
                    presenter: invitationReviewPresenter,
                    onReady: presentInvitationReview
                )
                .frame(width: 0, height: 0)
            }
            .task(id: reviewedInvitation?.id) { presentInvitationReview() }
            .task(id: invitationFailureID) {
                guard invitationFailureID != nil else { return }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                invitationFailureID = nil
            }
            .environmentObject(safetyContactStore)
            .environmentObject(personalizationStore)
            .environmentObject(togetherStore)
            .environmentObject(groupStore)
            .environmentObject(cycleAwareStore)
            .environmentObject(situationalWeatherStore)
            .environmentObject(connectivityStore)
            .environmentObject(pushNotifications)
            .environmentObject(workoutReminderPreferences)
            .environmentObject(workoutNotificationScheduler)
            .environmentObject(communityRouteStore)
            .environmentObject(subscriptionStore)
            .task {
                // Invitation consent must not wait for unrelated startup refreshes.
                if let raw = UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1"),
                   let url = URL(string: raw),
                   PlainstrideLinks.activityEventToken(from: url) != nil || PlainstrideLinks.communityGroupToken(from: url) != nil || PlainstrideLinks.requiresInvitationReview(url) {
                    await consumePendingInviteIfPossible()
                }
            }
            .task {
                await consumePendingConnectionLinkIfPossible()
                if let userID = authStore.user?.id {
                    recognitionStore.activate(userID: userID)
                    socialRecognitionStore.activate(userID: userID)
                }
                if startupUsesCachedPlan {
                    activitySyncCoordinator.requestSync()
                    await userPreferencesSyncStore.refresh()
                } else {
                    activitySyncCoordinator.synchronizeInitialOutbox()
                }
                await guideStore.syncIfNeeded()
                if authStore.user != nil {
                    await recognitionStore.refresh()
                    await socialRecognitionStore.refresh()
                }
                await healthAuthorizationStore.refresh()
                await healthImportStore.refreshRecentWorkouts()
                await refreshTrainingProfile()
                await musicStore.refresh()
                async let socialHomeRefresh: Void = togetherStore.refresh()
                async let socialConnectionsRefresh: Void = togetherStore.refreshConnections()
                async let groupRefresh: Void = groupStore.refresh()
                async let groupInvitationsRefresh: Void = groupStore.refreshInvitations()
                _ = await (
                    socialHomeRefresh,
                    socialConnectionsRefresh,
                    groupRefresh,
                    groupInvitationsRefresh
                )
                await consumePendingInviteIfPossible()
                await workoutNotificationScheduler.configure(
                    analyticsManager: analyticsManager,
                    accountID: authStore.user?.id
                )
                await workoutNotificationScheduler.reschedule(
                    preferences: workoutReminderPreferences,
                    activities: activityStore.activities,
                    workouts: trainingPlanStore.scheduledWorkouts,
                    reason: "app_activation"
                )
                await pushNotifications.activate()
            }
            .onChange(of: activityStore.activityRows.filter(DogOutings.isRecordedOuting)
                .map(DogOutings.ReminderHistoryEntry.init(activity:))) { _, _ in refreshDogOutingReminders() }
            .onChange(of: activityStore.hasLoadedActivities, initial: true) { _, _ in refreshDogOutingReminders() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                refreshDogOutingReminders()
                HomeWorkoutWidgetStore.refreshTimeline()
                ConnectionsStore.shared.refreshWatch()
                Task {
                    if await GarminConnectionStore.shared.ensureFresh() { await activityStore.refreshImportedActivities() }
                }
                Task {
                    await DogProfileStore.shared.refresh()
                    refreshDogOutingReminders()
                }
                Task {
                    await userPreferencesSyncStore.refresh()
                    activitySyncCoordinator.requestSync()
                    await recognitionStore.refresh()
                    await socialRecognitionStore.refresh()
                    await groupStore.refresh()
                    await groupStore.refreshInvitations()
                    await pushNotifications.activate()
                    await refreshTrainingProfile()
                    await workoutNotificationScheduler.reschedule(
                        preferences: workoutReminderPreferences,
                        activities: activityStore.activities,
                        workouts: trainingPlanStore.scheduledWorkouts,
                        reason: "app_activation"
                    )
                }
            }
            .onChange(of: authStore.user?.id) { _, userID in
                Task {
                    await workoutNotificationScheduler.configure(
                        analyticsManager: analyticsManager,
                        accountID: userID
                    )
                }
            }

    }

    private func refreshDogOutingReminders() {
        guard AuthStore.currentUserId != nil || authStore.resolutionState != .resolving else { return }
        let hasCurrentHistory = activityStore.hasLoadedActivities
            && activityStore.activityAccountContext == ActivityAccountBoundary.current
        DogOutingReminderScheduler.shared.reschedule(
            activities: hasCurrentHistory ? activityStore.activities : [],
            allowScheduling: hasCurrentHistory
        )
    }

    private var onboardingRoot: some View {
        SimplifiedOnboardingFlow { }
        .environmentObject(authStore)
        .environmentObject(onboardingStore)
        .environmentObject(personalizationStore)
        .environmentObject(trainingPlanStore)
        .environmentObject(healthAuthorizationStore)
        .environmentObject(healthImportStore)
        .environmentObject(measurementPreferences)
    }

    private func refreshTrainingProfile() async {
        let account = ActivityAccountBoundary.current
        let revision = onboardingStore.trainingProfileRevision
        guard authStore.user != nil,
              let profile = try? await APIClient.shared.fetchTrainingProfile(),
              account == ActivityAccountBoundary.current, !Task.isCancelled
        else { return }
        onboardingStore.applyTrainingProfile(profile, readRevision: revision)
    }

    private func resolveStartupDestination() async {
        let resolutionKey = authStore.startupResolutionKey
        if authStore.resolutionState != .resolving,
           !ProcessInfo.processInfo.arguments.contains("-OutboundDebugActivityRepository") {
            activitySyncCoordinator.configure(activities: activityStore, planning: trainingPlanStore,
                checkIn: dailyCheckInStore, connectivity: connectivityStore,
                preferences: workoutReminderPreferences, scheduler: workoutNotificationScheduler,
                goals: goalStore, personalization: personalizationStore, social: togetherStore)
            await activitySyncCoordinator.activateAccount()
            guard !Task.isCancelled, resolutionKey == authStore.startupResolutionKey else { return }
        }
        let destination: AppStartupDestination
        let source: String
        switch authStore.resolutionState {
        case .resolving:
            destination = .launching
            source = "auth_state"
        case .signedOut:
            destination = .authentication
            source = "auth_state"
        case .authenticated:
            if authStore.requiresTermsAcceptance {
                destination = .termsAcceptance
                source = "terms_version"
                break
            }
            let identity = authStore.user?.id ?? authStore.localSessionLabel ?? "local"
            startupDestination = .launching
            AccountConfigurationStore.shared.analytics = analyticsManager
            if let userID = authStore.user?.id {
                userPreferencesSyncStore.prepareLocalPreferences(userID: userID,
                    measurementPreferences: measurementPreferences,
                    appearancePreferences: appearancePreferences, guideCatalog: guideCatalogStore,
                    gearStore: gearStore, musicStore: musicStore)
            }
            startupUsesCachedPlan = trainingPlanStore.hasResolvedPlanStatus
            if startupUsesCachedPlan {
                // Known cached no-plan is as authoritative for initial selection as a plan.
                // Network refresh happens after reveal and cannot reselect the exposed mode.
                await analyticsManager.track(.init(.featureExposed, properties: [
                    .feature: .string("activity_launch_bootstrap"), .result: .string("cached_fallback")
                ]))
            } else {
                // Only a cache miss waits for a bounded initial read.
                await resolveLaunchInputsWithDeadline()
            }
            guard !Task.isCancelled, resolutionKey == authStore.startupResolutionKey else { return }
            activitySyncCoordinator.finishInitialLaunchState()
            let decision = await onboardingStatusDecision(identity: identity)
            guard !Task.isCancelled, resolutionKey == authStore.startupResolutionKey else { return }
            onboardingStore.prepareForAuthenticatedUser(
                identity: identity,
                authoritativeStatus: decision.status,
                failOpenOnUnknown: true
            )
            destination = onboardingStore.isPresented ? .onboarding : .main
            source = decision.source
        }

        guard !Task.isCancelled, resolutionKey == authStore.startupResolutionKey else { return }
        resolvedStartupKey = resolutionKey
        startupDestination = destination
        trackInitialStartupIfNeeded(destination, source: source)
    }

    private func resolveLaunchInputsWithDeadline() async {
        let stream = AsyncStream<Bool> { continuation in
            let work = Task { @MainActor in
                async let planning: Void = activitySyncCoordinator.prepareInitialLaunchState()
                if let userID = authStore.user?.id {
                    AccountConfigurationStore.shared.analytics = analyticsManager
                    await userPreferencesSyncStore.start(userID: userID,
                        measurementPreferences: measurementPreferences,
                        appearancePreferences: appearancePreferences, guideCatalog: guideCatalogStore,
                        gearStore: gearStore, musicStore: musicStore)
                }
                await planning
                guard !Task.isCancelled else { return }
                continuation.yield(true)
                continuation.finish()
            }
            let deadline = Task {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                continuation.yield(false)
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in work.cancel(); deadline.cancel() }
        }
        for await completed in stream {
            await analyticsManager.track(.init(.featureExposed, properties: [
                .feature: .string("activity_launch_bootstrap"),
                .result: .string(completed ? "resolved" : "cached_fallback")
            ]))
            break
        }
    }

    private func onboardingStatusDecision(identity: String) async -> OnboardingStatusDecision {
        if let status = authStore.user?.resolvedOnboardingStatus {
            return OnboardingStatusDecision(status: status, source: "auth_session")
        }

        if let status = onboardingStore.resolvedStatusLocally(identity: identity) {
            return OnboardingStatusDecision(status: status, source: "local_cache")
        }

        if authStore.sessionOrigin == .server {
            return OnboardingStatusDecision(status: nil, source: "fail_open_unavailable")
        }

        switch await reconcileOnboardingStatusWithTimeout() {
        case .resolved(let status):
            guard let status else {
                return OnboardingStatusDecision(status: nil, source: "fail_open_unavailable")
            }
            return OnboardingStatusDecision(status: status, source: "session_refresh")
        case .timedOut:
            return OnboardingStatusDecision(status: nil, source: "fail_open_timeout")
        }
    }

    private func reconcileOnboardingStatusWithTimeout() async -> TimedOnboardingStatus {
        let stream = AsyncStream<TimedOnboardingStatus> { continuation in
            let timeoutTask = Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled else { return }
                continuation.yield(.timedOut)
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in timeoutTask.cancel() }

            Task { @MainActor in
                let status = await authStore.reconcileOnboardingStatus()
                continuation.yield(.resolved(status))
                continuation.finish()
            }
        }

        for await result in stream {
            return result
        }
        return .timedOut
    }

    private func trackInitialStartupIfNeeded(_ destination: AppStartupDestination, source: String) {
        guard destination != .launching, !hasTrackedInitialStartup else { return }
        hasTrackedInitialStartup = true
        let latency = max(0, Date().timeIntervalSince(startupBeganAt))
        Task {
            await analyticsManager.setUserId(userId: authStore.user?.id)
            await analyticsManager.track(.init(
                .appStartupResolved,
                properties: [
                    .destination: .string(destination.rawValue),
                    .latencyBucket: .string(Self.startupLatencyBucket(latency)),
                    .sourceType: .string(source)
                ]
            ))
        }
    }

    private static func startupLatencyBucket(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<0.25: "under_250ms"
        case ..<0.5: "250ms_500ms"
        case ..<1: "500ms_1s"
        case ..<2: "1s_2s"
        default: "2s_plus"
        }
    }

    private var mapsShareArrivalScope: UUID? {
        guard gpxShareActivation.canImport, !activityFlowStore.hasUnfinishedSession else { return nil }
        return gpxShareImport.mapsShareArrivalScope(for: invitationAccountKey)
    }

    private func presentSharedRoute() {
        guard gpxShareActivation.canImport, gpxShareImport.previewPresenter.hasVisibleAnchor else { return }
        guard let draft = gpxShareImport.preview else {
            presentSavedMapsRoute()
            return
        }
        if gpxShareImport.previewPresenter.isPresented {
            if gpxShareImport.presentedPreviewID != draft.id { gpxShareImport.showPendingFeedback() }
            return
        }
        // Keep the share pending until the current workout releases the screen.
        guard !activityFlowStore.hasUnfinishedSession else {
            gpxShareImport.showPendingFeedback()
            return
        }
        let account = invitationAccountKey
        var deferred = false
        let shown = gpxShareImport.previewPresenter.present(
            diagnosticName: "gpx_share_preview",
            whenReady: {
                guard invitationAccountKey == account else { return }
                presentSharedRoute()
            },
            onDeferred: { deferred = true },
            onDismiss: {
                gpxShareImport.dismissPreview(id: draft.id)
                // A new import may have arrived while the previous sheet was closing.
                Task { @MainActor in presentSharedRoute() }
            }
        ) { dismiss in
            SharedRouteImportPreview(
                importCoordinator: gpxShareImport,
                draft: draft,
                isCurrentAccount: { invitationAccountKey == account },
                close: { dismiss() },
                use: { route in
                    guard !activityFlowStore.hasUnfinishedSession else { return communityRouteStore.launch(route) }
                    dismiss {
                        guard invitationAccountKey == account else { return }
                        communityRouteStore.launch(route)
                    }
                    return true
                }
            )
            .environmentObject(communityRouteStore)
            .environmentObject(measurementPreferences)
            .environment(\.analyticsManager, analyticsManager)
        }
        if shown {
            gpxShareImport.presentedPreviewID = draft.id
        } else if !deferred {
            gpxShareImport.showPendingFeedback()
        }
    }

    private func presentSavedMapsRoute() {
        let presenter = gpxShareImport.previewPresenter
        guard let scope = mapsShareArrivalScope, !presenter.isPresented, presenter.hasUncoveredAnchor,
              !showsAcceptedRunRoom, reviewedInvitation == nil, guestBrowserURL == nil,
              let route = communityRouteStore.mapsShareArrival(scope: scope) else { return }

        let account = invitationAccountKey
        let accountRevision = invitationAccountRevision
        let defaults = UserDefaults.standard
        let tipKey = "maps_share_faster_tip_seen_v1"
        let showsTip = !defaults.bool(forKey: tipKey)
        presenter.present(
            diagnosticName: "maps_share_saved_route",
            requiresUncoveredRoot: true,
            onVisible: {
                guard invitationAccountKey == account, invitationAccountRevision == accountRevision,
                      presenter.hasForegroundAnchor, !activityFlowStore.hasUnfinishedSession,
                      communityRouteStore.imported.contains(where: { $0.id == route.id }) else {
                    presenter.dismiss()
                    return
                }
                communityRouteStore.completeMapsShareArrival(scope: scope, routeID: route.id)
                if showsTip { defaults.set(true, forKey: tipKey) }
                Task {
                    await analyticsManager.track(.init(.featureExposed, properties: [
                        .feature: .string("maps_share_saved_route"), .result: .string("opened")
                    ]))
                }
            },
            onDismiss: { Task { @MainActor in presentSharedRoute() } }
        ) { dismiss in
            SavedMapsRoutePreview(route: route, showsTip: showsTip, close: { dismiss() }) {
                guard invitationAccountKey == account, invitationAccountRevision == accountRevision,
                      !activityFlowStore.hasUnfinishedSession else { return }
                dismiss {
                    guard invitationAccountKey == account, invitationAccountRevision == accountRevision,
                          !activityFlowStore.hasUnfinishedSession, let current = communityRouteStore.imported.first(where: { $0.id == route.id }) else { return }
                    communityRouteStore.launch(current)
                }
            }
            .environmentObject(measurementPreferences)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        if authStore.handleOpenURL(url) { return }
        guard PlainstrideLinks.communityGroupToken(from: url) != nil
                || PlainstrideLinks.groupInviteToken(from: url) != nil
                || PlainstrideLinks.activityEventToken(from: url) != nil
                || PlainstrideLinks.connectionCode(from: url) != nil
                || PlainstrideLinks.referralCode(from: url) != nil else { return }
        UserDefaults.standard.set(url.absoluteString, forKey: "pending_plainstride_invite_v1")
        guard authStore.isAuthenticated, startupDestination == .main else {
            if let token = PlainstrideLinks.activityEventToken(from: url) { guestBrowserURL = URL(string: "https://plainstride.ai/runs/\(token)") }
            return
        }
        Task { await consumePendingInviteIfPossible() }
    }

    private func consumePendingConnectionLinkIfPossible() async {
        guard let rawURL = UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1"),
              let url = URL(string: rawURL),
              PlainstrideLinks.connectionCode(from: url) != nil else { return }
        await consumePendingInviteIfPossible()
    }

    private func presentInvitationReview() {
        guard let invitation = reviewedInvitation else { return }
        invitationReviewPresenter.present(
            diagnosticName: "qr_invitation_review",
            detents: [.medium(), .large()],
            whenReady: presentInvitationReview,
            onDismiss: { finishInvitationReview(invitation) }
        ) { dismiss in
            Group {
                if let token = PlainstrideLinks.communityGroupToken(from: invitation.url) {
                    CommunityGroupLinkReviewView(token: token, close: { dismiss() })
                        .environmentObject(groupStore)
                        .environment(\.analyticsManager, analyticsManager)
                } else {
                    InvitationReviewView(isGroup: PlainstrideLinks.groupInviteToken(from: invitation.url) != nil) { accepted in
                        if accepted { confirmedInvitationID = invitation.id }
                        dismiss()
                    }
                }
            }
        }
    }

    private func finishInvitationReview(_ invitation: InvitationReview) {
        guard reviewedInvitation?.id == invitation.id else { return }
        let accepted = confirmedInvitationID == invitation.id
        confirmedInvitationID = nil
        reviewedInvitation = nil
        tooltipCoordinator.setDiscoveryPresentationSuspended(false, owner: invitationTooltipOwner)
        guard invitationAccountKey == invitation.accountKey,
              invitationAccountRevision == invitation.accountRevision else { return }
        if !accepted,
           UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1") == invitation.url.absoluteString {
            UserDefaults.standard.removeObject(forKey: "pending_plainstride_invite_v1")
        }
        Task { await consumePendingInviteIfPossible(confirmed: accepted ? invitation : nil) }
    }

    private func consumePendingInviteIfPossible(confirmed: InvitationReview? = nil) async {
        guard !isConsumingPendingInvite,
              authStore.isAuthenticated,
              reviewedInvitation == nil,
              let rawURL = confirmed?.url.absoluteString ?? UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1"),
              let url = URL(string: rawURL) else { return }
        if let confirmed {
            guard invitationAccountKey == confirmed.accountKey,
                  invitationAccountRevision == confirmed.accountRevision else { return }
        } else if PlainstrideLinks.communityGroupToken(from: url) != nil || (PlainstrideLinks.requiresInvitationReview(url) && PlainstrideLinks.activityEventToken(from: url) == nil) {
            guard let accountKey = invitationAccountKey else { return }
            tooltipCoordinator.setDiscoveryPresentationSuspended(true, owner: invitationTooltipOwner)
            reviewedInvitation = InvitationReview(url: url, accountKey: accountKey, accountRevision: invitationAccountRevision)
            return
        }
        isConsumingPendingInvite = true
        let accountKey = invitationAccountKey
        let accountRevision = invitationAccountRevision
        defer {
            isConsumingPendingInvite = false
            if let next = UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1"), next != rawURL {
                Task { await consumePendingInviteIfPossible() }
            }
        }
        if let token = PlainstrideLinks.groupInviteToken(from: url) {
            guard await groupStore.consumeInvite(token: token) else {
                if confirmed != nil, invitationAccountKey == accountKey, invitationAccountRevision == accountRevision {
                    invitationFailureID = UUID()
                }
                return
            }
            if confirmed != nil, invitationAccountKey == accountKey, invitationAccountRevision == accountRevision {
                await analyticsManager.track(.init(.groupInvitationAccepted, properties: [.entrySource: .string("qr_invitation")]))
            }
        } else if let token = PlainstrideLinks.activityEventToken(from: url) {
            do {
                let context = try await APIClient.shared.activityEventInvitationContext(token: token)
                guard !Task.isCancelled, invitationAccountKey == accountKey,
                      invitationAccountRevision == accountRevision, accountKey != nil else { return }
                // All activity invitations share one contextual, accept-only review.
                if liveGroupStore.pendingInvitation?.invite != token, liveGroupStore.invitationUnderReview?.invite != token {
                    liveGroupStore.pendingInvitation = LiveGroupInvitation(invite: token, automaticallyReview: true, context: context)
                }
            } catch {
                guard !Task.isCancelled, invitationAccountKey == accountKey,
                      invitationAccountRevision == accountRevision else { return }
                ActivityDiagnosticLog.error(.sync, "Activity invitation context failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                guestBrowserURL = URL(string: "https://plainstride.ai/runs/\(token)")
                invitationFailureID = UUID()
                return
            }
        } else if let code = PlainstrideLinks.connectionCode(from: url) {
            let outcome = await togetherStore.previewConnectionLink(code: code)
            guard outcome.shouldClearPendingURL else { return }
        } else if let referralCode = PlainstrideLinks.referralCode(from: url) {
            do {
                _ = try await APIClient.shared.claimReferral(code: referralCode)
            } catch {
                if let apiError = error as? APIError,
                   case let .http(statusCode, _, _) = apiError,
                   (400..<500).contains(statusCode) {
                    // An established or already-referred member can still connect.
                } else {
                    return
                }
            }
            let outcome = await togetherStore.previewConnectionLink(code: referralCode)
            guard outcome.shouldClearPendingURL else { return }
        } else {
            return
        }
        if UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1") == rawURL {
            UserDefaults.standard.removeObject(forKey: "pending_plainstride_invite_v1")
        }
    }
}

private struct InvitationReview {
    let id = UUID()
    let url: URL
    let accountKey: String
    let accountRevision: Int
}

private struct InvitationReviewView: View {
    let isGroup: Bool
    let finish: (Bool) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    Text(String(localized: isGroup ? "qr.invitation.group.message" : "qr.invitation.activity.message", table: "GroupActivity"))
                        .outboundTextStyle(.supporting)
                    Button {
                        finish(true)
                    } label: {
                        Text(String(localized: "qr.invitation.join", table: "GroupActivity"))
                            .outboundTapTarget()
                    }
                    .buttonStyle(OutboundButtonStyle(.primary))
                    .accessibilityIdentifier("qr.invitation.join")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "qr.invitation.review.title", table: "GroupActivity"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "qr.invitation.cancel", table: "GroupActivity")) { finish(false) }
                        .accessibilityIdentifier("qr.invitation.cancel")
                }
            }
        }
        .accessibilityIdentifier("qr.invitation.review")
    }
}

private enum AppStartupDestination: String {
    case launching
    case authentication
    case termsAcceptance = "terms_acceptance"
    case onboarding
    case main
}

private struct OnboardingStatusDecision {
    let status: OnboardingStatus?
    let source: String
}

private enum TimedOnboardingStatus: Sendable {
    case resolved(OnboardingStatus?)
    case timedOut
}

struct AppLaunchView: View {
    var body: some View {
        ZStack {
            Color("LaunchBackground")
                .ignoresSafeArea()

            Image("LaunchLockup")
                .resizable()
                .scaledToFit()
                .frame(width: 200)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Plainstride"))
    }
}

enum AppearanceMode: String, CaseIterable, Codable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor
final class AppearancePreferences: ObservableObject {
    @Published var mode: AppearanceMode {
        didSet { defaults.set(mode.rawValue, forKey: modeKey) }
    }

    private let defaults: UserDefaults
    private let modeKey = "appearance_mode_v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = defaults.string(forKey: modeKey).flatMap(AppearanceMode.init(rawValue:)) ?? .system
    }
}

@MainActor
final class MeasurementPreferences: ObservableObject {
    @Published var unitSystem: MeasurementUnitSystem {
        didSet {
            defaults.set(unitSystem.rawValue, forKey: unitSystemKey)
        }
    }

    @Published var temperatureUnit: TemperatureUnit {
        didSet {
            defaults.set(temperatureUnit.rawValue, forKey: temperatureUnitKey)
        }
    }

    private let defaults: UserDefaults
    private let unitSystemKey = "measurement_unit_system_v1"
    private let temperatureUnitKey = "temperature_unit_v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedValue = defaults.string(forKey: unitSystemKey)
        unitSystem = storedValue.flatMap(MeasurementUnitSystem.init(rawValue:))
            ?? MeasurementUnitSystem.deviceDefault()
        temperatureUnit = defaults.string(forKey: temperatureUnitKey)
            .flatMap(TemperatureUnit.init(rawValue:))
            ?? TemperatureUnit.deviceDefault()
    }
}

enum DailyReadiness: String, Codable, CaseIterable, Identifiable {
    case lowEnergy = "Low energy"
    case okay = "Okay"
    case ready = "Ready"
    case stressed = "Stressed"

    var id: String { rawValue }

    var summaryLabel: String { "Today: \(rawValue)" }
}

struct DailyCheckInEntry: Codable, Equatable {
    let dayStamp: Date
    let readiness: DailyReadiness
}

@MainActor
final class DailyCheckInStore: ObservableObject {
    @Published private(set) var todayEntry: DailyCheckInEntry?

    private let defaults: UserDefaults
    private let entryKey = "daily_check_in_entry_v1"
    private let calendar: Calendar

    init(
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current
    ) {
        self.defaults = defaults
        self.calendar = calendar

        if let data = defaults.data(forKey: entryKey),
           let decoded = try? JSONDecoder().decode(DailyCheckInEntry.self, from: data),
           calendar.isDateInToday(decoded.dayStamp) {
            todayEntry = decoded
        } else {
            todayEntry = nil
        }
    }

    var readiness: DailyReadiness? {
        todayEntry?.readiness
    }

    func select(_ readiness: DailyReadiness, now: Date = Date()) {
        let entry = DailyCheckInEntry(
            dayStamp: calendar.startOfDay(for: now),
            readiness: readiness
        )
        todayEntry = entry

        guard let data = try? JSONEncoder().encode(entry) else { return }
        defaults.set(data, forKey: entryKey)
    }

    func refresh(now: Date = Date()) {
        guard let entry = todayEntry else { return }
        if !calendar.isDate(entry.dayStamp, inSameDayAs: now) {
            todayEntry = nil
            defaults.removeObject(forKey: entryKey)
        }
    }
}

nonisolated enum TrainingPlanSport: String, Codable, CaseIterable, Identifiable, Sendable {
    case run
    case walk
    case bike
    case mixed
    case strength
    case mobility

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .run: return "Run"
        case .walk: return "Walk"
        case .bike: return "Bike"
        case .mixed: return "Mixed"
        case .strength: return String(localized: "plan_builder.activity.strength", defaultValue: "Strength")
        case .mobility: return String(localized: "plan_builder.activity.mobility", defaultValue: "Mobility")
        }
    }

    var systemImage: String {
        switch self {
        case .run: return "figure.run"
        case .walk: return "figure.walk"
        case .bike: return "bicycle"
        case .mixed: return "square.grid.2x2.fill"
        case .strength: return "dumbbell.fill"
        case .mobility: return "figure.flexibility"
        }
    }
}

nonisolated enum TrainingPlanFocus: String, Codable, CaseIterable, Identifiable, Sendable {
    case consistency
    case comeback
    case fiveK
    case tenK
    case tenMile
    case halfMarathon
    case marathon

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .consistency: return String(localized: "training_plan.focus.base", defaultValue: "Base")
        case .comeback: return "Comeback"
        case .fiveK: return "5K"
        case .tenK: return "10K"
        case .tenMile: return "10 mile"
        case .halfMarathon: return "Half marathon"
        case .marathon: return "Marathon"
        }
    }
}

nonisolated struct TrainingPlanSource: Codable, Hashable, Sendable {
    let name: String
    let license: String
    let attribution: String
    let url: String
    let importNotes: String
}

nonisolated enum TrainingPlanWorkoutKind: String, Codable, Hashable, Sendable {
    case easy
    case recovery
    case walkRun
    case tempo
    case interval
    case fartlek
    case hill
    case longRun
    case crossTrain
    case racePrep
    case race

    var displayName: String {
        switch self {
        case .easy: return String(localized: "Easy run")
        case .recovery: return String(localized: "Recovery run")
        case .walkRun: return String(localized: "Walk-run")
        case .tempo: return String(localized: "Tempo")
        case .interval: return String(localized: "Intervals")
        case .fartlek: return String(localized: "Fartlek")
        case .hill: return String(localized: "Hills")
        case .longRun: return String(localized: "Long run")
        case .crossTrain: return String(localized: "Cross-train")
        case .racePrep: return String(localized: "Race prep")
        case .race: return String(localized: "Race day")
        }
    }
}

nonisolated enum TrainingPlanWorkoutStepKind: String, Codable, Hashable, Sendable {
    case warmup
    case run
    case walk
    case tempo
    case interval
    case steady
    case recovery
    case crossTrain
    case cooldown
    case race

    var sessionCoachingTarget: SessionCoachingTarget {
        switch self {
        case .warmup:
            .warmup
        case .run, .steady:
            .easy
        case .tempo, .interval, .race:
            .work
        case .recovery:
            .recovery
        case .walk:
            .walk
        case .cooldown:
            .cooldown
        case .crossTrain:
            .open
        }
    }
}

nonisolated struct TrainingPlanWorkoutStep: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let kind: TrainingPlanWorkoutStepKind
    let label: String
    let durationSeconds: Int
    let detail: String?
    var rpeMin: Int? = nil
    var rpeMax: Int? = nil
    var estimatedPace: RunningPhasePace? = nil

    var durationLabel: String {
        Self.formatDuration(durationSeconds)
    }

    var rpeLabel: String? {
        guard let rpeMin, let rpeMax else { return nil }
        return String(format: String(localized: "plan.details.rpe_range", defaultValue: "RPE %1$d–%2$d"), rpeMin, rpeMax)
    }

    private static func formatDuration(_ seconds: Int) -> String {
        if seconds % 60 == 0 {
            return String(localized: "\(seconds / 60) min")
        }
        return String(localized: "\(seconds / 60)m \(seconds % 60)s")
    }
}

nonisolated struct TrainingPlanWorkout: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let scheduledDate: Date?
    var scheduledDateKey: String? = nil
    @MainActor var logicalScheduledDate: Date? {
        scheduledDateKey.flatMap { PlanningCalendarContext.logicalDate($0, calendar: PlanningCalendarContext.accountCalendar()) } ?? scheduledDate
    }
    let title: String
    let kind: TrainingPlanWorkoutKind
    let dayLabel: String
    let summary: String
    let purpose: String
    let guideCue: String
    let effortLabel: String
    let durationSeconds: Int
    let distanceLabel: String?
    let targetCalories: Int?
    let steps: [TrainingPlanWorkoutStep]
    let isOptional: Bool
    var status: String? = nil
    var completionMode: String? = nil
    var modality: String? = nil
    var stimulus: String? = nil
    var display: PlanCatalogDisplay? = nil

    init(
        id: String,
        scheduledDate: Date? = nil,
        title: String,
        kind: TrainingPlanWorkoutKind,
        dayLabel: String,
        summary: String,
        purpose: String,
        guideCue: String,
        effortLabel: String,
        durationSeconds: Int,
        distanceLabel: String?,
        targetCalories: Int? = nil,
        steps: [TrainingPlanWorkoutStep],
        isOptional: Bool,
        status: String? = nil,
        scheduledDateKey: String? = nil,
        modality: String? = nil,
        stimulus: String? = nil,
        completionMode: String? = nil
    ) {
        self.id = id
        self.scheduledDate = scheduledDate
        self.scheduledDateKey = scheduledDateKey
        self.title = title
        self.kind = kind
        self.dayLabel = dayLabel
        self.summary = summary
        self.purpose = purpose
        self.guideCue = guideCue
        self.effortLabel = effortLabel
        self.durationSeconds = durationSeconds
        self.distanceLabel = distanceLabel
        self.targetCalories = targetCalories
        self.steps = steps
        self.isOptional = isOptional
        self.status = status
        self.modality = modality
        self.stimulus = stimulus
        self.completionMode = completionMode
    }

    var durationMinutesRounded: Int {
        Int(ceil(Double(durationSeconds) / 60.0))
    }

    var durationLabel: String {
        if let label = display?.durationLabel { return label }
        if durationSeconds % 60 == 0 {
            return String(localized: "\(durationSeconds / 60) min")
        }
        return String(localized: "\(durationSeconds / 60)m \(durationSeconds % 60)s")
    }

    var stepSummary: [String] {
        steps.map { step in
            let effort = step.rpeLabel.map { " • \($0)" } ?? ""
            if let detail = step.detail, !detail.isEmpty {
                return "\(step.label) • \(step.durationLabel) • \(detail)\(effort)"
            }
            return "\(step.label) • \(step.durationLabel)\(effort)"
        }
    }

    var intervalEffortLabel: String? {
        if let label = display?.intervalEffortLabel { return label }
        func range(for kind: TrainingPlanWorkoutStepKind) -> String? {
            let values = steps.filter { $0.kind == kind }
            let efforts = values.compactMap { step -> (Int, Int)? in
                guard let min = step.rpeMin, let max = step.rpeMax else { return nil }
                return (min, max)
            }
            guard !efforts.isEmpty else { return nil }
            let min = efforts.map(\.0).min()!
            let max = efforts.map(\.1).max()!
            return String(format: String(localized: "plan.details.rpe_range", defaultValue: "RPE %1$d–%2$d"), min, max)
        }
        guard let work = range(for: .interval) ?? range(for: .tempo), let recovery = range(for: .recovery) else { return nil }
        return String(format: String(localized: "plan.details.work_recovery_effort", defaultValue: "Work %@ · Recovery %@"), work, recovery)
    }

    var targetDistanceMeters: Double? {
        distanceLabel.flatMap(SessionIntentGoalParser.distanceMeters)
    }

    var sessionIntentSteps: [SessionIntentStep] {
        guard targetCalories == nil else { return [] }
        return steps.map {
            SessionIntentStep(
                id: $0.id,
                label: $0.label,
                durationSeconds: $0.durationSeconds,
                detail: $0.detail,
                coachingTarget: $0.kind.sessionCoachingTarget
            )
        }
    }
}

nonisolated struct TrainingPlanWeek: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let index: Int
    let focus: String
    let summary: String
    let workouts: [TrainingPlanWorkout]
    let notes: [String]

    var targetMinutes: Int {
        Int(ceil(Double(workouts.reduce(0) { $0 + $1.durationSeconds }) / 60.0))
    }
}

nonisolated struct PlanCatalogDisplay: Codable, Hashable, Sendable {
    var title: String?
    var durationLabel: String?
    var intervalEffortLabel: String?
}

nonisolated struct TrainingPlanTemplate: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let focus: TrainingPlanFocus
    let sport: TrainingPlanSport
    let titleKey: String
    let subtitle: String
    let defaultWeeks: Int
    let minSessionsPerWeek: Int
    let maxSessionsPerWeek: Int
    let baseWeeklyMinutes: Int
    let baseLongSessionMinutes: Int
    let summary: String
    let highlights: [String]
    let source: TrainingPlanSource?
    let weeks: [TrainingPlanWeek]

    var display: PlanCatalogDisplay? = nil

    var localizedTitle: String {
        display?.title ?? String(localized: String.LocalizationValue(titleKey))
    }
}

nonisolated struct TrainingPlanRecommendation: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let template: TrainingPlanTemplate
    let durationWeeks: Int
    let sessionsPerWeek: Int
    let targetWeeklyMinutes: Int
    let longSessionMinutes: Int
    let rationale: String
    let tradeoff: String
    var selectionSource: String? = nil
    var catalogVersion: String? = nil
}

struct ActiveTrainingPlan: Codable, Identifiable, Equatable {
    let id: String
    let templateID: String
    let focus: TrainingPlanFocus
    let sport: TrainingPlanSport
    let titleKey: String
    let subtitle: String
    let durationWeeks: Int
    let sessionsPerWeek: Int
    let targetWeeklyMinutes: Int
    let longSessionMinutes: Int
    let createdAt: Date

    var calendar: PlanningCalendarContext? = nil
    var raceGoal: SavedRaceGoal? = nil
    var runningBenchmark: RunningBenchmarkContext? = nil
    var roadmap: RaceGoalRoadmap? = nil
    var plannedSchedule: [TrainingPlanWorkout]? = nil
    var programmeProgress: RunningProgrammeProgress? = nil
    var availability: PlanAvailabilityDTO? = nil

    var localizedTitle: String {
        String(localized: String.LocalizationValue(titleKey))
    }
}

struct TrainingPlanCompletedActivity {
    let activityID: UUID
    let workoutID: String
    let durationSeconds: Int
    let distanceMeters: Double
}

struct TrainingPlanWeekSnapshot: Codable, Equatable {
    var pendingSessions: Int? = nil
    var weekCoverageUnknown: Bool? = nil
    static func progressSummary(completedSessions: Int, targetSessions: Int, completedMinutes: Int, targetMinutes: Int) -> String {
        guard targetSessions > 0 else { return String(localized: "plan.calendar.no_scheduled", defaultValue: "No scheduled workouts this week", table: "PlanningCalendar") }
        return String.localizedStringWithFormat(NSLocalizedString("plan.calendar.progress", tableName: "PlanningCalendar", bundle: .main, value: "%1$d of %2$d scheduled workouts completed · %3$d of %4$d planned min", comment: "Completed and target scheduled workouts; target selects plural. Planned minutes, not actual activity duration."), completedSessions, targetSessions, completedMinutes, targetMinutes)
    }
    var calendar: PlanningCalendarContext? = nil
    let currentWeekIndex: Int
    let totalWeeks: Int
    let completedSessions: Int
    let targetSessions: Int
    let completedMinutes: Int
    let targetMinutes: Int
    let progressPercent: Double
    let summaryLine: String
    let guideLine: String
    let focus: String
    let weekSummary: String
    let scheduledWorkouts: [TrainingPlanWorkout]
    let notes: [String]
}

struct TodayTrainingSuggestion: Codable, Equatable {
    let title: String
    let detail: String
    let guideLine: String
    let adjustmentLine: String?
    let suggestedSession: SuggestedSession
    let workout: TrainingPlanWorkout
    let stepSummary: [String]
}

@MainActor
final class TrainingPlanStore: ObservableObject {
    @Published private(set) var activePlan: ActiveTrainingPlan?
    @Published private(set) var recommendations: [TrainingPlanRecommendation] = []
    @Published private(set) var planOptions: [TrainingPlanRecommendation] = []
    @Published private(set) var currentWeek: TrainingPlanWeekSnapshot?
    @Published private(set) var todaySuggestion: TodayTrainingSuggestion?
    @Published private(set) var activitySuggestion: ActivitySuggestionResponse?
    @Published private(set) var scheduledWorkouts: [ScheduledWorkoutReminder] = []
    @Published private(set) var isRefreshingPlanRecommendations = false
    @Published private(set) var isRefreshingPlanCatalog = false
    @Published private(set) var planCatalogLoadFailed = false
    @Published private(set) var isActivatingPlan = false
    private var publicCatalog: PublicPlanCatalogResponse?
    private var publicCatalogScope: String?
    private var catalogLoadGeneration: UInt64 = 0
    private var catalogRefreshTask: Task<Void, Never>?
    @Published private(set) var acceptedCommandGeneration: UInt64 = 0

    private let defaults: UserDefaults
    private var calendar: Calendar
    private let api: APIClient
    private var activePlanKey: String { "training_plan_store_active_plan_v2.\(accountContext.owner)" }
    private var stateCacheKey: String { "training_plan_store_state_v3.\(accountContext.owner)" }
    private var recommendationCacheKey: String { "training_plan_store_recommendations_cache_v2.\(accountContext.owner)" }
    private var cacheLocaleKey: String { "training_plan_store_cache_locale_v1.\(accountContext.owner)" }
    private var dismissedWeekKey: String { "training_plan_store_dismissed_week_v1.\(accountContext.owner)" }
    private var readinessSyncKey: String { "training_plan_store_readiness_sync_v1.\(accountContext.owner)" }
    private var dismissedRecommendationWeekStart: Date?
    private var lastSubmittedReadinessSignature: String?
    private var lastActivities: [SavedActivity] = []
    private var lastReadiness: DailyReadiness?
    private var lastPhase: MotivationPhase = .firstSession
    private var accountContext = ActivityAccountBoundary.current
    private var authoritativeState: TrainingPlanStateResponse?
    private var repositoryProjection = ActivityRepositoryProjection()
    private(set) var serverRevision: Int?
    private var refreshTask: Task<Void, Never>?
    private var recommendationRefreshTask: Task<Void, Never>?

    var planCatalogScopeID: String { accountContext.owner + ":" + AppLanguage.currentIdentifier }

    /// Persisted account zone also applies to the food journal without an active plan.
    var nutritionCalendar: Calendar {
        authoritativeState?.calendar?.calendar ?? activePlan?.calendar?.calendar ?? currentWeek?.calendar?.calendar ?? calendar
    }

    /// Actual recorded metrics, joined by exact completion receipt or private issuance.
    /// Keep prescribed plan progress independent of these activity totals.
    var completedPlanActivities: [TrainingPlanCompletedActivity] {
        lastActivities.compactMap { activity in
            let receipt = repositoryProjection.confirmedCompletions.first {
                $0.status == "completed" && ($0.activityId == activity.sync?.serverActivityId
                    || $0.activityId.lowercased() == activity.id.uuidString.lowercased())
            }
            guard let workoutID = receipt?.plannedWorkoutId ?? activity.performedWorkoutReference?.plannedWorkoutId else { return nil }
            return TrainingPlanCompletedActivity(activityID: activity.id, workoutID: workoutID,
                durationSeconds: activity.durationSecs, distanceMeters: activity.distanceM)
        }
    }

    var completedPlannedWorkoutToday: TrainingPlanWorkout? {
        guard let plan = activePlan else { return nil }
        let calendar = plan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar()
        let workouts = plan.plannedSchedule ?? currentWeek?.scheduledWorkouts ?? []
        func isToday(_ workout: TrainingPlanWorkout) -> Bool {
            let date = workout.scheduledDateKey.flatMap { PlanningCalendarContext.logicalDate($0, calendar: calendar) }
                ?? workout.logicalScheduledDate
            return date.map { calendar.isDateInToday($0) } == true
        }
        // A saved unrelated activity never completes a planned slot.
        guard !workouts.contains(where: { !$0.isOptional && ["planned", "pending", "pending_sync", "sync_conflict"].contains($0.status ?? "planned") && isToday($0) }) else { return nil }
        return workouts.first { !$0.isOptional && $0.status == "completed" && isToday($0) }
    }

    var isPlanActivelyPaused: Bool {
        guard let activePlan else { return false }
        return activePlan.availability?.isActivelyPaused(at: Date(),
            calendar: activePlan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar()) == true
    }

    var planAvailabilityAdvice: String? {
        guard let activePlan, let availability = activePlan.availability else { return nil }
        return availability.advice(at: Date(), calendar: activePlan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar())
    }

    var shouldSupersedeCalibration: Bool {
        if planAvailabilityAdvice != nil { return true }
        if activitySuggestion?.shouldSupersedeCalibration == true {
            return true
        }
        guard let workout = todaySuggestion?.workout else { return false }
        return workout.kind == .recovery && workout.isOptional
    }

    /// Plan-tab status excludes temporary unavailability and actionable recovery.
    var isScheduledPlanDayOff: Bool {
        guard activePlan != nil, completedPlannedWorkoutToday == nil,
              planAvailabilityAdvice == nil, todaySuggestion == nil else { return false }
        if let suggestion = activitySuggestion, suggestion.isValid(now: Date()) {
            let blockingReasons = ["plan_paused", "temporarily_unavailable", "planned_workout_completed_today"]
            guard !suggestion.decision.reasons.contains(where: blockingReasons.contains),
                  suggestion.decision.safetyFlags.isEmpty, suggestion.primary == nil,
                  !suggestion.recoveryAdvised, !suggestion.recoveryChangeRecommended else { return false }
        }
        return isScheduleRestDayFromCurrentState
    }

    var isScheduledRestDay: Bool {
        if planAvailabilityAdvice != nil { return true }
        return isScheduleRestDayFromCurrentState
    }

    private var isScheduleRestDayFromCurrentState: Bool {
        let now = Date()
        if let activitySuggestion, activitySuggestion.isValid(now: now) {
            if activitySuggestion.isScheduledRestDay { return true }
            // Safety guidance and optional recovery are distinct from a scheduled day off.
            if activitySuggestion.status == "restRecommended" || activitySuggestion.primary != nil { return false }
        }
        guard todaySuggestion == nil, let activePlan, let week = currentWeek,
              week.weekCoverageUnknown != true,
              let context = week.calendar ?? activePlan.calendar,
              now >= context.weekStart, now < context.weekEnd else { return false }

        // Missing or expired suggestion data is not evidence of rest. Only a known
        // current account week with dated required slots can establish that today is off.
        let calendar = context.calendar
        for workout in week.scheduledWorkouts where !workout.isOptional {
            let date = workout.scheduledDateKey.flatMap { PlanningCalendarContext.logicalDate($0, calendar: calendar) }
                ?? workout.scheduledDate
            guard let date else { return false }
            if calendar.isDate(date, inSameDayAs: now) { return false }
        }
        return true
    }

    var shouldBlockPlannedLaunch: Bool {
        completedPlannedWorkoutToday != nil || currentRestRecommendation != nil || isScheduledRestDay
    }

    /// Scheduled Social activities carry their own goal and event attribution,
    /// independent of personal plan availability. A plan workout paired with an
    /// event still keeps its prescription and must honor the plan's restrictions.
    func shouldBlockPlannedLaunch(for intent: SessionIntent?) -> Bool {
        let isIndependentEvent = intent?.activityEvent != nil
            && intent?.workoutReference == nil && intent?.workoutSteps.isEmpty == true
        return shouldBlockPlannedLaunch && !isIndependentEvent
    }

    private var currentRestRecommendation: ActivitySuggestionResponse? {
        activitySuggestion.flatMap { $0.isValid(now: Date()) && $0.status == "restRecommended" ? $0 : nil }
    }

    var plannedLaunchBlockedMessage: String {
        if let planAvailabilityAdvice { return planAvailabilityAdvice }
        if completedPlannedWorkoutToday != nil { return String(localized: "plan.workout.complete", defaultValue: "Planned workout complete") }
        if currentRestRecommendation?.workoutEditOperation == "skip" {
            return String(localized: "today.edit.skipped", defaultValue: "Today’s workout has been skipped.")
        }
        if isScheduledRestDay {
            return String(localized: "today.plan.scheduled_rest", defaultValue: "No workout scheduled today.")
        }
        return String(localized: "today.change.rest_explanation", defaultValue: "Rest today. Return to activity when comfortable.")
    }

    init(
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current,
        api: APIClient? = nil
    ) {
        self.defaults = defaults
        self.calendar = calendar
        self.api = api ?? .shared
        self.dismissedRecommendationWeekStart = Self.decode(Date.self, from: defaults.data(forKey: dismissedWeekKey))
        self.lastSubmittedReadinessSignature = defaults.string(forKey: readinessSyncKey)

        let cacheMatchesLocale = accountContext.owner == "guest" && defaults.string(forKey: cacheLocaleKey) == AppLanguage.currentIdentifier
        let persistedActivePlan = cacheMatchesLocale
            ? Self.decode(ActiveTrainingPlan.self, from: defaults.data(forKey: activePlanKey))
            : nil
        if cacheMatchesLocale,
           let decodedState = Self.decode(TrainingPlanStateResponse.self, from: defaults.data(forKey: stateCacheKey)) {
            let now = Date()
            let cachedState = ActivityPlanProjector.project(decodedState, repository: repositoryProjection, now: now)
            authoritativeState = cachedState
            serverRevision = cachedState.revision
            let cachedActivitySuggestion = cachedState.activitySuggestion?.isValid(now: now) == true
                ? cachedState.activitySuggestion
                : nil
            activePlan = cachedState.activePlan ?? persistedActivePlan
            recommendations = cachedState.recommendations
            currentWeek = cachedState.currentWeek
            scheduledWorkouts = cachedState.scheduledWorkouts
            todaySuggestion = activePlan == nil && cachedActivitySuggestion == nil
                ? nil
                : cachedState.todaySuggestion
            activitySuggestion = cachedActivitySuggestion
        } else {
            activePlan = persistedActivePlan
        }
        updatePlanOptions(activities: [], phase: .firstSession, now: Date())
    }

    #if DEBUG
    func applyRepositoryFixture(_ state: TrainingPlanStateResponse) {
        guard ProcessInfo.processInfo.arguments.contains("-OutboundDebugActivityRepository") else { return }
        applyServerState(state, now: Date())
    }
    #endif

    func activateAccount() {
        refreshTask?.cancel()
        recommendationRefreshTask?.cancel()
        catalogRefreshTask?.cancel()
        catalogLoadGeneration &+= 1
        publicCatalog = nil
        publicCatalogScope = nil
        isRefreshingPlanCatalog = false
        planCatalogLoadFailed = false
        isActivatingPlan = false
        accountContext = ActivityAccountBoundary.current
        HomeWorkoutWidgetStore.clear()
        authoritativeState = nil
        serverRevision = nil
        repositoryProjection = .init()
        activePlan = nil
        currentWeek = nil
        recommendations = []
        planOptions = []
        todaySuggestion = nil
        activitySuggestion = nil
        scheduledWorkouts = []
        lastActivities = []
        lastReadiness = nil
        lastSubmittedReadinessSignature = defaults.string(forKey: readinessSyncKey)
        dismissedRecommendationWeekStart = Self.decode(Date.self, from: defaults.data(forKey: dismissedWeekKey))
        if accountContext.owner == "guest", defaults.string(forKey: cacheLocaleKey) == AppLanguage.currentIdentifier,
           let state = Self.decode(TrainingPlanStateResponse.self, from: defaults.data(forKey: stateCacheKey)) {
            applyServerState(state, now: Date())
        }
        if accountContext.owner == "guest" {
            activePlan = Self.decode(ActiveTrainingPlan.self, from: defaults.data(forKey: activePlanKey))
        }
    }

    func loadDurableAccountState() async {
        let context = accountContext
        await ActivityAccountBoundary.$operation.withValue(context) {
            do {
                guard let data = try await ActivityPersistence.shared.planningSnapshot() else { return }
                let state = try JSONDecoder().decode(TrainingPlanStateResponse.self, from: data)
                try ActivityAccountBoundary.validate()
                applyServerState(state, now: Date())
            } catch is CancellationError { }
            catch { ActivityDiagnosticLog.error(.persistence, "Durable planning cache load failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
        }
    }

    func applyRepositoryProjection(_ projection: ActivityRepositoryProjection, activities: [SavedActivity], now: Date = Date()) {
        guard accountContext == ActivityAccountBoundary.current else { return }
        repositoryProjection = projection
        lastActivities = activities
        if let authoritativeState {
            let state = ActivityPlanProjector.project(authoritativeState, repository: projection)
            activePlan = state.activePlan
            currentWeek = state.currentWeek
            todaySuggestion = state.todaySuggestion
            activitySuggestion = state.activitySuggestion
            scheduledWorkouts = state.scheduledWorkouts
            persistState()
        } else if accountContext.owner == "guest" {
            applyLocalFallback(activities: activities, readiness: lastReadiness, phase: lastPhase, now: now)
        }
    }

    private func commitServerState(_ state: TrainingPlanStateResponse, now: Date, invalidateStatistics: Bool = false) async throws -> Int? {
        let committed = try await ActivityPersistence.shared.storePlanningSnapshot(try JSONEncoder().encode(state), revision: state.revision, invalidateStatistics: invalidateStatistics)
        try ActivityAccountBoundary.validate()
        let durable = try JSONDecoder().decode(TrainingPlanStateResponse.self, from: committed.data)
        applyServerState(durable, now: now)
        return committed.revision
    }

    func reconcileRepository() async throws -> Int? {
        let context = accountContext
        return try await ActivityAccountBoundary.$operation.withValue(context) {
            try ActivityAccountBoundary.validate()
            let state = try await api.fetchTrainingPlanState(readiness: lastReadiness)
            return try await commitServerState(state, now: Date())
        }
    }

    private func checkpointAcceptedCommand(_ state: TrainingPlanStateResponse, now: Date = Date()) async throws {
        try ActivityAccountBoundary.validate()
        _ = try await commitServerState(state, now: now, invalidateStatistics: true)
        try ActivityAccountBoundary.validate()
        acceptedCommandGeneration &+= 1
    }

    private func accountTask(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let context = accountContext
        return Task {
            await ActivityAccountBoundary.$operation.withValue(context) {
                guard context == ActivityAccountBoundary.current else { return }
                await body()
            }
        }
    }

    var hasResolvedPlanStatus: Bool { authoritativeState != nil || activePlan != nil }
    var hasAuthoritativeNoPlan: Bool { authoritativeState != nil && activePlan == nil }

    #if DEBUG
    func commitRepositoryFixture(_ state: TrainingPlanStateResponse) async throws -> Int? {
        guard ProcessInfo.processInfo.arguments.contains("-OutboundDebugActivityRepository") else { return nil }
        return try await commitServerState(state, now: Date())
    }
    #endif

    var shouldShowRecommendations: Bool {
        activePlan == nil && !recommendations.isEmpty
    }

    func refresh(
        activities: [SavedActivity],
        readiness: DailyReadiness?,
        phase: MotivationPhase,
        now: Date = Date()
    ) {
        lastActivities = activities
        lastReadiness = readiness
        lastPhase = phase

        resetDismissedRecommendationIfNeeded(now: now)
        updateLocalRecommendationsIfNeeded(activities: activities, phase: phase, now: now)
        updatePlanOptions(activities: activities, phase: phase, now: now)

        if accountContext.owner == "guest" {
            applyLocalFallback(activities: activities, readiness: readiness, phase: phase, now: now)
            return
        }
        refreshTask?.cancel()
        refreshTask = accountTask { [self] in
            do {
                let readinessSignature = readiness.map {
                    Self.readinessSignature(for: $0, calendar: calendar, now: now)
                }
                let shouldSubmitReadiness = readinessSignature != nil
                    && readinessSignature != lastSubmittedReadinessSignature
                let state: TrainingPlanStateResponse
                if let readiness, shouldSubmitReadiness {
                    state = try await api.submitTrainingReadiness(readiness)
                    lastSubmittedReadinessSignature = readinessSignature
                    persistReadinessSignature()
                } else {
                    state = try await api.fetchTrainingPlanState(readiness: readiness)
                }
                guard !Task.isCancelled else { return }
                _ = try await commitServerState(state, now: now)
            } catch {
                guard !Task.isCancelled else { return }
                ActivityDiagnosticLog.error(.sync, "Planning refresh failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                applyLocalFallback(activities: activities, readiness: readiness, phase: phase, now: now)
            }
        }
    }

    func prepareInitialLaunchState(activities: [SavedActivity], readiness: DailyReadiness?, phase: MotivationPhase) async {
        refresh(activities: activities, readiness: readiness, phase: phase)
        let initialRefresh = refreshTask
        await withTaskCancellationHandler {
            await initialRefresh?.value
        } onCancel: {
            initialRefresh?.cancel()
        }
    }

    func fetchPlanChangeContext() async throws -> PlanChangeContextDTO {
        try await ActivityAccountBoundary.$operation.withValue(accountContext) { try await api.fetchPlanChangeContext() }
    }

    func previewPlanChange(_ request: PlanChangeRequestDTO) async throws -> PlanChangePreviewDTO {
        try await ActivityAccountBoundary.$operation.withValue(accountContext) { try await api.previewPlanChange(request) }
    }

    func applyPlanChange(_ request: PlanChangeApplyRequestDTO, now: Date = Date()) async throws {
        try await ActivityAccountBoundary.$operation.withValue(accountContext) {
            refreshTask?.cancel()
            let state = try await api.applyPlanChange(request, readiness: lastReadiness)
            try Task.checkCancellation()
            try await checkpointAcceptedCommand(state)
            _ = try await commitServerState(state, now: now)
        }
    }

    func applyWorkoutChange(_ request: WorkoutEditApplyRequestDTO, now: Date = Date()) async throws {
        let context = accountContext
        return try await ActivityAccountBoundary.$operation.withValue(context) {
        refreshTask?.cancel()
        let state = try await api.applyWorkoutEdit(request, readiness: lastReadiness)
        try Task.checkCancellation()
        try await checkpointAcceptedCommand(state)
                _ = try await commitServerState(state, now: now)

        }
    }

    func setManualCompletion(workoutID: String, action: String, activityID: String? = nil) async throws {
        let context = accountContext
        try await ActivityAccountBoundary.$operation.withValue(context) {
            refreshTask?.cancel()
            let state = try await api.setManualWorkoutCompletion(id: workoutID, action: action, activityId: activityID, readiness: lastReadiness)
            try Task.checkCancellation()
            try await checkpointAcceptedCommand(state)
        }
    }

    func refreshWorkoutEditSuggestion(now: Date = Date()) async throws -> ActivitySuggestionResponse {
        let context = accountContext
        return try await ActivityAccountBoundary.$operation.withValue(context) {
        refreshTask?.cancel()
        let suggestion = try await api.fetchActivitySuggestion()
        try Task.checkCancellation()
        if suggestion.isValid(now: now) {
            activitySuggestion = suggestion
            todaySuggestion = suggestion.todayTrainingSuggestion()
            persistState()
        }
        return suggestion

        }
    }

    func refetchAfterWorkoutMutation(now: Date = Date()) async throws {
        let context = accountContext
        return try await ActivityAccountBoundary.$operation.withValue(context) {
        refreshTask?.cancel()
        let state = try await api.fetchTrainingPlanState(readiness: lastReadiness)
        try Task.checkCancellation()
        _ = try await commitServerState(state, now: now)

        }
    }

    func prepareRecommendations(
        activities: [SavedActivity],
        readiness: DailyReadiness?,
        phase: MotivationPhase,
        now: Date = Date()
    ) {
        lastActivities = activities
        lastReadiness = readiness
        lastPhase = phase

        resetDismissedRecommendationIfNeeded(now: now)
        updatePlanOptions(activities: activities, phase: phase, now: now)
        let cachedRecommendations = cachedPlanRecommendations(now: now)
        recommendations = cachedRecommendations
        refreshPublicPlanCatalog()
        persistState()
        refreshPlanRecommendations(activities: activities, phase: phase, now: now)
    }

    func acceptRecommendation(_ recommendation: TrainingPlanRecommendation, now: Date = Date()) async throws {
        guard !isActivatingPlan else { throw CancellationError() }
        let context = accountContext
        isActivatingPlan = true
        defer { if context == accountContext { isActivatingPlan = false } }
        try await ActivityAccountBoundary.$operation.withValue(context) {
            refreshTask?.cancel()
            recommendationRefreshTask?.cancel()
            isRefreshingPlanRecommendations = false
            do {
                let state = try await api.createTrainingPlan(from: recommendation, readiness: lastReadiness)
                try Task.checkCancellation()
                try await checkpointAcceptedCommand(state, now: now)
            } catch {
                if !(error is CancellationError) {
                    ActivityDiagnosticLog.error(.sync, "Public plan activation failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                    if error.isPlanCatalogRefreshRequired { refreshPublicPlanCatalog() }
                }
                throw error
            }
        }
    }

    func createPersonalizedPlan(_ request: PlanningGoalRequest, now: Date = Date()) async throws {
        let context = accountContext
        return try await ActivityAccountBoundary.$operation.withValue(context) {
        refreshTask?.cancel()
        recommendationRefreshTask?.cancel()
        isRefreshingPlanRecommendations = false
        let state = try await api.createPersonalizedTrainingPlan(request, readiness: lastReadiness)
        try Task.checkCancellation()
        try await checkpointAcceptedCommand(state, now: now)

        }
    }

    func updateRaceGoal(_ goal: SavedRaceGoal, request: RaceGoalUpdateRequest) async throws {
        let context = accountContext
        return try await ActivityAccountBoundary.$operation.withValue(context) {
        refreshTask?.cancel()
        let state = try await api.updateRaceGoal(goalID: goal.id, request: request, readiness: lastReadiness)
        try Task.checkCancellation()
        try await checkpointAcceptedCommand(state)
                _ = try await commitServerState(state, now: Date())

        }
    }

    func updateRunningBenchmark(goalID: String, report: RunningBenchmarkReport?) async throws {
        let context = accountContext
        return try await ActivityAccountBoundary.$operation.withValue(context) {
        refreshTask?.cancel()
        let state = try await api.updateRunningBenchmark(goalID: goalID, report: report, readiness: lastReadiness)
        try Task.checkCancellation()
        try await checkpointAcceptedCommand(state)
                _ = try await commitServerState(state, now: Date())

        }
    }

    func clearActivePlan(now: Date = Date()) {
        refreshTask?.cancel()
        recommendationRefreshTask?.cancel()
        isRefreshingPlanRecommendations = false
        activePlan = nil
        currentWeek = nil
        todaySuggestion = nil
        activitySuggestion = nil
        applyLocalFallback(activities: lastActivities, readiness: lastReadiness, phase: lastPhase, now: now)

        refreshTask = accountTask { [self] in
            do {
                let state = try await api.clearActiveTrainingPlan(readiness: lastReadiness)
                guard !Task.isCancelled else { return }
                try await checkpointAcceptedCommand(state)
                _ = try await commitServerState(state, now: now)
            } catch {
                guard !Task.isCancelled else { return }
                print("[TrainingPlanStore] clear active plan sync failed: \(error.localizedDescription)")
                persistState()
            }
        }
    }

    func dismissRecommendations(now: Date = Date()) {
        dismissedRecommendationWeekStart = startOfWeek(for: now)
        recommendations = []
        persistDismissedWeek()
        persistState()
    }

    private func startOfWeek(for date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private func resetDismissedRecommendationIfNeeded(now: Date) {
        let weekStart = startOfWeek(for: now)
        if let dismissedRecommendationWeekStart, dismissedRecommendationWeekStart != weekStart {
            self.dismissedRecommendationWeekStart = nil
            persistDismissedWeek()
        }
    }

    private func applyServerState(_ incoming: TrainingPlanStateResponse, now: Date) {
        guard accountContext == ActivityAccountBoundary.current,
              ActivityAccountBoundary.context == accountContext else { return }
        if let revision = incoming.revision, revision < (serverRevision ?? 0) { return }
        if incoming.revision == nil, serverRevision != nil { return }
        serverRevision = incoming.revision
        if let context = incoming.calendar { calendar = context.calendar }
        let state = ActivityPlanProjector.project(incoming, repository: repositoryProjection)
        authoritativeState = state
        resetDismissedRecommendationIfNeeded(now: now)

        let validActivitySuggestion = state.activitySuggestion?.isValid(now: now) == true
            ? state.activitySuggestion
            : nil
        activePlan = state.activePlan

        recommendations = state.recommendations
        cachePlanRecommendations(PlanRecommendationsResponse(recommendations: state.recommendations, source: "server", generatedAt: now, activePlanId: activePlan?.id, catalogVersion: nil))
        if activePlan == nil, dismissedRecommendationWeekStart == startOfWeek(for: now) {
            recommendations = []
        }
        currentWeek = state.currentWeek
        todaySuggestion = state.todaySuggestion
        activitySuggestion = validActivitySuggestion
        scheduledWorkouts = activePlan == nil ? [] : state.scheduledWorkouts
        updatePlanOptions(activities: lastActivities, phase: lastPhase, now: now)
        persistState()
    }

    private func applyLocalFallback(
        activities: [SavedActivity],
        readiness: DailyReadiness?,
        phase: MotivationPhase,
        now: Date
    ) {
        if accountContext.owner != "guest" {
            applyRepositoryProjection(repositoryProjection, activities: activities, now: now)
            return
        }
        resetDismissedRecommendationIfNeeded(now: now)
        if activitySuggestion?.isValid(now: now) != true {
            activitySuggestion = nil
        }

        updateLocalRecommendationsIfNeeded(activities: activities, phase: phase, now: now)
        updatePlanOptions(activities: activities, phase: phase, now: now)
        if activePlan == nil, dismissedRecommendationWeekStart == startOfWeek(for: now) {
            recommendations = []
        }

        guard let activePlan else {
            currentWeek = nil
            scheduledWorkouts = []
            if activitySuggestion?.shouldSuppressLocalSuggestion != true {
                todaySuggestion = nil
            }
            persistState()
            return
        }

        // Offline active workouts/reminders come from the durable issued server state.
        // A recipe is never expanded locally into a replacement schedule.
        if let activitySuggestion, activitySuggestion.isValid(now: now) {
            todaySuggestion = activitySuggestion.todayTrainingSuggestion()
                ?? (activitySuggestion.shouldSuppressLocalSuggestion
                    ? nil
                    : Self.makeTodaySuggestion(plan: activePlan, week: currentWeek, readiness: readiness, calendar: calendar, now: now))
        } else {
            todaySuggestion = Self.makeTodaySuggestion(
                plan: activePlan,
                week: currentWeek,
                readiness: readiness,
                calendar: calendar,
                now: now
            )
        }
        persistState()
    }

    private func persistState() {
        guard accountContext == ActivityAccountBoundary.current else { return }
        defaults.set(AppLanguage.currentIdentifier, forKey: cacheLocaleKey)
        let state = TrainingPlanStateResponse(
            activePlan: activePlan,
            recommendations: recommendations,
            currentWeek: currentWeek,
            todaySuggestion: todaySuggestion,
            activitySuggestion: activitySuggestion,
            scheduledWorkouts: scheduledWorkouts
        )

        if let data = try? JSONEncoder().encode(authoritativeState ?? state) {
            defaults.set(data, forKey: stateCacheKey)
        }

        if let activePlan, let data = try? JSONEncoder().encode(activePlan) {
            defaults.set(data, forKey: activePlanKey)
        } else {
            defaults.removeObject(forKey: activePlanKey)
        }

        let intent = todaySuggestion?.suggestedSession.intent
        HomeWorkoutWidgetStore.publish(HomeWorkoutWidgetSnapshot(
            title: intent?.title ?? String(localized: "widget.fallback.title", table: "HomeWidget"),
            detail: intent?.detail ?? String(localized: "widget.fallback.detail", table: "HomeWidget"),
            systemImageName: intent?.systemImage ?? "figure.run"
        ))
    }

    private func persistDismissedWeek() {
        if let dismissedRecommendationWeekStart,
           let data = try? JSONEncoder().encode(dismissedRecommendationWeekStart) {
            defaults.set(data, forKey: dismissedWeekKey)
        } else {
            defaults.removeObject(forKey: dismissedWeekKey)
        }
    }

    private func persistReadinessSignature() {
        if let lastSubmittedReadinessSignature {
            defaults.set(lastSubmittedReadinessSignature, forKey: readinessSyncKey)
        } else {
            defaults.removeObject(forKey: readinessSyncKey)
        }
    }

    private func refreshPlanRecommendations(activities: [SavedActivity], phase: MotivationPhase, now: Date) {
        recommendationRefreshTask?.cancel()
        isRefreshingPlanRecommendations = true
        recommendationRefreshTask = accountTask { [self] in
            do {
                let response = try await api.fetchPlanRecommendations()
                try Task.checkCancellation()
                recommendations = recommendationsForCurrentPlan(response.recommendations)
                cachePlanRecommendations(response)
                persistState()
            } catch is CancellationError { return }
            catch {
                ActivityDiagnosticLog.error(.sync, "Plan recommendations refresh failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            }
            isRefreshingPlanRecommendations = false
        }
    }

    /// Last-good snapshots remain useful offline. Only a successful response replaces them,
    /// including an authoritative empty catalog. Scope/generation guards reject obsolete work.
    func refreshPublicPlanCatalog() {
        catalogRefreshTask?.cancel()
        catalogLoadGeneration &+= 1
        let generation = catalogLoadGeneration
        let owner = accountContext.owner
        let locale = AppLanguage.currentIdentifier
        let scope = owner + ":" + locale
        if publicCatalogScope != scope {
            publicCatalog = nil
            planOptions = []
            publicCatalogScope = scope
        }
        planCatalogLoadFailed = false
        isRefreshingPlanCatalog = true
        catalogRefreshTask = accountTask { [self] in
            @MainActor func isCurrent() -> Bool {
                !Task.isCancelled && generation == catalogLoadGeneration && owner == accountContext.owner && locale == AppLanguage.currentIdentifier
            }
            if publicCatalog == nil, let cached = await PublicPlanCatalogCache.shared.load(owner: owner, locale: locale), isCurrent() {
                publicCatalog = cached
                updatePlanOptions(activities: [], phase: .firstSession, now: Date())
            }
            do {
                let response = try await api.fetchPublicPlanCatalog()
                guard isCurrent() else { return }
                try response.validate(locale: locale)
                publicCatalog = response
                updatePlanOptions(activities: [], phase: .firstSession, now: Date())
                await PublicPlanCatalogCache.shared.save(response, owner: owner, locale: locale)
                guard isCurrent() else { return }
            } catch is CancellationError { return }
            catch {
                guard isCurrent() else { return }
                planCatalogLoadFailed = true
                ActivityDiagnosticLog.error(.sync, "Public plan catalog refresh failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            }
            guard isCurrent() else { return }
            isRefreshingPlanCatalog = false
        }
    }

    private func cachedPlanRecommendations(now: Date) -> [TrainingPlanRecommendation] {
        guard defaults.string(forKey: cacheLocaleKey) == AppLanguage.currentIdentifier else { return [] }
        guard let response = Self.decode(
            PlanRecommendationsResponse.self,
            from: defaults.data(forKey: recommendationCacheKey)
        ) else { return [] }
        return recommendationsForCurrentPlan(response.recommendations)
    }

    private func recommendationsForCurrentPlan(
        _ recommendations: [TrainingPlanRecommendation]
    ) -> [TrainingPlanRecommendation] {
        guard let activeTemplateID = activePlan?.templateID else { return recommendations }
        return recommendations.filter { $0.template.id != activeTemplateID }
    }

    private func cachePlanRecommendations(_ response: PlanRecommendationsResponse) {
        if let data = try? JSONEncoder().encode(response) {
            defaults.set(data, forKey: recommendationCacheKey)
        }
    }

    private func updatePlanOptions(activities: [SavedActivity], phase: MotivationPhase, now: Date) {
        guard publicCatalogScope == accountContext.owner + ":" + AppLanguage.currentIdentifier else { planOptions = []; return }
        planOptions = recommendationsForCurrentPlan(publicCatalog?.recommendations ?? [])
    }

    private func updateLocalRecommendationsIfNeeded(activities: [SavedActivity], phase: MotivationPhase, now: Date, persist: Bool = false) {
        guard activePlan == nil else { return }
        recommendations = dismissedRecommendationWeekStart == startOfWeek(for: now) ? [] : cachedPlanRecommendations(now: now)
        if persist { persistState() }
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func readinessSignature(
        for readiness: DailyReadiness,
        calendar: Calendar,
        now: Date
    ) -> String {
        let components = calendar.dateComponents([.era, .year, .month, .day], from: now)
        return "\(components.era ?? 0)-\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)-\(readiness.rawValue)"
    }
}

private extension TrainingPlanStore {
    static func makeTodaySuggestion(plan: ActiveTrainingPlan, week: TrainingPlanWeekSnapshot?, readiness: DailyReadiness?, calendar: Calendar, now: Date) -> TodayTrainingSuggestion? {
        let accountCalendar = plan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar(timeZone: calendar.timeZone.identifier)
        let today = accountCalendar.startOfDay(for: now)
        let weekday = accountCalendar.component(.weekday, from: today)
        guard let baseWorkout = week?.scheduledWorkouts.first(where: { workout in
            guard !workout.isOptional else { return false }
            if let key = workout.scheduledDateKey,
               let scheduledDate = PlanningCalendarContext.logicalDate(key, calendar: accountCalendar) {
                return accountCalendar.isDate(scheduledDate, inSameDayAs: today)
            }
            if let scheduledDate = workout.scheduledDate {
                return accountCalendar.isDate(scheduledDate, inSameDayAs: today)
            }
            let label = workout.dayLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return accountCalendar.shortWeekdaySymbols.firstIndex {
                label.hasPrefix($0.lowercased()) || $0.lowercased().hasPrefix(label)
            } == weekday - 1
        }) else { return nil }
        let lowReadiness = readiness == .lowEnergy || readiness == .stressed
        let workout = lowReadiness ? adjustedWorkout(from: baseWorkout) : baseWorkout
        let detailPrefix = lowReadiness ? "Adjusted session" : "Planned session"
        let guideLine = lowReadiness
            ? "We kept the shape of the workout, but softened the stress so the plan stays usable."
            : workout.guideCue

        let suggestion = SuggestedSession(
            id: "plan-\(plan.templateID)-\(workout.id)",
            sport: .run,
            title: workout.title,
            durationLabel: workout.durationLabel,
            activityLabel: workout.kind.displayName,
            framing: workout.purpose,
            guideLine: guideLine,
            startLabel: "Start now",
            targetDistanceMeters: workout.targetCalories == nil ? workout.targetDistanceMeters : nil,
            targetDurationSeconds: workout.targetCalories == nil ? workout.durationSeconds : nil,
            targetCalories: workout.targetCalories,
            estimatedDistanceMeters: workout.targetCalories == nil ? nil : workout.targetDistanceMeters,
            estimatedDurationSeconds: workout.targetCalories == nil ? nil : workout.durationSeconds,
            allowsCalorieGoal: workout.kind == .easy || workout.kind == .recovery,
            plannedWorkoutID: workout.id,
            routeName: nil,
            workoutSteps: workout.sessionIntentSteps
        )

        return TodayTrainingSuggestion(
            title: workout.title,
            detail: "\(detailPrefix) • \(workout.durationLabel) • \(workout.effortLabel)",
            guideLine: guideLine,
            adjustmentLine: lowReadiness ? "Dialed back for today's readiness." : nil,
            suggestedSession: suggestion,
            workout: workout,
            stepSummary: workout.stepSummary
        )
    }

    static func adjustedWorkout(from workout: TrainingPlanWorkout) -> TrainingPlanWorkout {
        let shortenedDuration = max(12 * 60, Int(Double(workout.durationSeconds) * 0.7))
        let easyBlock = max(4 * 60, shortenedDuration - (8 * 60))
        let steps = [
            TrainingPlanWorkoutStep(
                id: "\(workout.id)-adjusted-warmup",
                kind: .warmup,
                label: "Warm up walk",
                durationSeconds: 4 * 60,
                detail: "Start easy and settle your breathing."
            ),
            TrainingPlanWorkoutStep(
                id: "\(workout.id)-adjusted-run",
                kind: .run,
                label: workout.kind == .walkRun ? "Easy walk-run" : "Easy running",
                durationSeconds: easyBlock,
                detail: "Keep the effort conversational."
            ),
            TrainingPlanWorkoutStep(
                id: "\(workout.id)-adjusted-cooldown",
                kind: .cooldown,
                label: "Cooldown walk",
                durationSeconds: 4 * 60,
                detail: "Finish still feeling in control."
            )
        ]

        return TrainingPlanWorkout(
            id: "\(workout.id)-adjusted",
            title: "Lighter \(workout.title)",
            kind: workout.kind == .walkRun ? .walkRun : .recovery,
            dayLabel: workout.dayLabel,
            summary: "A softer version of the scheduled workout.",
            purpose: "Protect consistency without turning today into a grind.",
            guideCue: "Today still counts. Keep it easy and bank the routine.",
            effortLabel: "Easy",
            durationSeconds: shortenedDuration,
            distanceLabel: nil,
            steps: steps,
            isOptional: workout.isOptional
        )
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        guard indices.contains(index) else { return nil }
        return self[index]
    }
}

enum AssistantCapability: String, CaseIterable, Codable, Identifiable {
    case discover
    case navigate
    case support
    case brainstorm
    case plan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .discover:
            String(localized: "Discover")
        case .navigate:
            String(localized: "Navigate")
        case .support:
            String(localized: "Support")
        case .brainstorm:
            String(localized: "Brainstorm")
        case .plan:
            String(localized: "Plan")
        }
    }

    var subtitle: String {
        switch self {
        case .discover:
            String(localized: "Learn what Plainstride can do for you.")
        case .navigate:
            String(localized: "Find the right tab, flow, or setting fast.")
        case .support:
            String(localized: "Get help with setup and stuck moments.")
        case .brainstorm:
#if OUTBOUND_ENABLE_SOCIAL
            String(localized: "Shape ideas for training and social loops.")
#else
            String(localized: "Shape ideas for training and motivation loops.")
#endif
        case .plan:
            String(localized: "Turn loose goals into a doable week.")
        }
    }

    var symbolName: String {
        switch self {
        case .discover:
            "sparkles"
        case .navigate:
            "location.north.line.fill"
        case .support:
            "lifepreserver.fill"
        case .brainstorm:
            "lightbulb.fill"
        case .plan:
            "calendar.badge.clock"
        }
    }
}

struct AssistantSuggestion: Identifiable, Hashable {
    let id: String
    let capability: AssistantCapability
    let title: String
    let prompt: String
}

enum AssistantDestinationID: String, Codable, Hashable, CaseIterable {
    case social
    case today
    case me
    case settings
    case appearance
    case settingsAppleMusic
    case settingsAppleHealth
    case guideSettings
    case activityHistory
}

struct AssistantDestinationDefinition: Hashable {
    let id: AssistantDestinationID
    let title: String
    let summary: String
    let defaultAnchorID: String?
}

/// The single catalog used for assistant navigation, product explanations, and discovery.
/// Adding a page requires metadata here plus a destination renderer at the app composition root.
enum AssistantDestinationRegistry {
    static let destinations: [AssistantDestinationDefinition] = [
        .init(id: .today, title: String(localized: "Today"), summary: String(localized: "See today's suggested workout, readiness, and quick start."), defaultAnchorID: "today.primary-action"),
        .init(id: .social, title: String(localized: "Social"), summary: String(localized: "Find connections, groups, invitations, and shared activities."), defaultAnchorID: nil),
        .init(id: .me, title: String(localized: "Me"), summary: String(localized: "Review your profile, progress, recent runs, and personal settings."), defaultAnchorID: nil),
        .init(id: .settings, title: String(localized: "Settings"), summary: String(localized: "Manage account, appearance, integrations, and app preferences."), defaultAnchorID: nil),
        .init(id: .appearance, title: String(localized: "Appearance"), summary: String(localized: "Change the app's appearance mode or color theme."), defaultAnchorID: nil),
        .init(id: .activityHistory, title: String(localized: "Activity history"), summary: String(localized: "Review completed and saved activities."), defaultAnchorID: "activity-history.content"),
        .init(id: .guideSettings, title: String(localized: "Live Guidance settings"), summary: String(localized: "Choose voice, coaching tone, and spoken update frequency."), defaultAnchorID: "guide-settings.content"),
        .init(id: .settingsAppleHealth, title: String(localized: "Apple Health"), summary: String(localized: "Manage Apple Health permissions and workout integration."), defaultAnchorID: "apple-health.content"),
        .init(id: .settingsAppleMusic, title: String(localized: "Apple Music"), summary: String(localized: "Learn where to connect and choose music for an activity."), defaultAnchorID: "apple-music.content")
    ]

    static func definition(for id: AssistantDestinationID) -> AssistantDestinationDefinition {
        destinations.first { $0.id == id }!
    }

    static var productContext: String {
        AssistantProductKnowledge.context + "\nAllowed navigation destinations:\n" + destinations.map { "\($0.id.rawValue) — \($0.title): \($0.summary)" }.joined(separator: "\n")
    }
}

struct AssistantNavigationTarget: Codable, Hashable, Identifiable {
    let destination: AssistantDestinationID
    let anchorID: String?

    init(destination: AssistantDestinationID, anchorID: String? = nil) {
        self.destination = destination
        self.anchorID = anchorID
    }

    var id: String { "\(destination.rawValue):\(anchorID ?? "")" }
    var definition: AssistantDestinationDefinition { AssistantDestinationRegistry.definition(for: destination) }

    static let settingsAppleMusic = Self(destination: .settingsAppleMusic)
    static let settingsAppleHealth = Self(destination: .settingsAppleHealth)
    static let guideSettings = Self(destination: .guideSettings)
    static let activityHistory = Self(destination: .activityHistory)


}

enum AssistantAuthor: String, Codable {
    case assistant
    case user
}

struct AssistantMessage: Identifiable, Codable, Equatable {
    let id: UUID
    let author: AssistantAuthor
    let text: String
    let createdAt: Date
    let capability: AssistantCapability?
    let navigationTarget: AssistantNavigationTarget?
    let isWelcome: Bool?

    init(
        id: UUID = UUID(),
        author: AssistantAuthor,
        text: String,
        createdAt: Date = Date(),
        capability: AssistantCapability? = nil,
        navigationTarget: AssistantNavigationTarget? = nil,
        isWelcome: Bool? = nil
    ) {
        self.id = id
        self.author = author
        self.text = text
        self.createdAt = createdAt
        self.capability = capability
        self.navigationTarget = navigationTarget
        self.isWelcome = isWelcome
    }
}

struct AssistantContext {
    let guideName: String
    let activityCount: Int?
    let weeklyDistanceKilometers: Double?
    let currentGoalSummary: String?
    let currentScreen: String?
    let isRecordingActive: Bool
    let timeZoneIdentifier: String
    let currentWorkoutID: String?
}

@MainActor
final class AppNavigationStore: ObservableObject {
    @Published var pendingAssistantTarget: AssistantNavigationTarget?
    @Published private(set) var highlightedAssistantAnchorID: String?
    @Published var pendingActivityIntent: SessionIntent?
    @Published private(set) var pendingActivityEvent: ActivityEventDTO?
    @Published var sharedDestinations: [SharedAppDestination] = []
    @Published var pendingLiveCheerPresentation: LiveCheerPresentationRequest?
    private(set) var pendingActivityEventStartImmediately = false
    private(set) var pendingActivityEventAttendanceMode: String?

    func open(_ target: AssistantNavigationTarget) {
        pendingAssistantTarget = target
        highlightedAssistantAnchorID = target.anchorID ?? target.definition.defaultAnchorID
    }

    func prepareActivity(intent: SessionIntent) {
        pendingActivityIntent = intent
    }

    func prepareActivityEvent(_ event: ActivityEventDTO, attendanceMode: String?, startImmediately: Bool = false) {
        pendingActivityEventStartImmediately = startImmediately
        pendingActivityEventAttendanceMode = attendanceMode
        pendingActivityEvent = event
    }

    func openSharedDestination(_ destination: SharedAppDestination) {
        sharedDestinations.append(destination)
    }

    func closeSharedDestination() {
        guard !sharedDestinations.isEmpty else { return }
        sharedDestinations.removeLast()
    }

    func closeAllSharedDestinations() {
        sharedDestinations.removeAll()
    }

    func presentLiveCheer(sessionID: String, entrySource: String) {
        pendingLiveCheerPresentation = LiveCheerPresentationRequest(sessionID: sessionID, entrySource: entrySource)
    }

    func consumeLiveCheerPresentation() {
        pendingLiveCheerPresentation = nil
    }

    func consumeStoredPreparedActivity(unitSystem: MeasurementUnitSystem) {
        guard let launch = PreparedActivityLaunchStore.consume() else { return }
        pendingActivityIntent = launch.sessionIntent(unitSystem: unitSystem)
    }

    func consume() {
        pendingAssistantTarget = nil
    }

    func clearHighlight(_ anchorID: String) {
        guard highlightedAssistantAnchorID == anchorID else { return }
        highlightedAssistantAnchorID = nil
    }

    func consumePreparedActivity() {
        pendingActivityIntent = nil
    }

    func consumePreparedActivityEvent() {
        pendingActivityEvent = nil
        pendingActivityEventAttendanceMode = nil
        pendingActivityEventStartImmediately = false
    }
}

enum SharedAppDestination: Identifiable {
    case weeklyStreakProgress
    case savedActivity(SavedActivity)
    case socialActivity(TogetherPostDTO)
    case plannedActivity(ActivityEventDTO, entrySource: String)
    case runnerProfile(TogetherPersonDTO, username: String?, connection: SocialConnectionDTO?, entrySource: String)

    var id: String {
        switch self {
        case .weeklyStreakProgress: "weekly_streak_progress"
        case .savedActivity(let activity): "saved_activity_\(activity.id)"
        case .socialActivity(let post): "social_activity_\(post.id)"
        case .plannedActivity(let event, _): "planned_activity_\(event.id)"
        case .runnerProfile(let person, _, _, _): "runner_profile_\(person.id)"
        }
    }
}

struct LiveCheerPresentationRequest: Identifiable, Equatable {
    let sessionID: String
    let entrySource: String

    var id: String { "\(entrySource):\(sessionID)" }
}

@MainActor
final class AssistantStore: ObservableObject {
    private static let logger = Logger(subsystem: "plainstride.outbound", category: "Assistant")

    @Published var draft = ""
    @Published private(set) var messages: [AssistantMessage]
    @Published private(set) var isResponding = false
    @Published private(set) var pendingCompanionConfirmation: CompanionConfirmationDTO?

    let suggestions: [AssistantSuggestion] = [
        AssistantSuggestion(
            id: "discover-best-parts",
            capability: .discover,
            title: String(localized: "What should I try first?"),
            prompt: String(localized: "I’m new here. What should I try first in Plainstride?")
        ),
        AssistantSuggestion(
            id: "support",
            capability: .support,
            title: String(localized: "assistant.assistant.suggestion.support", defaultValue: "Help me set up"),
            prompt: String(localized: "assistant.assistant.prompt.support", defaultValue: "Help me understand the main setup steps and where to fix things if something feels off.")
        ),
        AssistantSuggestion(
            id: "brainstorm",
            capability: .brainstorm,
            title: String(localized: "assistant.assistant.suggestion.brainstorm", defaultValue: "Brainstorm ideas"),
            prompt: String(localized: "assistant.assistant.prompt.brainstorm", defaultValue: "Help me brainstorm a few fresh ways to make my workouts more enjoyable and stay motivated. Tailor the ideas to my goals and recent activity, and ask what’s getting in my way if you need more context.")
        ),
        AssistantSuggestion(
            id: "plan",
            capability: .plan,
            title: String(localized: "assistant.assistant.suggestion.plan", defaultValue: "Plan my week"),
            prompt: String(localized: "assistant.assistant.prompt.plan", defaultValue: "Use what you know about my activity and help me make a simple plan for this week.")
        )
    ]

    private let defaults: UserDefaults
    private let messagesKey = "assistant_store_messages_v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = Self.decode([AssistantMessage].self, from: defaults.data(forKey: messagesKey)) ?? []
        self.messages = Self.refreshWelcome(in: stored)
        if messages != stored { persistMessages() }
    }

    func ensureSeedMessage() {
        guard messages.isEmpty else { return }
        messages = [Self.welcomeMessage()]
        persistMessages()
    }

    private static func welcomeMessage(id: UUID = UUID(), createdAt: Date = Date()) -> AssistantMessage {
        AssistantMessage(
            id: id,
            author: .assistant,
            text: String(localized: "assistant.welcome", defaultValue: "I can help with discovery, navigation, support, brainstorming, and simple planning."),
            createdAt: createdAt,
            capability: .discover,
            isWelcome: true
        )
    }

    static func refreshWelcome(in messages: [AssistantMessage]) -> [AssistantMessage] {
        guard let first = messages.first, first.author == .assistant,
              first.isWelcome == true || (first.capability == .discover && first.navigationTarget == nil)
        else { return messages }
        // Older versions always seeded an empty transcript with a discovery message
        // before any user turn. Update it without matching localized or private text.
        return [welcomeMessage(id: first.id, createdAt: first.createdAt)] + messages.dropFirst()
    }

    static func modelMessages(_ messages: [AssistantMessage]) -> [AssistantMessage] {
        messages.filter { $0.isWelcome != true }
    }

    func interpretPrompt(_ prompt: String, context: AssistantContext,
                         manualDraft: ManualWorkoutDraft? = nil,
                         unitSystem: MeasurementUnitSystem = .metric) async -> LocalAssistantInterpretResult {
        let formatter = ISO8601DateFormatter()
        let now = Date()
        let localDateFormatter = DateFormatter()
        localDateFormatter.calendar = Calendar(identifier: .gregorian)
        localDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        localDateFormatter.timeZone = TimeZone(identifier: context.timeZoneIdentifier) ?? .current
        localDateFormatter.dateFormat = "yyyy-MM-dd"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = localDateFormatter.timeZone
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let draftContext = manualDraft.map {
            "activity=\($0.activityType?.rawValue ?? "unknown"), minutes=\($0.durationMinutes.map(String.init) ?? "unknown"), meters=\($0.distanceMeters.map { String($0) } ?? "unknown"), startedAt=\(formatter.string(from: $0.startedAt)), indoor=\($0.isIndoor)"
        } ?? "none"
        return await LocalIntelligence.interpret(.init(
            prompt: prompt,
            context: """
            Current instant: \(formatter.string(from: now)); time zone: \(context.timeZoneIdentifier).
            Local calendar dates: today \(localDateFormatter.string(from: now)); yesterday \(localDateFormatter.string(from: yesterday)).
            App language: \(AppLanguage.currentIdentifier); measurement preference: \(unitSystem).
            Screen: \(context.currentScreen ?? "unknown"); recording active: \(context.isRecordingActive).
            Existing workout ID: \(context.currentWorkoutID ?? "none").
            Pending manual workout draft: \(draftContext).
            Allowed destinations (ID: description):
            \(AssistantDestinationRegistry.destinations.map { "\($0.id.rawValue): \($0.summary)" }.joined(separator: "\n"))
            """,
            messages: Self.modelMessages(messages).suffix(4).map {
                .init(role: $0.author == .user ? "user" : "assistant", text: String($0.text.prefix(400)))
            }
        ), manualDraft: manualDraft)
    }

    func reset(context: AssistantContext) {
        messages = []
        pendingCompanionConfirmation = nil
        persistMessages()
        ensureSeedMessage()
    }

    func decidePendingCompanionAction(
        accept: Bool,
        afterSuccessfulUpdate: (() async throws -> Void)? = nil
    ) async {
        guard let confirmation = pendingCompanionConfirmation else { return }
        do {
            let response = try await APIClient.shared.decideCompanionAction(id: confirmation.actionId, accept: accept)
            let didExecute = accept && response.action.status == "executed"
            if didExecute {
                try await afterSuccessfulUpdate?()
            }
            let text: String
            if didExecute {
                let summary = response.action.afterState?.summary ?? response.action.explanation
                text = String(localized: "Done — I updated today’s workout. \(summary)")
            } else if accept {
                text = String(localized: "I couldn’t apply that change, so your original workout is unchanged.")
            } else {
                text = String(localized: "Kept the original workout.")
            }
            messages.append(AssistantMessage(author: .assistant, text: text, capability: .plan))
            pendingCompanionConfirmation = nil
            persistMessages()
        } catch {
            Self.logger.error("Companion action decision failed category=\(ActivityDiagnosticLog.errorCategory(error), privacy: .public)")
            messages.append(AssistantMessage(author: .assistant, text: String(localized: "I couldn’t apply that change, so your original workout is unchanged."), capability: .plan))
            pendingCompanionConfirmation = nil
            persistMessages()
        }
    }

    func recordPreparedActivityCommand(
        transcript: String,
        intent: SessionIntent,
        context: AssistantContext
    ) {
        ensureSeedMessage()
        messages.append(
            AssistantMessage(
                author: .user,
                text: transcript,
                capability: .plan
            )
        )
        messages.append(
            AssistantMessage(
                author: .assistant,
                text: String(localized: "Opening \(intent.title) with the goal already set. Tap Start when you are ready."),
                capability: .plan
            )
        )
        persistMessages()
    }

    func recordFocusedActivityAdjustment(
        prompt: String,
        intent: SessionIntent,
        context: AssistantContext
    ) {
        ensureSeedMessage()
        messages.append(AssistantMessage(author: .user, text: prompt, capability: .plan))
        messages.append(
            AssistantMessage(
                author: .assistant,
                text: String(localized: "Done — I updated today’s workout to \(intent.summaryLabel). You can keep refining it or start when you’re ready."),
                capability: .plan
            )
        )
        persistMessages()
    }

    func recordManualWorkoutTurn(userText: String, assistantText: String) {
        messages.append(AssistantMessage(author: .user, text: userText, capability: .plan))
        messages.append(AssistantMessage(author: .assistant, text: assistantText, capability: .plan))
        persistMessages()
    }

    func recordManualWorkoutSaved(title: String) {
        messages.append(
            AssistantMessage(
                author: .assistant,
                text: String(localized: "Done — I logged \(title)."),
                capability: .plan
            )
        )
        persistMessages()
    }

    func sendInterpretedPrompt(
        _ prompt: String,
        interpretation: LocalAssistantInterpretation?,
        capability: AssistantCapability? = nil,
        context: AssistantContext
    ) async -> AssistantNavigationTarget? {
        ensureSeedMessage()
        let inferredCapability = capability ?? interpretation?.resolvedCapability ?? .discover
        let navigationTarget = interpretation?.navigationTarget
        messages.append(
            AssistantMessage(
                author: .user,
                text: prompt,
                capability: inferredCapability
            )
        )
        persistMessages()

        let replyText: String
        if let navigationTarget {
            replyText = Self.navigationReply(for: navigationTarget)
        } else {
            isResponding = true
            replyText = await makeReply(
                for: prompt,
                capability: inferredCapability,
                context: context,
                task: interpretation?.resolvedTask
            )
            isResponding = false
        }

        guard !Task.isCancelled else { return nil }
        messages.append(
            AssistantMessage(
                author: .assistant,
                text: replyText,
                capability: inferredCapability,
                navigationTarget: navigationTarget
            )
        )
        persistMessages()
        return navigationTarget
    }

    private func makeReply(
        for prompt: String,
        capability: AssistantCapability,
        context: AssistantContext,
        task: CompanionTask?
    ) async -> String {
        let effectiveTask: CompanionTask = context.isRecordingActive ? .liveGuidance : task ?? .productHelp
        if effectiveTask == .productHelp, let local = await LocalIntelligence.generateReply(
            prompt: prompt, capability: capability, context: context,
            messages: recentMessagesForAPI()
        ), !Self.isGenericFailureReply(local) { return local }
        let groundedPrompt = Self.groundedProductPrompt(prompt, capability: capability)
        do {
            let response = try await APIClient.shared.sendCompanionTurn(CompanionTurnRequestDTO(
                task: effectiveTask,
                surface: context.isRecordingActive ? .liveSession : .assistant,
                prompt: groundedPrompt,
                conversationKey: "ios-main-assistant-v2",
                recentMessages: recentMessagesForAPI().map {
                    CompanionPriorMessageDTO(role: $0.role, text: $0.text)
                },
                currentEntityIds: context.currentWorkoutID.map { [$0] } ?? [],
                clientCapabilities: ["action-confirmation", "memory-controls", "context-receipt"],
                isOffline: false,
                timeZoneIdentifier: context.timeZoneIdentifier,
                signals: []
            ))
            guard !Task.isCancelled else { return "" }
            pendingCompanionConfirmation = response.confirmationRequest
            let message = response.message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !message.isEmpty { return message }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return "" }
            Self.logger.warning("Companion turn unavailable; using legacy assistant fallback error_type=\(String(reflecting: type(of: error)), privacy: .public) code=\((error as NSError).code)")
        }
        do {
            let remote = try await APIClient.shared.chatWithAssistant(AssistantChatRequest(
                prompt: groundedPrompt,
                capability: capability.rawValue,
                context: AssistantChatAPIContext(
                    guideName: context.guideName,
                    activityCount: context.activityCount ?? 0,
                    weeklyDistanceKilometers: context.weeklyDistanceKilometers ?? 0,
                    currentGoalSummary: context.currentGoalSummary,
                    currentScreen: context.currentScreen,
                    isRecordingActive: context.isRecordingActive,
                    timeZoneIdentifier: context.timeZoneIdentifier
                ),
                messages: recentMessagesForAPI()
            ))
            guard !Task.isCancelled else { return "" }
            let message = remote.message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !message.isEmpty, !Self.isGenericFailureReply(message) {
                return message
            }
            Self.logger.warning("Assistant remote returned unusable message for capability \(capability.rawValue, privacy: .public).")
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return "" }
            Self.logger.error("Assistant remote request failed error_type=\(String(reflecting: type(of: error)), privacy: .public) code=\((error as NSError).code)")
        }

        if let generated = await LocalIntelligence.generateReply(
            prompt: prompt,
            capability: capability,
            context: context,
            messages: recentMessagesForAPI()
        ), !Self.isGenericFailureReply(generated) {
            return generated
        }

        return fallbackReply(for: prompt, capability: capability, context: context)
    }

    private func fallbackReply(
        for prompt: String,
        capability: AssistantCapability,
        context: AssistantContext
    ) -> String {
        switch capability {
        case .discover:
#if OUTBOUND_ENABLE_SOCIAL
            return String(localized: """
            Start with three loops: the motivation dashboard on Me, the orange activity button for a quick session, and Social for squad energy.

            If you want the best first experience, choose your companion style, try one suggested session, and save one activity so Plainstride has momentum to build on.
            """)
#else
            return String(localized: """
            Start with three loops: the motivation dashboard on Me, the orange activity button for a quick session, and your saved activity history.

            If you want the best first experience, choose your companion style, try one suggested session, and save one activity so Plainstride has momentum to build on.
            """)
#endif
        case .navigate:
#if OUTBOUND_ENABLE_SOCIAL
            return String(localized: """
            Here’s the fastest map:
            Me is where you check motivation, tune your companion, review activities, and open Settings.
            Social is for Groups, rivals, and lightweight community loops.
            The floating orange activity button starts or resumes a live session from either tab.

            If you tell me what you want to do, I can point to the exact screen.
            """)
#else
            return String(localized: """
            Here’s the fastest map:
            Me is where you check motivation, tune your companion, review activities, and open Settings.
            Activity history lives on Me, and the floating orange activity button starts or resumes a live session.

            If you tell me what you want to do, I can point to the exact screen.
            """)
#endif
        case .support:
            return String(localized: """
            The main support checkpoints are account setup, guide preferences, Apple Health or Music permissions, and making sure the start flow feels clear.

            If something feels broken, tell me the exact step and what you expected to happen. I’ll turn it into a short troubleshooting path instead of generic advice.
            """)
        case .brainstorm:
            return String(localized: "assistant.brainstorm.personal_ideas", defaultValue: """
            Here are a few ideas to try:

            Choose a route you’re curious about, pair an easy workout with a favorite playlist, or invite someone to join you. On a busy day, aim for a short, manageable session.

            What’s getting in your way most right now: boredom, time, or motivation?
            """)
        case .plan:
            var contextLines: [String] = []
            if let count = context.activityCount {
                contextLines.append(count == 0
                    ? String(localized: "You do not have saved activity yet, so the best plan is to create an easy first win.")
                    : String(localized: "You already have \(count) saved activities, so the plan can build on real momentum."))
            }
            if let goalLine = context.currentGoalSummary {
                contextLines.append(String(localized: "Current goal: \(goalLine)"))
            }
            let contextText = contextLines.joined(separator: "\n")

            return String(localized: """
            Here’s a simple starting plan.
            \(contextText)

            Try one light session, one slightly more intentional session, and one open-ended session you can start quickly from the orange activity button. Keep the week realistic enough that repeating it still feels possible.
            """)
        }
    }

    private func persistMessages() {
        guard let data = try? JSONEncoder().encode(messages) else { return }
        defaults.set(data, forKey: messagesKey)
    }

    private static func navigationReply(for target: AssistantNavigationTarget) -> String {
        String(localized: "Opening \(target.definition.title).")
    }

    private static func groundedProductPrompt(
        _ prompt: String,
        capability: AssistantCapability
    ) -> String {
        guard [.discover, .navigate, .support].contains(capability) else { return prompt }
        return """
        User request: \(prompt)

        Use this current Plainstride feature catalog as the source of truth. Do not invent pages or capabilities:
        \(AssistantDestinationRegistry.productContext)
        """
    }

    private func recentMessagesForAPI() -> [AssistantChatAPIPriorMessage] {
        Self.modelMessages(messages).suffix(10).map {
            AssistantChatAPIPriorMessage(
                role: $0.author == .user ? "user" : "assistant",
                text: $0.text,
                capability: $0.capability?.rawValue
            )
        }
    }

    private static func isGenericFailureReply(_ reply: String) -> Bool {
        let normalized = reply
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return normalized == "sorry, something went wrong. please try again."
            || normalized == "something went wrong. please try again."
            || normalized == "sorry, something went wrong."
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
