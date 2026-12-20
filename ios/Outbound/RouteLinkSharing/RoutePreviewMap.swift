import Combine
import MapKit
import SwiftUI

struct RoutePreviewMap: View {
    private let showsEndpoints: Bool
    @StateObject private var geometry: RoutePreviewGeometry
    @State private var position: MapCameraPosition = .automatic

    init(points: [RouteCoordinate], showsEndpoints: Bool = false) {
        self.init(segments: [points], waypoints: [], showsEndpoints: showsEndpoints, preservesFullPath: false)
    }

    init(segments: [[RouteCoordinate]], waypoints: [GPXRouteWaypoint],
                 showsEndpoints: Bool, preservesFullPath: Bool) {
        self.showsEndpoints = showsEndpoints
        _geometry = StateObject(wrappedValue: RoutePreviewGeometry(
            segments: segments, waypoints: waypoints, preservesFullPath: preservesFullPath
        ))
    }

    var body: some View {
        Map(position: $position) {
            ForEach(geometry.segments.indices, id: \.self) { index in
                MapPolyline(coordinates: geometry.segments[index])
                    .stroke(.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            ForEach(geometry.waypoints.indices, id: \.self) { index in
                let waypoint = geometry.waypoints[index]
                Annotation(waypoint.name ?? RouteImportText.stop(index + 1),
                           coordinate: waypoint.coordinate.locationCoordinate) {
                    Text((index + 1).formatted())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(.orange, in: Circle())
                }
            }
            if showsEndpoints, let start = geometry.start {
                Annotation(
                    geometry.endpointsOverlap
                        ? String(localized: "route.guidance.map.start_finish", defaultValue: "Route start and finish", table: "RouteImport")
                        : String(localized: "route.guidance.map.start", defaultValue: "Route start", table: "RouteImport"),
                    coordinate: start
                ) {
                    Image(systemName: geometry.endpointsOverlap ? "flag.checkered" : "flag.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(geometry.endpointsOverlap ? Color.orange : Color.green, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            if showsEndpoints,
               !geometry.endpointsOverlap,
               let finish = geometry.finish {
                Annotation(
                    String(localized: "route.guidance.map.finish", defaultValue: "Route finish", table: "RouteImport"),
                    coordinate: finish
                ) {
                    Image(systemName: "flag.checkered")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.orange, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
        }
            .mapStyle(.standard(elevation: .realistic))
            .accessibilityLabel(String(localized: "route.library.map.accessibility_label", defaultValue: "Route preview map", table: "RouteImport"))
            .onAppear { position = .rect(geometry.mapRect) }
    }
}

private final class RoutePreviewGeometry: ObservableObject {
    let segments: [[CLLocationCoordinate2D]]
    let waypoints: [GPXRouteWaypoint]
    let mapRect: MKMapRect
    let start: CLLocationCoordinate2D?
    let finish: CLLocationCoordinate2D?
    let endpointsOverlap: Bool

    init(segments: [[RouteCoordinate]], waypoints: [GPXRouteWaypoint], preservesFullPath: Bool) {
        self.segments = segments.filter { $0.count > 1 }.map {
            RouteWorkingGeometry.displayPoints($0, preservesFullPath: preservesFullPath).map(\.locationCoordinate)
        }
        self.waypoints = Array(waypoints.prefix(64))
        start = segments.first?.first?.locationCoordinate
        finish = segments.last?.last?.locationCoordinate
        let coordinates = self.segments.flatMap { $0 } + [start, finish].compactMap { $0 }

        let bounds = (coordinates + self.waypoints.map { $0.coordinate.locationCoordinate }).reduce(MKMapRect.null) { partial, coordinate in
            let mapPoint = MKMapPoint(coordinate)
            return partial.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        mapRect = bounds.isNull
            ? .world
            : bounds.insetBy(dx: -2_000, dy: -2_000)

        if let first = segments.first?.first, let last = segments.last?.last {
            endpointsOverlap = RouteWorkingGeometry.endpointsOverlap([first, last])
        } else {
            endpointsOverlap = false
        }
    }
}
