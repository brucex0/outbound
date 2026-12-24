import Foundation

nonisolated struct LoopPlanningCoordinate: Codable, Hashable {
    let latitude: Double
    let longitude: Double
    let altitude: Double?
    init(latitude: Double, longitude: Double, altitude: Double? = nil) {
        self.latitude = latitude; self.longitude = longitude; self.altitude = altitude
    }
}
nonisolated enum LoopPlanningActivity: String, Codable { case running, walking, hiking, cycling }
nonisolated enum LoopPlanningSource: String, Codable { case generated, community, imported, raceCourse = "race_course" }

nonisolated enum NearbyRouteRadius: Double, CaseIterable {
    case fiveKilometers = 5_000
    case tenKilometers = 10_000
    case fifteenKilometers = 15_000
    case twentyFiveKilometers = 25_000
}

nonisolated struct LoopPlanningRequest: Codable {
    struct Coordinate: Codable, Hashable {
        let latitude: Double
        let longitude: Double
        init(_ point: LoopPlanningCoordinate) { latitude = point.latitude; longitude = point.longitude }
    }
    let start: Coordinate
    let waypoints: [Coordinate]
    let targetDistanceM: Double
    let activityType: LoopPlanningActivity
    let variationSeed: Int
    let preference: String
    var shape: String? = nil
    var pageToken: String? = nil
}
nonisolated struct LoopPlanningPlace: Identifiable, Equatable {
    let id: UUID
    let name: String
    let coordinate: LoopPlanningCoordinate
    var address: String? = nil
}
/// A displayed match may only acquire its coordinate after an explicit selection.
nonisolated struct LoopPlanningPlaceMatch: Identifiable {
    let id = UUID()
    let name: String
    let address: String?
    let resolve: @MainActor () async throws -> LoopPlanningPlace

    init(name: String, address: String?, resolve: @escaping @MainActor () async throws -> LoopPlanningPlace) {
        self.name = name
        self.address = address
        self.resolve = resolve
    }

    init(_ place: LoopPlanningPlace) {
        self.init(name: place.name, address: place.address) { place }
    }
}
nonisolated struct LoopPlanningCandidate: Identifiable, Codable {
    let id: String
    let name: String?
    let points: [LoopPlanningCoordinate]
    let distanceM: Double
    let elevationGainM: Double?
    let deviationFraction: Double
    let requestedStart: LoopPlanningRequest.Coordinate
    let snappedStart: LoopPlanningRequest.Coordinate
    let attribution: String
    let source: LoopPlanningSource
    var elevationLossM: Double? = nil
    var quality: RoutePlanningQuality? = nil
    var provenance: RoutePlanningProvenance? = nil
    var shape: String? = nil
    var saved: Bool? = nil // Personal-match ranking; local persistence is not explicit membership.
    // Comparison points and elevation follow the preview direction.
    var canonicalDirection: RouteDirection? = nil

    func preparedRoute(named name: String, activity: ActivityType) -> PreparedRoute {
        let direction = canonicalDirection ?? .forward
        let directedPoints = points.map { RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
        return PreparedRoute(id: id, name: name, points: direction == .reverse ? Array(directedPoints.reversed()) : directedPoints,
                             source: PreparedRoute.Source(rawValue: source.rawValue) ?? .imported,
                             activityType: activity, routeShape: shape ?? "loop", direction: direction, attribution: attribution,
                             preservesWorkoutContext: true, quality: quality, provenance: provenance,
                             elevationGainM: direction == .reverse ? elevationLossM : elevationGainM,
                             elevationLossM: direction == .reverse ? elevationGainM : elevationLossM)
    }
}
@MainActor protocol LoopPlanningRepository {
    func generate(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate]
    func generatePage(_ request: LoopPlanningRequest) async throws -> LoopPlanningPage
    func nearby(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate]
    func existing(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate]
    func enrichmentEnabled() async -> Bool
    func hybridEnabled() async -> Bool
    func nearbyTrails(start: LoopPlanningCoordinate, activity: LoopPlanningActivity) async throws -> [LoopPlanningTrail]
}
@MainActor protocol LoopPlanningPlaceSearch {
    func search(_ query: String) async throws -> [LoopPlanningPlaceMatch]
    func parks(near: LoopPlanningCoordinate) async throws -> [LoopPlanningPlace]
}
@MainActor protocol LoopPlanningLocationProvider {
    func cachedLocation() -> LoopPlanningCoordinate?
    func locate() async throws -> LoopPlanningCoordinate
    func cancel()
}

// Providers without an in-memory fix retain the asynchronous lookup path.
extension LoopPlanningLocationProvider {
    func cachedLocation() -> LoopPlanningCoordinate? { nil }
}

struct LoopPlanningPage { let candidates: [LoopPlanningCandidate]; let nextPageToken: String? }
extension LoopPlanningRepository {
    func nearby(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate] { try await existing(request) }
    func generatePage(_ request: LoopPlanningRequest) async throws -> LoopPlanningPage { .init(candidates: try await generate(request), nextPageToken: nil) }
    func enrichmentEnabled() async -> Bool { false }
    func hybridEnabled() async -> Bool { false }
    func nearbyTrails(start: LoopPlanningCoordinate, activity: LoopPlanningActivity) async throws -> [LoopPlanningTrail] { [] }
}
nonisolated struct RoutePlanningQuality: Codable, Hashable {
    let policyVersion: String
    let algorithmVersion: String
    let dataVersion: String?
    let coverage: String
    let coverageFraction: Double
    let confidence: String
    let mappedCrossings: Int?
    let signalCrossings: Int?
    let pathFraction: Double?
    let roadFraction: Double?
    let trailRouterGreenScore: Double?
    var trailRouterRecommendationRank: Int? = nil
    var namedRunPathFraction: Double? = nil
    let surfaceEvidence: String?
    let restricted: Bool?
    var providerOnly: Self {
        .init(policyVersion: policyVersion, algorithmVersion: "provider-only-v1", dataVersion: nil,
              coverage: "unknown", coverageFraction: 0, confidence: "unknown", mappedCrossings: nil, signalCrossings: nil,
              pathFraction: surfaceEvidence == "provider" ? pathFraction : nil,
              roadFraction: surfaceEvidence == "provider" ? roadFraction : nil,
              trailRouterGreenScore: trailRouterGreenScore, trailRouterRecommendationRank: trailRouterRecommendationRank, namedRunPathFraction: namedRunPathFraction,
              surfaceEvidence: surfaceEvidence == "provider" ? "provider" : nil, restricted: restricted)
    }
    func mergingAssessment(_ other: Self) -> Self {
        .init(policyVersion: other.policyVersion, algorithmVersion: other.algorithmVersion, dataVersion: other.dataVersion,
              coverage: other.coverage, coverageFraction: other.coverageFraction, confidence: other.confidence,
              mappedCrossings: other.mappedCrossings, signalCrossings: other.signalCrossings,
              pathFraction: other.coverage == "complete" ? other.pathFraction : pathFraction,
              roadFraction: other.coverage == "complete" ? other.roadFraction : roadFraction,
              trailRouterGreenScore: trailRouterGreenScore, trailRouterRecommendationRank: trailRouterRecommendationRank, namedRunPathFraction: namedRunPathFraction,
              surfaceEvidence: other.coverage == "complete" ? other.surfaceEvidence : surfaceEvidence,
              restricted: restricted == true || other.restricted == true ? true : nil)
    }
}
nonisolated struct RoutePlanningProvenance: Codable, Hashable {
    let provider: String
    let trailId: String?
    let trailName: String?
    let trailURL: String?
    let attribution: String
    let canonical: Bool
}
nonisolated struct LoopPlanningTrail: Decodable, Identifiable {
    let id: String
    let name: String?
    let points: [LoopPlanningCoordinate]
    let distanceM: Double
    let elevationGainM: Double?
    let attribution: String
    let shape: String?
    let quality: RoutePlanningQuality?
    let provenance: RoutePlanningProvenance?
    let elevationLossM: Double?
    let accessOffsetM: Double
    let start: LoopPlanningRequest.Coordinate
    let section: Bool?
}
nonisolated enum LoopPlanningRanking {
    /// Discovery relevance only; whole routes keep their original start/shape.
    /// Explicit attachments bypass discovery and generator validation stays strict.
    static func matchesNearbyDistance(_ candidate: LoopPlanningCandidate, targetDistanceM: Double) -> Bool {
        targetDistanceM.isFinite && targetDistanceM > 0 && candidate.distanceM.isFinite
            && candidate.distanceM >= targetDistanceM * 0.7 && candidate.distanceM <= targetDistanceM * 1.3
    }

    static func matchesNearby(_ candidate: LoopPlanningCandidate, request: LoopPlanningRequest, radius: NearbyRouteRadius) -> Bool {
        guard matchesNearbyDistance(candidate, targetDistanceM: request.targetDistanceM),
              let first = candidate.points.first,
              LoopPlanningCacheEntry.validCoordinate(.init(first)), LoopPlanningCacheEntry.validCoordinate(request.start) else { return false }
        return LoopPlanningCacheEntry.distance(request.start, .init(first)) <= radius.rawValue
    }

    /// One comparison boundary for generated, saved, community and cached geometry.
    /// Never connect or reanchor a route to make it satisfy a changed intent.
    static func matchesIntent(_ candidate: LoopPlanningCandidate, request: LoopPlanningRequest) -> Bool {
        let points = candidate.points
        guard request.targetDistanceM.isFinite, (1000...50000).contains(request.targetDistanceM),
              candidate.distanceM.isFinite, candidate.deviationFraction.isFinite,
              points.count >= 3, points.count <= 100000,
              points.allSatisfy({ LoopPlanningCacheEntry.validCoordinate(.init($0)) }),
              LoopPlanningCacheEntry.validCoordinate(request.start),
              LoopPlanningCacheEntry.validCoordinate(candidate.snappedStart),
              abs(zip(points,points.dropFirst()).reduce(0.0) { $0 + LoopPlanningCacheEntry.distance(.init($1.0),.init($1.1)) } / request.targetDistanceM - 1) <= 0.1,
              candidate.quality?.restricted != true,
              let first = points.first, let last = points.last else { return false }
        let distance = LoopPlanningCacheEntry.distance
        return distance(request.start, .init(first)) <= 50
            && distance(request.start, candidate.snappedStart) <= 50
            && distance(request.start, .init(last)) <= 50
            && distance(.init(first), .init(last)) <= 100
            && request.waypoints.count <= 5
            && request.waypoints.allSatisfy(LoopPlanningCacheEntry.validCoordinate)
            && visitsWaypointsInOrder(points, waypoints: request.waypoints)
    }
    /// Earliest feasible progress within each tolerance disc; repeated points
    /// and two points on the same edge may share nondecreasing progress.
    static func visitsWaypointsInOrder(_ points: [LoopPlanningCoordinate], waypoints: [LoopPlanningRequest.Coordinate]) -> Bool {
        var progress = 0.0
        for point in waypoints {
            var found = false
            for i in Int(floor(progress))..<max(0, points.count - 1) {
                let a = points[i], b = points[i + 1]
                let scale = 111195 * cos(point.latitude * .pi / 180)
                func wrap(_ longitude: Double) -> Double { (longitude - point.longitude + 540).truncatingRemainder(dividingBy: 360) - 180 }
                let ax = wrap(a.longitude) * scale, ay = (a.latitude - point.latitude) * 111195
                let dx = wrap(b.longitude) * scale - ax, dy = (b.latitude - point.latitude) * 111195 - ay
                let length = dx * dx + dy * dy, minimum = max(0, progress - Double(i))
                if length == 0 {
                    if hypot(ax, ay) <= 100 { progress = Double(i) + minimum; found = true; break }
                    continue
                }
                let dot = ax * dx + ay * dy, center = -dot / length
                let perpendicular = ax * ax + ay * ay - dot * dot / length
                if perpendicular > 10000 { continue }
                let radius = sqrt(max(0, (10000 - perpendicular) / length))
                let first = max(minimum, max(0, center - radius)), last = min(1, center + radius)
                if first <= last + 1e-9 { progress = Double(i) + min(first, 1); found = true; break }
            }
            if !found { return false }
        }
        return true
    }
    static func segmentDistance(_ point: LoopPlanningRequest.Coordinate, _ a: LoopPlanningRequest.Coordinate, _ b: LoopPlanningRequest.Coordinate) -> Double {
        let scale = cos(point.latitude * .pi / 180) * 111195
        let ax = (a.longitude-point.longitude)*scale, ay = (a.latitude-point.latitude)*111195
        let bx = (b.longitude-point.longitude)*scale, by = (b.latitude-point.latitude)*111195
        let dx = bx-ax, dy = by-ay, length = dx*dx+dy*dy
        let t = length == 0 ? 0 : max(0,min(1,-(ax*dx+ay*dy)/length))
        return hypot(ax+t*dx,ay+t*dy)
    }
    static func select(_ candidates: [LoopPlanningCandidate], request: LoopPlanningRequest, enrichmentEnabled: Bool = false) -> [LoopPlanningCandidate] {
        let origin = request.start
        func distance(_ a: LoopPlanningCoordinate, _ b: LoopPlanningCoordinate) -> Double {
            let r = Double.pi / 180
            let h = pow(sin((b.latitude-a.latitude)*r/2),2) + cos(a.latitude*r)*cos(b.latitude*r)*pow(sin((b.longitude-a.longitude)*r/2),2)
            return 12742000 * asin(min(1,sqrt(h)))
        }
        func corridor(_ points: [LoopPlanningCoordinate]) -> [String] {
            func cell(_ point: LoopPlanningCoordinate) -> String {
                let x = (point.longitude-origin.longitude) * 111320 * cos(origin.latitude * .pi / 180)
                let y = (point.latitude-origin.latitude) * 111320
                return "\(Int(floor(x/50))),\(Int(floor(y/50)))"
            }
            guard let first = points.first else { return [] }
            var result = [cell(first)], carried = 0.0
            for (a,b) in zip(points, points.dropFirst()) {
                let length = distance(a,b)
                var at = 25-carried
                while at <= length {
                    let t = at/length
                    let key = cell(.init(latitude: a.latitude+t*(b.latitude-a.latitude), longitude: a.longitude+t*(b.longitude-a.longitude)))
                    if result.last != key { result.append(key) }; at += 25
                }
                carried = (carried+length).truncatingRemainder(dividingBy: 25)
            }
            return result
        }
        func recommendationRank(_ route: LoopPlanningCandidate) -> Int {
            guard route.provenance?.provider == "trailrouter", let rank = route.quality?.trailRouterRecommendationRank,
                  (0..<40).contains(rank) else { return Int.max }
            return rank
        }
        let scored = candidates.compactMap { original -> (LoopPlanningCandidate, Set<String>, Double)? in
            var candidate = original
            if !enrichmentEnabled {
                if candidate.source == .generated, candidate.saved != true,
                   ["osm", "waymarked"].contains(candidate.provenance?.provider ?? "") { return nil }
                candidate.quality = candidate.quality?.providerOnly
            }
            guard matchesIntent(candidate, request: request) else { return nil }
            let cells = corridor(candidate.points), unique = Set(cells)
            let backtrack = 1-Double(unique.count)/Double(max(1,cells.count))
            guard request.shape == "outback_allowed" || backtrack < 0.45 else { return nil }
            return (candidate,unique,backtrack)
        }.sorted { a,b in
            if request.preference == "less_climbing" {
                let gainA = a.0.elevationGainM ?? .infinity, gainB = b.0.elevationGainM ?? .infinity
                if gainA != gainB { return gainA < gainB }
            }
            let qa = a.0.quality, qb = b.0.quality
            let supportA = qa?.confidence == "supported" ? 0 : 1, supportB = qb?.confidence == "supported" ? 0 : 1
            if supportA != supportB { return supportA < supportB }
            if supportA == 0 {
                let crossingA = qa?.mappedCrossings ?? Int.max, crossingB = qb?.mappedCrossings ?? Int.max
                if crossingA != crossingB { return crossingA < crossingB }
            }
            func basisPoints(_ value: Double?) -> Int {
                guard let value, value.isFinite else { return 0 }
                return Int((max(0, min(1, value)) * 10000).rounded())
            }
            func utility(_ route: LoopPlanningCandidate, repetition: Double) -> Int {
                let provider = route.provenance?.provider == "trailrouter"
                return 4 * basisPoints(route.quality?.pathFraction)
                    + 4 * basisPoints(provider ? route.quality?.trailRouterGreenScore : nil)
                    + 3 * basisPoints(provider ? route.quality?.namedRunPathFraction : nil)
                    - 4 * basisPoints(repetition) - basisPoints(abs(route.deviationFraction))
            }
            let utilityA = utility(a.0, repetition: a.2), utilityB = utility(b.0, repetition: b.2)
            if utilityA != utilityB { return utilityA > utilityB }
            let rankA = recommendationRank(a.0), rankB = recommendationRank(b.0)
            if rankA != rankB { return rankA < rankB }
            let repetitionA = basisPoints(a.2), repetitionB = basisPoints(b.2)
            if repetitionA != repetitionB { return repetitionA < repetitionB }
            return basisPoints(abs(a.0.deviationFraction)) < basisPoints(abs(b.0.deviationFraction))
        }
        var selected: [(LoopPlanningCandidate, Set<String>, Double)] = []
        for candidate in scored {
            guard !selected.contains(where: {
                $0.0.id == candidate.0.id || Double($0.1.intersection(candidate.1).count)/Double(max(1,min($0.1.count,candidate.1.count))) > 0.8
            }) else { continue }
            selected.append(candidate); if selected.count == 3 { break }
        }
        return selected.map(\.0)
    }
}

/// Geometry identity prevents an old page callback from selecting a replacement deck.
nonisolated struct LoopPlanningCardIdentity: Hashable {
    let id: String
    let points: [LoopPlanningCoordinate]
    init(id: String, points: [LoopPlanningCoordinate]) { self.id = id; self.points = points }
    init(_ candidate: LoopPlanningCandidate) { id = candidate.id; points = candidate.points }
}
/// A reused route ID must not retain its native scroll position in a replacement deck.
nonisolated struct LoopPlanningCardPageIdentity: Hashable {
    let deck: [LoopPlanningCardIdentity]
    let candidateID: String
}
nonisolated func settledLoopPlanningCard(index: Int, candidateID: String, selectedIndex: Int,
    idle: Bool, targetID: String?, alignedID: String?, settledID: String?,
    renderedDeck: [LoopPlanningCardIdentity], currentDeck: [LoopPlanningCardIdentity]) -> Bool {
    idle && targetID == candidateID && alignedID == candidateID && settledID == candidateID &&
        index == selectedIndex && renderedDeck == currentDeck && currentDeck.indices.contains(index) && currentDeck[index].id == candidateID
}
