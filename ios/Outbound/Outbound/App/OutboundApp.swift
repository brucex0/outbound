import Combine
import OSLog
import SwiftUI

@main
struct OutboundApp: App {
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
    @StateObject private var togetherStore = TogetherStore()
    @StateObject private var groupStore = GroupStore()
    @StateObject private var cycleAwareStore = CycleAwareStore()
    @StateObject private var situationalWeatherStore = SituationalWeatherStore()
    @StateObject private var connectivityStore = ConnectivityStore()
    @StateObject private var appearancePreferences = AppearancePreferences()
    @StateObject private var pushNotifications = PushNotificationCoordinator.shared
    @StateObject private var workoutReminderPreferences = WorkoutReminderPreferences()
    @StateObject private var workoutNotificationScheduler = WorkoutNotificationScheduler.shared
    @StateObject private var communityRouteStore = CommunityRouteStore()
    @StateObject private var userPreferencesSyncStore = UserPreferencesSyncStore()
    @StateObject private var phoneWorkoutCoordinator = PhoneWorkoutSessionCoordinator.shared
    @StateObject private var tooltipCoordinator: TooltipCoordinator
    @State private var startupDestination: AppStartupDestination = .launching
    @State private var startupBeganAt = Date()
    @State private var hasTrackedInitialStartup = false
    @State private var isConsumingPendingInvite = false

    init() {
#if DEBUG && targetEnvironment(simulator)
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
        _recognitionStore = StateObject(wrappedValue: RecognitionStore(analyticsManager: manager))
        _tooltipCoordinator = StateObject(wrappedValue: TooltipCoordinator(analyticsManager: manager))
        Task { await manager.initialize() }
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .nutritionPresentationRoot()
                .tint(guideCatalogStore.selectedTheme.accentColor)
                .environment(\.outboundTheme, guideCatalogStore.selectedTheme)
                .environment(\.analyticsManager, analyticsManager)
                .environmentObject(appearancePreferences)
                .environmentObject(tooltipCoordinator)
                .preferredColorScheme(effectiveColorScheme)
                .task(id: authStore.user?.id) {
                    await analyticsManager.setUserId(userId: authStore.user?.id)
                    subscriptionStore.activate(userID: authStore.user?.id)
                    if !ProcessInfo.processInfo.arguments.contains("-OutboundDebugActivityRepository") {
                        activitySyncCoordinator.configure(activities: activityStore, planning: trainingPlanStore,
                            checkIn: dailyCheckInStore, connectivity: connectivityStore,
                            preferences: workoutReminderPreferences, scheduler: workoutNotificationScheduler,
                            goals: goalStore, personalization: personalizationStore)
                        await activitySyncCoordinator.activateAccount()
                    }
                }
                .onChange(of: authStore.user?.id, initial: true) { _, userID in
                    togetherStore.activate(userID: userID)
                    safetyContactStore.activate(userID: userID)
                    groupStore.activate(userID: authStore.isAuthenticated ? (userID ?? authStore.localSessionLabel) : nil)
                }
                .onChange(of: authStore.isAuthenticated, initial: true) { _, isAuthenticated in
                    if !isAuthenticated {
                        HomeWorkoutWidgetStore.clear()
                    }
                    togetherStore.activate(
                        userID: isAuthenticated
                            ? (authStore.user?.id ?? authStore.localSessionLabel)
                            : nil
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

    private var effectiveColorScheme: ColorScheme? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-OutboundDebugLiveCheerFollower")
            || arguments.contains("-OutboundDebugCommunityRoutes") {
            return .light
        }
        #endif
        return appearancePreferences.mode.colorScheme
    }

    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-OutboundDebugStretch") {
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
                switch startupDestination {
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
            handleIncomingURL(url)
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            guard let url = activity.webpageURL else { return }
            handleIncomingURL(url)
        }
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
                    LiveGroupInvitationInboxView(store: liveGroupStore) {
                        appNavigationStore.closeAllSharedDestinations()
                        appNavigationStore.open(AssistantNavigationTarget(destination: .today))
                    }
                }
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
                await consumePendingConnectionLinkIfPossible()
                if let userID = authStore.user?.id {
                    recognitionStore.activate(userID: userID)
                    socialRecognitionStore.activate(userID: userID)
                    AccountConfigurationStore.shared.analytics = analyticsManager
                    await userPreferencesSyncStore.start(
                        userID: userID,
                        measurementPreferences: measurementPreferences,
                        appearancePreferences: appearancePreferences,
                        guideCatalog: guideCatalogStore,
                        gearStore: gearStore,
                        musicStore: musicStore
                    )
                }
                await guideStore.syncIfNeeded()
                activitySyncCoordinator.requestSync()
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
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                HomeWorkoutWidgetStore.refreshTimeline()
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
        guard authStore.user != nil,
              let profile = try? await APIClient.shared.fetchTrainingProfile()
        else { return }
        onboardingStore.applyTrainingProfile(profile)
    }

    private func resolveStartupDestination() async {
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
            let decision = await onboardingStatusDecision(identity: identity)
            onboardingStore.prepareForAuthenticatedUser(
                identity: identity,
                authoritativeStatus: decision.status,
                failOpenOnUnknown: true
            )
            destination = onboardingStore.isPresented ? .onboarding : .main
            source = decision.source
        }

        startupDestination = destination
        trackInitialStartupIfNeeded(destination, source: source)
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

    private func handleIncomingURL(_ url: URL) {
        if authStore.handleOpenURL(url) { return }
        guard PlainstrideLinks.groupInviteToken(from: url) != nil
                || PlainstrideLinks.activityEventToken(from: url) != nil
                || PlainstrideLinks.connectionCode(from: url) != nil
                || PlainstrideLinks.referralCode(from: url) != nil else { return }
        UserDefaults.standard.set(url.absoluteString, forKey: "pending_plainstride_invite_v1")
        guard authStore.isAuthenticated, startupDestination == .main else { return }
        Task { await consumePendingInviteIfPossible() }
    }

    private func consumePendingConnectionLinkIfPossible() async {
        guard let rawURL = UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1"),
              let url = URL(string: rawURL),
              PlainstrideLinks.connectionCode(from: url) != nil else { return }
        await consumePendingInviteIfPossible()
    }

    private func consumePendingInviteIfPossible() async {
        guard !isConsumingPendingInvite,
              authStore.isAuthenticated,
              let rawURL = UserDefaults.standard.string(forKey: "pending_plainstride_invite_v1"),
              let url = URL(string: rawURL) else { return }
        isConsumingPendingInvite = true
        defer { isConsumingPendingInvite = false }
        if let token = PlainstrideLinks.groupInviteToken(from: url) {
            guard await groupStore.consumeInvite(token: token) else { return }
        } else if let token = PlainstrideLinks.activityEventToken(from: url) {
            do {
                let context = try await APIClient.shared.activityEventInvitationContext(token: token)
                if context.kind == "adhoc" {
                    // Opening/scanning only queues explicit consent.
                    liveGroupStore.pendingInvitation = LiveGroupInvitation(invite: token)
                } else {
                    guard await togetherStore.acceptActivityEventInvitation(token: token) else { return }
                }
            } catch {
                ActivityDiagnosticLog.error(.sync, "Activity invitation context failed error=\(ActivityDiagnosticLog.errorCategory(error))")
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
        UserDefaults.standard.removeObject(forKey: "pending_plainstride_invite_v1")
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

private struct AppLaunchView: View {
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

enum TrainingPlanSport: String, Codable, CaseIterable, Identifiable {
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

enum TrainingPlanFocus: String, Codable, CaseIterable, Identifiable {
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

struct TrainingPlanSource: Codable, Hashable {
    let name: String
    let license: String
    let attribution: String
    let url: String
    let importNotes: String
}

enum TrainingPlanWorkoutKind: String, Codable, Hashable {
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

enum TrainingPlanWorkoutStepKind: String, Codable, Hashable {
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

struct TrainingPlanWorkoutStep: Identifiable, Codable, Hashable {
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

struct TrainingPlanWorkout: Identifiable, Codable, Hashable {
    let id: String
    let scheduledDate: Date?
    var scheduledDateKey: String? = nil
    var logicalScheduledDate: Date? {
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

struct TrainingPlanWeek: Identifiable, Codable, Hashable {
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

struct TrainingPlanTemplate: Identifiable, Codable, Hashable {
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

    var localizedTitle: String {
        String(localized: String.LocalizationValue(titleKey))
    }
}

struct TrainingPlanRecommendation: Identifiable, Codable, Hashable {
    let id: String
    let template: TrainingPlanTemplate
    let durationWeeks: Int
    let sessionsPerWeek: Int
    let targetWeeklyMinutes: Int
    let longSessionMinutes: Int
    let rationale: String
    let tradeoff: String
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

    var isScheduledRestDay: Bool {
        if planAvailabilityAdvice != nil { return true }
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
        if !cachedRecommendations.isEmpty {
            recommendations = cachedRecommendations
        } else {
            recommendations = Self.makeRecommendations(
                activities: activities,
                phase: phase,
                calendar: calendar,
                now: now,
                excludingTemplateID: activePlan?.templateID
            )
        }
        persistState()
        refreshPlanRecommendations(activities: activities, phase: phase, now: now)
    }

    func acceptRecommendation(_ recommendation: TrainingPlanRecommendation, now: Date = Date()) {
        refreshTask?.cancel()
        recommendationRefreshTask?.cancel()
        isRefreshingPlanRecommendations = false
        activePlan = ActiveTrainingPlan(
            id: UUID().uuidString,
            templateID: recommendation.template.id,
            focus: recommendation.template.focus,
            sport: recommendation.template.sport,
            titleKey: recommendation.template.titleKey,
            subtitle: recommendation.template.subtitle,
            durationWeeks: recommendation.durationWeeks,
            sessionsPerWeek: recommendation.sessionsPerWeek,
            targetWeeklyMinutes: recommendation.targetWeeklyMinutes,
            longSessionMinutes: recommendation.longSessionMinutes,
            createdAt: now
        )
        applyLocalFallback(activities: lastActivities, readiness: lastReadiness, phase: lastPhase, now: now)

        refreshTask = accountTask { [self] in
            do {
                let state = try await api.createTrainingPlan(from: recommendation, readiness: lastReadiness)
                guard !Task.isCancelled else { return }
                try await checkpointAcceptedCommand(state)
                _ = try await commitServerState(state, now: now)
            } catch {
                guard !Task.isCancelled else { return }
                print("[TrainingPlanStore] active plan sync failed: \(error.localizedDescription)")
                persistState()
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

        if activePlan == nil, state.recommendations.isEmpty {
            updateLocalRecommendationsIfNeeded(activities: lastActivities, phase: lastPhase, now: now)
        } else {
            recommendations = state.recommendations
            if !state.recommendations.isEmpty {
                cachePlanRecommendations(
                    PlanRecommendationsResponse(
                        recommendations: state.recommendations,
                        source: "server",
                        generatedAt: now,
                        activePlanId: activePlan?.id,
                        catalogVersion: nil
                    )
                )
            }
        }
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

        currentWeek = Self.makeWeekSnapshot(plan: activePlan, activities: activities, calendar: calendar, now: now)
        scheduledWorkouts = Self.localReminderSchedule(
            plan: activePlan,
            week: currentWeek,
            calendar: calendar,
            now: now
        )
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

    private func refreshPlanRecommendations(
        activities: [SavedActivity],
        phase: MotivationPhase,
        now: Date
    ) {
        recommendationRefreshTask?.cancel()
        isRefreshingPlanRecommendations = true
        recommendationRefreshTask = accountTask { [self] in
            do {
                let response = try await api.fetchPlanRecommendations()
                guard !Task.isCancelled else { return }
                let serverRecommendations = recommendationsForCurrentPlan(response.recommendations)
                if !serverRecommendations.isEmpty {
                    recommendations = serverRecommendations
                    cachePlanRecommendations(response)
                    persistState()
                } else if recommendations.isEmpty {
                    recommendations = Self.makeRecommendations(
                        activities: activities,
                        phase: phase,
                        calendar: calendar,
                        now: now,
                        excludingTemplateID: activePlan?.templateID
                    )
                    persistState()
                }
                isRefreshingPlanRecommendations = false
            } catch {
                guard !Task.isCancelled else { return }
                print("[TrainingPlanStore] plan recommendations refresh failed: \(error.localizedDescription)")
                if recommendations.isEmpty {
                    recommendations = Self.makeRecommendations(
                        activities: activities,
                        phase: phase,
                        calendar: calendar,
                        now: now,
                        excludingTemplateID: activePlan?.templateID
                    )
                    persistState()
                }
                isRefreshingPlanRecommendations = false
            }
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

    private func updatePlanOptions(
        activities: [SavedActivity],
        phase: MotivationPhase,
        now: Date
    ) {
        planOptions = Self.makePlanOptions(
            activities: activities,
            phase: phase,
            calendar: calendar,
            now: now,
            excludingTemplateID: activePlan?.templateID
        )
    }

    private func updateLocalRecommendationsIfNeeded(
        activities: [SavedActivity],
        phase: MotivationPhase,
        now: Date,
        persist: Bool = false
    ) {
        guard activePlan == nil else { return }
        guard dismissedRecommendationWeekStart != startOfWeek(for: now) else {
            recommendations = []
            if persist { persistState() }
            return
        }

        let localRecommendations = Self.makeRecommendations(
            activities: activities,
            phase: phase,
            calendar: calendar,
            now: now
        )
        guard !localRecommendations.isEmpty else { return }

        recommendations = localRecommendations
        if persist {
            persistState()
        }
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
    struct RecentTrainingStats {
        let recentSessionCount: Int
        let recentDistanceKilometers: Double
        let weeklySessionAverage: Double
        let weeklyMinutesAverage: Double
        let longestSessionMinutes: Int
    }

    static let templates: [TrainingPlanTemplate] = TrainingPlanLibrary.templates
    static let templateLookup: [String: TrainingPlanTemplate] = Dictionary(
        uniqueKeysWithValues: templates.map { ($0.id, $0) }
    )
    static let publicPlanTemplateIDs: [String] = [
        "run-base-30-v1",
        "run-consistency-v1",
        "run-comeback-v1",
        "run-5k-v1",
        "run-10k-v1",
        "run-10mile-v1",
        "run-half-v1",
        "run-marathon-v1"
    ]

    static func makeRecommendations(
        activities: [SavedActivity],
        phase: MotivationPhase,
        calendar: Calendar,
        now: Date,
        excludingTemplateID: String? = nil
    ) -> [TrainingPlanRecommendation] {
        let stats = recentTrainingStats(activities: activities, calendar: calendar, now: now)
        var templateIDs = recommendedTemplateIDs(stats: stats, phase: phase)
        if let excludingTemplateID {
            templateIDs.removeAll { $0 == excludingTemplateID }
        }
        if templateIDs.isEmpty {
            templateIDs = templates.map(\.id).filter { $0 != excludingTemplateID }
        }
        return templateIDs.compactMap { templateID in
            guard let template = templateLookup[templateID] else { return nil }
            return makeRecommendation(template: template, stats: stats, phase: phase)
        }
    }

    static func makePlanOptions(
        activities: [SavedActivity],
        phase: MotivationPhase,
        calendar: Calendar,
        now: Date,
        excludingTemplateID: String? = nil
    ) -> [TrainingPlanRecommendation] {
        let stats = recentTrainingStats(activities: activities, calendar: calendar, now: now)
        return publicPlanTemplateIDs
            .filter { $0 != excludingTemplateID }
            .compactMap { templateID in
                guard let template = templateLookup[templateID] else { return nil }
                return makeRecommendation(template: template, stats: stats, phase: phase)
            }
    }

    static func recommendedTemplateIDs(stats: RecentTrainingStats, phase: MotivationPhase) -> [String] {
        switch phase {
        case .firstSession:
            return [
                "run-comeback-v1",
                "run-5k-v1",
                "run-consistency-v1",
                "run-base-30-v1"
            ]
        case .comeback:
            return [
                "run-comeback-v1",
                "run-consistency-v1",
                "run-5k-v1",
                "run-base-30-v1"
            ]
        case .momentum:
            if stats.recentDistanceKilometers >= 65 || stats.longestSessionMinutes >= 85 || stats.weeklySessionAverage >= 4.5 {
                return [
                    "run-marathon-v1",
                    "run-half-v1",
                    "run-10mile-v1",
                    "run-10k-v1",
                    "run-base-30-v1"
                ]
            } else if stats.recentDistanceKilometers >= 35 || stats.longestSessionMinutes >= 55 || stats.weeklySessionAverage >= 3 {
                return [
                    "run-10k-v1",
                    "run-10mile-v1",
                    "run-half-v1",
                    "run-base-30-v1",
                    "run-5k-v1"
                ]
            } else {
                return [
                    "run-5k-v1",
                    "run-consistency-v1",
                    "run-base-30-v1",
                    "run-comeback-v1",
                    "run-10k-v1"
                ]
            }
        case .steady, .completedToday:
            if stats.recentDistanceKilometers >= 60 || stats.longestSessionMinutes >= 80 || stats.weeklySessionAverage >= 4 {
                return [
                    "run-marathon-v1",
                    "run-10mile-v1",
                    "run-half-v1",
                    "run-10k-v1",
                    "run-base-30-v1"
                ]
            } else if stats.recentDistanceKilometers >= 28 || stats.longestSessionMinutes >= 45 || stats.weeklySessionAverage >= 2.5 {
                return [
                    "run-10k-v1",
                    "run-base-30-v1",
                    "run-half-v1",
                    "run-5k-v1",
                    "run-consistency-v1"
                ]
            } else {
                return [
                    "run-5k-v1",
                    "run-consistency-v1",
                    "run-base-30-v1",
                    "run-comeback-v1"
                ]
            }
        }
    }

    static func makeRecommendation(template: TrainingPlanTemplate, stats: RecentTrainingStats, phase: MotivationPhase) -> TrainingPlanRecommendation {
        let baselineSessions = max(1, Int(stats.weeklySessionAverage.rounded()))
        let baselineMinutes = max(20, Int(stats.weeklyMinutesAverage.rounded()))
        let suggestedSessions: Int

        switch template.focus {
        case .comeback:
            suggestedSessions = min(template.maxSessionsPerWeek, max(template.minSessionsPerWeek, baselineSessions <= 1 ? 2 : baselineSessions))
        case .consistency:
            suggestedSessions = min(template.maxSessionsPerWeek, max(template.minSessionsPerWeek, baselineSessions + (phase == .momentum ? 1 : 0)))
        case .fiveK, .tenK, .tenMile, .halfMarathon, .marathon:
            suggestedSessions = min(template.maxSessionsPerWeek, max(template.minSessionsPerWeek, baselineSessions))
        }

        let targetWeeklyMinutes = max(
            template.baseWeeklyMinutes,
            baselineMinutes + weeklyMinuteLift(for: template.focus, phase: phase)
        )
        let longSessionMinutes = min(
            max(template.baseLongSessionMinutes, stats.longestSessionMinutes + longMinuteLift(for: template.focus)),
            max(15, targetWeeklyMinutes - 10)
        )

        return TrainingPlanRecommendation(
            id: "\(template.id)-\(suggestedSessions)-\(targetWeeklyMinutes)",
            template: template,
            durationWeeks: template.defaultWeeks,
            sessionsPerWeek: suggestedSessions,
            targetWeeklyMinutes: targetWeeklyMinutes,
            longSessionMinutes: longSessionMinutes,
            rationale: rationale(for: template.focus, stats: stats, phase: phase, suggestedSessions: suggestedSessions),
            tradeoff: tradeoff(for: template.focus, sessionsPerWeek: suggestedSessions)
        )
    }

    static func makeWeekSnapshot(plan: ActiveTrainingPlan, activities: [SavedActivity], calendar: Calendar, now: Date) -> TrainingPlanWeekSnapshot {
        let calendar = plan.calendar?.calendar ?? PlanningCalendarContext.accountCalendar(timeZone: calendar.timeZone.identifier)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let planWeekStart = calendar.dateInterval(of: .weekOfYear, for: plan.createdAt)?.start ?? plan.createdAt
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? now
        let weekActivities = activities.filter { $0.startedAt >= weekStart && $0.startedAt < weekEnd }
        let completedSessions = weekActivities.count
        let completedMinutes = Int(ceil(Double(weekActivities.reduce(0) { $0 + $1.durationSecs }) / 60.0))
        let weekIndex = max(1, min(plan.durationWeeks, (calendar.dateComponents([.weekOfYear], from: planWeekStart, to: now).weekOfYear ?? 0) + 1))
        let scheduledWeek = templateLookup[plan.templateID]?.weeks[safe: weekIndex - 1]
        let targetSessions = scheduledWeek?.workouts.filter { !$0.isOptional }.count ?? plan.sessionsPerWeek
        let targetMinutes = scheduledWeek?.targetMinutes ?? plan.targetWeeklyMinutes
        let progressPercent = min(
            1,
            max(
                Double(completedSessions) / Double(max(1, targetSessions)),
                Double(completedMinutes) / Double(max(1, targetMinutes))
            )
        )

        return TrainingPlanWeekSnapshot(
            currentWeekIndex: weekIndex,
            totalWeeks: plan.durationWeeks,
            completedSessions: completedSessions,
            targetSessions: targetSessions,
            completedMinutes: completedMinutes,
            targetMinutes: targetMinutes,
            progressPercent: progressPercent,
            summaryLine: TrainingPlanWeekSnapshot.progressSummary(completedSessions: completedSessions, targetSessions: targetSessions, completedMinutes: completedMinutes, targetMinutes: targetMinutes),
            guideLine: guideLine(for: plan, completedSessions: completedSessions, completedMinutes: completedMinutes),
            focus: scheduledWeek?.focus ?? "Settle into the week",
            weekSummary: scheduledWeek?.summary ?? plan.subtitle,
            scheduledWorkouts: scheduledWeek?.workouts ?? [],
            notes: scheduledWeek?.notes ?? []
        )
    }

    static func localReminderSchedule(
        plan: ActiveTrainingPlan,
        week: TrainingPlanWeekSnapshot?,
        calendar: Calendar,
        now: Date
    ) -> [ScheduledWorkoutReminder] {
        guard let week, let template = templateLookup[plan.templateID] else { return [] }
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        var seenDays = Set<String>()
        var reminders: [ScheduledWorkoutReminder] = []
        for relativeWeek in 0...1 {
            let templateIndex = week.currentWeekIndex - 1 + relativeWeek
            guard templateIndex < min(plan.durationWeeks, template.weeks.count) else { continue }
            let reminderWeekStart = calendar.date(byAdding: .day, value: relativeWeek * 7, to: weekStart) ?? weekStart
            for workout in template.weeks[templateIndex].workouts {
                guard workout.durationSeconds > 0,
                      !workout.title.localizedCaseInsensitiveContains("rest"),
                      !workout.isOptional else { continue }
                let normalized = workout.dayLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let weekday = calendar.shortWeekdaySymbols.firstIndex {
                    normalized.hasPrefix($0.lowercased()) || $0.lowercased().hasPrefix(normalized)
                } ?? calendar.firstWeekday - 1
                let dayOffset = (weekday - (calendar.firstWeekday - 1) + 7) % 7
                let date = workout.scheduledDate
                    ?? calendar.date(byAdding: .day, value: dayOffset, to: reminderWeekStart)
                    ?? reminderWeekStart
                let dayKey = calendar.startOfDay(for: date).description
                guard seenDays.insert(dayKey).inserted else { continue }
                reminders.append(ScheduledWorkoutReminder(
                    id: "\(plan.id)-\(workout.id)-\(dayKey)",
                    workoutID: workout.id,
                    date: date,
                    title: workout.title,
                    durationSeconds: workout.durationSeconds,
                    sport: plan.sport,
                    source: "local_plan_cache"
                ))
            }
        }
        return reminders
    }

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

    static func recentTrainingStats(activities: [SavedActivity], calendar: Calendar, now: Date) -> RecentTrainingStats {
        let start = calendar.date(byAdding: .day, value: -28, to: now) ?? now
        let recentActivities = activities.filter { $0.startedAt >= start }
        let distanceKilometers = recentActivities.reduce(0.0) { $0 + $1.distanceM } / 1000
        let weeklyMinutesAverage = (Double(recentActivities.reduce(0) { $0 + $1.durationSecs }) / 60.0) / 4.0
        return RecentTrainingStats(
            recentSessionCount: recentActivities.count,
            recentDistanceKilometers: distanceKilometers,
            weeklySessionAverage: Double(recentActivities.count) / 4.0,
            weeklyMinutesAverage: weeklyMinutesAverage,
            longestSessionMinutes: recentActivities.map { Int(ceil(Double($0.durationSecs) / 60.0)) }.max() ?? 0
        )
    }

    static func weeklyMinuteLift(for focus: TrainingPlanFocus, phase: MotivationPhase) -> Int {
        switch focus {
        case .comeback: return 10
        case .consistency: return phase == .momentum ? 25 : 15
        case .fiveK: return 20
        case .tenK: return 30
        case .tenMile: return 40
        case .halfMarathon: return 50
        case .marathon: return 70
        }
    }

    static func longMinuteLift(for focus: TrainingPlanFocus) -> Int {
        switch focus {
        case .comeback: return 0
        case .consistency: return 5
        case .fiveK: return 8
        case .tenK: return 10
        case .tenMile: return 12
        case .halfMarathon: return 15
        case .marathon: return 20
        }
    }

    static func rationale(for focus: TrainingPlanFocus, stats: RecentTrainingStats, phase: MotivationPhase, suggestedSessions: Int) -> String {
        switch focus {
        case .comeback:
            return "You've had enough gap or variability that a softer re-entry will stick better than a harder block."
        case .consistency:
            return "You've shown enough movement to support a simple weekly rhythm of \(suggestedSessions) runs without adding too much pressure."
        case .fiveK:
            return stats.recentSessionCount < 6 ? "A 5K block is specific enough to feel motivating, but still realistic for your current base." : "You already have a base. A 5K block can sharpen it without needing a heavy schedule."
        case .tenK:
            return "Your recent volume suggests you can handle a steadier endurance block that points toward a 10K."
        case .tenMile:
            return "You've built enough baseline work that a longer endurance focus can be realistic if the week stays controlled."
        case .halfMarathon:
            return phase == .momentum ? "Your recent rhythm supports a half build, so long as the week keeps adapting around fatigue." : "You have enough baseline to start a half build, but the plan still needs to stay grounded in your current routine."
        case .marathon:
            return "Your recent long-run pattern is strong enough to consider a marathon build, with cutbacks and taper weeks protecting the risk."
        }
    }

    static func tradeoff(for focus: TrainingPlanFocus, sessionsPerWeek: Int) -> String {
        switch focus {
        case .comeback: return "Best for re-entry, but slower if you want fast progression."
        case .consistency: return "Best for habit, not race specificity."
        case .fiveK: return "\(sessionsPerWeek)x per week with one slightly more focused day."
        case .tenK: return "More steady work each week, but still manageable for a normal schedule."
        case .tenMile: return "Needs honest recovery and a real long-run slot."
        case .halfMarathon: return "A real endurance build with bigger long-run expectations."
        case .marathon: return "Highest commitment: long-run progression, fueling practice, and honest recovery matter."
        }
    }

    static func guideLine(for plan: ActiveTrainingPlan, completedSessions: Int, completedMinutes: Int) -> String {
        if completedSessions >= plan.sessionsPerWeek || completedMinutes >= plan.targetWeeklyMinutes {
            return "You covered this week's core work. Anything extra can stay easy."
        }

        let remainingSessions = max(0, plan.sessionsPerWeek - completedSessions)
        return remainingSessions <= 1
            ? "One more honest session would round out this week well."
            : "\(remainingSessions) more sessions would give this week the shape this plan is aiming for."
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

    init(
        id: UUID = UUID(),
        author: AssistantAuthor,
        text: String,
        createdAt: Date = Date(),
        capability: AssistantCapability? = nil,
        navigationTarget: AssistantNavigationTarget? = nil
    ) {
        self.id = id
        self.author = author
        self.text = text
        self.createdAt = createdAt
        self.capability = capability
        self.navigationTarget = navigationTarget
    }
}

struct AssistantContext {
    let guideName: String
    let activityCount: Int
    let weeklyDistanceKilometers: Double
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
    case savedActivity(SavedActivity)
    case socialActivity(TogetherPostDTO)
    case plannedActivity(ActivityEventDTO, entrySource: String)
    case runnerProfile(TogetherPersonDTO, username: String?, connection: SocialConnectionDTO?, entrySource: String)

    var id: String {
        switch self {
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
        self.messages = Self.decode([AssistantMessage].self, from: defaults.data(forKey: messagesKey)) ?? []
    }

    func ensureSeedMessage(context: AssistantContext) {
        let contextFormat = context.activityCount == 1
            ? String(localized: "assistant.welcome.context.single", defaultValue: "Your current companion is %@, you have %lld saved activity, and your week is at %.1f km.")
            : String(localized: "assistant.welcome.context", defaultValue: "Your current companion is %@, you have %lld saved activities, and your week is at %.1f km.")
        let welcome = String(localized: "assistant.welcome", defaultValue: "I can help with discovery, navigation, support, brainstorming, and simple planning.")
            + "\n\n" + String(format: contextFormat, locale: .autoupdatingCurrent,
                                context.guideName, context.activityCount, context.weeklyDistanceKilometers)
        if let first = messages.first, first.author == .assistant,
           first.text.hasPrefix("I can help with discovery, navigation, support, brainstorming, and simple planning.") {
            messages[0] = AssistantMessage(
                id: first.id,
                author: .assistant,
                text: welcome,
                createdAt: first.createdAt,
                capability: first.capability,
                navigationTarget: first.navigationTarget
            )
            persistMessages()
        }
        guard messages.isEmpty else { return }
        messages = [
            AssistantMessage(
                author: .assistant,
                text: welcome,
                capability: .discover
            )
        ]
        persistMessages()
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
            messages: messages.suffix(4).map { .init(role: $0.author == .user ? "user" : "assistant", text: String($0.text.prefix(400))) }
        ), manualDraft: manualDraft)
    }

    func reset(context: AssistantContext) {
        messages = []
        pendingCompanionConfirmation = nil
        persistMessages()
        ensureSeedMessage(context: context)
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
            Self.logger.error("Companion action decision failed: \(error.localizedDescription, privacy: .public)")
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
        ensureSeedMessage(context: context)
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
        ensureSeedMessage(context: context)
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
        ensureSeedMessage(context: context)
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
                conversationKey: "ios-main-assistant",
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
                    activityCount: context.activityCount,
                    weeklyDistanceKilometers: context.weeklyDistanceKilometers,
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
            let goalLine = context.currentGoalSummary ?? String(localized: "No active weekly goal yet.")
            let activityLine: String
            if context.activityCount == 0 {
                activityLine = String(localized: "You do not have saved activity yet, so the best plan is to create an easy first win.")
            } else {
                activityLine = String(localized: "You already have \(context.activityCount) saved activities, so the plan can build on real momentum.")
            }

            return String(localized: """
            Here’s a simple starting plan.
            \(activityLine)
            Current goal: \(goalLine)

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
        messages.suffix(10).map {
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
