import Foundation

nonisolated enum GoogleMapsRouteMode: Equatable {
    case walking
    case cycling
    case driving
}

nonisolated struct GoogleMapsRouteStop: Equatable {
    enum Input: Equatable {
        case coordinate(RouteCoordinate)
        case place(String)
        case plusCode(GoogleMapsPlusCode, locality: String?)
    }

    let name: String
    let input: Input
    let reference: RouteCoordinate?

    init(name: String, coordinate: RouteCoordinate? = nil) {
        self.init(name: name, input: coordinate.map(Input.coordinate) ?? .place(name))
    }

    fileprivate init(name: String, input: Input, reference: RouteCoordinate? = nil) {
        self.name = name
        self.input = input
        self.reference = reference
    }
}

nonisolated struct GoogleMapsRoutePlan: Equatable {
    let stops: [GoogleMapsRouteStop]
    let mode: GoogleMapsRouteMode
    let requiresCurrentLocation: Bool
}

nonisolated enum GoogleMapsDirectionsParser {
    static let maximumStops = 12

    static func parse(_ url: URL) throws -> GoogleMapsRoutePlan {
        guard GoogleMapsRouteLinkParser.kind(of: url) == .full,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            throw GoogleMapsRouteError.unsupportedLink
        }

        let path = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        let mapsPath = path.first == "maps" ? path.dropFirst() : path
        let query = queryParameters(from: components)
        let routePath = Array(mapsPath.dropFirst())
        let data = mapsPath.first { $0.hasPrefix("data=") }
            .flatMap { String($0.dropFirst(5)).removingPercentEncoding }
            ?? query["data"]?.removingPercentEncoding
        let reference = mapsPath.first { $0.hasPrefix("@") }.flatMap(viewportCoordinate)
        let mode = try travelMode(query: query, directionsData: mapsPath.first == "dir" ? data : nil)

        let rawStops: [String]
        let requiresCurrentLocation: Bool
        var placeCoordinate: RouteCoordinate?
        if let destination = query["daddr"] {
            let origins = query["saddr"].flatMap { $0.isEmpty ? nil : [$0] } ?? []
            let legacySeparator = #/(?i)(?:\+|%20|\s)to(?::|%3A)/#
            rawStops = origins + destination.split(separator: legacySeparator).map(String.init)
            requiresCurrentLocation = origins.isEmpty
        } else if mapsPath.first == "dir", query["api"] == "1" {
            let origins = query["origin"].flatMap { $0.isEmpty ? nil : [$0] } ?? []
            guard let destination = query["destination"], !destination.isEmpty else { throw GoogleMapsRouteError.invalidLink }
            // Google URL API waypoints use a pipe separator, also when the pipe is URL-encoded.
            let stops = query["waypoints"]?.split(separator: #/(?i)\||%7C/#).map(String.init) ?? []
            rawStops = origins + stops + [destination]
            requiresCurrentLocation = origins.isEmpty
        } else if mapsPath.first == "dir" {
            var stops = Array(routePath.prefix { !$0.hasPrefix("@") && !$0.hasPrefix("data=") })
            while stops.last == "" { stops.removeLast() }
            requiresCurrentLocation = stops.first == ""
            if requiresCurrentLocation { stops.removeFirst() }
            rawStops = stops.map(String.init)
        } else if mapsPath.first == "place" || mapsPath.first == "search",
                  let place = routePath.first, !place.isEmpty, !place.hasPrefix("@"), !place.hasPrefix("data=") {
            rawStops = [String(place)]
            requiresCurrentLocation = true
            if let data {
                // The map camera in @lat,lon is not a stop. Place links can include a specific pin in data.
                let placeCoordinates = #/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)(?=!|$)/#
                let pins = data.matches(of: placeCoordinates)
                if pins.count == 1, let pin = pins.first {
                    placeCoordinate = coordinate(latitude: pin.1, longitude: pin.2)
                }
            }
        } else if let place = query["query"] ?? query["q"], mapsPath.first == "search" || mapsPath.first == nil || mapsPath.first == "" {
            rawStops = [place]
            requiresCurrentLocation = true
        } else {
            throw GoogleMapsRouteError.unsupportedLink
        }

        guard rawStops.count >= (requiresCurrentLocation ? 1 : 2) else { throw GoogleMapsRouteError.invalidLink }
        guard rawStops.count + (requiresCurrentLocation ? 1 : 0) <= maximumStops else { throw GoogleMapsRouteError.tooManyStops }
        let names = try rawStops.map(decodeStop)
        let referencePoint = reference ?? names.lazy.compactMap {
            coordinate(in: $0) ?? plusCode(in: $0)?.code.coordinate()
        }.first
        let stops = names.map { makeStop($0, near: referencePoint) }
        if let placeCoordinate, let place = stops.first {
            return GoogleMapsRoutePlan(stops: [.init(name: place.name, coordinate: placeCoordinate)],
                                      mode: mode, requiresCurrentLocation: true)
        }
        return GoogleMapsRoutePlan(stops: stops, mode: mode, requiresCurrentLocation: requiresCurrentLocation)
    }

    /// Treats the edited stop as plain text, since it is no longer a URL component.
    static func stop(named name: String, near reference: RouteCoordinate? = nil) throws -> GoogleMapsRouteStop {
        try makeStop(validStopName(name), near: reference)
    }

    private static func makeStop(_ name: String, near reference: RouteCoordinate?) -> GoogleMapsRouteStop {
        if let coordinate = coordinate(in: name) {
            return .init(name: name, coordinate: coordinate)
        }
        if let plus = plusCode(in: name) {
            if let coordinate = plus.code.coordinate() {
                return .init(name: name, coordinate: coordinate)
            }
            return .init(name: name, input: .plusCode(plus.code, locality: plus.locality), reference: reference)
        }
        return .init(name: name, input: .place(name), reference: reference)
    }

    private static func queryParameters(from components: URLComponents) -> [String: String] {
        var query: [String: String] = [:]
        for item in components.percentEncodedQuery?.split(separator: "&") ?? [] {
            let pair = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, let key = pair[0].removingPercentEncoding?.lowercased(), query[key] == nil else { continue }
            query[key] = String(pair[1])
        }
        return query
    }

    private static func decodeStop(_ raw: String) throws -> String {
        // Form-style Google URLs use + for spaces, except for the separator inside a Plus Code.
        let plusPieces = raw.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        guard let prefix = plusPieces.first else { throw GoogleMapsRouteError.invalidLink }
        if plusPieces.count == 2 {
            let suffix = plusPieces[1].prefix { $0 != "+" && $0 != "%" && $0 != "," }
            if GoogleMapsPlusCode(String(prefix) + "+" + suffix) != nil {
                let remainder = plusPieces[1].dropFirst(suffix.count).replacingOccurrences(of: "+", with: " ")
                guard let decodedRemainder = remainder.removingPercentEncoding else { throw GoogleMapsRouteError.invalidLink }
                return try validStopName(String(prefix) + "+" + suffix + decodedRemainder)
            }
        }
        guard let decoded = raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding else {
            throw GoogleMapsRouteError.invalidLink
        }
        return try validStopName(decoded)
    }

    private static func validStopName(_ name: String) throws -> String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 280,
              value.rangeOfCharacter(from: .controlCharacters) == nil else { throw GoogleMapsRouteError.invalidLink }
        // Reject coordinate-shaped strings outside the Earth's valid latitude/longitude range.
        let coordinatePattern = #/[+-]?\d+(?:\.\d+)?\s*,\s*[+-]?\d+(?:\.\d+)?/#
        if value.wholeMatch(of: coordinatePattern) != nil, coordinate(in: value) == nil {
            throw GoogleMapsRouteError.invalidLink
        }
        return value
    }

    private static func plusCode(in name: String) -> (code: GoogleMapsPlusCode, locality: String?)? {
        let pieces = name.split(maxSplits: 1) { $0.isWhitespace || $0 == "," }
        guard let first = pieces.first, let code = GoogleMapsPlusCode(String(first)) else { return nil }
        return (code, pieces.count == 2 ? String(pieces[1]) : nil)
    }

    private static func coordinate(in name: String) -> RouteCoordinate? {
        let parts = name.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        return coordinate(latitude: parts[0], longitude: parts[1])
    }

    private static func viewportCoordinate(_ path: Substring) -> RouteCoordinate? {
        let parts = path.dropFirst().split(separator: ",")
        guard parts.count >= 2 else { return nil }
        return coordinate(latitude: parts[0], longitude: parts[1])
    }

    private static func coordinate(latitude: Substring, longitude: Substring) -> RouteCoordinate? {
        guard let latitude = Double(latitude.trimmingCharacters(in: .whitespaces)), (-90...90).contains(latitude),
              let longitude = Double(longitude.trimmingCharacters(in: .whitespaces)), (-180...180).contains(longitude) else { return nil }
        return .init(latitude: latitude, longitude: longitude)
    }

    private static func travelMode(query: [String: String], directionsData: String?) throws -> GoogleMapsRouteMode {
        if let mode = query["travelmode"]?.removingPercentEncoding?.lowercased(), !mode.isEmpty {
            switch mode {
            case "walking": return .walking
            case "bicycling": return .cycling
            case "driving": return .driving
            case "transit": throw GoogleMapsRouteError.unsupportedTransit
            default: throw GoogleMapsRouteError.unsupportedTravelMode
            }
        }
        if let mode = query["dirflg"]?.removingPercentEncoding?.lowercased(), !mode.isEmpty {
            switch mode {
            case "w": return .walking
            case "b": return .cycling
            case "d": return .driving
            case "r", "t": throw GoogleMapsRouteError.unsupportedTransit
            default: throw GoogleMapsRouteError.unsupportedTravelMode
            }
        }
        guard let directionsData, let mode = directionsDataMode(directionsData) else { return .walking }
        switch mode {
        case "0": return .driving
        case "1": return .cycling
        case "2": return .walking
        case "3": throw GoogleMapsRouteError.unsupportedTransit
        default: throw GoogleMapsRouteError.unsupportedTravelMode
        }
    }

    private static func directionsDataMode(_ data: String) -> Substring? {
        let tokens = data.split(separator: "!")
        // A message token !4mN owns the next N tokens, including nested messages.
        // Only !3e at the route message level describes travel mode.
        var routeEnds: [Int] = []
        var index = 0
        while index < tokens.count {
            while let end = routeEnds.last, index >= end { routeEnds.removeLast() }
            let token = tokens[index]
            let fieldStart = token.drop(while: \.isNumber)
            if fieldStart.first == "m", let count = Int(fieldStart.dropFirst()), count >= 0,
               count < (routeEnds.last ?? tokens.count) - index {
                let end = index + 1 + count
                if token.hasPrefix("4m") {
                    routeEnds.append(end)
                    index += 1
                } else {
                    index = end
                }
            } else {
                if !routeEnds.isEmpty, token.hasPrefix("3e") { return token.dropFirst(2) }
                index += 1
            }
        }
        return nil
    }
}
