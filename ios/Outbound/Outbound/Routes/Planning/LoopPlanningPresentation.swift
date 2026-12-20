import Combine
import Foundation

/// One opening, retained by its caller. View disappearance is not cancellation.
@MainActor final class LoopPlanningPresentation: ObservableObject, Identifiable {
    enum WaypointEditor {
        case options, waypoints

        var sheet: Sheet {
            switch self {
            case .options: .options
            case .waypoints: .waypoints
            }
        }
    }

    enum Sheet: Identifiable {
        case distance, location, options, waypoints, nearbyTrails
        case via(returningTo: WaypointEditor)
        var id: String {
            switch self {
            case .distance: "distance"
            case .location: "location"
            case .options: "options"
            case .waypoints: "waypoints"
            case .via: "via"
            case .nearbyTrails: "nearby_trails"
            }
        }
    }
    let id = UUID()
    let routeFinder = RouteFinderStore()
    let attachedRoute: PreparedRoute?
    private let initialStart: LoopPlanningPlace?
    let session: LoopPlanningSession
    @Published var sheet: Sheet?
    @Published var selectedIndex = 0
    private var started = false
    private var requestsVisible = true
    private var suspended = false
    init(activity: ActivityType, distanceM: Double?, units: MeasurementUnitSystem, initialSelection: PreparedRoute? = nil, initialStart: LoopPlanningPlace? = nil,
         location: (any LoopPlanningLocationProvider)? = nil, personalRoutes: @escaping (LoopPlanningRequest) async -> [LoopPlanningSavedRoute] = { _ in [] },
         nearbyPersonalRoutes: @escaping (LoopPlanningRequest) async -> [LoopPlanningSavedRoute] = { _ in [] }) {
        self.initialStart = initialStart
        attachedRoute = initialSelection
        let account = ActivityAccountBoundary.current
        var plannerLocation: any LoopPlanningLocationProvider = location ?? CoreLocationLoopProvider()
#if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestDeferredPlannerLocation") {
            plannerLocation = DeferredFixtureLoopLocation(base: plannerLocation)
        }
#endif
        session = LoopPlanningSession(activity: activity, distanceM: distanceM, units: units,
            repository: HTTPLoopPlanningRepository(personalRoutes: personalRoutes, nearbyPersonalRoutes: nearbyPersonalRoutes), placeSearch: MapKitLoopPlaceSearch(), location: plannerLocation,
            cache: account.owner.hasPrefix("account:") ? DiskLoopPlanningCache.shared : nil, account: account,
            isCurrentAccount: { account == ActivityAccountBoundary.current })
        if let initialSelection { session.restoreSelection(initialSelection, defaultStart: initialStart) }
    }
    /// A fallback Find result opens the same explicit Create draft without
    /// consuming GPS or restoring an older attachment on its first mount.
    @discardableResult func prepareCustomization(_ route: PreparedRoute) -> Bool {
        guard session.current, session.supported, route.isUsableForGuidance else { return false }
        session.enableExplicitCreateDraft()
        session.customizeRoute(route)
        started = true; suspended = false; requestsVisible = true
        session.resumeRequests() // Restore capabilities; explicit draft policy prevents generation.
        return true
    }
    func startIfNeeded() {
        guard requestsVisible, !Task.isCancelled else { return }
        guard !started else {
            if suspended { suspended = false; session.resumeRequests() }
            return
        }
        started = true
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-OutboundUITestDeferredPlannerLocation") { return }
#endif
        if session.restoredRoute == nil {
            if let initialStart { session.setStart(initialStart.coordinate, trigger: .initialLocation, label: initialStart.name) }
            else { session.beginInitialLocation() }
        }
        else { session.restoreAlternatives() }
    }
    func activateRequests() { requestsVisible = true }
    func suspendRequests() { requestsVisible = false; suspended = true; sheet = nil; session.suspendRequests() }
    func cancel() { session.cancel(); sheet = nil }
}

#if DEBUG && targetEnvironment(simulator)
/// Keep the opening genuinely location-free until the fixture notification.
/// The notification still uses the normal provider and setStart path.
@MainActor private struct DeferredFixtureLoopLocation: LoopPlanningLocationProvider {
    let base: any LoopPlanningLocationProvider
    func cachedLocation() -> LoopPlanningCoordinate? { nil }
    func locate() async throws -> LoopPlanningCoordinate { try await base.locate() }
    func cancel() { base.cancel() }
}
#endif
