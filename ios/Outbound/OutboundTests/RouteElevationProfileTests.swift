import Testing
@testable import Outbound

struct RouteElevationProfileTests {
    @Test func missingAltitudesAndSegmentBreaksKeepSeparateSeriesInBothDirections() throws {
        let profile = try #require(RouteElevationProfile(segments: [
            [point(0, -5), point(0.001, 0), point(0.002, nil), point(0.003, 15), point(0.004, 20)],
            [point(1, 50), point(1.001, 60)]
        ]))
        #expect(profile.samples.map(\.elevationM) == [-5, 0, 15, 20, 50, 60])
        #expect(profile.samples.map(\.series) == [0, 0, 1, 1, 2, 2])
        #expect(profile.samples[2].distanceM - profile.samples[1].distanceM > 200)
        #expect(profile.samples[4].distanceM == profile.samples[3].distanceM)
        #expect(profile.distanceM < 600)

        let reverse = profile.samples(in: .reverse)
        #expect(reverse.map(\.elevationM) == [60, 50, 20, 15, 0, -5])
        #expect(reverse.map(\.series) == [2, 2, 1, 1, 0, 0])
        #expect(reverse[0].distanceM == 0)
        #expect(reverse[3].distanceM < reverse[4].distanceM)
        #expect(reverse[5].distanceM == profile.distanceM)
    }

    @Test func isolatedReadingsAndDuplicatePositionsCannotMakeAProfile() {
        #expect(RouteElevationProfile(segments: [
            [point(0, 40), point(0, 41), point(0.001, nil), point(0.002, 60), point(0.003, .infinity)]
        ]) == nil)
        #expect(RouteElevationProfile(segments: [[point(0, 0), point(0.001, 0)]]) != nil)
    }

    private func point(_ longitude: Double, _ altitude: Double?) -> RouteCoordinate {
        RouteCoordinate(latitude: 0, longitude: longitude, altitude: altitude)
    }
}
