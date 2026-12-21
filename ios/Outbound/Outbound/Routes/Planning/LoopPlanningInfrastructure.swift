import CoreLocation
import Foundation
import MapKit

nonisolated struct LoopPlanningResponse: Decodable {
    struct CandidateDTO: Decodable {
        let id: String
        let name: String?
        let quality: RoutePlanningQuality?
        let provenance: RoutePlanningProvenance?
        let shape: String?
        let points: [LoopPlanningCoordinate]
        let distanceM: Double
        let elevationGainM: Double?
        let elevationLossM: Double?
        let deviationFraction: Double
        let requestedStart: LoopPlanningRequest.Coordinate
        let snappedStart: LoopPlanningRequest.Coordinate
        let attribution: String
        var domain: LoopPlanningCandidate {
            .init(id: id, name: name, points: points, distanceM: distanceM, elevationGainM: elevationGainM,
                  deviationFraction: deviationFraction, requestedStart: requestedStart, snappedStart: snappedStart, attribution: attribution, source: .generated, elevationLossM: elevationLossM, quality: quality, provenance: provenance, shape: shape)
        }
    }
    let candidates: [CandidateDTO]
    let nextPageToken: String?
}
struct LoopPlanningSavedRoute {
    let route: PreparedRoute
    let elevationGainM: Double?
}
@MainActor struct HTTPLoopPlanningRepository: LoopPlanningRepository {
    func generate(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate] {
        try await APIClient.shared.generateLoopRoutes(request).candidates.map(\.domain)
    }
    func generatePage(_ request: LoopPlanningRequest) async throws -> LoopPlanningPage {
        let response = try await APIClient.shared.generateLoopRoutes(request)
        return .init(candidates: response.candidates.map(\.domain), nextPageToken: response.nextPageToken)
    }
    func enrichmentEnabled() async -> Bool {
        do { return try await APIClient.shared.routePlanningCapabilities().enrichmentEnabled == true }
        catch { if !Task.isCancelled { ActivityDiagnosticLog.notice(.sync, "route_planner_enrichment_capabilities unavailable") }; return false }
    }
    func hybridEnabled() async -> Bool {
        do { return try await APIClient.shared.routePlanningCapabilities().hybridEnabled }
        catch { if !Task.isCancelled { ActivityDiagnosticLog.notice(.sync, "route_planner_capabilities unavailable") }; return false }
    }
    func nearbyTrails(start: LoopPlanningCoordinate, activity: LoopPlanningActivity) async throws -> [LoopPlanningTrail] {
        try await APIClient.shared.nearbyPlanningTrails(start: start, activity: activity).trails
    }
    var personalRoutes: (LoopPlanningRequest) async -> [LoopPlanningSavedRoute] = { _ in [] }
    var nearbyPersonalRoutes: (LoopPlanningRequest) async -> [LoopPlanningSavedRoute] = { _ in [] }
    func nearby(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate] {
        let saved = await nearbyPersonalRoutes(request)
        try Task.checkCancellation()
        var routes = saved.map { ($0.route, true) }
        var remoteSucceeded = false
        var lastFailure: Error?
        do {
            let response = try await APIClient.shared.fetchNearbyRoutes(latitude: request.start.latitude, longitude: request.start.longitude, radiusKM: 25)
            let matches = response.routes.filter { $0.activityType == request.activityType.rawValue }
            remoteSucceeded = matches.isEmpty
            for summary in matches.prefix(12) {
                try Task.checkCancellation()
                guard !routes.contains(where: { $0.0.id == summary.id }) else { continue }
                do {
                    let detail = try await APIClient.shared.fetchCommunityRoute(id: summary.id)
                    remoteSucceeded = true
                    if let route = detail.prepared { routes.append((route, false)) }
                } catch {
                    try Task.checkCancellation()
                    lastFailure = error
                    ActivityDiagnosticLog.error(.sync, "map_first_community_detail_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
        } catch {
            try Task.checkCancellation()
            lastFailure = error
            ActivityDiagnosticLog.error(.sync, "map_first_community_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
        do {
            if try await APIClient.shared.routePlanningCapabilities().publicRoutesEnabled == true {
                let response = try await APIClient.shared.publicRoutes(start: .init(latitude: request.start.latitude, longitude: request.start.longitude), activity: request.activityType)
                remoteSucceeded = true
                if response.coverage == "available" {
                    routes += response.trails.filter { $0.section != true }.compactMap { trail in
                        PublicRoutesSession.prepare(trail, activity: ActivityType(rawValue: request.activityType.rawValue) ?? .running).map { ($0, false) }
                    }
                }
            }
        } catch {
            try Task.checkCancellation()
            lastFailure = error
            ActivityDiagnosticLog.error(.sync, "map_first_public_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
        var seen = Set<String>()
        let candidates: [LoopPlanningCandidate] = routes.compactMap { route, saved in
            guard seen.insert(route.id).inserted, route.isUsableForGuidance,
                  route.activityType?.rawValue == request.activityType.rawValue,
                  route.quality?.restricted != true, let first = route.directedPoints.first else { return nil }
            let points = route.directedPoints.map { LoopPlanningCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
            guard Self.distance(.init(latitude: first.latitude, longitude: first.longitude), .init(latitude: request.start.latitude, longitude: request.start.longitude)) <= 25000 else { return nil }
            let length = zip(points, points.dropFirst()).reduce(0.0) { $0 + Self.distance($1.0, $1.1) }
            return LoopPlanningCandidate(id: route.id, name: route.name, points: points, distanceM: length,
                elevationGainM: route.directedElevationGainM, deviationFraction: length / request.targetDistanceM - 1,
                requestedStart: request.start, snappedStart: .init(points[0]), attribution: route.attribution ?? "",
                source: LoopPlanningSource(rawValue: route.source.rawValue) ?? .imported,
                elevationLossM: route.direction == .forward ? route.elevationLossM : route.elevationGainM,
                quality: route.quality, provenance: route.provenance, shape: route.routeShape, saved: saved,
                canonicalDirection: route.source == .community ? route.direction : nil)
        }.sorted {
            func score(_ candidate: LoopPlanningCandidate) -> Double {
                abs(candidate.distanceM - request.targetDistanceM) + 0.5 * Self.distance(candidate.points[0], .init(latitude: request.start.latitude, longitude: request.start.longitude))
            }
            let left = score($0), right = score($1)
            return left == right ? $0.id < $1.id : left < right
        }
        if candidates.isEmpty, !remoteSucceeded, let lastFailure { throw lastFailure }
        return candidates
    }
    func existing(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate] {
        let saved = await personalRoutes(request)
        try Task.checkCancellation()
        var result = saved.compactMap { Self.candidate($0.route, request: request, saved: true, gain: $0.elevationGainM) }
        do {
            let response = try await APIClient.shared.fetchNearbyRoutes(latitude: request.start.latitude, longitude: request.start.longitude, radiusKM: 2)
            let matches = response.routes.filter {
                $0.activityType == request.activityType.rawValue && $0.routeShape == "loop"
                    && abs($0.distanceM / request.targetDistanceM - 1) <= 0.1
            }
            for summary in matches.prefix(6) {
                try Task.checkCancellation()
                guard !result.contains(where: { $0.id == summary.id }) else { continue }
                do {
                    let detail = try await APIClient.shared.fetchCommunityRoute(id: summary.id)
                    if let route = detail.prepared,
                       let match = Self.candidate(route, request: request, saved: false, gain: detail.elevationGainM, attribution: detail.owner.displayName) { result.append(match) }
                } catch {
                    try Task.checkCancellation()
                    ActivityDiagnosticLog.error(.sync, "route_planner_detail_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
        } catch {
            try Task.checkCancellation()
            ActivityDiagnosticLog.error(.sync, "route_planner_nearby_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
        if await enrichmentEnabled(), !result.isEmpty {
            do {
                let assessments = try await APIClient.shared.assessPlanningRoutes(Array(result.prefix(6)))
                for (index, assessment) in assessments.assessments.enumerated() where result.indices.contains(index) { result[index].quality = result[index].quality?.mergingAssessment(assessment.quality) ?? assessment.quality }
            } catch {
                try Task.checkCancellation()
                ActivityDiagnosticLog.error(.sync, "route_planner_assessment_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
        return result
    }
    private static func candidate(_ route: PreparedRoute, request: LoopPlanningRequest, saved: Bool, gain: Double? = nil, attribution: String? = nil) -> LoopPlanningCandidate? {
        // Unknown-sport imports remain available via Saved, never auto-matched.
        guard route.activityType?.rawValue == request.activityType.rawValue,
              route.routeShape == nil || route.routeShape == "loop" || request.shape == "outback_allowed", route.isUsableForGuidance else { return nil }
        let points = route.directedPoints.map { LoopPlanningCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
        guard let first = points.first, let last = points.last, distance(first, last) <= 100,
              distance(first, .init(latitude: request.start.latitude, longitude: request.start.longitude)) <= 50,
              distance(last, .init(latitude: request.start.latitude, longitude: request.start.longitude)) <= 50 else { return nil }
        if !LoopPlanningRanking.visitsWaypointsInOrder(points.map { .init(latitude: $0.latitude, longitude: $0.longitude) }, waypoints: request.waypoints) { return nil }
        let length = zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        guard abs(length / request.targetDistanceM - 1) <= 0.1 else { return nil }
        let measuredGain: Double? = points.allSatisfy { $0.altitude != nil }
            ? zip(points, points.dropFirst()).reduce(0) { $0 + max(0, $1.1.altitude! - $1.0.altitude!) } : nil
        return .init(id: route.id, name: route.name, points: points, distanceM: length,
            elevationGainM: route.directedElevationGainM ?? (route.direction == .forward ? gain : nil) ?? measuredGain, deviationFraction: length / request.targetDistanceM - 1,
            requestedStart: request.start, snappedStart: .init(first), attribution: route.attribution ?? attribution ?? "",
            source: LoopPlanningSource(rawValue: route.source.rawValue) ?? .imported, elevationLossM: route.direction == .forward ? route.elevationLossM : route.elevationGainM, quality: route.quality, provenance: route.provenance, shape: route.routeShape, saved: saved,
                canonicalDirection: route.source == .community ? route.direction : nil)
    }
    nonisolated private static func distance(_ a: LoopPlanningCoordinate, _ b: LoopPlanningCoordinate) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
@MainActor struct MapKitLoopPlaceSearch: LoopPlanningPlaceSearch {
    func search(_ query: String, near: LoopPlanningCoordinate?) async throws -> [LoopPlanningPlace] {
        let request = MKLocalSearch.Request(); request.naturalLanguageQuery = query
        if let near { request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: near.latitude, longitude: near.longitude), latitudinalMeters: 15000, longitudinalMeters: 15000) }
        return try await execute(request)
    }
    func parks(near: LoopPlanningCoordinate) async throws -> [LoopPlanningPlace] {
        let request = MKLocalSearch.Request(); request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.park, .nationalPark])
        request.resultTypes = .pointOfInterest; request.naturalLanguageQuery = "parks"
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: near.latitude, longitude: near.longitude), latitudinalMeters: 10000, longitudinalMeters: 10000)
        return try await execute(request)
    }
    private func execute(_ request: MKLocalSearch.Request) async throws -> [LoopPlanningPlace] {
        let search = MKLocalSearch(request: request)
        let response = try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            search.cancel()
        }
        return response.mapItems.prefix(6).compactMap { item in
            let placemark = item.placemark
            guard let name = item.name ?? placemark.title, !name.isEmpty else { return nil }
            let address = placemark.title.flatMap { $0 == name ? nil : $0 }
            return .init(id: UUID(), name: name,
                         coordinate: .init(latitude: placemark.coordinate.latitude, longitude: placemark.coordinate.longitude),
                         address: address)
        }
    }
}
@MainActor final class CoreLocationLoopProvider: LoopPlanningLocationProvider {
    private let source: ForegroundLocationSource
    private var requestID: UUID?
    init(source: ForegroundLocationSource? = nil) { self.source = source ?? .shared }
    func cachedLocation() -> LoopPlanningCoordinate? {
        source.cachedLocation(policy: .planner).map { .init(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
    }
    func locate() async throws -> LoopPlanningCoordinate {
        cancel()
        let id = UUID(); requestID = id
        defer { if requestID == id { requestID = nil } }
        let fix = try await source.locate(id: id, policy: .planner)
        return .init(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
    }
    func cancel() {
        if let requestID { source.cancel(id: requestID) }
        requestID = nil
    }
}

nonisolated struct RoutePlanningCapabilities: Decodable { let hybridEnabled: Bool; let enrichmentEnabled: Bool?; let publicRoutesEnabled: Bool?; let mapFirstRouteFinderEnabled: Bool? }
nonisolated struct LoopPlanningTrailResponse: Decodable { let trails: [LoopPlanningTrail] }
nonisolated struct RoutePlanningAssessmentResponse: Decodable {
    struct Assessment: Decodable { let quality: RoutePlanningQuality }
    let assessments: [Assessment]
}
