import Foundation
import MapKit
import OSLog

@MainActor struct GoogleMapsRouteRebuilder {
    typealias PlaceSearch = (String, RouteCoordinate?) async throws -> RouteCoordinate?
    typealias PlaceIDLookup = (String) async throws -> RouteCoordinate?
    typealias LegRouter = (RouteCoordinate, RouteCoordinate, GoogleMapsRouteMode) async throws -> [RouteCoordinate]

    private let redirects: GoogleMapsRedirectResolver
    private let search: PlaceSearch
    private let searchPlaceID: PlaceIDLookup
    private let routeLeg: LegRouter
    private let logger = Logger(subsystem: "plainstride.outbound", category: "RouteImport")

    init(
        redirects: GoogleMapsRedirectResolver? = nil,
        search: @escaping PlaceSearch = Self.mapSearch,
        searchPlaceID: @escaping PlaceIDLookup = Self.mapPlace,
        routeLeg: @escaping LegRouter = Self.mapDirections
    ) {
        self.redirects = redirects ?? .init()
        self.search = search
        self.searchPlaceID = searchPlaceID
        self.routeLeg = routeLeg
    }

    func plan(for url: URL, provider: MapsShareProvider = .googleMaps) async throws -> GoogleMapsRoutePlan {
        let expanded = try await redirects.expandedURL(url, provider: provider)
        try Task.checkCancellation()
        do {
            switch provider {
            case .appleMaps: return try AppleMapsDirectionsParser.parse(expanded)
            case .googleMaps: return try GoogleMapsDirectionsParser.parse(expanded)
            }
        } catch let error as GoogleMapsRouteError {
            logger.notice("maps_link_parse_failed provider=\(provider.rawValue, privacy: .public) reason=\(error.rawValue, privacy: .public)")
            throw error
        }
    }

    func resolve(_ stop: GoogleMapsRouteStop) async throws -> RouteCoordinate {
        try Task.checkCancellation()
        let result: RouteCoordinate?
        do {
            switch stop.input {
            case .coordinate(let coordinate):
                result = coordinate
            case .place(let query):
                result = try await search(query, stop.reference)
            case .applePlaceID(let identifier):
                result = try await searchPlaceID(identifier)
            case .plusCode(let code, let locality):
                if let locality {
                    let near = try await search(locality, stop.reference)
                    result = near.flatMap { code.coordinate(near: $0) }
                } else {
                    result = code.coordinate(near: stop.reference)
                }
            }
        } catch {
            throw try classify(error, operation: "stop_search", fallback: .stopNotFound)
        }
        try Task.checkCancellation()
        guard let result, CLLocationCoordinate2DIsValid(result.locationCoordinate) else {
            logger.notice("maps_link_stop_search_failed reason=no_match")
            throw GoogleMapsRouteError.stopNotFound
        }
        return result
    }

    func rebuild(_ plan: GoogleMapsRoutePlan, start: GoogleMapsRouteStop?) async throws -> RebuiltGoogleMapsRoute {
        var stops = plan.stops
        if plan.requiresCurrentLocation {
            guard let start else { throw GoogleMapsRouteError.invalidLink }
            stops.insert(start, at: 0)
        }
        var waypoints: [GPXRouteWaypoint] = []
        for stop in stops {
            let coordinate = try await resolve(stop)
            waypoints.append(GPXRouteWaypoint(name: stop.name, coordinate: coordinate))
        }
        let points = try await rebuild(stops: waypoints.map(\.coordinate), mode: plan.mode)
        let route = RebuiltGoogleMapsRoute(
            name: plan.stops.last?.name ?? RouteImportText.untitled,
            points: points, waypoints: waypoints, mode: plan.mode
        )
        guard route.hasValidGeometry, RouteWorkingGeometry.isRepresentableForNavigation(points) else {
            logger.notice("maps_link_preview_failed reason=invalid_geometry")
            throw GoogleMapsRouteError.routeUnavailable
        }
        return route
    }

    func rebuild(stops: [RouteCoordinate], mode: GoogleMapsRouteMode) async throws -> [RouteCoordinate] {
        try Task.checkCancellation()
        guard stops.count >= 2, stops.allSatisfy({ CLLocationCoordinate2DIsValid($0.locationCoordinate) }) else {
            logger.notice("maps_link_directions_failed reason=invalid_stops")
            throw GoogleMapsRouteError.routeUnavailable
        }
        guard stops.count <= GoogleMapsDirectionsParser.maximumStops else { throw GoogleMapsRouteError.tooManyStops }
        var points: [RouteCoordinate] = []
        for (start, end) in zip(stops, stops.dropFirst()) {
            try Task.checkCancellation()
            // Keep repeated stops in the draft. A zero-length leg does not need a directions call.
            if Self.samePosition(start, end) { continue }
            let leg: [RouteCoordinate]
            do {
                leg = try await routeLeg(start, end, mode == .driving ? .walking : mode)
            } catch {
                throw try classify(error, operation: "directions", fallback: .routeUnavailable)
            }
            try Task.checkCancellation()
            guard leg.count >= 2 else {
                logger.notice("maps_link_directions_failed reason=empty_leg")
                throw GoogleMapsRouteError.routeUnavailable
            }
            if let last = points.last, let first = leg.first, Self.samePosition(last, first) {
                points.append(contentsOf: leg.dropFirst())
            } else {
                points.append(contentsOf: leg)
            }
        }
        guard points.count >= 2 else {
            logger.notice("maps_link_directions_failed reason=no_distinct_stops")
            throw GoogleMapsRouteError.routeUnavailable
        }
        return points
    }

    private static func samePosition(_ a: RouteCoordinate, _ b: RouteCoordinate) -> Bool {
        a.latitude == b.latitude && a.longitude == b.longitude
    }

    private func classify(_ error: Error, operation: String, fallback: GoogleMapsRouteError) throws -> GoogleMapsRouteError {
        try Task.checkCancellation()
        if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
        logger.error("maps_link_provider_failed operation=\(operation, privacy: .public) code=\((error as NSError).code, privacy: .public)")
        if let error = error as? GoogleMapsRouteError { return error }
        if isRouteImportOffline(error) { return .offline }
        if (error as? MKError)?.code == .loadingThrottled { return .rateLimited }
        return fallback
    }

    private static func mapSearch(_ query: String, near: RouteCoordinate?) async throws -> RouteCoordinate? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let near {
            request.region = MKCoordinateRegion(center: near.locationCoordinate, latitudinalMeters: 15_000, longitudinalMeters: 15_000)
        }
        let search = MKLocalSearch(request: request)
        let response = try await withTaskCancellationHandler {
            try await search.start()
        } onCancel: {
            Task { @MainActor in search.cancel() }
        }
        return response.mapItems.first.map(coordinate(for:))
    }

    private static func mapPlace(_ rawIdentifier: String) async throws -> RouteCoordinate? {
        guard let identifier = MKMapItem.Identifier(rawValue: rawIdentifier) else { return nil }
        let request = MKMapItemRequest(mapItemIdentifier: identifier)
        let item = try await withTaskCancellationHandler {
            try await request.mapItem
        } onCancel: {
            Task { @MainActor in request.cancel() }
        }
        return coordinate(for: item)
    }

    private static func coordinate(for item: MKMapItem) -> RouteCoordinate {
        let coordinate: CLLocationCoordinate2D
        if #available(iOS 26.0, macOS 26.0, *) {
            coordinate = item.location.coordinate
        } else {
            coordinate = item.placemark.coordinate
        }
        return RouteCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    private static func mapDirections(
        _ start: RouteCoordinate,
        _ end: RouteCoordinate,
        _ mode: GoogleMapsRouteMode
    ) async throws -> [RouteCoordinate] {
        let request = MKDirections.Request()
        request.source = mapItem(for: start)
        request.destination = mapItem(for: end)
        request.transportType = mode == .cycling ? .cycling : .walking
        let directions = MKDirections(request: request)
        let response = try await withTaskCancellationHandler {
            try await directions.calculate()
        } onCancel: {
            Task { @MainActor in directions.cancel() }
        }
        guard let line = response.routes.first?.polyline else { return [] }
        let points = line.points()
        return (0..<line.pointCount).map { index in
            let coordinate = points[index].coordinate
            return RouteCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
        }
    }

    private static func mapItem(for coordinate: RouteCoordinate) -> MKMapItem {
        if #available(iOS 26.0, macOS 26.0, *) {
            return MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        }
        return MKMapItem(placemark: MKPlacemark(coordinate: coordinate.locationCoordinate))
    }
}
