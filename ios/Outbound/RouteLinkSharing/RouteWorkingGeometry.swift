import MapKit

nonisolated enum RouteWorkingGeometry {
    static let maximumNavigationPointCount = 16_384
    static let minimumUsableSegmentDistanceMeters = 0.05
    private static let maximumNavigationErrorMeters = 10.0
    private static let maximumDisplayErrorMeters = 30.0
    private static let minimumWorkingDistanceMeters = 10.0
    private static let minimumRetainedDistanceRatio = 0.70

    /// Shared closure criterion for the route preview endpoint pin and loop-goal advice.
    static func endpointsOverlap(_ points: [RouteCoordinate]) -> Bool {
        guard let start = points.first, let finish = points.last else { return false }
        return MKMapPoint(start.locationCoordinate).distance(to: MKMapPoint(finish.locationCoordinate)) <= 20
    }

    static func navigationPoints(
        _ points: [RouteCoordinate],
        maximumCount: Int
    ) -> [RouteCoordinate]? {
        guard let working = boundedRadialPoints(
            points,
            maximumCount: maximumCount,
            maximumErrorMeters: maximumNavigationErrorMeters
        ), retainsRouteLength(working, comparedTo: points) else { return nil }
        return working
    }

    static func displayPoints(
        _ points: [RouteCoordinate],
        maximumCount: Int = 4_096,
        preservesFullPath: Bool = false
    ) -> [RouteCoordinate] {
        if let display = boundedRadialPoints(
            points,
            maximumCount: maximumCount,
            maximumErrorMeters: maximumDisplayErrorMeters
        ), retainsRouteLength(display, comparedTo: points) {
            return display
        }
        if let navigation = navigationPoints(
            points,
            maximumCount: maximumNavigationPointCount
        ) {
            return navigation
        }
        guard !preservesFullPath, points.count > maximumCount, maximumCount > 2 else { return points }
        return Array(points.prefix(maximumCount - 1)) + [points[points.count - 1]]
    }

    static func isRepresentableForNavigation(_ points: [RouteCoordinate]) -> Bool {
        navigationPoints(
            points,
            maximumCount: maximumNavigationPointCount
        ) != nil
    }

    private static func boundedRadialPoints(
        _ points: [RouteCoordinate],
        maximumCount: Int,
        maximumErrorMeters: Double
    ) -> [RouteCoordinate]? {
        guard maximumCount > 2 else { return nil }
        guard points.count > maximumCount else { return points }
        let mapPoints = points.map { MKMapPoint($0.locationCoordinate) }
        let maximumToleranceIndices = radialIndices(
            mapPoints,
            toleranceMeters: maximumErrorMeters
        )
        guard maximumToleranceIndices.count <= maximumCount else { return nil }

        var lowerTolerance = 0.0
        var upperTolerance = maximumErrorMeters
        var bestIndices = maximumToleranceIndices
        for _ in 0..<14 {
            let tolerance = (lowerTolerance + upperTolerance) / 2
            let indices = radialIndices(mapPoints, toleranceMeters: tolerance)
            if indices.count > maximumCount {
                lowerTolerance = tolerance
            } else {
                bestIndices = indices
                upperTolerance = tolerance
            }
        }
        return bestIndices.map { points[$0] }
    }

    private static func radialIndices(
        _ points: [MKMapPoint],
        toleranceMeters: Double
    ) -> [Int] {
        guard points.count > 1 else { return Array(points.indices) }
        var indices = [0]
        indices.reserveCapacity(points.count)
        var lastRetainedIndex = 0
        if points.count > 2 {
            for index in 1..<(points.count - 1)
            where points[lastRetainedIndex].distance(to: points[index]) >= toleranceMeters {
                indices.append(index)
                lastRetainedIndex = index
            }
        }
        if indices.last != points.count - 1 {
            indices.append(points.count - 1)
        }
        return indices
    }

    private static func retainsRouteLength(
        _ working: [RouteCoordinate],
        comparedTo canonical: [RouteCoordinate]
    ) -> Bool {
        let canonicalDistance = polylineDistance(canonical)
        let workingDistance = polylineDistance(working)
        return canonicalDistance.isFinite
            && workingDistance.isFinite
            && workingDistance >= minimumWorkingDistanceMeters
            && workingDistance >= canonicalDistance * minimumRetainedDistanceRatio
    }

    private static func polylineDistance(_ points: [RouteCoordinate]) -> Double {
        guard points.count > 1 else { return 0 }
        var distance = 0.0
        var previous = MKMapPoint(points[0].locationCoordinate)
        for point in points.dropFirst() {
            let current = MKMapPoint(point.locationCoordinate)
            let segmentDistance = previous.distance(to: current)
            if segmentDistance.isFinite,
               segmentDistance > minimumUsableSegmentDistanceMeters {
                distance += segmentDistance
            }
            previous = current
        }
        return distance
    }
}
