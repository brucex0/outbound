import CoreLocation
import Foundation

nonisolated enum MapsShareProvider: String, Codable, Equatable {
    case googleMaps
    case appleMaps

    var importSource: GPXShareSource {
        switch self {
        case .googleMaps: .googleMapsShare
        case .appleMaps: .appleMapsShare
        }
    }
}

/// The exact local route confirmed in the share extension. It carries no link or credentials.
nonisolated struct GoogleMapsRouteSave: Codable, Equatable {
    let id: UUID
    let scope: UUID
    let route: RebuiltGoogleMapsRoute
    private let provider: MapsShareProvider?

    var importSource: GPXShareSource { (provider ?? .googleMaps).importSource }

    init(id: UUID, scope: UUID, route: RebuiltGoogleMapsRoute, provider: MapsShareProvider = .googleMaps) {
        self.id = id
        self.scope = scope
        self.route = route
        // Keep the existing Google payload shape, including its implicit provider.
        self.provider = provider == .googleMaps ? nil : provider
    }
}

nonisolated struct RebuiltGoogleMapsRoute: Codable, Equatable {
    let name: String
    let points: [RouteCoordinate]
    let waypoints: [GPXRouteWaypoint]
    let mode: GoogleMapsRouteMode

    var isLoop: Bool {
        waypoints.first?.coordinate == waypoints.last?.coordinate
    }

    var distanceMeters: Double {
        zip(points, points.dropFirst()).reduce(0) { distance, pair in
            distance + CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
                .distance(from: CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude))
        }
    }

    var hasValidGeometry: Bool {
        !name.isEmpty && name.count <= 280 && (2...12).contains(waypoints.count)
            && (2...GPXShareFile.maximumPointCount).contains(points.count)
            && points.allSatisfy(Self.isValid)
            && waypoints.allSatisfy { Self.isValid($0.coordinate) && ($0.name?.count ?? 0) <= 280 }
    }

    private static func isValid(_ point: RouteCoordinate) -> Bool {
        (-90...90).contains(point.latitude) && (-180...180).contains(point.longitude)
            && (point.altitude?.isFinite ?? true)
    }
}

nonisolated enum GoogleMapsRouteMode: String, Codable {
    case walking
    case cycling
    case driving
}
