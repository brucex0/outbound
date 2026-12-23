import CoreLocation

/// Distance along the route geometry, with a separate series for every uninterrupted
/// run of known elevations. Unknown altitudes still contribute to along-route distance.
nonisolated struct RouteElevationProfile {
    enum Geometry: Equatable {
        case prepared(PreparedRoute)
        case candidate([LoopPlanningCoordinate])
    }

    struct Sample {
        let distanceM: Double
        let elevationM: Double
        let series: Int
    }

    let samples: [Sample]
    let distanceM: Double
    let elevationRangeM: ClosedRange<Double>

    @concurrent static func load(_ geometry: Geometry) async -> Self? {
        switch geometry {
        case .prepared(let route):
            return Self(segments: route.directedSegments)
        case .candidate(let points):
            return Self(segments: [points.map {
                RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude)
            }])
        }
    }

    func samples(in direction: RouteDirection) -> [Sample] {
        guard direction == .reverse else { return samples }
        return samples.reversed().map {
            Sample(distanceM: distanceM - $0.distanceM, elevationM: $0.elevationM, series: $0.series)
        }
    }

    init?(segments: [[RouteCoordinate]]) {
        var samples: [Sample] = []
        var distance = 0.0
        var series = 0
        var seriesStart = 0

        func finishSeries() {
            guard seriesStart < samples.count else { return }
            if samples[seriesStart].distanceM < samples[samples.count - 1].distanceM {
                series += 1
                seriesStart = samples.count
            } else {
                samples.removeSubrange(seriesStart...)
            }
        }

        for segment in segments {
            var previous: CLLocation?
            for point in segment {
                if Task.isCancelled { return nil }
                guard CLLocationCoordinate2DIsValid(point.locationCoordinate) else {
                    finishSeries()
                    previous = nil
                    continue
                }
                let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
                if let previous { distance += location.distance(from: previous) }
                previous = location

                if let altitude = point.altitude, altitude.isFinite {
                    samples.append(Sample(distanceM: distance, elevationM: altitude, series: series))
                } else {
                    finishSeries()
                }
            }
            finishSeries()
        }

        let elevations = samples.lazy.map(\.elevationM)
        guard let low = elevations.min(), let high = elevations.max() else { return nil }
        self.samples = samples
        distanceM = distance
        elevationRangeM = low...high
    }
}
