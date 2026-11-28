import SwiftUI
import PhotosUI
import CoreLocation
import MapKit

struct ActivityFlowView: View {
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.outboundTheme) var theme
    @State var isGroupInviteSubmitting = false
    @FocusState var isMusicSearchFocused: Bool
    @FocusState var focusedCustomGoalKind: CustomGoalKind?
    @ObservedObject var model: ActivityFlowCoordinator
    let host: ActivityFlowHost
    let launchID: UUID
    let initialIntent: SessionIntent?
    // A value snapshot ensures external AppStorage edits invalidate this host.
    // Coordinator accessors read the persisted values live across view updates.
    let preferenceValues: [String]

    init(owner: ActivityFlowStore, launchID: UUID, initialIntent: SessionIntent?, dependencies: ActivityFlowDependencies, preferences: ActivityFlowPreferences, host: ActivityFlowHost, reduceMotion: Bool, analyticsManager: AnalyticsManager?) {
        self.host = host
        self.launchID = launchID
        self.initialIntent = initialIntent
        var values: [String] = []
        values.append(String(describing: preferences.preferredSessionPageRawValue.wrappedValue))
        values.append(String(describing: preferences.isVoiceGuideEnabled.wrappedValue))
        values.append(String(describing: preferences.isAICoachEnabled.wrappedValue))
        values.append(String(describing: preferences.autoPauseRunningEnabled.wrappedValue))
        values.append(String(describing: preferences.autoPauseCyclingEnabled.wrappedValue))
        values.append(String(describing: preferences.autoPauseWalkingEnabled.wrappedValue))
        values.append(String(describing: preferences.autoPauseHikingEnabled.wrappedValue))
        values.append(String(describing: preferences.autoStopAtGoalEnabled.wrappedValue))
        values.append(String(describing: preferences.startWatchApp.wrappedValue))
#if DEBUG
        values.append(String(describing: RouteTestModeStore.shared.isEnabled))
#endif
        preferenceValues = values
        _model = ObservedObject(wrappedValue: owner.resolve(initialIntent: initialIntent, dependencies: dependencies, preferences: preferences, host: host, reduceMotion: reduceMotion, analyticsManager: analyticsManager))
    }

    var body: some View {
        // Refresh host inputs synchronously before evaluating visibility and handlers.
        // These are external inputs, not published session state.
        model.host = host
        model.reduceMotion = reduceMotion
        return flowBody
            .startupUIStabilityDiagnostics("activity_flow")
            .background {
                StableSheetPresentationHost(presenter: model.routePlannerPresenter).frame(width: 0, height: 0)
                StableSheetPresentationHost(presenter: model.curatedWorkoutPresenter.sheet)
                    .frame(width: 0, height: 0)
            }
    }

    func binding<Value>(_ keyPath: ReferenceWritableKeyPath<ActivityFlowCoordinator, Value>) -> Binding<Value> {
        Binding(
            get: { model[keyPath: keyPath] },
            set: { model[keyPath: keyPath] = $0 }
        )
    }
}
