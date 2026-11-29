import SwiftUI
import StoreKit
import CoreLocation
import UIKit

struct MainTabView: View {
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var assistantStore: AssistantStore
    @EnvironmentObject private var activityFlowStore: ActivityFlowStore
    @EnvironmentObject private var appNavigationStore: AppNavigationStore
    @EnvironmentObject private var guideCatalog: GuideCatalogStore
    @EnvironmentObject private var dailyCheckInStore: DailyCheckInStore
    @EnvironmentObject private var onboardingStore: OnboardingStore
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @EnvironmentObject private var personalizationStore: PersonalizationStore
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    @EnvironmentObject private var socialStore: TogetherStore
    @EnvironmentObject private var healthAuthorizationStore: HealthAuthorizationStore
    @EnvironmentObject private var healthImportStore: HealthImportStore
    @EnvironmentObject private var stravaImportStore: StravaImportStore
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var connectivityStore: ConnectivityStore
    @EnvironmentObject private var workoutNotificationScheduler: WorkoutNotificationScheduler
    @EnvironmentObject private var workoutReminderPreferences: WorkoutReminderPreferences
    @EnvironmentObject private var phoneWorkoutCoordinator: PhoneWorkoutSessionCoordinator
    @StateObject private var locationManager = LocationManager(foregroundSource: .shared)
    @State private var reviewOpportunity: UUID?
    @State private var hasPreparedInitialLaunch = false
    @State private var activeLaunch: RecordLaunch?
    @State private var isActivityVisible = false
    @State private var activitySessionState: ActivitySessionPortalState = .idle
    @State private var activityElapsedSeconds = 0
    @State private var feedbackPage = "Today"
    @State private var selectedAppTab: SimplifiedAppTab = .today
    @State private var activityStartRequest = 0
    @State private var preActivityPhotoRequest = 0
    @State private var routeSelectionRequest = 0
    @State private var routeRemovalRequest = 0
    @State private var groupRunRequest = 0
    @State private var preActivityPhoto: UIImage?
    @State private var preActivityRoute: PreparedRoute?
    @State private var launchGoalMode: SessionGoalMode = .freestyle
    @State private var customizedTodayIntent: SessionIntent?
    @State private var isActivityFullscreenVisible = false
    @State private var isLocationSettingsPromptPresented = false
    @State private var didPresentLocationSettingsPromptThisSession = false
    @State private var isResolvingWorkoutReminder = false
    @State private var showsWorkoutReminderFailure = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if hasPreparedInitialLaunch {
                currentContent
                NotificationPermissionPrimerHost()
            } else {
                AppLaunchView()
            }
        }
        .environmentObject(locationManager)
        .background(Color(.systemGroupedBackground))
        .feedbackReporter(
            isShakeDisabled: activitySessionState != .idle || isActivityFullscreenVisible,
            currentPage: feedbackPage
        )
        .overlay(alignment: .top) {
            if !isActivityFullscreenVisible && (selectedAppTab != .today || !isActivityVisible) {
                GlobalConnectivityBanner()
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .overlay(alignment: .top) {
            if showsWorkoutReminderFailure {
                Text(String(localized: "workout.reminder.unavailable", defaultValue: "This workout is no longer available. Check Today for the current workout."))
                    .font(.body).padding(OutboundSpacing.standard)
                    .background(OutboundPalette.surface, in: RoundedRectangle(cornerRadius: OutboundRadius.card))
                    .padding(OutboundSpacing.screen)
            }
        }
        .task(id: showsWorkoutReminderFailure) {
            guard showsWorkoutReminderFailure else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }; showsWorkoutReminderFailure = false
        }
        .animation(.easeInOut(duration: 0.22), value: connectivityStore.isOffline)
        .animation(.easeInOut(duration: 0.22), value: activityStore.failedActivityCount)
        // First use belongs to OutboundApp's startup destination. This is the
        // sole presenter for reusable setup, with completion owned by Today.
        .fullScreenCover(isPresented: onboardingPresentation) {
            SimplifiedOnboardingFlow { prepareTodayLaunchForCurrentPlan() }
            .environmentObject(onboardingStore)
            .environmentObject(personalizationStore)
            .environmentObject(trainingPlanStore)
            .environmentObject(healthAuthorizationStore)
            .environmentObject(healthImportStore)
            .environmentObject(measurementPreferences)
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: $healthImportStore.isReviewPresented) {
            HealthWorkoutImportView()
                .environmentObject(activityStore)
                .environmentObject(healthImportStore)
                .environmentObject(measurementPreferences)
        }
        .sheet(isPresented: $stravaImportStore.isPresented) {
            StravaImportView()
                .environmentObject(activityStore)
                .environmentObject(stravaImportStore)
                .environmentObject(measurementPreferences)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { reviewOpportunity = nil }
        }
        .task(id: reviewOpportunity) { await requestReviewAfterPostSaveIfEligible() }
        .onAppear {
            phoneWorkoutCoordinator.bind(activityStore: activityStore)
            restoreInterruptedActivityIfNeeded()
            consumeStoredPreparedActivityIfNeeded()
            prepareTodayLaunchIfNeeded()
            hasPreparedInitialLaunch = true
#if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-OutboundScreenshotLiveRun") {
                presentActivity()
            }
#endif
#if DEBUG && targetEnvironment(simulator)
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-OutboundUITestSeedData"),
               let index = arguments.firstIndex(of: "-OutboundWorkoutReminderUITest"), index + 1 < arguments.count {
                workoutNotificationScheduler.queueWorkoutEditFixtureReminder(workoutID: arguments[index + 1],
                    stale: arguments.contains("-OutboundWorkoutReminderStaleUITest"))
            }
#endif
            handlePendingWorkoutReminder()
            requestAppLocationAccessIfNeeded()
        }
        .alert(
            String(localized: "record.location.permission.title", defaultValue: "Enable location"),
            isPresented: $isLocationSettingsPromptPresented
        ) {
            Button(String(localized: "record.location.permission.enable", defaultValue: "Enable location")) {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            Button(String(localized: "common.close", defaultValue: "Close"), role: .cancel) {}
        } message: {
            Text(String(
                localized: "record.location.permission.message",
                defaultValue: "Outdoor activities need location to map your route and record pace. Grant access to start, or turn it on in Settings if it was denied before."
            ))
        }
        .onChange(of: activitySessionState) { _, state in
            if state == .idle { checkForHealthWorkouts(presentWhenFound: false) }
        }
        .onChange(of: selectedAppTab) { _, tab in
            guard tab == SimplifiedAppTab.today else { return }
            guard activitySessionState == .idle else { return }
            prepareTodayLaunchIfNeeded()
            isActivityVisible = true
        }
        .onChange(of: defaultTodayIntent) { previousIntent, intent in
            guard selectedAppTab == SimplifiedAppTab.today else { return }
            // Review and post-save are recorder-idle too. Keep their owning
            // RecordView alive when saving refreshes today's recommendation.
            guard !activityFlowStore.hasUnfinishedSession, !isActivityFullscreenVisible else { return }
            let activeIntent = activeLaunch?.intent
            guard activeIntent == nil || activeIntent == previousIntent else { return }
            guard activeIntent != intent else { return }
            // A refreshed prescription is data for the retained setup, not a
            // new entry request. Keep its launch and presentation identity.
            activeLaunch = RecordLaunch(id: activeLaunch?.id ?? UUID(), intent: intent)
            isActivityVisible = true
        }
#if DEBUG && targetEnvironment(simulator)
        .task { TodayPrescriptionRefreshProbe.installIfRequested() }
        .onReceive(NotificationCenter.default.publisher(for: TodayPrescriptionRefreshProbe.notification)) { _ in
            guard ProcessInfo.processInfo.arguments.contains(TodayPrescriptionRefreshProbe.launchArgument) else { return }
            if ProcessInfo.processInfo.arguments.contains("-OutboundUITestRoutePlannerRefresh") {
                guideCatalog.setTheme(guideCatalog.selectedTheme == .ocean ? .victoryGold : .ocean)
            }
            // Mutate the same input as a real Today customization/refresh. The
            // normal defaultTodayIntent observer owns all reconciliation.
            let seconds = customizedTodayIntent?.targetDurationSeconds == 1_200 ? 1_800 : 1_200
            customizedTodayIntent = SessionIntent.freestyleRun.replacingGoal(
                .timeSeconds(seconds), unitSystem: measurementPreferences.unitSystem
            )
        }
#endif
        .onChange(of: onboardingStore.isPresented) { wasPresented, isPresented in
            if wasPresented, !isPresented {
                requestAppLocationAccessIfNeeded()
            }
            guard wasPresented, !isPresented else { return }
            checkForHealthWorkouts(presentWhenFound: false)
        }
        .onChange(of: activityStore.hasLoadedActivities) { _, hasLoaded in
            guard hasLoaded, !onboardingStore.isPresented else { return }
            checkForHealthWorkouts(presentWhenFound: false)
        }
        .onChange(of: appNavigationStore.pendingAssistantTarget) { _, target in
            guard target != nil, activitySessionState == .idle else { return }
            if isActivityVisible {
                isActivityVisible = false
            }
        }
        .onChange(of: appNavigationStore.pendingActivityIntent) { _, intent in
            guard let intent else { return }
            presentActivity(intent: intent)
            appNavigationStore.consumePreparedActivity()
        }
        .onChange(of: appNavigationStore.pendingActivityEvent?.id) { _, eventID in
            guard eventID != nil, let event = appNavigationStore.pendingActivityEvent else { return }
            let baseIntent = appNavigationStore.pendingActivityEventStartImmediately && event.kind != "adhoc"
                ? SessionIntent.freestyleRun : (personalTodayIntent ?? .freestyleRun)
            let intent = baseIntent.paired(
                with: event,
                attendanceMode: appNavigationStore.pendingActivityEventAttendanceMode
            )
            presentActivity(intent: intent, startImmediately: appNavigationStore.pendingActivityEventStartImmediately)
            appNavigationStore.consumePreparedActivityEvent()
        }
        .onChange(of: workoutNotificationScheduler.pendingReminder?.id) { _, _ in
            handlePendingWorkoutReminder()
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            locationManager.refreshForForeground()
            locationManager.requestForegroundLocationRefresh()
            presentLocationSettingsPromptIfNeeded()
            consumeStoredPreparedActivityIfNeeded()
            if activityStore.hasLoadedActivities, !onboardingStore.isPresented {
                checkForHealthWorkouts(presentWhenFound: false)
            }
        }
        .onChange(of: connectivityStore.isOffline) { wasOffline, isOffline in
            guard wasOffline, !isOffline else { return }
            Task { await activityStore.syncPendingActivitiesIfNeeded() }
        }
        .onChange(of: phoneWorkoutCoordinator.incomingWatchSession, initial: true) { _, session in
            guard let session else { return }
            selectedAppTab = .today
            presentActivity(intent: watchInitiatedIntent(session.identity))
        }
        .onReceive(locationManager.$authorizationStatus) { _ in
            presentLocationSettingsPromptIfNeeded()
        }
    }

    @MainActor
    private func requestReviewAfterPostSaveIfEligible() async {
        guard reviewOpportunity != nil else { return }
        // Allow the post-save surface to leave before requesting the native prompt.
        do { try await Task.sleep(for: .seconds(1)) }
        catch { return } // Cancellation is expected when the host disappears.
        guard !Task.isCancelled, scenePhase == .active,
              activitySessionState == .idle, !isActivityFullscreenVisible,
              !onboardingStore.isPresented,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: \.isKeyWindow),
              window.rootViewController?.presentedViewController == nil,
              AppReviewRequestPolicy.consumeEligibleRequest() else { return }
        requestReview()
        await analyticsManager?.track(.init(.appReviewRequested))
    }

    private func requestAppLocationAccessIfNeeded() {
        guard !onboardingStore.isPresented else { return }
        locationManager.refreshForForeground()
        locationManager.requestCurrentLocation()
        presentLocationSettingsPromptIfNeeded()
    }

    private func presentLocationSettingsPromptIfNeeded() {
        guard !onboardingStore.isPresented,
              !didPresentLocationSettingsPromptThisSession,
              locationManager.authorizationStatus == .denied
                || locationManager.authorizationStatus == .restricted
        else { return }
        didPresentLocationSettingsPromptThisSession = true
        isLocationSettingsPromptPresented = true
        Task {
            await analyticsManager?.track(.init(.featureExposed, properties: [
                .feature: .string("app_location_permission_prompt")
            ]))
        }
    }

    private func handlePendingWorkoutReminder() {
        guard !isResolvingWorkoutReminder, let reminder = workoutNotificationScheduler.pendingReminder else { return }
        selectedAppTab = .today
        isResolvingWorkoutReminder = true
        Task { @MainActor in
            defer {
                isResolvingWorkoutReminder = false
                if let next = workoutNotificationScheduler.pendingReminder, next.id != reminder.id { handlePendingWorkoutReminder() }
            }
            do {
                try await trainingPlanStore.refetchAfterWorkoutMutation()
                guard workoutNotificationScheduler.pendingReminder?.id == reminder.id else { return }
                guard Calendar.current.isDateInToday(reminder.date),
                      let envelope = trainingPlanStore.activitySuggestion, envelope.isValid(),
                      envelope.primary?.plannedWorkoutId == reminder.workoutID,
                      var session = envelope.todayTrainingSuggestion()?.suggestedSession else {
                    showUnavailableWorkoutReminder()
                    return
                }
                session.startedFromWorkoutReminder = true
#if DEBUG && targetEnvironment(simulator)
                writeWorkoutReminderFixtureProof(intent: session.intent)
#endif
                presentActivity(intent: session.intent)
                workoutNotificationScheduler.consumePendingReminder()
                await analyticsManager?.track(.init(.featureExposed, properties: [.feature: .string("workout_reminder_resolution"), .result: .string("resolved")]))
            } catch is CancellationError {
                // Keep a pending reminder available if its resolver task is canceled.
            } catch {
                ActivityDiagnosticLog.error(.sync, "operation=resolve_workout_reminder error=\(ActivityDiagnosticLog.errorCategory(error))")
                guard workoutNotificationScheduler.pendingReminder?.id == reminder.id else { return }
                showUnavailableWorkoutReminder()
            }
        }
    }

#if DEBUG && targetEnvironment(simulator)
    private func writeWorkoutReminderFixtureProof(intent: SessionIntent?) {
        guard ProcessInfo.processInfo.arguments.contains("-OutboundUITestSeedData"),
              ProcessInfo.processInfo.arguments.contains("-OutboundWorkoutReminderUITest") else { return }
        do {
            let data = try intent.map { try JSONEncoder().encode(SessionWorkoutRecoverySnapshot($0)) } ?? Data("{\"unavailable\":true}".utf8)
            let directory = URL(fileURLWithPath: "/tmp/outbound-direct-edit-ui", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("23-reminder-resolution.json"), options: .atomic)
        } catch {
            ActivityDiagnosticLog.error(.sync, "operation=write_synthetic_reminder_proof error=\(ActivityDiagnosticLog.errorCategory(error))")
        }
    }
#endif

    private func showUnavailableWorkoutReminder() {
        workoutNotificationScheduler.consumePendingReminder()
        showsWorkoutReminderFailure = true
#if DEBUG && targetEnvironment(simulator)
        writeWorkoutReminderFixtureProof(intent: nil)
#endif
        UIAccessibility.post(notification: .announcement,
            argument: String(localized: "workout.reminder.unavailable", defaultValue: "This workout is no longer available. Check Today for the current workout."))
        ActivityDiagnosticLog.notice(.lifecycle, "Workout reminder resolution unavailable result=return_to_today")
        Task { await analyticsManager?.track(.init(.featureExposed, properties: [.feature: .string("workout_reminder_resolution"), .result: .string("unavailable")])) }
    }

    private func checkForHealthWorkouts(presentWhenFound: Bool) {
        guard activitySessionState == .idle, !healthImportStore.isReviewPresented else { return }
        Task {
            await healthImportStore.checkForNewWorkouts(
                existingExternalIDs: activityStore.importedHealthExternalIDs,
                presentWhenFound: false
            )
            // Only our session UUID proves identity. Apple and other external
            // workouts remain available through the existing import review.
            let automatic = healthImportStore.importCandidates.filter {
                $0.plainstrideSessionUUID != nil
            }
            let imported = await activityStore.importHealthWorkouts(automatic)
            await activityStore.refreshPendingHealthRoutes()
            healthImportStore.finishImport(importedIDs: imported)
            if !automatic.isEmpty {
                await analyticsManager?.track(.init(.healthImportCompleted, properties: [
                    .sourceType: .string("apple_health"),
                    .result: .string(imported.isEmpty ? "failure" : "success"),
                    .selectionType: .string("automatic_watch"),
                    .countBucket: .string(ProductAnalyticsBucket.count(imported.count))
                ]))
            }
            healthImportStore.isReviewPresented = presentWhenFound && !healthImportStore.importCandidates.isEmpty
        }
    }

    private var onboardingPresentation: Binding<Bool> {
        Binding(
            get: {
                let isAppTestMode = (Bundle.main.object(forInfoDictionaryKey: "OutboundAppTestMode") as? String) == "YES"
#if DEBUG && targetEnvironment(simulator)
                let arguments = ProcessInfo.processInfo.arguments
                if arguments.contains("-OutboundUITestSeedData"), arguments.contains("-OutboundUITestLaunchControls") {
                    // Skip initial onboarding while allowing the real, explicitly
                    // requested reusable plan builder in launch-control fixtures.
                    return onboardingStore.isPresented
                }
#endif
                return onboardingStore.isPresented && !isAppTestMode
            },
            set: { onboardingStore.isPresented = $0 }
        )
    }

    @ViewBuilder
    private var currentContent: some View {
        SimplifiedAppShell(
            selection: $selectedAppTab,
            activitySessionState: activitySessionState,
            isActivityFullscreenVisible: isActivityFullscreenVisible,
            activityElapsedSeconds: activityElapsedSeconds,
            activeSport: activeLaunch?.intent?.sport,
            feedbackPage: $feedbackPage,
            customizedTodayIntent: $customizedTodayIntent,
            activityLaunchSurface: activityLaunchSurface,
            launchGoalMode: launchGoalMode,
            showsActivityOverflowMenu: isActivityVisible,
            preActivityPhoto: preActivityPhoto,
            preActivityRoute: preActivityRoute,
            onContextualStart: {
                reviewOpportunity = nil
                activityStartRequest += 1
            },
            onPreActivityPhotoAction: {
                preActivityPhotoRequest += 1
            },
            onRouteSelectionAction: {
                routeSelectionRequest += 1
            },
            onRouteRemovalAction: {
                routeRemovalRequest += 1
            },
            onGroupRunAction: {
                groupRunRequest += 1
            }
        ) { intent in
            presentActivity(intent: intent)
        }
    }

    private var activityLaunchSurface: AnyView {
        if let launch = activeLaunch {
            return AnyView(RecordView(
                launchID: launch.id,
                initialIntent: launch.intent,
                isVisible: isActivityVisible && selectedAppTab == .today,
                isEmbeddedInToday: true,
                startRequest: activityStartRequest,
                preActivityPhotoRequest: preActivityPhotoRequest,
                routeSelectionRequest: routeSelectionRequest,
                routeRemovalRequest: routeRemovalRequest,
                groupRunRequest: groupRunRequest,
                startImmediately: launch.startImmediately,
                onGoalModeChange: { launchGoalMode = $0 },
                onPlanBuilderRequested: {
                    onboardingStore.beginPlanBuilder(source: .plannedButton)
                },
                onPreActivityPhotoChange: { preActivityPhoto = $0 },
                onPreActivityRouteChange: { preActivityRoute = $0 },
                onPostSaveCompleted: { reviewOpportunity = UUID() },
                onCloseRequest: handleActivityClose,
                onSessionStateChange: { activitySessionState = $0 },
                onElapsedTimeChange: { activityElapsedSeconds = $0 },
                onLiveSurfaceVisibilityChange: { isVisible in
                    isActivityFullscreenVisible = isVisible
                    if isVisible {
                        selectedAppTab = .today
                        isActivityVisible = true
                    }
                }
            ))
        }
        return AnyView(EmptyView())
    }

    private func presentActivity(intent: SessionIntent? = nil, startImmediately: Bool = false) {
        reviewOpportunity = nil
        selectedAppTab = .today
        if activityFlowStore.hasUnfinishedSession {
            activityFlowStore.coordinator?.attachActivityEventIfRecording(intent?.activityEvent)
            if activeLaunch == nil {
                activeLaunch = RecordLaunch(intent: activityFlowStore.coordinator?.activeIntent ?? activityFlowStore.coordinator?.setup.plannedIntent)
            }
            isActivityVisible = true
            activityFlowStore.coordinator?.track(.init(.activityRecordingEntry, properties: [
                .entrySource: .string(startImmediately ? "group_activity" : "app"),
                .result: .string("reused_existing")
            ]))
            return
        }

        activeLaunch = RecordLaunch(intent: intent, startImmediately: startImmediately)
        preActivityRoute = intent?.preparedRoute
        activitySessionState = .idle
        activityElapsedSeconds = 0
        isActivityVisible = true
    }

    private func handleActivityClose(shouldKeepAlive: Bool) {
        guard !shouldKeepAlive else { return }
        isActivityFullscreenVisible = false
        activitySessionState = .idle
        activityElapsedSeconds = 0
        if selectedAppTab == .today {
            let intent = defaultTodayIntent
            activeLaunch = RecordLaunch(intent: intent)
            preActivityRoute = intent?.preparedRoute
            isActivityVisible = true
        } else {
            activeLaunch = nil
            preActivityRoute = nil
            isActivityVisible = false
        }
    }

    private var defaultTodayIntent: SessionIntent? {
#if DEBUG && targetEnvironment(simulator)
        // Isolate the opt-in probe from real account/plan startup refreshes.
        // Reconciliation still runs through the normal default intent observer.
        if ProcessInfo.processInfo.arguments.contains(TodayPrescriptionRefreshProbe.launchArgument),
           let customizedTodayIntent {
            return customizedTodayIntent
        }
#endif
        guard let event = joinedActivityEventToday else { return personalTodayIntent }
        return (personalTodayIntent ?? .freestyleRun).paired(with: event)
    }

    private var personalTodayIntent: SessionIntent? {
        let personalIntent: SessionIntent?
        if trainingPlanStore.activePlan == nil {
            personalIntent = nil
        } else if trainingPlanStore.shouldBlockPlannedLaunch {
            personalIntent = nil
        } else {
            personalIntent = customizedTodayIntent
                ?? currentCalibrationIntent
                ?? trainingPlanStore.todaySuggestion?.suggestedSession.intent
                ?? .freestyleRun
        }
        return personalIntent
    }

    private var joinedActivityEventToday: ActivityEventDTO? {
        socialStore.state.upcomingRuns.first { event in
            guard event.kind != "adhoc", event.closedAt == nil, event.currentUserGoing == true else { return false }
            return Calendar.current.isDateInToday(event.startsAt) || event.status == "active"
        }
    }

    private var currentCalibrationIntent: SessionIntent? {
        guard !trainingPlanStore.shouldSupersedeCalibration else {
            return nil
        }
        return personalizationStore.snapshot.currentCalibrationWorkout?.sessionIntent
    }

    private func prepareTodayLaunchIfNeeded() {
        guard selectedAppTab == .today, activeLaunch == nil else { return }
        let intent = defaultTodayIntent
        activeLaunch = RecordLaunch(intent: intent)
        preActivityRoute = intent?.preparedRoute
        if intent != nil || trainingPlanStore.activePlan != nil {
            launchGoalMode = .planned
        } else {
            let preferences = ActivityLaunchPreferenceStore(userID: AuthStore.currentUserId)
            launchGoalMode = preferences.draft(for: preferences.lastManualSport ?? .run).selectedMode
        }
        isActivityVisible = true
    }

    private func prepareTodayLaunchForCurrentPlan() {
        guard !activityFlowStore.hasUnfinishedSession else { return }
        selectedAppTab = .today
        customizedTodayIntent = nil
        let intent = defaultTodayIntent
        activeLaunch = RecordLaunch(intent: intent)
        preActivityRoute = intent?.preparedRoute
        launchGoalMode = trainingPlanStore.activePlan == nil ? .freestyle : .planned
        isActivityVisible = true
    }

    private func consumeStoredPreparedActivityIfNeeded() {
        guard activeLaunch == nil, activitySessionState == .idle else { return }
        appNavigationStore.consumeStoredPreparedActivity(unitSystem: measurementPreferences.unitSystem)
    }

    private func restoreInterruptedActivityIfNeeded() {
        guard activeLaunch == nil, let journal = ActiveSessionJournal.load() else { return }
        let intent = recoveredIntent(from: journal)
        activeLaunch = RecordLaunch(intent: intent)
        preActivityRoute = intent?.preparedRoute
        isActivityVisible = true
    }

    private func recoveredIntent(from journal: ActiveSessionJournal) -> SessionIntent? {
        if let recoveredRoute = ActiveRouteGuidanceJournal.load(
            recoverySeed: journal.routeGuidanceRecoverySeed
        )?.route {
            let activityType = recoveredRoute.activityType ?? journal.activityType
            let sport = SportType(activityType: activityType)
            return SessionIntent(
                id: "route-\(recoveredRoute.id)",
                sport: sport,
                title: recoveredRoute.name,
                detail: String(localized: "route.guidance.setup.detail", defaultValue: "Follow the selected route with on-device guidance"),
                guideLine: String(localized: "route.guidance.setup.companion", defaultValue: "Keep the route visible and follow it at your own pace."),
                startLabel: String(localized: "route.guidance.resume", defaultValue: "Resume Route Guidance"),
                routeName: recoveredRoute.name,
                preparedRoute: recoveredRoute,
                activityTypeOverride: activityType
            )
        }

        guard let activityType = journal.activityType, activityType != .running else { return nil }
        let sport = SportType(activityType: activityType)
        return SessionIntent(
            id: "recovered-\(sport.rawValue)",
            sport: sport,
            title: String(
                format: String(localized: "activity.recovered.title.format", defaultValue: "Recovered %@"),
                locale: .autoupdatingCurrent,
                sport.displayName.lowercased()
            ),
            detail: String(localized: "activity.recovered.detail", defaultValue: "Paused activity recovered on this device"),
            guideLine: String(localized: "activity.recovered.companion", defaultValue: "Resume when you are ready."),
            startLabel: String(localized: "common.resume", defaultValue: "Resume"),
            activityTypeOverride: activityType
        )
    }

    private func watchInitiatedIntent(_ identity: PlainstrideWorkoutIdentity) -> SessionIntent {
        let activityType = ActivityType(identity.activity)
        let sport = SportType(activityType: activityType)
        return SessionIntent(
            id: "watch-active-\(identity.activity.rawValue)",
            sport: sport,
            title: String(localized: "watch.phone.active_title", defaultValue: "Apple Watch workout"),
            detail: String(localized: "watch.phone.active_detail", defaultValue: "Recording from Apple Watch"),
            guideLine: String(localized: "watch.phone.active_guide", defaultValue: "Your watch is measuring the workout while Plainstride handles the live experience."),
            startLabel: String(localized: "common.resume", defaultValue: "Resume"),
            activityTypeOverride: activityType
        )
    }
}

@MainActor
private struct NotificationPermissionPrimerHost: View {
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var pushNotifications: PushNotificationCoordinator
    @EnvironmentObject private var workoutNotificationScheduler: WorkoutNotificationScheduler
    @EnvironmentObject private var workoutReminderPreferences: WorkoutReminderPreferences
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var trainingPlanStore: TrainingPlanStore
    @AppStorage("push_notification_permission_primer_seen_v1") private var hasSeenPrimer = false
    @State private var isPrimerPresented = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .alert(
                String(localized: "social.notifications.permission_primer_title", defaultValue: "Stay in the loop"),
                isPresented: $isPrimerPresented
            ) {
                Button(String(localized: "social.notifications.permission_enable", defaultValue: "Turn on notifications")) {
                    Task { await enableNotifications() }
                }
                Button(String(localized: "social.notifications.permission_not_now", defaultValue: "Not now"), role: .cancel) {
                    trackAction("not_now")
                }
            } message: {
                Text(String(localized: "social.notifications.permission_body", defaultValue: "Get connection requests, Group invitations, Cheers, comments, and activity updates as they happen."))
            }
            .task {
                let enabled = await pushNotifications.refreshAuthorizationStatus()
                if enabled, workoutReminderPreferences.needsInitialAuthorization {
                    _ = await enableWorkoutRemindersIfConfigured()
                    workoutReminderPreferences.markInitialAuthorizationHandled()
                    return
                }
                guard !enabled else { return }
                guard pushNotifications.authorizationStatus == .notDetermined,
                      !hasSeenPrimer
                else { return }

                hasSeenPrimer = true
                isPrimerPresented = true
                await analyticsManager?.track(.init(.pushNotificationPromptExposed, properties: [
                    .entrySource: .string("authenticated_entry"),
                ]))
            }
    }

    private func enableNotifications() async {
        trackAction("enable")
        let pushEnabled = await pushNotifications.requestAuthorization()
        await analyticsManager?.track(.init(.pushNotificationPermissionCompleted, properties: [
            .permission: .string("notifications"),
            .result: .string(pushEnabled ? "granted" : "denied"),
        ]))
        if workoutReminderPreferences.isEnabled {
            _ = await enableWorkoutRemindersIfConfigured()
            workoutReminderPreferences.markInitialAuthorizationHandled()
        }
    }

    private func enableWorkoutRemindersIfConfigured() async -> Bool {
        guard workoutReminderPreferences.isEnabled else { return false }
        return await workoutNotificationScheduler.requestPermissionAndEnable(
            preferences: workoutReminderPreferences,
            activities: activityStore.activities,
            workouts: trainingPlanStore.scheduledWorkouts
        )
    }

    private func trackAction(_ selection: String) {
        Task {
            await analyticsManager?.track(.init(.pushNotificationPromptActionSelected, properties: [
                .entrySource: .string("authenticated_entry"),
                .selectionType: .string(selection),
            ]))
        }
    }
}

private struct RecordLaunch: Identifiable {
    let id: UUID
    let intent: SessionIntent?
    let startImmediately: Bool

    init(id: UUID = UUID(), intent: SessionIntent?, startImmediately: Bool = false) {
        self.id = id
        self.intent = intent
        self.startImmediately = startImmediately
    }
}

enum ActivitySessionPortalState {
    case idle
    case active
    case paused

    init(recordingState: RecordingState) {
        switch recordingState {
        case .idle:
            self = .idle
        case .active:
            self = .active
        case .paused:
            self = .paused
        }
    }
}

private extension SportType {
    init?(trainingPlanSport: TrainingPlanSport) {
        switch trainingPlanSport {
        case .run: self = .run
        case .walk: self = .walk
        case .bike: self = .bike
        case .mixed: return nil
        case .strength: self = .strength
        case .mobility: self = .mobility
        }
    }
}

private extension ActivityType {
    init(_ activity: PlainstrideWorkoutActivity) {
        self = switch activity {
        case .running: .running
        case .walking: .walking
        case .cycling: .cycling
        case .hiking: .hiking
        case .swimming: .swimming
        case .strength: .strengthTraining
        case .mobility: .mobility
        }
    }
}

enum MotivationPhase {
    case firstSession
    case steady
    case comeback
    case momentum
    case completedToday
}

struct SuggestedSession: Identifiable, Codable, Hashable {
    let id: String
    let sport: SportType
    let title: String
    let durationLabel: String
    let activityLabel: String
    let framing: String
    let guideLine: String
    let startLabel: String
    let targetDistanceMeters: Double?
    let targetDurationSeconds: Int?
    let targetCalories: Int?
    let estimatedDistanceMeters: Double?
    let estimatedDurationSeconds: Int?
    let allowsCalorieGoal: Bool
    let plannedWorkoutID: String?
    let routeName: String?
    let workoutSteps: [SessionIntentStep]?
    let catalogWorkout: StandaloneWorkout?
    var effectiveWorkout: StandaloneWorkout? = nil
    var workoutEditID: String? = nil
    var workoutRevision: String? = nil
    var performedWorkoutReference: PerformedWorkoutReference? = nil
    var startedFromWorkoutReminder: Bool

    init(
        id: String,
        sport: SportType,
        title: String,
        durationLabel: String,
        activityLabel: String,
        framing: String,
        guideLine: String,
        startLabel: String,
        targetDistanceMeters: Double? = nil,
        targetDurationSeconds: Int? = nil,
        targetCalories: Int? = nil,
        estimatedDistanceMeters: Double? = nil,
        estimatedDurationSeconds: Int? = nil,
        allowsCalorieGoal: Bool = false,
        plannedWorkoutID: String? = nil,
        routeName: String? = nil,
        workoutSteps: [SessionIntentStep]? = nil,
        catalogWorkout: StandaloneWorkout? = nil,
        effectiveWorkout: StandaloneWorkout? = nil,
        workoutEditID: String? = nil,
        workoutRevision: String? = nil,
        performedWorkoutReference: PerformedWorkoutReference? = nil,
        startedFromWorkoutReminder: Bool = false
    ) {
        self.id = id
        self.sport = sport
        self.title = title
        self.durationLabel = durationLabel
        self.activityLabel = activityLabel
        self.framing = framing
        self.guideLine = guideLine
        self.startLabel = startLabel
        self.targetDistanceMeters = targetDistanceMeters
        self.targetDurationSeconds = targetDurationSeconds
        self.targetCalories = targetCalories
        self.estimatedDistanceMeters = estimatedDistanceMeters
        self.estimatedDurationSeconds = estimatedDurationSeconds
        self.allowsCalorieGoal = allowsCalorieGoal
        self.plannedWorkoutID = plannedWorkoutID
        self.routeName = routeName
        self.workoutSteps = workoutSteps
        self.catalogWorkout = catalogWorkout
        self.effectiveWorkout = effectiveWorkout
        self.workoutEditID = workoutEditID
        self.workoutRevision = workoutRevision
        self.performedWorkoutReference = performedWorkoutReference
        self.startedFromWorkoutReminder = startedFromWorkoutReminder
    }

    var intent: SessionIntent {
        if let catalogWorkout = effectiveWorkout ?? catalogWorkout {
            return SessionIntent(
                id: id, sport: sport, title: catalogWorkout.title, detail: catalogWorkout.detail,
                guideLine: catalogWorkout.guideLine, startLabel: catalogWorkout.startLabel,
                targetDistanceMeters: catalogWorkout.targetDistanceMeters,
                targetDurationSeconds: catalogWorkout.targetDistanceMeters == nil
                    ? catalogWorkout.targetDurationSeconds ?? catalogWorkout.steps.reduce(0) { $0 + $1.durationSeconds }
                    : nil,
                estimatedDurationSeconds: catalogWorkout.targetDistanceMeters.map { Int(($0 / 1000 * 420).rounded()) },
                allowsCalorieGoal: effectiveWorkout != nil ? allowsCalorieGoal : catalogWorkout.intent.allowsCalorieGoal,
                workoutSteps: catalogWorkout.steps, coachingTarget: catalogWorkout.coachingTarget,
                workoutReference: plannedWorkoutID.map { SessionWorkoutReference(source: "planned_workout", id: $0, version: nil, workoutEditId: workoutEditID, workoutRevision: workoutRevision, performedWorkoutReference: performedWorkoutReference) } ?? SessionWorkoutReference(source: "standalone_catalog", id: catalogWorkout.id, version: catalogWorkout.catalogVersion, workoutEditId: workoutEditID, workoutRevision: workoutRevision),
                workoutCues: catalogWorkout.guideInstructions.segments,
                startedFromWorkoutReminder: startedFromWorkoutReminder
            )
        }
        return SessionIntent(
            id: id,
            sport: sport,
            title: title,
            detail: "\(durationLabel) • \(activityLabel)",
            guideLine: guideLine,
            startLabel: startLabel,
            targetDistanceMeters: targetDistanceMeters,
            targetDurationSeconds: targetCalories == nil
                ? targetDurationSeconds ?? SessionIntentGoalParser.durationSeconds(from: durationLabel)
                : nil,
            targetCalories: targetCalories,
            estimatedDistanceMeters: estimatedDistanceMeters,
            estimatedDurationSeconds: estimatedDurationSeconds,
            allowsCalorieGoal: allowsCalorieGoal,
            routeName: routeName,
            workoutSteps: targetCalories == nil ? workoutSteps ?? [] : [],
            workoutReference: plannedWorkoutID.map {
                SessionWorkoutReference(source: "planned_workout", id: $0, version: nil, workoutEditId: workoutEditID, workoutRevision: workoutRevision, performedWorkoutReference: performedWorkoutReference)
            },
            startedFromWorkoutReminder: startedFromWorkoutReminder
        )
    }
}

struct FinishReflection: Equatable, Codable {
    let title: String
    let body: String
    let highlight: String
    let progressNote: String?
}

enum DailyMotivationEngine {
    // Ordinary rest days should not be framed as losing and restarting a rhythm.
    private static let comebackInterval: TimeInterval = 7 * 24 * 60 * 60

    static func finishReflection(
        summary: ActivitySummary,
        priorActivities: [SavedActivity],
        readiness: DailyReadiness?,
        intent: SessionIntent?,
        goalProgress: GoalProgressSnapshot?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> FinishReflection {
        let weekCount = activitiesThisWeek(activities: priorActivities, now: now, calendar: calendar) + 1
        let highlight = "\(summary.durationSecs.formatted()) completed"
        let progressNote = goalProgress?.guideLine

        if wasComeback(priorActivities: priorActivities, now: now) {
            return FinishReflection(
                title: "Fresh start secured.",
                body: "You came back without making it dramatic. That is how rhythm returns.",
                highlight: highlight,
                progressNote: progressNote
            )
        }

        switch readiness {
        case .lowEnergy:
            return FinishReflection(
                title: "Nice work.",
                body: "You showed up on a low-energy day. That matters more than making it perfect.",
                highlight: highlight,
                progressNote: progressNote
            )
        case .stressed:
            return FinishReflection(
                title: "Good reset.",
                body: "You gave a busy day somewhere to land. That still counts as real work.",
                highlight: highlight,
                progressNote: progressNote
            )
        default:
            break
        }

        if let intent, intent.id.contains("reset") || summary.durationSecs <= 10 * 60 {
            return FinishReflection(
                title: "Promise kept.",
                body: "You kept the session small and still followed through. Short sessions still count.",
                highlight: highlight,
                progressNote: progressNote
            )
        }

        if weekCount >= 2 {
            return FinishReflection(
                title: "Session logged.",
                body: "That is \(weekCount) activities this week. You are building consistency.",
                highlight: highlight,
                progressNote: progressNote
            )
        }

        return FinishReflection(
            title: "Nice work.",
            body: "You showed up and made the day real. Keep that feeling simple.",
            highlight: highlight,
            progressNote: progressNote
        )
    }

    static func phase(
        for activities: [SavedActivity],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> MotivationPhase {
        determinePhase(activities: activities, now: now, calendar: calendar)
    }

    private static func determinePhase(
        activities: [SavedActivity],
        now: Date,
        calendar: Calendar
    ) -> MotivationPhase {
        guard let latest = activities.max(by: { $0.startedAt < $1.startedAt }) else { return .firstSession }
        if calendar.isDate(latest.startedAt, inSameDayAs: now) {
            return .completedToday
        }
        if wasComeback(priorActivities: activities, now: now) {
            return .comeback
        }
        if activitiesThisWeek(activities: activities, now: now, calendar: calendar) >= 3 {
            return .momentum
        }
        return .steady
    }

    private static func activitiesThisWeek(
        activities: [SavedActivity],
        now: Date,
        calendar: Calendar
    ) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        return activities.filter { week.contains($0.startedAt) }.count
    }

    static func wasComeback(
        priorActivities: [SavedActivity],
        now: Date
    ) -> Bool {
        guard let latest = priorActivities.map(\.startedAt).max() else { return false }
        return now.timeIntervalSince(latest) >= comebackInterval
    }
}
