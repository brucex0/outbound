import CoreLocation
import Combine
import Foundation
import SwiftUI

/// One picker presentation's draft. Its presenter retains this object so a
/// native sheet-content rebuild cannot discard a choice or its preparation.
@MainActor
final class CommunityRouteSelectionDraft: ObservableObject, Identifiable {
    let id = UUID()
    let plannerPresenter: StableSheetPresenter
    private(set) var planner: LoopPlanningPresentation?
    private var accountObservation: AnyCancellable?

    @Published var routeMode = RouteSelectionMode.nearby

    /// One substantive route destination; the generator is constructed only on demand.
    func openRouteSelection(activity: ActivityType, distanceM: Double?, preferences: MeasurementPreferences, store: CommunityRouteStore, authStore: AuthStore, analytics: AnalyticsManager?, selectsForGarminExport: Bool = false, onCancel: @escaping () -> Void, onSelect: @escaping (PreparedRoute?) -> Void) {
        guard belongsToCurrentPresentation else { return }
        routeMode = usesLaunchPreferences ? ActivityLaunchPreferenceStore.routeSelectionMode : .nearby
        if routeMode == .generate { preparePlanner(activity: activity, distanceM: distanceM, preferences: preferences, store: store) }
        let presented = plannerPresenter.present(diagnosticName: "route_selection", fullScreen: true, onDismiss: {
            self.planner?.cancel(); self.planner = nil
            self.accountObservation = nil
        }) { dismiss in
            UnifiedRouteSelectionHost(draft: self, activity: activity, distanceM: distanceM,
                onSelect: { route in
                    dismiss(completion: { [weak self] in
                        guard self?.belongsToCurrentPresentation == true else { return }
                        onSelect(route?.preservingWorkoutContext())
                    })
                }, onCancel: { dismiss(completion: onCancel) })
                .environmentObject(store).environmentObject(authStore).environmentObject(preferences)
                .environment(\.analyticsManager, analytics)
                .environment(\.routeSelectionContext, RouteSelectionContext(updatesToday: usesLaunchPreferences, sharedFinderModes: usesLaunchPreferences && !selectsForGarminExport, defaultStart: defaultStart, selectsForGarminExport: selectsForGarminExport))
        }
        guard presented else { onCancel(); return }
        let openingMode = routeMode.rawValue
        Task { await analytics?.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("route_entry"), .selectionType: .string(openingMode)
        ])) }
        accountObservation = authStore.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.account != ActivityAccountBoundary.current else { return }
                self.selectedRoute = nil; self.cancel(); onCancel()
            }
        }
    }

    func selectMode(_ mode: RouteSelectionMode) {
        guard belongsToCurrentPresentation, routeMode != mode else { return }
        if routeMode == .generate { planner?.suspendRequests() }
        if mode == .generate { planner?.activateRequests() }
        routeMode = mode
        if usesLaunchPreferences { ActivityLaunchPreferenceStore.routeSelectionMode = mode }
    }

    func preparePlanner(activity: ActivityType, distanceM: Double?, preferences: MeasurementPreferences, store: CommunityRouteStore) {
        guard belongsToCurrentPresentation, planner == nil else { return }
        let sharedSelection = (usesLaunchPreferences ? ActivityLaunchPreferenceStore.selectedRoute : nil).flatMap {
            $0.activityType == nil || $0.activityType == activity ? $0 : nil
        }
        planner = LoopPlanningPresentation(activity: activity, distanceM: distanceM, units: preferences.unitSystem,
            initialSelection: selectedRoute ?? sharedSelection, initialStart: defaultStart,
            personalRoutes: { await store.plannerPersonalRoutes(matching: $0) },
            nearbyPersonalRoutes: { await store.plannerPersonalRoutes(matching: $0, nearby: true) })
        planner?.initialSavedRoutes = { store.locallyAvailableFinderSavedRoutes }
        planner?.savedRoutes = { try await store.finderSavedRoutes() }
        objectWillChange.send()
    }

    func openPlanner(activity: ActivityType, distanceM: Double?, preferences: MeasurementPreferences, store: CommunityRouteStore, authStore: AuthStore, analytics: AnalyticsManager?, onCancel: @escaping () -> Void = {}, onSelect: @escaping (PreparedRoute?) -> Void) {
        guard belongsToCurrentPresentation, planner == nil else { return }
        let sharedSelection = (usesLaunchPreferences ? ActivityLaunchPreferenceStore.selectedRoute : nil).flatMap {
            $0.activityType == nil || $0.activityType == activity ? $0 : nil
        }
        let opening = LoopPlanningPresentation(activity: activity, distanceM: distanceM, units: preferences.unitSystem, initialSelection: selectedRoute ?? sharedSelection, personalRoutes: { await store.plannerPersonalRoutes(matching: $0) },
            nearbyPersonalRoutes: { await store.plannerPersonalRoutes(matching: $0, nearby: true) })
        planner = opening
        let presented = plannerPresenter.present(diagnosticName: "loop_planner", fullScreen: true, onDismiss: {
            opening.cancel()
            if self.planner === opening { self.planner = nil }
            self.accountObservation = nil
        }) { dismiss in
            LoopPlannerHost(presentation: opening, onSelect: { route in
                dismiss(completion: { [weak self] in
                    guard self?.belongsToCurrentPresentation == true else { return }
                    onSelect(route)
                })
            }, onSavedSelection: { route in
                dismiss(completion: { [weak self] in
                    guard self?.belongsToCurrentPresentation == true else { return }; onSelect(route)
                })
            }, onCancel: { dismiss(completion: onCancel) }).environmentObject(store).environmentObject(authStore)
                .environmentObject(preferences).environment(\.analyticsManager, analytics)
                .environment(\.routeSelectionContext, RouteSelectionContext(updatesToday: usesLaunchPreferences, defaultStart: defaultStart))
        }
        guard presented else { opening.cancel(); planner = nil; return }
        // Retain account observation with the opening, including while UIKit
        // covers/removes its originating scene content. objectWillChange emits
        // before AuthStore commits its boundary, so check on the next actor turn.
        accountObservation = authStore.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.account != ActivityAccountBoundary.current else { return }
                self.selectedRoute = nil
                self.cancel()
            }
        }
    }
    private let usesLaunchPreferences: Bool
    private let defaultStart: LoopPlanningPlace?
    let initialSelection: PreparedRoute?
    @Published private(set) var selectedRoute: PreparedRoute?
    @Published private(set) var preparingRouteID: String?

    private let account = ActivityAccountBoundary.current
    private var isActive = true
    private var requestID: UUID?
    private var preparationTask: Task<Void, Never>?

    init(initialSelection: PreparedRoute?, presenter: StableSheetPresenter? = nil, usesLaunchPreferences: Bool = true, defaultStart: LoopPlanningPlace? = nil) {
        self.usesLaunchPreferences = usesLaunchPreferences
        self.defaultStart = defaultStart
        self.plannerPresenter = presenter ?? StableSheetPresenter()
        self.initialSelection = initialSelection
        selectedRoute = initialSelection
    }

    var belongsToCurrentPresentation: Bool {
        isActive && account == ActivityAccountBoundary.current
    }

    var canConfirm: Bool {
        belongsToCurrentPresentation && preparingRouteID == nil
            && (selectedRoute != nil || initialSelection != nil)
    }

    func toggleImportedRoute(_ route: PreparedRoute) {
        guard belongsToCurrentPresentation else { return }
        invalidatePreparation()
        selectedRoute = selectedRoute?.id == route.id ? nil : route
    }

    func chooseImportedRoute(_ route: PreparedRoute) {
        guard belongsToCurrentPresentation else { return }
        invalidatePreparation()
        selectedRoute = route
    }

    func toggleCommunityRoute(_ route: CommunityRoute, store: CommunityRouteStore) {
        guard belongsToCurrentPresentation else { return }
        let wasPreparing = preparingRouteID == route.id
        invalidatePreparation()
        if wasPreparing { return }
        if selectedRoute?.id == route.id {
            selectedRoute = nil
            return
        }
        // Local geometry is ready now; do not publish a false busy/disabled frame.
        if let prepared = store.prepareLocallyAvailableRoute(route) {
            selectedRoute = prepared
            return
        }

        let request = UUID()
        requestID = request
        preparingRouteID = route.id
        preparationTask = Task { @MainActor [weak self] in
            let prepared = await store.prepare(route)
            guard let self else { return }
            let isCurrent = self.belongsToCurrentPresentation && self.requestID == request
#if DEBUG
            StartupUIStabilityDiagnostics.emit("ui_stability component=route_selection event=preparation_completed success=\(prepared != nil) current_request=\(isCurrent)")
#endif
            guard isCurrent else { return }
            // Failure preserves the previous selection; only an explicit toggle clears it.
            if let prepared { self.selectedRoute = prepared }
            self.requestID = nil
            self.preparingRouteID = nil
            self.preparationTask = nil
        }
    }

    /// Called by the presentation owner on Close, Apply, interactive dismissal,
    /// or a genuinely new launch, never by a child view's onDisappear.
    func cancel() {
        guard isActive else { return }
        isActive = false
        planner?.cancel()
        plannerPresenter.dismiss()
        invalidatePreparation()
    }

    private func invalidatePreparation() {
        requestID = nil
        preparationTask?.cancel()
        preparationTask = nil
        if preparingRouteID != nil { preparingRouteID = nil }
    }

    deinit { preparationTask?.cancel() }
}
