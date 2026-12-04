import Combine
import Foundation

nonisolated struct PublicRoutesResponse: Decodable {
    let trails: [LoopPlanningTrail]
    let coverage: String
}

nonisolated struct PublicRoute: Identifiable, Hashable {
    let route: PreparedRoute
    let distanceM: Double
    var id: String { route.id }
}

/// Public discovery has its own opt-in capability, independent of loop enrichment.
@MainActor final class PublicRoutesSession: ObservableObject {
    enum State { case idle, loading, content([PublicRoute]), empty, unavailable, failed }
    @Published private(set) var capabilityEnabled = false
    @Published private(set) var state: State = .idle
    private var owner: ActivityAccountContext?
    private var revision = UUID()
    private let capabilities: () async throws -> Bool
    private let fetch: (LoopPlanningCoordinate, LoopPlanningActivity) async throws -> PublicRoutesResponse
    var enabled: Bool { capabilityEnabled && owner == ActivityAccountBoundary.current }

    init(capabilities: @escaping () async throws -> Bool = {
        try await APIClient.shared.routePlanningCapabilities().publicRoutesEnabled == true
    }, fetch: @escaping (LoopPlanningCoordinate, LoopPlanningActivity) async throws -> PublicRoutesResponse = {
        try await APIClient.shared.publicRoutes(start: $0, activity: $1)
    }) {
        self.capabilities = capabilities; self.fetch = fetch
    }
    func reset() {
        revision = UUID(); owner = nil; capabilityEnabled = false; state = .idle
    }
    func refreshCapability() async {
        reset(); let account = ActivityAccountBoundary.current; owner = account
        let token = revision
        do {
            let value = try await capabilities()
            guard !Task.isCancelled, token == revision, account == ActivityAccountBoundary.current else { return }
            capabilityEnabled = value
        } catch {
            guard !Task.isCancelled, token == revision, account == ActivityAccountBoundary.current else { return }
            ActivityDiagnosticLog.error(.sync, "public_routes_capabilities_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            // Missing/failed capability remains false; no public entry is exposed.
        }
    }
    func load(start: LoopPlanningCoordinate, activity: ActivityType) async {
        guard enabled, let type = LoopPlanningActivity(rawValue: activity.rawValue), type != .cycling else { return }
        revision = UUID(); let token = revision; state = .loading
        do {
            let response = try await fetch(start, type)
            guard !Task.isCancelled, token == revision, enabled else { return }
            guard response.coverage == "available" else { state = .unavailable; return }
            let routes = await Task.detached(priority: .userInitiated) {
                response.trails.compactMap { trail in
                    Self.prepare(trail, activity: activity).map { PublicRoute(route: $0, distanceM: trail.distanceM) }
                }
            }.value
            guard !Task.isCancelled, token == revision, enabled else { return }
            state = routes.isEmpty ? .empty : .content(routes)
        } catch {
            guard !Task.isCancelled, token == revision, enabled else { return }
            if case APIError.http(_, _, let code) = error, code == "public_routes_disabled" {
                capabilityEnabled = false; state = .unavailable
            } else { state = .failed }
            ActivityDiagnosticLog.error(.sync, "public_routes_load_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
    }
    nonisolated static func prepare(_ trail: LoopPlanningTrail, activity: ActivityType) -> PreparedRoute? {
        guard let name = trail.name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              trail.distanceM.isFinite, trail.distanceM > 0, trail.quality?.restricted != true else { return nil }
        let title = trail.section == true
            ? String(format: String(localized: "route.planner.trail_section", defaultValue: "Section of %@"), name) : name
        let route = PreparedRoute(id: trail.id, name: title,
            points: trail.points.map { .init(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) },
            source: .generated, activityType: activity, routeShape: trail.shape, attribution: trail.attribution,
            preservesWorkoutContext: true, quality: trail.quality, provenance: trail.provenance,
            elevationGainM: trail.elevationGainM, elevationLossM: trail.elevationLossM)
        return route.isUsableForGuidance ? route : nil
    }
}
