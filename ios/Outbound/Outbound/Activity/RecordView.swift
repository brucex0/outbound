import SwiftUI
import PhotosUI
import CoreLocation
import MapKit

struct RecordView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var activityFlowStore: ActivityFlowStore
    @EnvironmentObject var authStore: AuthStore
    @EnvironmentObject var activityStore: ActivityStore
    @EnvironmentObject var guideStore: GuideStore
    @EnvironmentObject var guideCatalog: GuideCatalogStore
    @EnvironmentObject var assistantStore: AssistantStore
    @EnvironmentObject var checkInStore: DailyCheckInStore
    @EnvironmentObject var goalStore: GoalStore
    @EnvironmentObject var musicStore: MusicStore
    @EnvironmentObject var recognitionStore: RecognitionStore
    @EnvironmentObject var measurementPreferences: MeasurementPreferences
    @EnvironmentObject var gearStore: GearStore
    @EnvironmentObject var liveShareStore: LiveShareStore
    @EnvironmentObject var liveGroupStore: LiveGroupStore
    @EnvironmentObject var safetyContactStore: SafetyContactStore
    @EnvironmentObject var onboardingStore: OnboardingStore
    @EnvironmentObject var personalizationStore: PersonalizationStore
    @EnvironmentObject var trainingPlanStore: TrainingPlanStore
    @EnvironmentObject var socialStore: TogetherStore
    @EnvironmentObject var connectivityStore: ConnectivityStore
    @EnvironmentObject var communityRouteStore: CommunityRouteStore
    @EnvironmentObject var weatherStore: SituationalWeatherStore
    @EnvironmentObject var tooltipCoordinator: TooltipCoordinator
    @EnvironmentObject var phoneWorkoutCoordinator: PhoneWorkoutSessionCoordinator
    @AppStorage("preferred_session_page_v1") private var preferredSessionPageRawValue = SessionPage.map.rawValue
    @AppStorage("voice_guide_enabled_v1") private var isVoiceGuideEnabled = true
    @AppStorage("ai_coach_enabled_v1") private var isAICoachEnabled = true
    @AppStorage("auto_stop_at_goal_enabled_v1") private var autoStopAtGoalEnabled = false
    @AppStorage("watch.startWatchApp") private var startWatchApp = true
    private let launchID: UUID
    private let initialIntent: SessionIntent?
    let isVisible: Bool
    private let isEmbeddedInToday: Bool
    private let startImmediately: Bool
    private let onLocationPermissionRequired: (() -> Void)?
    private let onPlanBuilderRequested: (() -> Void)?
    private let onPostSaveCompleted: (() -> Void)?
    private let onCloseRequest: ((Bool) -> Void)?
    private let onLiveSurfaceVisibilityChange: ((Bool) -> Void)?

    init(
        launchID: UUID,
        initialIntent: SessionIntent? = nil,
        isVisible: Bool = true,
        isEmbeddedInToday: Bool = false,
        startImmediately: Bool = false,
        onLocationPermissionRequired: (() -> Void)? = nil,
        onPlanBuilderRequested: (() -> Void)? = nil,
        onPostSaveCompleted: (() -> Void)? = nil,
        onCloseRequest: ((Bool) -> Void)? = nil,
        onLiveSurfaceVisibilityChange: ((Bool) -> Void)? = nil
    ) {
        self.launchID = launchID
        self.initialIntent = initialIntent
        self.isVisible = isVisible
        self.isEmbeddedInToday = isEmbeddedInToday
        self.startImmediately = startImmediately
        self.onLocationPermissionRequired = onLocationPermissionRequired
        self.onPlanBuilderRequested = onPlanBuilderRequested
        self.onPostSaveCompleted = onPostSaveCompleted
        self.onCloseRequest = onCloseRequest
        self.onLiveSurfaceVisibilityChange = onLiveSurfaceVisibilityChange
    }

    var body: some View {
        // Register the view's AppStorage dependencies for edits from settings/sync.
        let _ = (preferredSessionPageRawValue, isVoiceGuideEnabled, isAICoachEnabled,
                 autoStopAtGoalEnabled, startWatchApp)
        ActivityFlowView(
            owner: activityFlowStore,
            launchID: launchID,
            initialIntent: initialIntent,
            dependencies: ActivityFlowDependencies(
                authStore: authStore,
                activityStore: activityStore,
                guideStore: guideStore,
                guideCatalog: guideCatalog,
                assistantStore: assistantStore,
                checkInStore: checkInStore,
                goalStore: goalStore,
                musicStore: musicStore,
                recognitionStore: recognitionStore,
                measurementPreferences: measurementPreferences,
                gearStore: gearStore,
                liveShareStore: liveShareStore,
                liveGroupStore: liveGroupStore,
                safetyContactStore: safetyContactStore,
                onboardingStore: onboardingStore,
                personalizationStore: personalizationStore,
                trainingPlanStore: trainingPlanStore,
                socialStore: socialStore,
                connectivityStore: connectivityStore,
                communityRouteStore: communityRouteStore,
                weatherStore: weatherStore,
                tooltipCoordinator: tooltipCoordinator,
                phoneWorkoutCoordinator: phoneWorkoutCoordinator
            ),
            preferences: flowPreferences,
            host: ActivityFlowHost(
                isVisible: isVisible,
                isEmbeddedInToday: isEmbeddedInToday,
                startImmediately: startImmediately,
                onLocationPermissionRequired: onLocationPermissionRequired,
                onPlanBuilderRequested: onPlanBuilderRequested,
                onPostSaveCompleted: onPostSaveCompleted,
                onCloseRequest: onCloseRequest,
                onLiveSurfaceVisibilityChange: onLiveSurfaceVisibilityChange
            ),
            reduceMotion: reduceMotion,
            analyticsManager: analyticsManager
        )
    }

    private var flowPreferences: ActivityFlowPreferences {
        let preferences = ActivityFlowPreferences(
            preferredSessionPageRawValue: ActivityFlowPreferences.persisted(key: "preferred_session_page_v1", defaultValue: SessionPage.map.rawValue),
            isVoiceGuideEnabled: ActivityFlowPreferences.persisted(key: "voice_guide_enabled_v1", defaultValue: true),
            isAICoachEnabled: ActivityFlowPreferences.persisted(key: "ai_coach_enabled_v1", defaultValue: true),
            autoStopAtGoalEnabled: ActivityFlowPreferences.persisted(key: "auto_stop_at_goal_enabled_v1", defaultValue: false),
            startWatchApp: ActivityFlowPreferences.persisted(key: "watch.startWatchApp", defaultValue: true)
        )
        return preferences
    }
}
