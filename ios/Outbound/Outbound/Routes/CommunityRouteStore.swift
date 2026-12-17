import CoreLocation
import Combine
import Foundation

nonisolated struct RouteCoordinate: Codable, Hashable {
    let latitude: Double
    let longitude: Double
    let altitude: Double?

    init(latitude: Double, longitude: Double, altitude: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    var locationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

nonisolated enum RouteDirection: String, Codable, CaseIterable, Hashable {
    case forward
    case reverse
}

nonisolated struct PreparedRoute: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let points: [RouteCoordinate]
    let source: Source
    let activityType: ActivityType?
    let routeShape: String?
    let direction: RouteDirection
    let attribution: String?
    let preservesWorkoutContext: Bool
    // Private attachment intent; independent of geometry length and workout goals.
    var plannerTargetDistanceM: Double?
    let elevationGainM: Double?
    let elevationLossM: Double?
    let quality: RoutePlanningQuality?
    let provenance: RoutePlanningProvenance?

    nonisolated enum Source: String, Codable, Hashable { case community, imported, generated, raceCourse = "race_course" }

    init(
        id: String,
        name: String,
        points: [RouteCoordinate],
        source: Source,
        activityType: ActivityType? = nil,
        routeShape: String? = nil,
        direction: RouteDirection = .forward,
        attribution: String? = nil,
        preservesWorkoutContext: Bool = false,
        quality: RoutePlanningQuality? = nil, provenance: RoutePlanningProvenance? = nil,
        elevationGainM: Double? = nil, elevationLossM: Double? = nil, plannerTargetDistanceM: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.points = points
        self.source = source
        self.activityType = activityType
        self.routeShape = routeShape
        self.direction = direction
        self.attribution = attribution
        self.preservesWorkoutContext = preservesWorkoutContext
        self.quality = quality; self.provenance = provenance
        self.elevationGainM = elevationGainM; self.elevationLossM = elevationLossM
        self.plannerTargetDistanceM = plannerTargetDistanceM.flatMap { $0.isFinite && (1000...50000).contains($0) ? $0 : nil }
    }

    var directedPoints: [RouteCoordinate] {
        direction == .forward ? points : Array(points.reversed())
    }

    var directedElevationGainM: Double? {
        let directed = directedPoints
        if directed.allSatisfy({ $0.altitude != nil }) {
            return zip(directed,directed.dropFirst()).reduce(0.0) { $0 + max(0,$1.1.altitude! - $1.0.altitude!) }
        }
        return direction == .forward ? elevationGainM : elevationLossM
    }
    var isLoop: Bool { routeShape == "loop" }

    var hasValidCanonicalGeometry: Bool {
        let maximumCount = source == .imported ? RouteFileImporter.maximumPointCount : 100_000
        guard (2...maximumCount).contains(points.count) else { return false }
        return points.allSatisfy { point in
            point.latitude.isFinite
                && point.longitude.isFinite
                && abs(point.latitude) <= 90
                && abs(point.longitude) <= 180
                && (point.altitude?.isFinite ?? true)
        }
    }

    var isUsableForGuidance: Bool {
        guard hasValidCanonicalGeometry else { return false }
        return RouteWorkingGeometry.isRepresentableForNavigation(points)
    }

    func withDirection(_ direction: RouteDirection) -> PreparedRoute {
        PreparedRoute(
            id: id,
            name: name,
            points: points,
            source: source,
            activityType: activityType,
            routeShape: routeShape,
            direction: direction,
            attribution: attribution,
            preservesWorkoutContext: preservesWorkoutContext, quality: quality, provenance: provenance, elevationGainM: elevationGainM, elevationLossM: elevationLossM, plannerTargetDistanceM: plannerTargetDistanceM
        )
    }

    func preservingWorkoutContext() -> PreparedRoute {
        PreparedRoute(id: id, name: name, points: points, source: source, activityType: activityType,
                      routeShape: routeShape, direction: direction, attribution: attribution, preservesWorkoutContext: true, quality: quality, provenance: provenance, elevationGainM: elevationGainM, elevationLossM: elevationLossM, plannerTargetDistanceM: plannerTargetDistanceM)
    }

    /// Canonical route caches own geometry/provenance, never attachment policy or search target.
    func withoutWorkoutAttachmentPolicy(preservingPlannerTarget: Bool = false) -> PreparedRoute {
        PreparedRoute(id: id, name: name, points: points, source: source,
                      activityType: activityType, routeShape: routeShape, direction: direction,
                      attribution: attribution, preservesWorkoutContext: false, quality: quality, provenance: provenance, elevationGainM: elevationGainM, elevationLossM: elevationLossM, plannerTargetDistanceM: preservingPlannerTarget ? plannerTargetDistanceM : nil)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, points, source, activityType, routeShape, direction, attribution, preservesWorkoutContext, quality, provenance, elevationGainM, elevationLossM, plannerTargetDistanceM
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        points = try container.decode([RouteCoordinate].self, forKey: .points)
        source = try container.decode(Source.self, forKey: .source)
        activityType = try container.decodeIfPresent(ActivityType.self, forKey: .activityType)
        routeShape = try container.decodeIfPresent(String.self, forKey: .routeShape)
        direction = try container.decodeIfPresent(RouteDirection.self, forKey: .direction) ?? .forward
        attribution = try container.decodeIfPresent(String.self, forKey: .attribution)
        elevationGainM = try container.decodeIfPresent(Double.self, forKey: .elevationGainM)
        elevationLossM = try container.decodeIfPresent(Double.self, forKey: .elevationLossM)
        quality = try container.decodeIfPresent(RoutePlanningQuality.self, forKey: .quality)
        provenance = try container.decodeIfPresent(RoutePlanningProvenance.self, forKey: .provenance)
        plannerTargetDistanceM = try container.decodeIfPresent(Double.self, forKey: .plannerTargetDistanceM).flatMap { $0.isFinite && (1000...50000).contains($0) ? $0 : nil }
        preservesWorkoutContext = try container.decodeIfPresent(Bool.self, forKey: .preservesWorkoutContext) ?? false
    }
}

struct CommunityRoute: Codable, Identifiable, Hashable {
    struct Geometry: Codable, Hashable {
        let type: String
        let coordinates: [[Double]]
    }
    struct Owner: Codable, Hashable {
        let id: String
        let username: String
        let displayName: String
        let avatarUrl: String?
    }

    let id: String
    let name: String
    let description: String?
    let activityType: String
    let visibility: String
    let geometry: Geometry?
    let distanceM: Double
    let elevationGainM: Double?
    let routeShape: String
    let bookmarkCount: Int
    let completionCount: Int
    var isBookmarked: Bool
    let isOwnedByCurrentUser: Bool
    let owner: Owner
    let distanceFromSearchM: Double?

    var prepared: PreparedRoute? {
        guard let geometry,
              geometry.type == "LineString",
              (2...100_000).contains(geometry.coordinates.count)
        else { return nil }
        var points: [RouteCoordinate] = []
        points.reserveCapacity(geometry.coordinates.count)
        for value in geometry.coordinates {
            guard (2...3).contains(value.count),
                  value[0].isFinite,
                  value[1].isFinite,
                  abs(value[0]) <= 180,
                  abs(value[1]) <= 90,
                  value.count < 3 || value[2].isFinite
            else { return nil }
            points.append(RouteCoordinate(
                latitude: value[1],
                longitude: value[0],
                altitude: value.count == 3 ? value[2] : nil
            ))
        }
        let route = PreparedRoute(
            id: id,
            name: name,
            points: points,
            source: .community,
            activityType: ActivityType(rawValue: activityType),
            routeShape: routeShape
        )
        return route.isUsableForGuidance ? route : nil
    }
}

struct CommunityRouteListResponse: Decodable { let routes: [CommunityRoute] }
struct PublishCommunityRouteRequest: Encodable { let name: String }
struct RouteBookmarkResponse: Decodable { let ok: Bool; let bookmarked: Bool }
struct CommunityRouteMutationResponse: Decodable { let ok: Bool }

@MainActor
final class CommunityRouteStore: ObservableObject {
    @Published private(set) var imported: [PreparedRoute] = []
    @Published private(set) var discovered: [CommunityRoute] = []
    @Published private(set) var mine: [CommunityRoute] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var pendingLaunch: PreparedRoute?

    private let importedRoutesURL: URL
    private let communityRouteCacheURL: URL
    private let communityRouteCacheOrderURL: URL
    private var cachedCommunityRoutes: [String: PreparedRoute] = [:]
    private var cachedCommunityRouteOrder: [String] = []
    private let maximumCachedCommunityRoutes = 20
    private let maximumCachedCommunityPointCount = 100_000
    private let maximumImportedRoutes = 100
    private let maximumImportedPointCount = 250_000
    private var hasBegunAutomaticDiscoveryLoad = false
    private var hasBegunAutomaticMineLoad = false
    private var loadingOperationCount = 0

    init(fileManager: FileManager = .default, initialDiscovered: [CommunityRoute] = []) {
        discovered = initialDiscovered
        hasBegunAutomaticDiscoveryLoad = !initialDiscovered.isEmpty
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let directory = applicationSupport.appendingPathComponent("Plainstride", isDirectory: true)
        importedRoutesURL = directory.appendingPathComponent("imported-routes.json")
        communityRouteCacheURL = directory.appendingPathComponent("community-route-cache.json")
        communityRouteCacheOrderURL = directory.appendingPathComponent("community-route-cache-order.json")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: importedRoutesURL.path) {
                let decoded = try JSONDecoder().decode(
                    [PreparedRoute].self,
                    from: Data(contentsOf: importedRoutesURL)
                )
                var retained: [PreparedRoute] = []
                var retainedIDs: Set<String> = []
                var pointCount = 0
                for route in decoded where route.source != .community && route.isUsableForGuidance {
                    guard retained.count < maximumImportedRoutes,
                          !retainedIDs.contains(route.id),
                          pointCount <= maximumImportedPointCount - route.points.count
                    else { continue }
                    retained.append(route)
                    retainedIDs.insert(route.id)
                    pointCount += route.points.count
                }
                imported = retained
                if retained != decoded {
                    try JSONEncoder().encode(retained).write(to: importedRoutesURL, options: .atomic)
                }
            }
            if fileManager.fileExists(atPath: communityRouteCacheURL.path) {
                let cached = try JSONDecoder().decode([PreparedRoute].self, from: Data(contentsOf: communityRouteCacheURL))
                let valid = cached.filter { $0.source == .community && $0.isUsableForGuidance }
                    .map { $0.withoutWorkoutAttachmentPolicy() }
                cachedCommunityRoutes = valid.reduce(into: [:]) { routes, route in
                    routes[route.id] = route
                }

                let persistedOrder: [String]
                if fileManager.fileExists(atPath: communityRouteCacheOrderURL.path),
                   let decodedOrder = try? JSONDecoder().decode(
                       [String].self,
                       from: Data(contentsOf: communityRouteCacheOrderURL)
                   ) {
                    persistedOrder = decodedOrder
                } else {
                    persistedOrder = valid.map(\.id)
                }

                var orderedIDs: [String] = []
                var seenIDs: Set<String> = []
                for id in persistedOrder where cachedCommunityRoutes[id] != nil && seenIDs.insert(id).inserted {
                    orderedIDs.append(id)
                }
                for id in valid.map(\.id) where seenIDs.insert(id).inserted {
                    orderedIDs.append(id)
                }
                cachedCommunityRouteOrder = orderedIDs
                trimCommunityRouteCacheToLimits()

                let retained = cachedCommunityRouteOrder.compactMap { cachedCommunityRoutes[$0] }
                cachedCommunityRoutes = Dictionary(uniqueKeysWithValues: retained.map { ($0.id, $0) })
                if retained != cached {
                    try JSONEncoder().encode(retained).write(to: communityRouteCacheURL, options: .atomic)
                }
                try JSONEncoder().encode(cachedCommunityRouteOrder)
                    .write(to: communityRouteCacheOrderURL, options: .atomic)
            }
        } catch {
            errorMessage = String(localized: "Imported routes could not be loaded.")
        }
    }

    @discardableResult
    func beginAutomaticDiscoveryLoadIfNeeded() -> Bool {
        guard !hasBegunAutomaticDiscoveryLoad else { return false }
        hasBegunAutomaticDiscoveryLoad = true
        return true
    }

    @discardableResult
    func beginAutomaticMineLoadIfNeeded() -> Bool {
        guard !hasBegunAutomaticMineLoad else { return false }
        hasBegunAutomaticMineLoad = true
        return true
    }

    @discardableResult
    func refreshDiscovery(query: String = "") async -> Bool {
        beginLoading()
        defer { endLoading() }
        do {
            let routes = try await APIClient.shared.fetchCommunityRoutes(query: query).routes
            guard !Task.isCancelled else { return false }
            discovered = routes
            clearError()
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            errorMessage = String(localized: "Routes could not be loaded. Try again.")
            return false
        }
    }

    @discardableResult
    func search(_ query: String) async -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return await refreshDiscovery() }
        beginLoading()
        defer { endLoading() }
        do {
            let named = try await APIClient.shared.fetchCommunityRoutes(query: trimmed).routes
            let placemarks = try? await CLGeocoder().geocodeAddressString(trimmed)
            let nearby: [CommunityRoute]
            if let location = placemarks?.first?.location {
                nearby = (try? await APIClient.shared.fetchNearbyRoutes(
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude
                ).routes) ?? []
            } else {
                nearby = []
            }
            guard !Task.isCancelled else { return false }
            discovered = (named + nearby).reduce(into: []) { result, route in
                if !result.contains(where: { $0.id == route.id }) { result.append(route) }
            }
            clearError()
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            errorMessage = String(localized: "Routes could not be loaded. Try again.")
            return false
        }
    }

    @discardableResult
    func refreshMine() async -> Bool {
        beginLoading()
        defer { endLoading() }
        do {
            mine = try await APIClient.shared.fetchMyRoutes().routes
            clearError()
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            errorMessage = String(localized: "Your routes could not be loaded.")
            return false
        }
    }

    @discardableResult
    func refreshNearby(location: CLLocation) async -> Bool {
        beginLoading()
        defer { endLoading() }
        do {
            let routes = try await APIClient.shared.fetchNearbyRoutes(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude).routes
            guard !Task.isCancelled else { return false }
            discovered = routes
            clearError()
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            errorMessage = String(localized: "Nearby routes could not be loaded.")
            return false
        }
    }

    func publish(activityID: String, name: String) async -> CommunityRoute? {
        do {
            let route = try await APIClient.shared.publishRoute(activityID: activityID, name: name)
            if let prepared = route.prepared { cacheCommunityRoute(prepared) }
            mine.removeAll { $0.id == route.id }
            mine.insert(route, at: 0)
            return route
        } catch {
            errorMessage = String(localized: "Route could not be published. Try again.")
            return nil
        }
    }

    func setBookmarked(_ route: CommunityRoute, bookmarked: Bool) async -> Bool? {
        let account = ActivityAccountBoundary.current
        do {
            let response = try await APIClient.shared.setRouteBookmark(id: route.id, bookmarked: bookmarked)
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return nil }
            discovered = discovered.map { item in
                guard item.id == route.id else { return item }
                var updated = item
                updated.isBookmarked = response.bookmarked
                return updated
            }
            if response.bookmarked {
                var updated = route
                updated.isBookmarked = true
                mine.removeAll { $0.id == route.id }
                mine.insert(updated, at: 0)
                await refreshMine()
            } else {
                mine = mine.compactMap { item in
                    guard item.id == route.id else { return item }
                    guard item.isOwnedByCurrentUser else { return nil }
                    var updated = item
                    updated.isBookmarked = false
                    return updated
                }
            }
            return response.bookmarked
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), account == ActivityAccountBoundary.current else { return nil }
            ActivityDiagnosticLog.error(.sync, "route_bookmark_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            errorMessage = String(localized: "Route could not be saved. Try again.")
            return nil
        }
    }

    func removePublishedRoute(_ route: CommunityRoute) async -> Bool {
        guard route.isOwnedByCurrentUser else { return false }
        do {
            let response = try await APIClient.shared.removePublishedRoute(id: route.id)
            guard response.ok else { return false }
            mine.removeAll { $0.id == route.id }
            discovered.removeAll { $0.id == route.id }
            removeCachedCommunityRoute(id: route.id)
            return true
        } catch {
            errorMessage = String(
                localized: "route.library.remove_published.error",
                defaultValue: "Published route could not be removed. Try again."
            )
            return false
        }
    }

    @discardableResult
    func saveImported(_ route: PreparedRoute) -> Bool {
        guard route.source != .community, route.isUsableForGuidance else {
            errorMessage = RouteImportError.invalid.localizedDescription
            return false
        }
        var updated = imported.filter { $0.id != route.id }
        updated.insert(route, at: 0)
        guard updated.count <= maximumImportedRoutes,
              updated.reduce(0, { $0 + $1.points.count }) <= maximumImportedPointCount
        else {
            errorMessage = RouteImportError.storageLimit.localizedDescription
            return false
        }
        guard persistImportedRoutes(updated) else { return false }
        imported = updated
        return true
    }

    @discardableResult
    func deleteImported(_ route: PreparedRoute) -> Bool {
        let updated = imported.filter { $0.id != route.id }
        guard persistImportedRoutes(updated) else { return false }
        imported = updated
        return true
    }

    /// Preserves the same validation and cache/LRU updates as async preparation,
    /// without publishing a loading state when usable geometry is already local.
    func prepareLocallyAvailableRoute(_ route: CommunityRoute) -> PreparedRoute? {
        if let prepared = route.prepared {
#if DEBUG
            StartupUIStabilityDiagnostics.emit("ui_stability component=route_store event=prepare_succeeded source=embedded")
#endif
            cacheCommunityRoute(prepared)
            return prepared
        }
        if let cached = cachedCommunityRoutes[route.id], cached.isUsableForGuidance {
#if DEBUG
            StartupUIStabilityDiagnostics.emit("ui_stability component=route_store event=prepare_succeeded source=cache")
#endif
            cacheCommunityRoute(cached)
            return cached
        }
        return nil
    }

    func prepare(_ route: CommunityRoute) async -> PreparedRoute? {
        guard !Task.isCancelled else { return nil }
        if let prepared = prepareLocallyAvailableRoute(route) { return prepared }
        do {
#if DEBUG
            StartupUIStabilityDiagnostics.emit("ui_stability component=route_store event=prepare_requested source=network")
#endif
            let detail = try await APIClient.shared.fetchCommunityRoute(id: route.id)
            guard !Task.isCancelled else { return nil }
            guard let prepared = detail.prepared, prepared.isUsableForGuidance else {
                throw RouteImportError.invalid
            }
            cacheCommunityRoute(prepared)
#if DEBUG
            StartupUIStabilityDiagnostics.emit("ui_stability component=route_store event=prepare_succeeded source=network")
#endif
            return prepared
        } catch {
            // Cancellation is expected when the picker closes or another choice wins.
            guard !(error is CancellationError), !Task.isCancelled else { return nil }
#if DEBUG
            StartupUIStabilityDiagnostics.emit("ui_stability component=route_store event=prepare_failed error=\(ActivityDiagnosticLog.errorCategory(error))", isError: true)
#endif
            errorMessage = String(localized: "Route details could not be loaded. Try again while online.")
            return nil
        }
    }

    var locallyAvailableFinderSavedRoutes: [PreparedRoute] {
        var routes = imported
        for summary in mine where !routes.contains(where: { $0.id == summary.id }) {
            if let route = cachedCommunityRoutes[summary.id] ?? summary.prepared {
                routes.append(plannerSnapshot(route, summary: summary).route)
            }
        }
        return routes
    }

    /// Complete Saved coverage for inline finder browsing, independent of GPS and sport.
    /// Geometry stays private; this read never publishes or uploads local routes.
    func finderSavedRoutes() async throws -> [PreparedRoute] {
        let account = ActivityAccountBoundary.current
        var failed = false
        do {
            let summaries = try await APIClient.shared.fetchMyRoutes().routes
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { throw CancellationError() }
            mine = summaries
        } catch {
            guard !(error is CancellationError), !Task.isCancelled,
                  account == ActivityAccountBoundary.current else { throw CancellationError() }
            failed = true
            ActivityDiagnosticLog.error(.sync, "route_finder_saved_list_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
        var routes = imported
        for summary in mine {
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { throw CancellationError() }
            if routes.contains(where: { $0.id == summary.id }) { continue }
            if let route = cachedCommunityRoutes[summary.id] ?? summary.prepared {
                routes.append(plannerSnapshot(route, summary: summary).route)
            } else {
                do {
                    let detail = try await APIClient.shared.fetchCommunityRoute(id: summary.id)
                    guard !Task.isCancelled, account == ActivityAccountBoundary.current else { throw CancellationError() }
                    guard let route = detail.prepared else { throw RouteImportError.invalid }
                    cacheCommunityRoute(route)
                    routes.append(plannerSnapshot(route, summary: detail).route)
                } catch {
                    guard !(error is CancellationError), !Task.isCancelled,
                          account == ActivityAccountBoundary.current else { throw CancellationError() }
                    failed = true
                    ActivityDiagnosticLog.error(.sync, "route_finder_saved_detail_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                }
            }
        }
        guard account == ActivityAccountBoundary.current else { throw CancellationError() }
        if failed {
            ActivityDiagnosticLog.error(.sync, "route_finder_saved incomplete_coverage")
            // The finder keeps usable snapshots and displays retry feedback.
            throw FinderSavedReadFailure(routes: routes)
        }
        return routes
    }
    struct FinderSavedReadFailure: Error { let routes: [PreparedRoute] }

    /// Bounded private snapshots for the planner; no discovery or publication mutation.
    func plannerPersonalRoutes(matching request: LoopPlanningRequest, nearby: Bool = false) async -> [LoopPlanningSavedRoute] {
        var summaries = mine
        do { summaries = try await APIClient.shared.fetchMyRoutes().routes }
        catch {
            guard !Task.isCancelled else { return [] }
            ActivityDiagnosticLog.error(.sync, "route_planner_saved_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
        }
        var routes = imported.map { LoopPlanningSavedRoute(route: $0, elevationGainM: nil) }
        // Filter metadata before the bounded detail budget so unrelated routes
        // cannot starve matching saved routes or trigger unnecessary requests.
        let matches = summaries.filter { summary in
            guard summary.activityType == request.activityType.rawValue else { return false }
            if !nearby && (summary.routeShape != "loop" || abs(summary.distanceM / request.targetDistanceM - 1) > 0.1) { return false }
            if let first = (cachedCommunityRoutes[summary.id] ?? summary.prepared)?.directedPoints.first {
                return LoopPlanningCacheEntry.distance(request.start, .init(.init(latitude: first.latitude, longitude: first.longitude))) <= (nearby ? 25000 : 2000)
            }
            return true // Summaries without geometry need a bounded detail lookup.
        }
        for summary in matches.prefix(12) {
            guard !Task.isCancelled else { return [] }
            if let route = cachedCommunityRoutes[summary.id] ?? summary.prepared { routes.append(plannerSnapshot(route, summary: summary)); continue }
            do {
                let detail = try await APIClient.shared.fetchCommunityRoute(id: summary.id)
                if let route = detail.prepared { routes.append(plannerSnapshot(route, summary: detail)) }
            } catch {
                guard !Task.isCancelled else { return [] }
                ActivityDiagnosticLog.error(.sync, "route_planner_saved_detail_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            }
        }
        return routes
    }

    private func plannerSnapshot(_ route: PreparedRoute, summary: CommunityRoute) -> LoopPlanningSavedRoute {
        let canonical = PreparedRoute(id: route.id, name: route.name, points: route.points, source: route.source,
            activityType: route.activityType, routeShape: route.routeShape, direction: route.direction,
            attribution: route.attribution ?? summary.owner.displayName, quality: route.quality, provenance: route.provenance, elevationGainM: route.elevationGainM ?? summary.elevationGainM, elevationLossM: route.elevationLossM)
        return .init(route: canonical, elevationGainM: summary.elevationGainM)
    }

    func cachedPreparedRoute(id: String) -> PreparedRoute? {
        guard let route = cachedCommunityRoutes[id] else { return nil }
        touchCachedCommunityRoute(id: id)
        persistCommunityRouteCacheOrder()
        return route
    }

    /// Selection succeeds only after an atomic canonical snapshot is durable.
    /// Social Save uses the canonical bookmark owner for public routes and local
    /// persistence for private routes. It never writes the launch selection.
    func saveFinderRoute(_ route: PreparedRoute) async -> Bool {
        if route.source == .raceCourse {
            guard let revision = route.provenance?.trailId else { return false }
            let account = ActivityAccountBoundary.current
            do {
                try await APIClient.shared.setRaceCourseBookmark(id: route.id, revisionID: revision, saved: true)
                return !Task.isCancelled && account == ActivityAccountBoundary.current
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return false }
                ActivityDiagnosticLog.error(.sync, "race_course_save_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
                return false
            }
        }
        guard route.source == .community else { return persistPlannerSelection(route) }
        let account = ActivityAccountBoundary.current
        do {
            let summary = try await APIClient.shared.fetchCommunityRoute(id: route.id)
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return false }
            return await setBookmarked(summary, bookmarked: true) == true
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return false }
            ActivityDiagnosticLog.error(.sync, "route_finder_save_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            return false
        }
    }

    func persistPlannerSelection(_ route: PreparedRoute) -> Bool {
        guard route.isUsableForGuidance else { return false }
        if route.source != .community {
            var canonical = route
            canonical.plannerTargetDistanceM = nil
            return saveImported(canonical)
        }
        cacheCommunityRoute(route)
        do {
            try JSONEncoder().encode(cachedCommunityRouteOrder.compactMap { cachedCommunityRoutes[$0] })
                .write(to: communityRouteCacheURL, options: .atomic)
            try JSONEncoder().encode(cachedCommunityRouteOrder).write(to: communityRouteCacheOrderURL, options: .atomic)
            return true
        } catch {
            ActivityDiagnosticLog.error(.persistence, "route_planner_selection_save_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            return false
        }
    }

    @discardableResult func launch(_ route: PreparedRoute) -> Bool {
        guard ActivityLaunchPreferenceStore.selectRoute(route) else {
            errorMessage = String(localized: "route.planner.save_failed", defaultValue: "Route could not be saved on this device. Try again.")
            return false
        }
        pendingLaunch = route
        return true
    }
    func consumeLaunch() { pendingLaunch = nil }

    private func beginLoading() {
        loadingOperationCount += 1
        if loadingOperationCount == 1 {
            isLoading = true
        }
    }

    private func endLoading() {
        loadingOperationCount = max(0, loadingOperationCount - 1)
        if loadingOperationCount == 0 {
            isLoading = false
        }
    }

    private func clearError() {
        if errorMessage != nil {
            errorMessage = nil
        }
    }

    private func persistImportedRoutes(_ routes: [PreparedRoute]) -> Bool {
        do {
            let data = try JSONEncoder().encode(routes)
            try data.write(to: importedRoutesURL, options: .atomic)
            return true
        } catch {
            ActivityDiagnosticLog.error(.persistence, "route_local_save_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            errorMessage = String(localized: "Imported routes could not be saved.")
            return false
        }
    }

    private func cacheCommunityRoute(_ incomingRoute: PreparedRoute) {
        let route = incomingRoute.withoutWorkoutAttachmentPolicy()
        guard route.source == .community, route.isUsableForGuidance else { return }
        let geometryChanged = cachedCommunityRoutes[route.id] != route
        cachedCommunityRoutes[route.id] = route
        touchCachedCommunityRoute(id: route.id)
        let didEvict = trimCommunityRouteCacheToLimits()
        let retained = cachedCommunityRouteOrder.compactMap { cachedCommunityRoutes[$0] }
        cachedCommunityRoutes = Dictionary(uniqueKeysWithValues: retained.map { ($0.id, $0) })
        guard geometryChanged || didEvict else {
            persistCommunityRouteCacheOrder()
            return
        }
        do {
            try JSONEncoder().encode(retained).write(to: communityRouteCacheURL, options: .atomic)
            try JSONEncoder().encode(cachedCommunityRouteOrder)
                .write(to: communityRouteCacheOrderURL, options: .atomic)
        } catch {
            errorMessage = String(localized: "Route details could not be saved for offline use.")
        }
    }

    private func touchCachedCommunityRoute(id: String) {
        cachedCommunityRouteOrder.removeAll { $0 == id }
        cachedCommunityRouteOrder.append(id)
    }

    @discardableResult
    private func trimCommunityRouteCacheToLimits() -> Bool {
        var didEvict = false
        var pointCount = cachedCommunityRouteOrder.reduce(0) {
            $0 + (cachedCommunityRoutes[$1]?.points.count ?? 0)
        }
        while cachedCommunityRouteOrder.count > maximumCachedCommunityRoutes
            || pointCount > maximumCachedCommunityPointCount {
            guard let evictedID = cachedCommunityRouteOrder.first else { break }
            cachedCommunityRouteOrder.removeFirst()
            if let evicted = cachedCommunityRoutes.removeValue(forKey: evictedID) {
                pointCount -= evicted.points.count
            }
            didEvict = true
        }
        return didEvict
    }

    private func persistCommunityRouteCacheOrder() {
        do {
            try JSONEncoder().encode(cachedCommunityRouteOrder)
                .write(to: communityRouteCacheOrderURL, options: .atomic)
        } catch {
            errorMessage = String(localized: "Route details could not be saved for offline use.")
        }
    }

    private func removeCachedCommunityRoute(id: String) {
        cachedCommunityRoutes.removeValue(forKey: id)
        cachedCommunityRouteOrder.removeAll { $0 == id }
        let retained = cachedCommunityRouteOrder.compactMap { cachedCommunityRoutes[$0] }
        do {
            try JSONEncoder().encode(retained).write(to: communityRouteCacheURL, options: .atomic)
            try JSONEncoder().encode(cachedCommunityRouteOrder)
                .write(to: communityRouteCacheOrderURL, options: .atomic)
        } catch {
            errorMessage = String(localized: "Route details could not be saved for offline use.")
        }
    }
}

enum RouteImportError: LocalizedError {
    case unsupported
    case invalid
    case tooLarge
    case storageLimit
    var errorDescription: String? {
        switch self {
        case .unsupported: String(localized: "Choose a GPX or GeoJSON route file.")
        case .invalid: String(localized: "This file does not contain a valid route.")
        case .tooLarge: String(localized: "This route file is too large. Choose a file with no more than 50,000 points.")
        case .storageLimit:
            String(
                localized: "route.import.error.storage_limit",
                defaultValue: "Imported route storage is full. Delete a route and try again."
            )
        }
    }
}

enum RouteFileImporter {
    static let maximumFileBytes = 12 * 1_024 * 1_024
    static let maximumPointCount = 50_000

    static func parse(data: Data, filename: String) throws -> PreparedRoute {
        guard data.count <= maximumFileBytes else { throw RouteImportError.tooLarge }
        let ext = (filename as NSString).pathExtension.lowercased()
        let points: [RouteCoordinate]
        if ext == "gpx" { points = try GPXRouteParser.parse(data, maximumPointCount: maximumPointCount) }
        else if ext == "geojson" || ext == "json" { points = try geoJSONPoints(data) }
        else { throw RouteImportError.unsupported }
        guard points.count >= 2, points.count <= maximumPointCount else { throw RouteImportError.invalid }
        let route = PreparedRoute(id: UUID().uuidString, name: (filename as NSString).deletingPathExtension, points: points, source: .imported)
        guard route.isUsableForGuidance else { throw RouteImportError.invalid }
        return route
    }

    private static func geoJSONPoints(_ data: Data) throws -> [RouteCoordinate] {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let geometry = (object?["type"] as? String) == "Feature" ? object?["geometry"] as? [String: Any] : object
        let geometryType = geometry?["type"] as? String
        let coordinates: [[Any]]
        switch geometryType {
        case "LineString":
            guard let line = geometry?["coordinates"] as? [[Any]] else {
                throw RouteImportError.invalid
            }
            coordinates = line
        case "MultiLineString":
            guard let lines = geometry?["coordinates"] as? [[[Any]]],
                  lines.allSatisfy({ $0.count >= 2 })
            else { throw RouteImportError.invalid }
            coordinates = lines.flatMap { $0 }
        default:
            throw RouteImportError.invalid
        }
        guard coordinates.count <= maximumPointCount else { throw RouteImportError.tooLarge }
        return try coordinates.map { value in
            guard value.count >= 2,
                  let longitude = finiteDouble(value[0]),
                  let latitude = finiteDouble(value[1]),
                  abs(latitude) <= 90,
                  abs(longitude) <= 180
            else { throw RouteImportError.invalid }
            let altitude = value.count > 2 ? finiteDouble(value[2]) : nil
            if value.count > 2, altitude == nil { throw RouteImportError.invalid }
            return RouteCoordinate(latitude: latitude, longitude: longitude, altitude: altitude)
        }
    }

    private static func finiteDouble(_ value: Any) -> Double? {
        let number: Double?
        if let value = value as? Double { number = value }
        else if let value = value as? NSNumber { number = value.doubleValue }
        else { number = nil }
        return number?.isFinite == true ? number : nil
    }
}

private final class GPXRouteParser: NSObject, XMLParserDelegate {
    private var points: [RouteCoordinate] = []
    private var pending: (Double, Double)?
    private var text = ""
    private var elevation: Double?
    private var maximumPointCount = 0
    private var exceededPointLimit = false
    private var invalidCoordinate = false

    static func parse(_ data: Data, maximumPointCount: Int) throws -> [RouteCoordinate] {
        let delegate = GPXRouteParser()
        delegate.maximumPointCount = maximumPointCount
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        let parsed = parser.parse()
        if delegate.exceededPointLimit { throw RouteImportError.tooLarge }
        guard parsed, !delegate.invalidCoordinate else { throw RouteImportError.invalid }
        return delegate.points
    }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) {
        text = ""
        guard ["trkpt", "rtept"].contains(elementName) else { return }
        pending = nil
        elevation = nil
        guard let lat = attributeDict["lat"].flatMap(Double.init),
              let lon = attributeDict["lon"].flatMap(Double.init),
              lat.isFinite,
              lon.isFinite,
              abs(lat) <= 90,
              abs(lon) <= 180
        else {
            invalidCoordinate = true
            parser.abortParsing()
            return
        }
        pending = (lat, lon)
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "ele" {
            let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
            elevation = value?.isFinite == true ? value : nil
        }
        if ["trkpt", "rtept"].contains(elementName), let pending {
            guard points.count < maximumPointCount else {
                exceededPointLimit = true
                parser.abortParsing()
                return
            }
            points.append(RouteCoordinate(latitude: pending.0, longitude: pending.1, altitude: elevation))
            self.pending = nil
        }
    }
}
