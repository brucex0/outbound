import Combine
import Foundation

struct RouteImportDraft: Identifiable, Equatable {
    enum Input: Equatable {
        case files([PreparedRoute])
        case googleMaps(URL)
        case failure(String)
    }

    let id: UUID
    let input: Input
    let source: GPXShareSource

    init(id: UUID = UUID(), input: Input, source: GPXShareSource) {
        self.id = id
        self.input = input
        self.source = source
    }
}

@MainActor
final class RouteImportPreviewModel: ObservableObject {
    struct Stop: Identifiable {
        let id = UUID()
        var input: String
        var parsed: GoogleMapsRouteStop?
        var coordinate: RouteCoordinate?
        var issue: String?
        var isCurrentLocation = false
    }

    let draft: RouteImportDraft
    @Published private(set) var alternatives: [PreparedRoute] = []
    @Published private(set) var route: PreparedRoute?
    @Published private(set) var distance: Double?
    private(set) var mapRevision = 0
    @Published private(set) var stops: [Stop] = []
    @Published private(set) var loadError: String?
    private(set) var canRetryLoad = false
    @Published private(set) var routeError: String?
    @Published private(set) var loading = true
    @Published private(set) var rebuilding = false
    @Published private(set) var revision = 0
    @Published private(set) var walkingInsteadOfDriving = false
    @Published var name = ""

    private var mode: GoogleMapsRouteMode = .walking
    private var loaded = false
    private let rebuilder = GoogleMapsRouteRebuilder()
    private let location = CoreLocationLoopProvider()

    init(draft: RouteImportDraft) { self.draft = draft }

    var isGoogleMaps: Bool {
        if case .googleMaps = draft.input { return true }
        return false
    }

    var canUseRoute: Bool {
        route != nil && !loading && !rebuilding && routeError == nil
            && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func load() async {
        guard !loaded else { return }
        loading = true
        loadError = nil
        canRetryLoad = false
        defer { loading = false }
        switch draft.input {
        case .files(let candidates):
            alternatives = candidates
            if let first = candidates.first { select(first) }
        case .failure(let message):
            loadError = message
        case .googleMaps(let url):
            do {
                let plan = try await rebuilder.plan(for: url)
                try Task.checkCancellation()
                mode = plan.mode
                walkingInsteadOfDriving = mode == .driving
                var planned = plan.stops.map {
                    Stop(input: $0.name, parsed: $0)
                }
                if plan.requiresCurrentLocation {
                    planned.insert(Stop(
                        input: String(localized: "current_location", defaultValue: "Current location", table: "RouteImport"),
                        isCurrentLocation: true
                    ), at: 0)
                }
                stops = planned
                name = plan.stops.last?.name ?? String(localized: "untitled", defaultValue: "Imported route", table: "RouteImport")
                requestRebuild()
            } catch is CancellationError {
                return
            } catch {
                ActivityDiagnosticLog.error(.sync, "google_route_parse_failed category=\(Self.errorCategory(error))")
                if let error = error as? GoogleMapsRouteError {
                    canRetryLoad = [.redirectFailed, .offline, .rateLimited].contains(error)
                }
                loadError = Self.message(for: error)
                return
            }
        }
        loaded = true
    }

    func select(_ alternative: PreparedRoute) {
        showRoute(alternative)
        name = alternative.name
    }

    private func showRoute(_ prepared: PreparedRoute) {
        mapRevision += 1
        distance = prepared.canonicalDistanceM
        route = prepared
    }

    func editStop(id: UUID, input: String) {
        guard let index = stops.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != stops[index].input || stops[index].issue != nil else { return }
        stops[index].input = trimmed
        stops[index].parsed = nil
        stops[index].coordinate = nil
        stops[index].issue = nil
        stops[index].isCurrentLocation = false
        requestRebuild()
    }

    func removeStop(id: UUID) {
        guard stops.count > 2, let index = stops.firstIndex(where: { $0.id == id }) else { return }
        stops.remove(at: index)
        requestRebuild()
    }

    func moveStop(id: UUID, by offset: Int) {
        guard let index = stops.firstIndex(where: { $0.id == id }), stops.indices.contains(index + offset) else { return }
        let stop = stops.remove(at: index)
        stops.insert(stop, at: index + offset)
        requestRebuild()
    }

    func requestRebuild() {
        routeError = nil
        rebuilding = true
        revision += 1
    }

    func rebuild(_ revision: Int) async {
        guard revision > 0, revision == self.revision, isGoogleMaps else { return }
        defer { if revision == self.revision { rebuilding = false } }
        do {
            try await Task.sleep(for: .milliseconds(350))
        } catch { return }

        var resolved = stops
        for index in resolved.indices {
            guard !Task.isCancelled, self.revision == revision else { return }
            if resolved[index].coordinate != nil { continue }
            do {
                let stop = resolved[index]
                let coordinate: RouteCoordinate
                if stop.isCurrentLocation {
                    let current = try await location.locate()
                    coordinate = RouteCoordinate(latitude: current.latitude, longitude: current.longitude)
                } else {
                    let nearby = resolved[..<index].compactMap(\.coordinate).last
                    let input = try stop.parsed ?? GoogleMapsDirectionsParser.stop(named: stop.input, near: nearby)
                    coordinate = try await rebuilder.resolve(input)
                }
                resolved[index].coordinate = coordinate
                resolved[index].issue = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.revision == revision else { return }
                ActivityDiagnosticLog.error(.sync, "google_route_stop_failed index=\(index) category=\(Self.errorCategory(error))")
                if resolved[index].isCurrentLocation {
                    resolved[index].issue = String(localized: "location_unavailable", defaultValue: "Current location is unavailable. Enter a start point.", table: "RouteImport")
                } else if let issue = error as? GoogleMapsRouteError, issue == .offline || issue == .rateLimited {
                    stops = resolved
                    routeError = Self.message(for: error)
                    return
                } else {
                    resolved[index].issue = String(localized: "stop_not_found", defaultValue: "Couldn’t find this stop. Tap to fix it.", table: "RouteImport")
                }
            }
        }
        guard !Task.isCancelled, revision == self.revision else { return }
        stops = resolved
        let coordinates = resolved.compactMap(\.coordinate)
        guard coordinates.count == resolved.count else {
            routeError = String(localized: "fix_stops", defaultValue: "Fix the stops marked below to rebuild this route.", table: "RouteImport")
            return
        }

        do {
            let points = try await rebuilder.rebuild(stops: coordinates, mode: mode)
            guard !Task.isCancelled, revision == self.revision else { return }
            let waypoints = resolved.compactMap { stop in
                stop.coordinate.map { GPXRouteWaypoint(name: stop.input, coordinate: $0) }
            }
            showRoute(PreparedRoute(
                id: draft.id.uuidString, name: name, points: points, source: .imported,
                // A pedestrian path can be used for a run or walk.
                activityType: mode == .cycling ? .cycling : nil,
                routeShape: coordinates.first == coordinates.last ? "loop" : nil,
                waypoints: waypoints
            ))
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, revision == self.revision else { return }
            ActivityDiagnosticLog.error(.sync, "google_route_rebuild_failed category=\(Self.errorCategory(error))")
            routeError = Self.message(for: error)
        }
    }

    func namedRoute() -> PreparedRoute? {
        guard canUseRoute, let route else { return nil }
        return route.withName(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func errorCategory(_ error: Error) -> String {
        (error as? GoogleMapsRouteError)?.rawValue ?? ActivityDiagnosticLog.errorCategory(error)
    }

    private static func message(for error: Error) -> String {
        switch error as? GoogleMapsRouteError {
        case .invalidLink, .unsupportedLink:
            RouteImportText.badLink
        case .redirectFailed:
            String(localized: "redirect_failed", defaultValue: "This short link couldn’t be opened. Try sharing the route again from Google Maps.", table: "RouteImport")
        case .unsupportedTransit:
            String(localized: "transit", defaultValue: "Public transit routes can’t be imported. Switch to walking or cycling in Google Maps.", table: "RouteImport")
        case .unsupportedTravelMode:
            String(localized: "unsupported_mode", defaultValue: "This travel mode isn’t supported. Share a walking, cycling, or driving route.", table: "RouteImport")
        case .tooManyStops:
            String(localized: "too_many_stops", defaultValue: "This link has too many stops. Remove some stops in Google Maps and share it again.", table: "RouteImport")
        case .offline:
            String(localized: "offline", defaultValue: "Connect to the internet to rebuild this route, then try again.", table: "RouteImport")
        case .rateLimited:
            String(localized: "rate_limited", defaultValue: "Directions are temporarily limited. Wait a minute, then try again.", table: "RouteImport")
        default:
            String(localized: "route_unavailable", defaultValue: "A route could not be built between these stops. Check the stops and try again.", table: "RouteImport")
        }
    }
}
