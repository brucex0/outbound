import CoreLocation
import MapKit
import Testing
@testable import Outbound

struct ActivityShareRouteTests {
    private let metersPerPoint = MKMetersPerMapPointAtLatitude(0)

    @Test func sparseRouteTrimsBothPreciseEndpoints() throws {
        let start = coordinate(0)
        let finish = coordinate(0.01)
        let routes = try #require(ActivityShareRoute.Variants(coordinateSegments: [[start, finish]]))
        let route = try #require(routes.route(for: .hideEndpoints))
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
        let routes = try #require(ActivityShareRoute.Variants(coordinateSegments: [
            [coordinate(0), coordinate(-0.006), coordinate(0.006), coordinate(0.01)],
        ]))
        let route = try #require(routes.route(for: .hideEndpoints))
        #expect(route.segments.count == 2)
        #expect(route.segments[0].allSatisfy { $0.x * metersPerPoint < -199.99 })
        #expect(route.segments[1].allSatisfy { $0.x * metersPerPoint > 199.99 })
    }

    @Test(arguments: [ActivityShareRoute.Visibility.full, .hideEndpoints])
    func pauseDiscontinuitiesRemainSeparate(visibility: ActivityShareRoute.Visibility) throws {
        let routes = try #require(ActivityShareRoute.Variants(coordinateSegments: [
            [coordinate(0), coordinate(0.004)], [coordinate(0.007), coordinate(0.012)],
        ]))
        let route = try #require(routes.route(for: visibility))
        #expect(route.segments.count == 2)
        let beforePause = try #require(route.segments[0].last)
        let afterResume = try #require(route.segments[1].first)
        #expect((afterResume.x - beforePause.x) * metersPerPoint > 300)
    }

    @Test func fullRoutePreservesShortRoutesAndBothEndpoints() throws {
        let start = coordinate(0)
        let finish = coordinate(0.003)
        let routes = try #require(ActivityShareRoute.Variants(coordinateSegments: [[start, finish]]))
        let full = try #require(routes.route(for: .full))
        let line = try #require(full.segments.first)
        let first = try #require(line.first)
        let last = try #require(line.last)
        #expect(full.segments.count == 1)
        #expect(first == .zero)
        let finishX = MKMapPoint(finish).x - MKMapPoint(start).x
        #expect(abs(last.x - finishX) * metersPerPoint < 0.000_001)
        #expect(routes.route(for: .hideEndpoints) == nil)
        #expect(routes.route(for: .hidden) == nil)
    }

    @Test func unconnectedPointsFallBackToStats() {
        #expect(ActivityShareRoute.Variants(coordinateSegments: [[coordinate(0)], [coordinate(0.012)]]) == nil)
    }

    @Test func hidingRouteOmitsTheGeometryEvenWhenTrimmingWouldLeaveAPath() throws {
        let routes = try #require(ActivityShareRoute.Variants(coordinateSegments: [[coordinate(0), coordinate(0.01)]]))
        #expect(routes.route(for: .hideEndpoints) != nil)
        #expect(routes.route(for: .hidden) == nil)
        #expect(routes.route(for: .full) != nil)
    }

    @Test func datelineCrossingStaysLocalForFullAndTrimmedRoutes() throws {
        let routes = try #require(ActivityShareRoute.Variants(coordinateSegments: [[coordinate(179.995), coordinate(-179.995)]]))
        let full = try #require(routes.route(for: .full))
        let trimmed = try #require(routes.route(for: .hideEndpoints))
        #expect((1100...1130).contains(full.bounds.width * metersPerPoint))
        #expect((700...730).contains(trimmed.bounds.width * metersPerPoint))
    }

    private func coordinate(_ longitude: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: 0, longitude: longitude)
    }
}
