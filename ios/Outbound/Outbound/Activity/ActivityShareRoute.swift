import CoreLocation
import MapKit

/// Projected geometry for the image card. The recorded route is untouched.
nonisolated struct ActivityShareRoute {
    private static let endpointBufferMeters: Double = 200

    enum Visibility: String, CaseIterable {
        case full
        case hideEndpoints
        case hidden
    }

    struct Variants {
        private let full: ActivityShareRoute
        private let trimmed: ActivityShareRoute?

        init?(coordinateSegments: [[CLLocationCoordinate2D]]) {
            guard let full = ActivityShareRoute(coordinateSegments: coordinateSegments, trimsEndpoints: false) else { return nil }
            self.full = full
            trimmed = ActivityShareRoute(coordinateSegments: coordinateSegments, trimsEndpoints: true)
        }

        func route(for visibility: Visibility) -> ActivityShareRoute? {
            switch visibility {
            case .full: full
            case .hideEndpoints: trimmed
            case .hidden: nil
            }
        }
    }

    let segments: [[CGPoint]]
    let bounds: CGRect

    private init?(coordinateSegments: [[CLLocationCoordinate2D]], trimsEndpoints: Bool) {
        guard let first = coordinateSegments.lazy.flatMap({ $0 }).first(where: Self.isProjectable),
              let last = coordinateSegments.reversed().lazy.flatMap({ $0.reversed() }).first(where: Self.isProjectable)
        else { return nil }
        let origin = MKMapPoint(first)
        let worldWidth = MKMapRect.world.width
        func project(_ coordinate: CLLocationCoordinate2D) -> CGPoint {
            let point = MKMapPoint(coordinate)
            let x = (point.x - origin.x).remainder(dividingBy: worldWidth)
            return CGPoint(x: x, y: point.y - origin.y)
        }
        let buffers = (trimsEndpoints ? [first, last] : []).map { coordinate in
            EndpointBuffer(center: project(coordinate),
                           radius: Self.endpointBufferMeters / MKMetersPerMapPointAtLatitude(coordinate.latitude))
        }

        var visible: [[CGPoint]] = []
        var extent = CGRect.null
        for coordinates in coordinateSegments {
            var previous: CGPoint?
            var line: [CGPoint] = []
            for coordinate in coordinates {
                guard !Task.isCancelled else { return nil }
                guard Self.isProjectable(coordinate) else {
                    if !line.isEmpty { visible.append(line) }
                    line = []
                    previous = nil
                    continue
                }
                let point = project(coordinate)
                defer { previous = point }
                guard let start = previous, start != point else { continue }
                let delta = CGPoint(x: point.x - start.x, y: point.y - start.y)
                let visibleRanges = buffers.reduce([0.0...1.0]) { ranges, buffer in
                    buffer.removingIntersection(start: start, delta: delta, from: ranges)
                }

                for range in visibleRanges {
                    let a = range.lowerBound == 0 ? start : Self.point(on: delta, from: start, at: range.lowerBound)
                    let b = range.upperBound == 1 ? point : Self.point(on: delta, from: start, at: range.upperBound)
                    if line.last == a {
                        line.append(b)
                    } else {
                        if !line.isEmpty { visible.append(line) }
                        line = [a, b]
                    }
                    extent = extent.union(CGRect(origin: a, size: .zero)).union(CGRect(origin: b, size: .zero))
                }
                if visibleRanges.last?.upperBound != 1, !line.isEmpty {
                    visible.append(line)
                    line = []
                }
            }
            if !line.isEmpty { visible.append(line) }
        }

        guard !visible.isEmpty else { return nil }
        segments = visible
        bounds = extent.insetBy(dx: extent.width < 1 ? -0.5 : 0, dy: extent.height < 1 ? -0.5 : 0)
    }

    private static func isProjectable(_ coordinate: CLLocationCoordinate2D) -> Bool {
        CLLocationCoordinate2DIsValid(coordinate) && abs(coordinate.latitude) <= 85
    }

    private static func point(on delta: CGPoint, from start: CGPoint, at position: Double) -> CGPoint {
        CGPoint(x: start.x + delta.x * position, y: start.y + delta.y * position)
    }

    private struct EndpointBuffer {
        let center: CGPoint
        let radius: Double

        /// Cuts any portion of the line inside the endpoint buffer, including later visits.
        func removingIntersection(start: CGPoint, delta: CGPoint, from ranges: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
            let x = start.x - center.x
            let y = start.y - center.y
            let lengthSquared = delta.x * delta.x + delta.y * delta.y
            let closest = -(x * delta.x + y * delta.y) / lengthSquared
            let dx = x + closest * delta.x
            let dy = y + closest * delta.y
            let radiusSquared = radius * radius
            let distanceSquared = dx * dx + dy * dy
            guard distanceSquared < radiusSquared else { return ranges }

            let halfSpan = sqrt((radiusSquared - distanceSquared) / lengthSquared)
            let entry = closest - halfSpan
            let exit = closest + halfSpan
            return ranges.flatMap { range -> [ClosedRange<Double>] in
                if exit <= range.lowerBound || entry >= range.upperBound { return [range] }
                var remainder: [ClosedRange<Double>] = []
                if entry > range.lowerBound { remainder.append(range.lowerBound...entry) }
                if exit < range.upperBound { remainder.append(exit...range.upperBound) }
                return remainder
            }
        }
    }
}
