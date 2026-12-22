import Foundation
import Testing
@testable import Outbound

@MainActor struct AppleMapsShareTests {
    private func plan(_ link: String) throws -> GoogleMapsRoutePlan {
        let url = try #require(URL(string: link, encodingInvalidCharacters: false))
        return try AppleMapsDirectionsParser.parse(url)
    }

    @Test func pastedMapLinksIdentifyGoogleAndAppleProviders() throws {
        let apple = try MapsShareProvider.extractURL(from: "Route: https://maps.apple.com/directions?destination=Park&mode=walking")
        let google = try MapsShareProvider.extractURL(from: "Route: https://www.google.com/maps/dir/?api=1&destination=Park")
        #expect(MapsShareProvider.provider(of: apple) == .appleMaps)
        #expect(MapsShareProvider.provider(of: google) == .googleMaps)
    }

    @Test func resolvesSharedShortRouteWithGetAndRebuildsItsDirection() async throws {
        // Same /r redirect and parameter order as a native Maps share, with synthetic values.
        let short = try MapsShareProvider.extractURL(from: "Walking route (https://maps.apple/r/SyntheticRoute).")
        let start = RouteCoordinate(latitude: 40.70, longitude: -74.01)
        let end = RouteCoordinate(latitude: 40.71, longitude: -74.02)
        var methods: [String] = []
        let redirects = GoogleMapsRedirectResolver { url, method in
            #expect(url == short)
            methods.append(method)
            return method == "GET"
                ? .init(status: 301, location: "https://maps.apple.com/directions?destination=40.71,-74.02&mode=walking&source=40.70,-74.01")
                : .init(status: 404, location: nil)
        }
        let rebuilder = GoogleMapsRouteRebuilder(redirects: redirects, routeLeg: { from, to, mode in
            #expect(mode == .walking)
            return [from, to]
        })

        let provider = try #require(MapsShareProvider.provider(of: short))
        let parsed = try await rebuilder.plan(for: short, provider: provider)
        #expect(provider == .appleMaps)
        #expect(!parsed.requiresCurrentLocation)
        #expect(methods == ["GET"])
        let route = try await rebuilder.rebuild(parsed, start: nil)
        #expect(route.points == [start, end])
        #expect(route.waypoints.map(\.coordinate) == [start, end])
        #expect(route.distanceMeters > 0)
    }

    @Test func preservesRepeatedWaypointOrderAndSeparatesDisplayFromPercentEncoding() throws {
        let parsed = try plan("https://maps.apple.com/directions?source=Start&destination=Start&waypoint=C%2B%2B+Park&waypoint=40.73,-74.03&waypoint=C%2B%2B%20Park&mode=cycling")
        #expect(!parsed.requiresCurrentLocation)
        #expect(parsed.stops.map(\.name) == ["Start", "C++ Park", "40.73,-74.03", "C++ Park", "Start"])
        #expect(parsed.stops[2].input == .coordinate(.init(latitude: 40.73, longitude: -74.03)))
        #expect(parsed.mode == .cycling)
    }

    @Test func resolvesPlaceIDsAndPromptsForAnExplicitStart() async throws {
        let parsed = try plan("https://maps.apple.com/place?place-id=IF149E70A3B3C4CB2&name=Example+Museum")
        #expect(parsed.requiresCurrentLocation)
        #expect(parsed.stops.map(\.name) == ["Example Museum"])
        let end = RouteCoordinate(latitude: 40.71, longitude: -74.02)
        let rebuilder = GoogleMapsRouteRebuilder(searchPlaceID: { identifier in
            #expect(identifier == "IF149E70A3B3C4CB2")
            return end
        }, routeLeg: { from, to, mode in
            #expect(mode == .walking)
            return [from, to]
        })
        await #expect(throws: GoogleMapsRouteError.invalidLink) { try await rebuilder.rebuild(parsed, start: nil) }
        let start = try GoogleMapsDirectionsParser.stop(named: "40.70,-74.01")
        let route = try await rebuilder.rebuild(parsed, start: start)
        #expect(route.waypoints.last?.coordinate == end)
        #expect(route.name == "Example Museum")
    }

    @Test func parsesMissingSourceAndLegacyDirectionsAndPinFormats() throws {
        let modern = try plan("https://maps.apple.com/directions?destination=End&mode=driving")
        let legacy = try plan("https://maps.apple.com/?saddr=First%20Park&daddr=Second+Park&dirflg=w")
        let address = try plan("https://maps.apple.com/place?address=Example%20Street&name=Museum")
        let pin = try plan("https://maps.apple.com/?ll=40.70,-74.01&q=Dropped+Pin")

        #expect(modern.requiresCurrentLocation)
        #expect(modern.mode == .driving)
        #expect(legacy.stops.map(\.name) == ["First Park", "Second Park"])
        #expect(legacy.mode == .walking)
        #expect(!legacy.requiresCurrentLocation)
        #expect(address.stops[0].name == "Museum")
        #expect(address.stops[0].input == .place("Example Street"))
        #expect(pin.requiresCurrentLocation)
        #expect(pin.stops[0].input == .coordinate(.init(latitude: 40.70, longitude: -74.01)))
    }

    @Test func associatesPartialWaypointPlaceIDsWithThePrecedingWaypoint() throws {
        let parsed = try plan("https://maps.apple.com/directions?source=Start&waypoint=First+Park&waypoint=Second+Park&waypoint-place-id=IF149E70A3B3C4CB2&destination=End")
        #expect(parsed.stops[1].input == .place("First Park"))
        #expect(parsed.stops[2].input == .applePlaceID("IF149E70A3B3C4CB2"))
    }

    @Test(arguments: [
        ("https://maps.apple.com/directions?source=Park&mode=walking", GoogleMapsRouteError.invalidLink),
        ("https://maps.apple.com/directions?destination=Park&destination=Trail", .invalidLink),
        ("https://maps.apple.com/place?coordinate=91,-74", .invalidLink),
        ("https://maps.apple.com/directions?destination=90.1,-74", .invalidLink),
        ("https://maps.apple.com/directions?destination=Park&mode=transit", .unsupportedTransit),
        ("https://maps.apple.com/?daddr=Park&dirflg=r", .unsupportedTransit),
        ("https://maps.apple.com/directions?destination=Park&mode=flying", .unsupportedTravelMode),
        ("https://maps.apple.com/?ll=40.70,-74.01", .unsupportedLink),
        ("https://maps.apple.com/place?place-id=my-location", .unsupportedLink),
        ("https://maps.apple.com/frame?center=40.70,-74.01", .unsupportedLink)
    ])
    func rejectsMalformedAndUnsupportedLinks(link: String, issue: GoogleMapsRouteError) {
        #expect(throws: issue) { try plan(link) }
    }

    @Test func enforcesTheStopLimitIncludingTheEnteredStart() {
        let waypoints = String(repeating: "&waypoint=Park", count: 11)
        #expect(throws: GoogleMapsRouteError.tooManyStops) {
            try plan("https://maps.apple.com/directions?destination=End" + waypoints)
        }
    }

    @Test(arguments: [
        "https://maps.apple.example/r/Synthetic",
        "https://maps.apple.com@outside.example/directions",
        "http://maps.apple.com/directions",
        "https://maps.apple.com:8443/directions",
        "https://maps.app.goo.gl/Synthetic"
    ])
    func neverFollowsOffProviderRedirects(target: String) async throws {
        let short = try MapsShareProvider.extractURL(from: "https://maps.apple/r/Synthetic")
        var visited: [URL] = []
        let resolver = GoogleMapsRedirectResolver { url, _ in
            visited.append(url)
            return .init(status: 301, location: target)
        }
        await #expect(throws: GoogleMapsRouteError.unsupportedLink) {
            try await resolver.expandedURL(short, provider: .appleMaps)
        }
        #expect(visited == [short])
    }

    @Test(arguments: [
        "https://maps.apple.com/",
        "https://maps.apple.com/directions?source=Start",
        "https://maps.apple.com/place?name=Park",
        "https://maps.apple.com/?ll=40.70,-74.01"
    ])
    func skipsGenericAppleLinksBeforeActionableShareLinks(generic: String) throws {
        let placeholder = try #require(URL(string: generic))
        // Share URL attachments and attributed link values use this same candidate check.
        #expect(MapsShareProvider.provider(of: placeholder) == nil)
        for link in [
            "https://maps.apple.com/directions?source=Start&destination=End",
            "https://www.google.com/maps/dir/Start/End/"
        ] {
            let selected = try MapsShareProvider.extractURL(from: "Maps \(generic) Directions \(link)")
            #expect(selected.absoluteString == link)
        }
    }

    @Test func keepsOfficialShortLinksAndSpecificUnsupportedModeErrors() throws {
        let short = try MapsShareProvider.extractURL(from: "https://maps.apple.com/ https://maps.apple/r/Synthetic")
        #expect(short.host() == "maps.apple")

        for (mode, issue) in [("transit", GoogleMapsRouteError.unsupportedTransit), ("flying", .unsupportedTravelMode)] {
            let link = try MapsShareProvider.extractURL(from: "https://maps.apple.com/directions?destination=End&mode=\(mode)")
            #expect(MapsShareProvider.provider(of: link) == .appleMaps)
            #expect(throws: issue) { try AppleMapsDirectionsParser.parse(link) }
        }
    }

    @Test func preservesGoogleShareAndPasteProviderBoundaries() throws {
        let google = "https://www.google.com/maps/dir/Start/End/"
        let apple = "https://maps.apple.com/directions?source=Start&destination=End"
        let shared = try MapsShareProvider.extractURL(from: "Route: \(google)")
        #expect(MapsShareProvider.provider(of: shared) == .googleMaps)
        #expect(try GoogleMapsRouteLinkParser.extractURL(from: google) == shared)
        #expect(throws: GoogleMapsRouteError.unsupportedLink) {
            try GoogleMapsRouteLinkParser.extractURL(from: apple)
        }
    }

    @Test func readsAnExistingGoogleSaveAndRoundTripsAnAppleSaveInTheSameQueue() throws {
        struct LegacySave: Encodable {
            let id: UUID
            let scope: UUID
            let route: RebuiltGoogleMapsRoute
        }
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = GPXShareInbox(directory: directory)
        let scope = UUID()
        try inbox.setActiveScope(scope)
        let points = [
            RouteCoordinate(latitude: 40.70, longitude: -74.01),
            RouteCoordinate(latitude: 40.71, longitude: -74.02)
        ]
        let route = RebuiltGoogleMapsRoute(name: "Test route", points: points,
            waypoints: points.map { .init(name: nil, coordinate: $0) }, mode: .walking)
        let legacy = LegacySave(id: UUID(), scope: scope, route: route)
        try PropertyListEncoder().encode([legacy]).write(to: directory.appending(path: "google-maps-saves.plist"))

        let apple = GoogleMapsRouteSave(id: UUID(), scope: scope, route: route, provider: .appleMaps)
        try inbox.stageSave(apple)
        try inbox.stageSave(apple)

        let pending = try GPXShareInbox(directory: directory).pendingSaves(scope: scope)
        #expect(pending.map(\.id) == [legacy.id, apple.id])
        #expect(pending.map(\.importSource) == [.googleMapsShare, .appleMapsShare])
        #expect(pending.map(\.route) == [route, route])
        try inbox.acknowledgeSave(apple)
        #expect(try inbox.pendingSaves(scope: scope).map(\.id) == [legacy.id])
    }
}
