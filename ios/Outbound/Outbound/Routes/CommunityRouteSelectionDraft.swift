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

    /// Today opens a choice before any location request or route generation.
    func openRouteChooser(activity: ActivityType, distanceM: Double?, preferences: MeasurementPreferences, store: CommunityRouteStore, authStore: AuthStore, analytics: AnalyticsManager?, onCancel: @escaping () -> Void, onSelect: @escaping (PreparedRoute?) -> Void) {
        guard belongsToCurrentPresentation else { return }
        var openingGenerator = false
        let presented = plannerPresenter.present(diagnosticName: "route_entry", onDismiss: {
            if !openingGenerator { self.accountObservation = nil; onCancel() }
        }) { dismiss in
            RouteEntryChooser(selection: selectedRoute, activity: activity, distanceM: distanceM, onClose: { dismiss() }, onGenerate: {
                openingGenerator = true
                dismiss(completion: {
                    guard self.belongsToCurrentPresentation else { return }
                    self.openPlanner(activity: activity, distanceM: distanceM, preferences: preferences, store: store, authStore: authStore, analytics: analytics, onCancel: onCancel, onSelect: onSelect)
                })
            }, onSelect: { route in
                guard self.belongsToCurrentPresentation else { return }
                onSelect(route.map { $0.preservingWorkoutContext() })
            })
            .environmentObject(store).environmentObject(authStore).environmentObject(preferences)
            .environment(\.analyticsManager, analytics)
        }
        guard presented else { onCancel(); return }
        accountObservation = authStore.objectWillChange.sink { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.account != ActivityAccountBoundary.current else { return }
                self.selectedRoute = nil
                self.cancel()
            }
        }
    }

    func openPlanner(activity: ActivityType, distanceM: Double?, preferences: MeasurementPreferences, store: CommunityRouteStore, authStore: AuthStore, analytics: AnalyticsManager?, onCancel: @escaping () -> Void = {}, onSelect: @escaping (PreparedRoute?) -> Void) {
        guard belongsToCurrentPresentation, planner == nil else { return }
        let sharedSelection = ActivityLaunchPreferenceStore.selectedRoute.flatMap {
            $0.activityType == nil || $0.activityType == activity ? $0 : nil
        }
        let opening = LoopPlanningPresentation(activity: activity, distanceM: distanceM, units: preferences.unitSystem, initialSelection: selectedRoute ?? sharedSelection, personalRoutes: { await store.plannerPersonalRoutes(matching: $0) })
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
    let initialSelection: PreparedRoute?
    @Published private(set) var selectedRoute: PreparedRoute?
    @Published private(set) var preparingRouteID: String?

    private let account = ActivityAccountBoundary.current
    private var isActive = true
    private var requestID: UUID?
    private var preparationTask: Task<Void, Never>?

    init(initialSelection: PreparedRoute?, presenter: StableSheetPresenter? = nil) {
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

/// Browsing and generation are distinct intents; entering the browser is read-only.
private struct RouteEntryChooser: View {
    @Environment(\.analyticsManager) private var analytics
    @State private var browsing = false
    let selection: PreparedRoute?
    let activity: ActivityType
    let distanceM: Double?
    let onClose: () -> Void
    let onGenerate: () -> Void
    let onSelect: (PreparedRoute?) -> Void

    var body: some View {
        NavigationStack {
            if browsing {
                CommunityRouteLibraryView(selection: selection, onClose: onClose, onSelect: onSelect)
                    .planningContext(activity: activity, distanceM: distanceM)
            } else {
                ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    Button(String(localized: "route.entry.browse", defaultValue: "Browse routes")) {
                        track("browse"); browsing = true
                    }.buttonStyle(OutboundButtonStyle(.primary))
                    Text(String(localized: "route.entry.browse_description", defaultValue: "Explore nearby routes or choose from Saved."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button(String(localized: "route.entry.generate", defaultValue: "Generate a route")) {
                        track("generate"); onGenerate()
                    }.buttonStyle(OutboundButtonStyle(.secondary))
                    Text(String(localized: "route.entry.generate_description", defaultValue: "Create a route for your start and distance."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(OutboundSpacing.screen)
                .frame(maxWidth: .infinity, alignment: .leading)
                }
                .navigationTitle(String(localized: "record.setup.route", defaultValue: "Route"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel"), action: onClose) } }
            }
        }
        .presentationDetents(browsing ? [.large] : [.medium, .large])
    }

    private func track(_ choice: String) {
        Task { await analytics?.track(.init(.activityConfigurationChanged, properties: [
            .changeType: .string("route_entry"), .selectionType: .string(choice)
        ])) }
    }
}
