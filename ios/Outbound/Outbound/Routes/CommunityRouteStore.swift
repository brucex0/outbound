import CoreLocation
import Combine
import Foundation

nonisolated enum RouteDirection: String, Codable, CaseIterable, Hashable {
    case forward
    case reverse
}

nonisolated struct PreparedRoute: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let points: [RouteCoordinate]
    /// Start indices in canonical point order. Nil denotes the legacy single line.
    let segmentStarts: [Int]?
    let waypoints: [GPXRouteWaypoint]?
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
        elevationGainM: Double? = nil, elevationLossM: Double? = nil, plannerTargetDistanceM: Double? = nil,
        segmentStarts: [Int]? = nil, waypoints: [GPXRouteWaypoint]? = nil
    ) {
        self.id = id
        self.name = name
        self.points = points
        self.segmentStarts = segmentStarts
        self.waypoints = waypoints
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

    private var hasValidSegmentStarts: Bool {
        guard let segmentStarts else { return true }
        return segmentStarts.first == 0 && (segmentStarts.last ?? 0) < points.count
            && zip(segmentStarts, segmentStarts.dropFirst()).allSatisfy(<)
    }

    private var canonicalSegments: [[RouteCoordinate]] {
        guard !points.isEmpty, hasValidSegmentStarts else { return [] }
        guard let segmentStarts else { return [points] }
        return zip(segmentStarts, segmentStarts.dropFirst() + [points.count]).map { start, end in
            Array(points[start..<end])
        }
    }

    var directedSegments: [[RouteCoordinate]] {
        let segments = canonicalSegments
        return direction == .forward ? segments : segments.reversed().map { Array($0.reversed()) }
    }

    var canonicalDistanceM: Double {
        canonicalSegments.reduce(0) { total, segment in
            zip(segment, segment.dropFirst()).reduce(total) { distance, pair in
                distance + CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
                    .distance(from: CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude))
            }
        }
    }

    var directedElevationGainM: Double? {
        let fallback = direction == .forward ? elevationGainM : elevationLossM
        if segmentStarts == nil, points.contains(where: { $0.altitude == nil }) { return fallback }
        var total: Double?
        for segment in directedSegments {
            for (start, end) in zip(segment, segment.dropFirst()) {
                guard let from = start.altitude, let to = end.altitude else { continue }
                total = (total ?? 0) + max(0, to - from)
            }
        }
        return total ?? (segmentStarts == nil ? 0 : fallback)
    }
    var isLoop: Bool { routeShape == "loop" }

    var hasValidCanonicalGeometry: Bool {
        let maximumCount = source == .imported ? RouteFileImporter.maximumPointCount : 100_000
        guard (2...maximumCount).contains(points.count), hasValidSegmentStarts else { return false }
        return points.allSatisfy { point in
            point.latitude.isFinite
                && point.longitude.isFinite
                && abs(point.latitude) <= 90
                && abs(point.longitude) <= 180
                && (point.altitude?.isFinite ?? true)
        }
    }

    var hasSegmentGaps: Bool {
        guard hasValidSegmentStarts, let segmentStarts else { return false }
        return segmentStarts.dropFirst().contains { index in
            let before = points[index - 1], after = points[index]
            return before.latitude != after.latitude || before.longitude != after.longitude
        }
    }

    var isUsableForGuidance: Bool {
        guard hasValidCanonicalGeometry, !hasSegmentGaps else { return false }
        return RouteWorkingGeometry.isRepresentableForNavigation(points)
    }

    fileprivate var isValidForLocalStorage: Bool {
        guard source != .community else { return false }
        // A GPX can be saved and exported even when navigation can't simplify it safely.
        if source == .imported, segmentStarts != nil {
            return hasValidCanonicalGeometry && canonicalDistanceM > 0
        }
        return isUsableForGuidance
    }

    fileprivate var storedPointCount: Int { points.count + (waypoints?.count ?? 0) }

    func withDirection(_ direction: RouteDirection) -> PreparedRoute {
        copy(direction: direction)
    }

    func withName(_ name: String) -> PreparedRoute {
        copy(name: name)
    }

    func preservingWorkoutContext() -> PreparedRoute {
        copy(preservesWorkoutContext: true)
    }

    /// Canonical route caches own geometry/provenance, never attachment policy or search target.
    func withoutWorkoutAttachmentPolicy(preservingPlannerTarget: Bool = false) -> PreparedRoute {
        copy(preservesWorkoutContext: false, preservingPlannerTarget: preservingPlannerTarget)
    }

    fileprivate func copy(
        id: String? = nil, name: String? = nil, direction: RouteDirection? = nil,
        preservesWorkoutContext: Bool? = nil, preservingPlannerTarget: Bool = true
    ) -> PreparedRoute {
        PreparedRoute(id: id ?? self.id, name: name ?? self.name, points: points, source: source,
                      activityType: activityType, routeShape: routeShape, direction: direction ?? self.direction,
                      attribution: attribution, preservesWorkoutContext: preservesWorkoutContext ?? self.preservesWorkoutContext,
                      quality: quality, provenance: provenance, elevationGainM: elevationGainM, elevationLossM: elevationLossM,
                      plannerTargetDistanceM: preservingPlannerTarget ? plannerTargetDistanceM : nil,
                      segmentStarts: segmentStarts, waypoints: waypoints)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, points, source, activityType, routeShape, direction, attribution, preservesWorkoutContext, quality, provenance, elevationGainM, elevationLossM, plannerTargetDistanceM
        case segmentStarts, waypoints
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        points = try container.decode([RouteCoordinate].self, forKey: .points)
        segmentStarts = try container.decodeIfPresent([Int].self, forKey: .segmentStarts)
        waypoints = try container.decodeIfPresent([GPXRouteWaypoint].self, forKey: .waypoints)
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
    @Published private(set) var importedRouteRemovalRevision = 0
    @Published private(set) var discovered: [CommunityRoute] = []
    private struct SavedMembership {
        let account: ActivityAccountContext
        let routes: [CommunityRoute]
    }

    @Published private var savedMembership: SavedMembership?
    // A read started before a confirmed mutation cannot replace its membership.
    @Published private(set) var savedMembershipRevision = 0
    private(set) var mine: [CommunityRoute] {
        get {
            guard let savedMembership, savedMembership.account == ActivityAccountBoundary.current else { return [] }
            return savedMembership.routes
        }
        set { savedMembership = SavedMembership(account: ActivityAccountBoundary.current, routes: newValue) }
    }
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var pendingLaunch: PreparedRoute?

    private struct ImportedRouteLibrary: Codable {
        let routes: [PreparedRoute]
        let appliedShareIDs: [UUID]
        let pendingMapsShareArrival: MapsShareArrival?
    }

    private struct MapsShareArrival: Codable, Equatable {
        let id: UUID
        let scope: UUID
    }

    enum MapsShareSaveResult: Equatable {
        case applied
        case alreadyApplied
        case failed
    }

    @Published private var pendingMapsShareArrival: MapsShareArrival?
    private var needsMapsShareArrivalCompletionRetry = false
    private var appliedShareIDs: [UUID] = []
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
    private var automaticMineLoadAccount: ActivityAccountContext?
    private var loadingOperationCount = 0

    init(fileManager: FileManager = .default, initialDiscovered: [CommunityRoute] = []) {
        discovered = initialDiscovered
        hasBegunAutomaticDiscoveryLoad = !initialDiscovered.isEmpty
        let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let directory = applicationSupport.appendingPathComponent("Plainstride", isDirectory: true)
        let importedFilename: String
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-OutboundUITestRouteImportFixture"),
           let value = arguments.dropFirst(index + 1).first, let fixtureID = UUID(uuidString: value) {
            importedFilename = "imported-routes-fixture-\(fixtureID.uuidString).json"
        } else {
            importedFilename = "imported-routes.json"
        }
        #else
        importedFilename = "imported-routes.json"
        #endif
        importedRoutesURL = directory.appendingPathComponent(importedFilename)
        communityRouteCacheURL = directory.appendingPathComponent("community-route-cache.json")
        communityRouteCacheOrderURL = directory.appendingPathComponent("community-route-cache-order.json")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: importedRoutesURL.path) {
                let data = try Data(contentsOf: importedRoutesURL)
                let decoder = JSONDecoder()
                let decoded: [PreparedRoute]
                if let library = try? decoder.decode(ImportedRouteLibrary.self, from: data) {
                    decoded = library.routes
                    appliedShareIDs = library.appliedShareIDs
                    pendingMapsShareArrival = library.pendingMapsShareArrival
                } else {
                    decoded = try decoder.decode([PreparedRoute].self, from: data)
                }
                var retained: [PreparedRoute] = []
                var retainedIDs: Set<String> = []
                var pointCount = 0
                for route in decoded where route.isValidForLocalStorage {
                    guard retained.count < maximumImportedRoutes,
                          !retainedIDs.contains(route.id),
                          pointCount <= maximumImportedPointCount - route.storedPointCount
                    else { continue }
                    retained.append(route)
                    retainedIDs.insert(route.id)
                    pointCount += route.storedPointCount
                }
                imported = retained
                if let arrival = pendingMapsShareArrival, !retainedIDs.contains(arrival.id.uuidString) {
                    pendingMapsShareArrival = nil
                }
                if retained != decoded {
                    _ = persistImportedRoutes(retained, appliedShareIDs: appliedShareIDs,
                                              arrival: pendingMapsShareArrival)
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
        let account = ActivityAccountBoundary.current
        guard automaticMineLoadAccount != account else { return false }
        automaticMineLoadAccount = account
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

    private func refreshSavedMembership(for account: ActivityAccountContext) async throws {
        while !Task.isCancelled, account == ActivityAccountBoundary.current {
            let mutation = savedMembershipRevision
            let routes = try await APIClient.shared.fetchMyRoutes().routes
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { break }
            // A concurrent edit invalidated the response. Re-read to preserve full coverage.
            guard mutation == savedMembershipRevision else { continue }
            mine = routes
            return
        }
        throw CancellationError()
    }

    @discardableResult
    func refreshMine() async -> Bool {
        let account = ActivityAccountBoundary.current
        beginLoading()
        defer { endLoading() }
        do {
            try await refreshSavedMembership(for: account)
            clearError()
            return true
        } catch {
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return false }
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
        let account = ActivityAccountBoundary.current
        do {
            let route = try await APIClient.shared.publishRoute(activityID: activityID, name: name)
            guard account == ActivityAccountBoundary.current else { return nil }
            if let prepared = route.prepared { cacheCommunityRoute(prepared) }
            savedMembershipRevision += 1
            mine.removeAll { $0.id == route.id }
            mine.insert(route, at: 0)
            return route
        } catch {
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return nil }
            errorMessage = String(localized: "Route could not be published. Try again.")
            return nil
        }
    }

    func recordSavedRaceChange() { savedMembershipRevision += 1 }

    func setBookmarked(_ route: CommunityRoute, bookmarked: Bool) async -> Bool? {
        let account = ActivityAccountBoundary.current
        do {
            let response = try await APIClient.shared.setRouteBookmark(id: route.id, bookmarked: bookmarked)
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return nil }
            savedMembershipRevision += 1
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
        let account = ActivityAccountBoundary.current
        do {
            let response = try await ActivityAccountBoundary.$operation.withValue(account) {
                try await APIClient.shared.removePublishedRoute(id: route.id)
            }
            guard account == ActivityAccountBoundary.current else { return false }
            guard response.ok else {
                ActivityDiagnosticLog.error(.sync, "route_remove_publication_failed category=unconfirmed")
                return false
            }
            savedMembershipRevision += 1
            mine.removeAll { $0.id == route.id }
            discovered.removeAll { $0.id == route.id }
            removeCachedCommunityRoute(id: route.id)
            return true
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), account == ActivityAccountBoundary.current else { return false }
            ActivityDiagnosticLog.error(.sync, "route_remove_publication_failed category=\(ActivityDiagnosticLog.errorCategory(error))")
            errorMessage = String(
                localized: "route.library.remove_published.error",
                defaultValue: "Published route could not be removed. Try again."
            )
            return false
        }
    }

    /// The route, replay receipt, and pending arrival commit together.
    func applyGoogleMapsShareSave(_ save: GoogleMapsRouteSave) -> MapsShareSaveResult {
        if appliedShareIDs.contains(save.id) { return .alreadyApplied }
        guard save.route.hasValidGeometry else {
            ActivityDiagnosticLog.error(.persistence, "maps_share_save_failed reason=invalid_geometry")
            errorMessage = RouteImportError.invalid.localizedDescription
            return .failed
        }
        let route = PreparedRoute(
            id: save.id.uuidString, name: save.route.name, points: save.route.points, source: .imported,
            activityType: save.route.mode == .cycling ? .cycling : nil,
            routeShape: save.route.isLoop ? "loop" : nil, waypoints: save.route.waypoints
        )
        // Keep a bounded receipt window. The queue drains FIFO and stops when acknowledgement fails.
        let receipts = Array((appliedShareIDs + [save.id]).suffix(GPXShareInbox.maximumQueuedSaves * 2))
        let arrival = MapsShareArrival(id: save.id, scope: save.scope)
        return saveImported(route, appliedShareIDs: receipts, arrival: arrival) ? .applied : .failed
    }

    func mapsShareArrival(scope: UUID) -> PreparedRoute? {
        guard let arrival = pendingMapsShareArrival, arrival.scope == scope else { return nil }
        return imported.first { $0.id == arrival.id.uuidString }
    }

    /// A visible opening completes only its own delivery. An in-memory completion
    /// prevents repeated openings while the next eligible activation retries a failed write.
    func completeMapsShareArrival(scope: UUID, routeID: String) {
        guard let arrival = pendingMapsShareArrival, arrival.scope == scope, arrival.id.uuidString == routeID else { return }
        pendingMapsShareArrival = nil
        needsMapsShareArrivalCompletionRetry = true
        retryMapsShareArrivalCompletion()
    }

    func retryMapsShareArrivalCompletion() {
        guard needsMapsShareArrivalCompletionRetry else { return }
        _ = persistImportedRoutes(imported, appliedShareIDs: appliedShareIDs,
                                  arrival: pendingMapsShareArrival, reportsFailureToUI: false)
    }

    @discardableResult
    func saveImported(_ route: PreparedRoute) -> Bool {
        saveImported(route, appliedShareIDs: appliedShareIDs, arrival: pendingMapsShareArrival)
    }

    private func saveImported(_ route: PreparedRoute, appliedShareIDs: [UUID], arrival: MapsShareArrival?) -> Bool {
        guard route.isValidForLocalStorage else {
            ActivityDiagnosticLog.error(.persistence, "route_local_save_failed reason=invalid_geometry")
            errorMessage = RouteImportError.invalid.localizedDescription
            return false
        }
        var updated = imported.filter { $0.id != route.id }
        updated.insert(route, at: 0)
        guard updated.count <= maximumImportedRoutes,
              updated.reduce(0, { $0 + $1.storedPointCount }) <= maximumImportedPointCount
        else {
            ActivityDiagnosticLog.error(.persistence, "route_local_save_failed reason=capacity")
            errorMessage = RouteImportError.storageLimit.localizedDescription
            return false
        }
        guard persistImportedRoutes(updated, appliedShareIDs: appliedShareIDs, arrival: arrival) else { return false }
        self.appliedShareIDs = appliedShareIDs
        if pendingMapsShareArrival != arrival { pendingMapsShareArrival = arrival }
        imported = updated
        return true
    }

    func renameImported(_ route: PreparedRoute, name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let current = imported.first(where: { $0.id == route.id }) else { return false }
        return saveImported(current.withName(name))
    }

    @discardableResult
    func deleteImported(_ route: PreparedRoute) -> Bool {
        let updated = imported.filter { $0.id != route.id }
        let arrival = pendingMapsShareArrival?.id.uuidString == route.id ? nil : pendingMapsShareArrival
        guard persistImportedRoutes(updated, appliedShareIDs: appliedShareIDs, arrival: arrival) else { return false }
        if pendingMapsShareArrival != arrival { pendingMapsShareArrival = arrival }
        imported = updated
        importedRouteRemovalRevision += 1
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
            try await refreshSavedMembership(for: account)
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
        let currentMembership = Set(mine.map(\.id))
        routes.removeAll { $0.source == .community && !currentMembership.contains($0.id) }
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
            attribution: route.attribution ?? summary.owner.displayName, quality: route.quality, provenance: route.provenance,
            elevationGainM: route.elevationGainM ?? summary.elevationGainM, elevationLossM: route.elevationLossM,
            segmentStarts: route.segmentStarts, waypoints: route.waypoints)
        return .init(route: canonical, elevationGainM: summary.elevationGainM)
    }

    func cachedPreparedRoute(id: String) -> PreparedRoute? {
        guard let route = cachedCommunityRoutes[id] else { return nil }
        touchCachedCommunityRoute(id: id)
        persistCommunityRouteCacheOrder()
        return route
    }

    @discardableResult func launch(_ route: PreparedRoute) -> Bool {
        // A live/recoverable session owns the recorder and its route. Merely
        // browsing or requesting another setup must not mutate that session.
        guard route.isUsableForGuidance else { return false }
        guard !ActivityFlowStore.shared.hasUnfinishedSession else {
            errorMessage = String(localized: "route.find.finish_current", defaultValue: "Finish your current activity before using another route.")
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

    private func persistImportedRoutes(
        _ routes: [PreparedRoute], appliedShareIDs: [UUID], arrival: MapsShareArrival?, reportsFailureToUI: Bool = true
    ) -> Bool {
        do {
            let encoder = JSONEncoder()
            let data = try appliedShareIDs.isEmpty
                ? encoder.encode(routes)
                : encoder.encode(ImportedRouteLibrary(routes: routes, appliedShareIDs: appliedShareIDs,
                                                        pendingMapsShareArrival: arrival))
            try data.write(to: importedRoutesURL, options: .atomic)
            needsMapsShareArrivalCompletionRetry = false
            return true
        } catch {
            let operation = reportsFailureToUI ? "route_local_save_failed" : "maps_share_arrival_completion_failed"
            ActivityDiagnosticLog.error(.persistence, "\(operation) category=\(ActivityDiagnosticLog.errorCategory(error))")
            if reportsFailureToUI { errorMessage = String(localized: "Imported routes could not be saved.") }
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

nonisolated enum RouteImportError: LocalizedError {
    case unsupported
    case invalid
    case tooLarge
    case gpx(GPXRouteParseError)
    case storageLimit
    var errorDescription: String? {
        switch self {
        case .unsupported: String(localized: "Choose a GPX or GeoJSON route file.")
        case .invalid: String(localized: "This file does not contain a valid route.")
        case .tooLarge: String(localized: "This route file is too large. Choose a file with no more than 50,000 points.")
        case .gpx(let error): error.errorDescription
        case .storageLimit:
            String(
                localized: "route.import.error.storage_limit",
                defaultValue: "Imported route storage is full. Delete a route and try again."
            )
        }
    }
}

nonisolated enum RouteFileImporter {
    static let maximumFileBytes = GPXShareFile.maximumFileBytes
    static let maximumPointCount = GPXShareFile.maximumPointCount

    static func parse(data: Data, filename: String, id: String = UUID().uuidString) throws -> PreparedRoute {
        guard let route = try candidateRoutes(data: data, filename: filename, id: id).first else {
            throw RouteImportError.invalid
        }
        return route
    }

    static func candidateRoutes(data: Data, filename: String, id: String = UUID().uuidString) throws -> [PreparedRoute] {
        let ext = (filename as NSString).pathExtension.lowercased()
        let filenameTitle = (filename as NSString).deletingPathExtension
        if ext == "gpx" {
            do { return try gpxCandidates(data: data, filenameTitle: filenameTitle, id: id) }
            catch { throw RouteImportError.gpx(error) }
        }
        guard data.count <= maximumFileBytes else { throw RouteImportError.tooLarge }
        guard ext == "geojson" || ext == "json" else { throw RouteImportError.unsupported }
        let points = try geoJSONPoints(data)
        guard points.count >= 2, points.count <= maximumPointCount else { throw RouteImportError.invalid }
        let route = PreparedRoute(id: id, name: filenameTitle, points: points, source: .imported)
        guard route.isUsableForGuidance else { throw RouteImportError.invalid }
        return [route]
    }

    private static func gpxCandidates(data: Data, filenameTitle: String, id: String) throws(GPXRouteParseError) -> [PreparedRoute] {
        let document = try GPXRouteParser.parseDocument(data)
        let waypoints = document.waypoints.isEmpty ? nil : document.waypoints
        var candidates: [(route: PreparedRoute, distanceM: Double)] = []
        for (index, group) in document.routes.enumerated() {
            var points: [RouteCoordinate] = []
            var segmentStarts: [Int] = []
            for segment in group.segments {
                segmentStarts.append(points.count)
                points.append(contentsOf: segment)
            }
            let route = PreparedRoute(
                id: "\(id)#gpx-\(index + 1)", name: group.name ?? document.title ?? filenameTitle,
                points: points, source: .imported, segmentStarts: segmentStarts, waypoints: waypoints
            )
            let distance = route.canonicalDistanceM
            if distance > 0 { candidates.append((route, distance)) }
        }
        guard !candidates.isEmpty else {
            let error: GPXRouteParseError = document.routes.isEmpty && waypoints != nil ? .waypointsOnly : .noRoute
            throw GPXRouteParser.report(error)
        }

        let originalNames = Set(candidates.map { $0.route.name })
        var usedNames: Set<String> = []
        var nextSuffix: [String: Int] = [:]
        for index in candidates.indices {
            let route = candidates[index].route
            guard !usedNames.insert(route.name).inserted else { continue }
            var suffix = nextSuffix[route.name, default: 2]
            var name = "\(route.name) (\(suffix))"
            while originalNames.contains(name) {
                suffix += 1
                name = "\(route.name) (\(suffix))"
            }
            nextSuffix[route.name] = suffix + 1
            candidates[index].route = route.withName(name)
        }

        candidates.sort { $0.distanceM > $1.distanceM } // Ties stay in document order.
        candidates[0].route = candidates[0].route.copy(id: id)
        return candidates.map(\.route)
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
