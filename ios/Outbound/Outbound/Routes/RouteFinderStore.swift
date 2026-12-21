import Combine
import CoreLocation
import Foundation

/// Wire summaries remain separate from usable, ordered navigation geometry.
nonisolated struct RouteFindRequest: Encodable, Hashable {
    struct Near: Encodable, Hashable {
        let latitude: Double
        let longitude: Double
        let radiusKm: Double

        func startDistance(to start: RouteCoordinate) -> Double? {
            guard CLLocationCoordinate2DIsValid(start.locationCoordinate) else { return nil }
            return CLLocation(latitude: latitude, longitude: longitude).distance(
                from: CLLocation(latitude: start.latitude, longitude: start.longitude))
        }
    }
    var q: String? = nil
    var activityType: String? = nil
    var savedOnly: Bool? = nil
    var raceOnly: Bool? = nil
    var near: Near? = nil
    var limit: Int = 40
    var cursor: String? = nil
}
nonisolated struct RouteFindResponse: Decodable {
    let routes: [RouteFindSummary]
    let nextCursor: String?
}
nonisolated struct RouteFindSummary: Decodable, Identifiable, Hashable {
    struct Race: Decodable, Hashable {
        let year: Int
        let distanceCategory: String
        let city: String
        let revisionId: String
        let sourceUrl: String
        let attribution: String?
        let access: String
        let hasGeometry: Bool
    }
    let id: String
    let source: String
    let name: String
    let activityType: String
    let distanceM: Double?
    let elevationGainM: Double?
    let start: RouteCoordinate?
    var isSaved: Bool
    var distanceFromSearchM: Double?
    let race: Race?
    // Flat detail response extends the same summary contract.
    let points: [RouteCoordinate]?
    let routeShape: String?

    var identity: String { "\(source):\(id)" }
    var eligibleRaceGeometry: Bool {
        source == "race_course" && race?.access == "verified_public" && race?.hasGeometry == true
    }
    var preparedRace: PreparedRoute? { eligibleRaceGeometry ? previewRace : nil }
    var previewRace: PreparedRoute? {
        guard source == "race_course", let race, let points else { return nil }
        let route = PreparedRoute(id: id, name: name, points: points, source: .raceCourse,
            activityType: ActivityType(rawValue: activityType), routeShape: routeShape,
            attribution: race.attribution, preservesWorkoutContext: true,
            provenance: .init(provider: "race_course", trailId: race.revisionId, trailName: name,
                trailURL: race.sourceUrl, attribution: race.attribution ?? "", canonical: true), elevationGainM: elevationGainM)
        return route.isUsableForGuidance ? route : nil
    }
    static func community(_ route: CommunityRoute) -> Self {
        .init(id: route.id, source: "community", name: route.name, activityType: route.activityType,
            distanceM: route.distanceM, elevationGainM: route.elevationGainM, start: nil,
            isSaved: route.isBookmarked || route.isOwnedByCurrentUser, distanceFromSearchM: route.distanceFromSearchM,
            race: nil, points: nil, routeShape: route.routeShape)
    }
}
nonisolated struct RouteFindItem: Identifiable, Hashable {
    let summary: RouteFindSummary
    let local: PreparedRoute?
    var id: String { summary.identity }
    static func merge(_ summaries: [RouteFindSummary], local: [PreparedRoute], request: RouteFindRequest) -> [Self] {
        var result: [Self] = []
        var seen = Set<String>()
        // Server ranking owns exact names, aliases and years. Enrich those rows
        // in place; only proximity search interleaves unmatched private snapshots.
        for incoming in summaries where incoming.source != "public_trail" {
            guard seen.insert(incoming.identity).inserted else { continue }
            let localRoute = local.first { route in
                route.id == incoming.id && route.source.rawValue == incoming.source
                    && (incoming.source != "race_course" || route.provenance?.trailId == incoming.race?.revisionId)
            }
            var summary = incoming
            if localRoute != nil { summary.isSaved = true }
            if summary.distanceFromSearchM == nil, let near = request.near, let start = summary.start ?? localRoute?.points.first {
                summary.distanceFromSearchM = near.startDistance(to: start)
            }
            result.append(.init(summary: summary, local: localRoute))
        }
        for route in local {
            let source = route.source.rawValue
            let identity = "\(source):\(route.id)"
            guard !seen.contains(identity),
                  request.raceOnly != true || source == "race_course",
                  request.activityType == nil || route.activityType?.rawValue == request.activityType,
                  request.q?.isEmpty != false || route.name.localizedStandardContains(request.q!) else { continue }
            let startDistance: Double?
            if let near = request.near {
                guard let point = route.points.first, let distance = near.startDistance(to: point),
                      distance <= near.radiusKm * 1_000 else { continue }
                startDistance = distance
            } else {
                startDistance = nil
            }
            let summary = RouteFindSummary(id: route.id, source: source, name: route.name,
                activityType: route.activityType?.rawValue ?? "", distanceM: route.canonicalDistanceM, elevationGainM: route.directedElevationGainM,
                start: route.points.first, isSaved: true, distanceFromSearchM: startDistance, race: nil, points: nil,
                routeShape: route.routeShape)
            seen.insert(identity); result.append(.init(summary: summary, local: route))
        }
        guard request.near != nil else { return result }
        return result.sorted { first, second in
            let firstDistance = first.summary.distanceFromSearchM ?? .infinity
            let secondDistance = second.summary.distanceFromSearchM ?? .infinity
            return firstDistance == secondDistance ? first.id < second.id : firstDistance < secondDistance
        }
    }
}

/// One owner for account-scoped search coverage, freshness and stale-read rejection.
@MainActor final class RouteFinderStore: ObservableObject {
    @Published private(set) var items: [RouteFindItem] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var nextCursor: String?
    private struct Coverage { let routes: [RouteFindSummary]; let cursor: String?; let date: Date }
    private var cache: [RouteFindRequest: Coverage] = [:]
    private var task: Task<Void, Never>?
    private var revision = UUID()
    private var account = ActivityAccountBoundary.current
    private var request: RouteFindRequest?
    private var serverSummaries: [RouteFindSummary] = []
    private var localRoutes: [PreparedRoute] = []
    var search: (RouteFindRequest) async throws -> RouteFindResponse = RouteFinderStore.searchRoutes

    private static func searchRoutes(_ request: RouteFindRequest) async throws -> RouteFindResponse {
        do {
            return try await APIClient.shared.findRoutes(request)
        } catch APIError.http(statusCode: 404, _, _) {
            // Older servers can still provide saved and discoverable community routes.
            if request.raceOnly == true { return .init(routes: [], nextCursor: nil) }
            let community: [CommunityRoute]
            if let near = request.near {
                let nearby = try await APIClient.shared.fetchNearbyRoutes(
                    latitude: near.latitude, longitude: near.longitude, radiusKM: near.radiusKm
                ).routes
                community = nearby.filter { route in
                    guard let distance = route.distanceFromSearchM, distance <= near.radiusKm * 1_000,
                          request.savedOnly != true || route.isBookmarked || route.isOwnedByCurrentUser else { return false }
                    return matchesLegacyQuery(route, query: request.q)
                }
            } else if request.savedOnly == true {
                community = try await APIClient.shared.fetchMyRoutes().routes.filter { matchesLegacyQuery($0, query: request.q) }
            } else {
                community = try await APIClient.shared.fetchCommunityRoutes(query: request.q ?? "").routes
            }
            return .init(routes: community.map(RouteFindSummary.community), nextCursor: nil)
        }
    }

    private static func matchesLegacyQuery(_ route: CommunityRoute, query: String?) -> Bool {
        guard let query else { return true }
        return route.name.localizedStandardContains(query) || route.owner.displayName.localizedStandardContains(query)
    }

    func load(_ request: RouteFindRequest, local: [PreparedRoute], force: Bool = false, append: Bool = false) {
        if account != ActivityAccountBoundary.current {
            cancel(); cache = [:]; items = []; serverSummaries = []; self.request = nil
            account = ActivityAccountBoundary.current
        }
        if self.request == request, loading, !force, !append {
            updateLocal(local)
            return
        }
        localRoutes = local
        let sameRequest = self.request == request
        task?.cancel(); revision = UUID(); let token = revision, owner = account
        self.request = request; failed = false
        let cached = cache[request]
        nextCursor = cached?.cursor
        if !append {
            serverSummaries = cached?.routes ?? (sameRequest ? serverSummaries : [])
            refreshItems()
        }
        if !force, let cached, Date().timeIntervalSince(cached.date) < 60 {
            nextCursor = cached.cursor; loading = false; return
        }
        loading = true
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await search(request)
                guard !Task.isCancelled, token == revision, owner == ActivityAccountBoundary.current else { return }
                cache[request] = .init(routes: response.routes, cursor: response.nextCursor, date: Date())
                if cache.count > 20, let oldest = cache.min(by: { $0.value.date < $1.value.date })?.key { cache[oldest] = nil }
                serverSummaries = append ? serverSummaries + response.routes : response.routes
                refreshItems()
                nextCursor = response.nextCursor; loading = false
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), token == revision, owner == ActivityAccountBoundary.current else { return }
                loading = false; failed = true
                ActivityDiagnosticLog.error(.sync, "route_find_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
    }
    // The only historical race mutation offered by the finder is removal of
    // an existing revision pin. There is deliberately no create-bookmark action.
    var removeRaceBookmark: (String, String) async throws -> Void = { id, revision in
        try await APIClient.shared.setRaceCourseBookmark(id: id, revisionID: revision, saved: false)
    }
    @discardableResult func removeSavedRace(_ summary: RouteFindSummary) async throws -> Bool {
        let owner = account
        guard owner == ActivityAccountBoundary.current, summary.source == "race_course",
              summary.isSaved, let race = summary.race, !Task.isCancelled else { return false }
        try await removeRaceBookmark(summary.id, race.revisionId)
        // A confirmed server removal still reconciles this account's Saved
        // state if its preview was dismissed just after the request succeeded.
        guard owner == ActivityAccountBoundary.current else { return false }
        cancel() // An overlapping pre-removal read must not restore the old pin.
        updateSaved(summary.identity, saved: false)
        return true
    }
    func matchesResults(for request: RouteFindRequest) -> Bool {
        guard account == ActivityAccountBoundary.current, var active = self.request else { return false }
        active.cursor = nil
        return active == request
    }

    func cancel() { task?.cancel(); task = nil; revision = UUID(); loading = false }
    func invalidateBookmarks() { cache = [:] }
    func updateLocal(_ routes: [PreparedRoute]) {
        guard account == ActivityAccountBoundary.current, localRoutes != routes else { return }
        localRoutes = routes
        refreshItems()
    }

    func removeSavedCommunity(_ identity: String, removedPublication: Bool, local: [PreparedRoute]) {
        guard account == ActivityAccountBoundary.current else { return }
        cancel() // Ignore overlapping reads begun before the membership change.
        localRoutes = local
        if removedPublication {
            cache = [:]
            serverSummaries.removeAll { $0.identity == identity }
            refreshItems()
        } else {
            updateSaved(identity, saved: false)
        }
    }

    func updateSaved(_ identity: String, saved: Bool) {
        cache = [:]
        if !saved {
            localRoutes.removeAll { "\($0.source.rawValue):\($0.id)" == identity }
        }
        if !saved, request?.savedOnly == true {
            serverSummaries.removeAll { $0.identity == identity }
        } else {
            serverSummaries = serverSummaries.map { item in
                guard item.identity == identity else { return item }
                var summary = item; summary.isSaved = saved
                return summary
            }
        }
        refreshItems()
    }

    private func refreshItems() {
        guard let request else { return }
        items = RouteFindItem.merge(serverSummaries, local: localRoutes, request: request)
    }
}
