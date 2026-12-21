import Foundation

extension MapsShareProvider {
    nonisolated static func provider(of url: URL) -> Self? {
        if AppleMapsDirectionsParser.isShareCandidate(url) { return .appleMaps }
        if GoogleMapsRouteLinkParser.kind(of: url) != nil { return .googleMaps }
        return nil
    }

    nonisolated static func extractURL(from text: String) throws -> URL {
        try GoogleMapsRouteLinkParser.extractURL(from: text) { provider(of: $0) != nil }
    }

    nonisolated func linkKind(of url: URL) -> GoogleMapsRouteLinkParser.Kind? {
        switch self {
        case .appleMaps: AppleMapsDirectionsParser.kind(of: url)
        case .googleMaps: GoogleMapsRouteLinkParser.kind(of: url)
        }
    }
}

nonisolated enum AppleMapsDirectionsParser {
    typealias Kind = GoogleMapsRouteLinkParser.Kind

    static func kind(of url: URL) -> Kind? {
        guard url.absoluteString.utf8.count <= GoogleMapsRouteLinkParser.maximumURLBytes,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
              components.scheme?.lowercased() == "https", components.user == nil, components.password == nil,
              components.port == nil || components.port == 443 else { return nil }

        let path = components.percentEncodedPath
        switch components.host?.lowercased() {
        case "maps.apple":
            // The host is documented. Share paths such as /r/… contain opaque identifiers.
            return path.wholeMatch(of: #/\/[a-zA-Z0-9_-]+(?:\/[a-zA-Z0-9_-]+)*\/?/#) != nil ? .short : nil
        case "maps.apple.com":
            let acceptedPaths = ["", "/", "/maps", "/maps/", "/directions", "/directions/", "/place", "/place/"]
            return acceptedPaths.contains(path) ? .full : nil
        default:
            return nil
        }
    }

    // A trusted Maps URL may be a homepage or viewport. Skip those while reading share items.
    static func isShareCandidate(_ url: URL) -> Bool {
        switch kind(of: url) {
        case .short: return true
        case .full:
            do {
                _ = try parse(url)
                return true
            } catch GoogleMapsRouteError.unsupportedTransit, GoogleMapsRouteError.unsupportedTravelMode,
                    GoogleMapsRouteError.tooManyStops {
                // Keep actionable route-specific feedback for these directions links.
                return true
            } catch {
                return false
            }
        case nil: return false
        }
    }

    static func parse(_ url: URL) throws -> GoogleMapsRoutePlan {
        guard kind(of: url) == .full, let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw GoogleMapsRouteError.unsupportedLink
        }
        let path = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let items = components.percentEncodedQueryItems?.map {
            URLQueryItem(name: $0.name.removingPercentEncoding ?? $0.name,
                         value: $0.value?.replacingOccurrences(of: "+", with: " ").removingPercentEncoding)
        } ?? []
        let query = Dictionary(grouping: items, by: \.name)
        if path == "directions" { return try directions(query, items: items, legacy: false) }
        if path != "place", query["daddr"] != nil || query["saddr"] != nil {
            return try directions(query, items: items, legacy: true)
        }
        return try place(query, legacy: path != "place")
    }

    private static func directions(
        _ query: [String: [URLQueryItem]], items: [URLQueryItem], legacy: Bool
    ) throws -> GoogleMapsRoutePlan {
        let source = try value(legacy ? "saddr" : "source", in: query)
        guard let destination = try value(legacy ? "daddr" : "destination", in: query), !destination.isEmpty else {
            throw GoogleMapsRouteError.invalidLink
        }
        let sourceID = legacy ? nil : try value("source-place-id", in: query)
        let destinationID = legacy ? nil : try value("destination-place-id", in: query)
        let hasSource = source?.isEmpty == false
        guard hasSource || sourceID == nil else { throw GoogleMapsRouteError.invalidLink }

        let waypoints = legacy ? [] : query["waypoint", default: []]
        guard waypoints.count + 2 <= GoogleMapsDirectionsParser.maximumStops else {
            throw GoogleMapsRouteError.tooManyStops
        }
        let waypointIDs = legacy ? [:] : try waypointPlaceIDs(items, waypointCount: waypoints.count)
        var stops: [GoogleMapsRouteStop] = []
        if let source, hasSource { stops.append(try stop(source, placeID: sourceID)) }
        for (index, waypoint) in waypoints.enumerated() {
            guard let waypoint = waypoint.value else { throw GoogleMapsRouteError.invalidLink }
            stops.append(try stop(waypoint, placeID: waypointIDs[index]))
        }
        stops.append(try stop(destination, placeID: destinationID))
        let nearby = stops.lazy.compactMap(\.reference).first
        if let nearby {
            stops = stops.map { .init(name: $0.name, input: $0.input, reference: $0.reference ?? nearby) }
        }
        return .init(stops: stops, mode: try mode(query, legacy: legacy), requiresCurrentLocation: !hasSource)
    }

    private static func waypointPlaceIDs(_ items: [URLQueryItem], waypointCount: Int) throws -> [Int: String] {
        let ids = items.filter { $0.name == "waypoint-place-id" }
        guard !ids.isEmpty else { return [:] }
        guard ids.count <= waypointCount, ids.allSatisfy({ $0.value != nil }) else {
            throw GoogleMapsRouteError.invalidLink
        }
        if ids.count == waypointCount {
            // URLs may group the IDs and stops separately. Equal counts pair them by order.
            return Dictionary(uniqueKeysWithValues: ids.enumerated().compactMap { index, item in
                item.value.map { (index, $0) }
            })
        }

        // With partial IDs, only an ID immediately after its waypoint has an unambiguous binding.
        var result: [Int: String] = [:]
        var waypointIndex = -1
        var previousWasWaypoint = false
        for item in items {
            if item.name == "waypoint" { waypointIndex += 1 }
            if item.name == "waypoint-place-id" {
                guard previousWasWaypoint else { throw GoogleMapsRouteError.invalidLink }
                result[waypointIndex] = item.value
            }
            previousWasWaypoint = item.name == "waypoint"
        }
        return result
    }

    private static func place(_ query: [String: [URLQueryItem]], legacy: Bool) throws -> GoogleMapsRoutePlan {
        let name = try value("name", in: query) ?? (legacy ? try value("q", in: query) : nil)
        let address = try value("address", in: query)
        let placeID = try value("place-id", in: query)
        let coordinate = try value("coordinate", in: query)
        let legacyPin = legacy && (name != nil || address != nil) ? try value("ll", in: query) : nil
        let destination: GoogleMapsRouteStop
        if let point = coordinate ?? legacyPin {
            guard let coordinate = GoogleMapsDirectionsParser.coordinate(in: point) else {
                throw GoogleMapsRouteError.invalidLink
            }
            destination = try stop(name ?? address ?? point, coordinate: coordinate)
        } else if let placeID {
            destination = try stop(name ?? address ?? RouteImportText.untitled, placeID: placeID)
        } else if let query = address ?? (legacy ? name : nil) {
            let address = try GoogleMapsDirectionsParser.validStopName(query)
            let displayName = try GoogleMapsDirectionsParser.validStopName(name ?? address)
            destination = .init(name: displayName, input: .place(address))
        } else {
            throw GoogleMapsRouteError.unsupportedLink
        }
        return .init(stops: [destination], mode: .walking, requiresCurrentLocation: true)
    }

    private static func stop(
        _ text: String, placeID: String? = nil, coordinate: RouteCoordinate? = nil
    ) throws -> GoogleMapsRouteStop {
        let name = try GoogleMapsDirectionsParser.validStopName(text)
        if let point = coordinate ?? GoogleMapsDirectionsParser.coordinate(in: name) {
            return .init(name: name, input: .coordinate(point), reference: point)
        }
        if let placeID {
            // The special personal-location tokens cannot be resolved by this app extension.
            guard placeID != "my-location", placeID != "parked-car",
                  placeID.utf8.count <= 128, placeID.wholeMatch(of: #/[a-zA-Z0-9_-]+/#) != nil else {
                throw GoogleMapsRouteError.unsupportedLink
            }
            return .init(name: name, input: .applePlaceID(placeID))
        }
        return .init(name: name)
    }

    private static func value(_ name: String, in query: [String: [URLQueryItem]]) throws -> String? {
        guard let matches = query[name] else { return nil }
        guard matches.count == 1, let value = matches[0].value else { throw GoogleMapsRouteError.invalidLink }
        return value
    }

    private static func mode(_ query: [String: [URLQueryItem]], legacy: Bool) throws -> GoogleMapsRouteMode {
        switch try value(legacy ? "dirflg" : "mode", in: query)?.lowercased() {
        case nil, "walking", "w": return .walking
        case "cycling", "b": return .cycling
        case "driving", "d": return .driving
        case "transit", "r": throw GoogleMapsRouteError.unsupportedTransit
        default: throw GoogleMapsRouteError.unsupportedTravelMode
        }
    }
}
