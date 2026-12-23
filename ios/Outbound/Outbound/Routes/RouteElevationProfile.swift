import CoreLocation

/// Distance along the route geometry, with a separate series for every uninterrupted
/// run of known elevations. Unknown altitudes still contribute to along-route distance.
nonisolated struct RouteElevationProfile {
    enum Geometry: Equatable {
        case prepared(PreparedRoute)
        case candidate([LoopPlanningCoordinate])
    }

    struct Preview {
        let profile: RouteElevationProfile?
        let forwardClimbM: Double?
        let reverseClimbM: Double?

        func climbM(reversed: Bool) -> Double? {
            reversed ? reverseClimbM : forwardClimbM
        }
    }

    struct Sample {
        let distanceM: Double
        let elevationM: Double
        let series: Int
    }

    let samples: [Sample]
    let distanceM: Double
    let elevationRangeM: ClosedRange<Double>
    let overlappingBreaksM: [Double]

    @concurrent static func load(_ geometry: Geometry) async -> Preview? {
        switch geometry {
        case .prepared(let route):
            let profile = Self(segments: route.directedSegments)
            guard !Task.isCancelled else { return nil }

            let isForward = route.direction == .forward
            let knownClimb = isForward ? route.elevationGainM : route.elevationLossM
            let knownReverseClimb = isForward ? route.elevationLossM : route.elevationGainM
            let opposite = isForward ? RouteDirection.reverse : .forward
            return Preview(profile: profile,
                           forwardClimbM: knownClimb ?? route.directedElevationGainM,
                           reverseClimbM: knownReverseClimb ?? route.withDirection(opposite).directedElevationGainM)
        case .candidate(let points):
            let profile = Self(segments: [points.map {
                RouteCoordinate(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude)
            }])
            return Preview(profile: profile, forwardClimbM: nil, reverseClimbM: nil)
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
        // Adjacent GPX segments share a cumulative distance even when their endpoints are far apart.
        overlappingBreaksM = zip(samples, samples.dropFirst()).compactMap { before, after in
            before.series != after.series && before.distanceM == after.distanceM ? after.distanceM : nil
        }
    }
}
