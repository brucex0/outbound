import CoreLocation
import MapKit
import Testing
@testable import Outbound

struct ActivityShareRouteTests {
    private let metersPerPoint = MKMetersPerMapPointAtLatitude(0)

    @Test func sparseRouteTrimsBothPreciseEndpoints() throws {
        let start = coordinate(0)
        let finish = coordinate(0.01)
        let route = try #require(ActivityShareRoute(coordinateSegments: [[start, finish]]))
        let line = try #require(route.segments.first)
        #expect(route.segments.count == 1)
        #expect(line.count == 2)
        let first = try #require(line.first)
        let last = try #require(line.last)
        let originalLength = MKMapPoint(finish).x - MKMapPoint(start).x
        #expect(abs(first.x * metersPerPoint - 200) < 0.01)
        #expect(abs((originalLength - last.x) * metersPerPoint - 200) < 0.01)
    }

    @Test func aLaterCrossingOfTheStartBufferBreaksTheSchematic() throws {
        let route = try #require(ActivityShareRoute(coordinateSegments: [
            [coordinate(0), coordinate(-0.006), coordinate(0.006), coordinate(0.01)],
        ]))
        #expect(route.segments.count == 2)
        #expect(route.segments[0].allSatisfy { $0.x * metersPerPoint < -199.99 })
        #expect(route.segments[1].allSatisfy { $0.x * metersPerPoint > 199.99 })
    }

    @Test func pauseDiscontinuitiesRemainSeparate() throws {
        let route = try #require(ActivityShareRoute(coordinateSegments: [
            [coordinate(0), coordinate(0.004)], [coordinate(0.007), coordinate(0.012)],
        ]))
        #expect(route.segments.count == 2)
        let beforePause = try #require(route.segments[0].last)
        let afterResume = try #require(route.segments[1].first)
        #expect((afterResume.x - beforePause.x) * metersPerPoint > 300)
    }

    @Test func tinyAndUnconnectedRoutesFallBackToStats() {
        #expect(ActivityShareRoute(coordinateSegments: [[coordinate(0), coordinate(0.003)]]) == nil)
        #expect(ActivityShareRoute(coordinateSegments: [[coordinate(0)], [coordinate(0.012)]]) == nil)
    }

    @Test func datelineCrossingStaysLocal() throws {
        let route = try #require(ActivityShareRoute(coordinateSegments: [[coordinate(179.995), coordinate(-179.995)]]))
        #expect((700...730).contains(route.bounds.width * metersPerPoint))
    }

    private func coordinate(_ longitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: 0, longitude: longitude)
    }
}
