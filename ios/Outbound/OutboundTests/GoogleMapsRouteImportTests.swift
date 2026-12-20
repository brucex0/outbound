import Foundation
import Testing
@testable import Outbound

@MainActor struct GoogleMapsRouteImportTests {
    private func plan(_ text: String) throws -> GoogleMapsRoutePlan {
        try GoogleMapsDirectionsParser.parse(GoogleMapsRouteLinkParser.extractURL(from: text))
    }

    @Test func identicalPendingGoogleMapsLinkKeepsOriginalTransfer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = GPXShareInbox(directory: directory)
        let scope = UUID()
        try inbox.setActiveScope(scope)
        let url = try GoogleMapsRouteLinkParser.extractURL(from: "https://maps.app.goo.gl/FirstRoute")
        let original = GoogleMapsRouteShare(url, scope: scope)
        try inbox.stage(.googleMaps(original))
        try inbox.stage(.googleMaps(GoogleMapsRouteShare(url, scope: scope)))

        let otherURL = try GoogleMapsRouteLinkParser.extractURL(from: "https://maps.app.goo.gl/OtherRoute")
        #expect(throws: GPXShareError.inboxFull) {
            try inbox.stage(.googleMaps(GoogleMapsRouteShare(otherURL, scope: scope)))
        }
        let stored = try inbox.pending()
        let pending = try #require(stored)
        #expect(pending.id == original.id)
        #expect(pending.createdAt == original.createdAt)
    }

    @Test func identicalPendingGoogleMapsLinkRequiresCurrentAccountScope() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = GPXShareInbox(directory: directory)
        let url = try GoogleMapsRouteLinkParser.extractURL(from: "https://maps.app.goo.gl/FirstRoute")
        let originalScope = UUID()
        try inbox.setActiveScope(originalScope)
        let original = GoogleMapsRouteShare(url, scope: originalScope)
        try inbox.stage(.googleMaps(original))

        let currentScope = UUID()
        try inbox.setActiveScope(currentScope)
        #expect(throws: GPXShareError.accountChanged) {
            try inbox.stage(.googleMaps(GoogleMapsRouteShare(url, scope: originalScope)))
        }
        #expect(try inbox.pending()?.id == original.id)

        let current = GoogleMapsRouteShare(url, scope: currentScope)
        try inbox.stage(.googleMaps(current))
        #expect(try inbox.pending()?.id == current.id)
    }

    @Test func stagedSavesRoundTripExactlyWithoutReplacingPendingGPX() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = GPXShareInbox(directory: directory)
        let scope = UUID()
        try inbox.setActiveScope(scope)
        let input = directory.appending(path: "Legacy.gpx")
        try Data("<gpx/>".utf8).write(to: input)
        let gpx = try GPXShareFile(reading: input, filename: "Legacy.gpx", source: .shareSheet, scope: scope)
        try inbox.stage(gpx)
        let route = shareFixture()
        let first = GoogleMapsRouteSave(id: UUID(), scope: scope, route: route)
        let second = GoogleMapsRouteSave(id: UUID(), scope: scope, route: route)
        try inbox.stageSave(first)
        try inbox.stageSave(first)
        try inbox.stageSave(second)

        let reopened = GPXShareInbox(directory: directory)
        #expect(try reopened.pendingSaves(scope: scope) == [first, second])
        #expect(try reopened.pending()?.id == gpx.id)
        try reopened.acknowledgeSave(first)
        try reopened.acknowledgeSave(first)
        #expect(try reopened.pendingSaves(scope: scope) == [second])
        #expect(try reopened.pending()?.id == gpx.id)

        let newScope = UUID()
        try reopened.setActiveScope(newScope)
        #expect(throws: GPXShareError.accountChanged) { try inbox.stageSave(second) }
        #expect(throws: GPXShareError.accountChanged) { try inbox.pendingSaves(scope: scope) }
        #expect(try inbox.pendingSaves(scope: newScope).isEmpty)
    }

    @Test func fullSaveQueueKeepsPreviouslyConfirmedRoutes() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = GPXShareInbox(directory: directory)
        let scope = UUID()
        try inbox.setActiveScope(scope)
        let route = shareFixture()
        let saves = (0..<GPXShareInbox.maximumQueuedSaves).map { _ in
            GoogleMapsRouteSave(id: UUID(), scope: scope, route: route)
        }
        for save in saves { try inbox.stageSave(save) }
        let extra = GoogleMapsRouteSave(id: UUID(), scope: scope, route: route)
        #expect(throws: GPXShareError.saveQueueFull) { try inbox.stageSave(extra) }
        #expect(try inbox.pendingSaves(scope: scope) == saves)
        try inbox.acknowledgeSave(saves[0])
        try inbox.stageSave(extra)
        #expect(try inbox.pendingSaves(scope: scope) == Array(saves.dropFirst()) + [extra])
    }

    @Test func buildsHostedPreviewFromOrderedStopsAndExplicitStart() async throws {
        let start = RouteCoordinate(latitude: 47.61, longitude: -122.20)
        let middle = RouteCoordinate(latitude: 47.62, longitude: -122.21)
        let end = RouteCoordinate(latitude: 47.63, longitude: -122.22)
        let service = GoogleMapsRouteRebuilder(search: { name, _ in
            #expect(name == "Example Park")
            return middle
        }, routeLeg: { from, to, mode in
            #expect(mode == .walking)
            return [from, to]
        })
        let parsed = try plan("https://www.google.com/maps/dir/?api=1&destination=47.63,-122.22&waypoints=Example%20Park&travelmode=driving")
        await #expect(throws: GoogleMapsRouteError.invalidLink) {
            try await service.rebuild(parsed, start: nil)
        }
        let enteredStart = try GoogleMapsDirectionsParser.stop(named: "47.61,-122.20")
        let route = try await service.rebuild(parsed, start: enteredStart)
        #expect(route.points == [start, middle, end])
        #expect(route.waypoints.map(\.coordinate) == route.points)
        #expect(route.mode == .driving)
        #expect(route.distanceMeters > 0)
    }

    @Test func validatesManualStartBeforeRebuilding() throws {
        let limit = GoogleMapsDirectionsParser.maximumStopNameLength
        let maximumLength = String(repeating: "x", count: limit)
        #expect(try GoogleMapsDirectionsParser.stop(named: " \(maximumLength) ").name == maximumLength)
        #expect(throws: GoogleMapsRouteError.invalidLink) {
            try GoogleMapsDirectionsParser.stop(named: maximumLength + "x")
        }
        #expect(throws: GoogleMapsRouteError.invalidLink) {
            try GoogleMapsDirectionsParser.stop(named: "91, 0")
        }
    }

    private func shareFixture() -> RebuiltGoogleMapsRoute {
        let start = RouteCoordinate(latitude: 47.61, longitude: -122.20)
        let end = RouteCoordinate(latitude: 47.62, longitude: -122.21)
        return RebuiltGoogleMapsRoute(
            name: "Example destination", points: [start, end],
            waypoints: [.init(name: "Example start", coordinate: start), .init(name: "Example destination", coordinate: end)],
            mode: .cycling
        )
    }

    @Test func extractsLinkFromTextAndPreservesBalancedPlacePunctuation() throws {
        let link = "https://www.google.com/maps/dir/Caf%C3%A9+Path/Art+Park+(North)/"
        let result = try plan("Meet here (\(link)). See you there!")
        #expect(result.stops.map(\.name) == ["Café Path", "Art Park (North)"])
        #expect(!result.requiresCurrentLocation)
        #expect(result.mode == .walking)
    }

    @Test func parsesCoordinatesAndPlusCodesWithoutUsingCameraAsAStop() throws {
        let result = try plan("https://www.google.com/maps/dir/47.61,-122.20/849VQX3C+JM/47.62%2C-122.21/@47.66,-122.25,10z/")
        #expect(result.stops.count == 3)
        #expect(result.stops[0].input == .coordinate(.init(latitude: 47.61, longitude: -122.20)))
        #expect(result.stops[2].input == .coordinate(.init(latitude: 47.62, longitude: -122.21)))
        guard case .coordinate(let decoded) = result.stops[1].input else {
            Issue.record("Expected a directly decoded Plus Code")
            return
        }
        #expect(abs(decoded.latitude - 37.7540625) < 0.0000001)
        #expect(abs(decoded.longitude - (-122.0283125)) < 0.0000001)
    }

    @Test func recoversShortPlusCodeUsingLocalityOrViewport() async throws {
        var searched: [String] = []
        let service = GoogleMapsRouteRebuilder(search: { name, _ in
            searched.append(name)
            return RouteCoordinate(latitude: 37.749, longitude: -122.03)
        })
        let result = try plan("https://www.google.com/maps/dir/3C+JM+Example+Town/3C%2BJM/@37.749,-122.03,14z/")
        let withLocality = try await service.resolve(result.stops[0])
        let withViewport = try await service.resolve(result.stops[1])
        #expect(result.stops[0].name == "3C+JM Example Town")
        #expect(abs(withLocality.latitude - 37.7540625) < 0.0000001)
        #expect(abs(withViewport.longitude - (-122.0283125)) < 0.0000001)
        #expect(searched == ["Example Town"])
    }

    @Test func preservesOrderAndRepeatedOriginInLegacyDirections() throws {
        let result = try plan("https://maps.google.com/?saddr=Downtown+Park&daddr=River+Trail+to:C%2B%2B+Park%20to%3ADowntown+Park&dirflg=w")
        #expect(result.stops.map(\.name) == ["Downtown Park", "River Trail", "C++ Park", "Downtown Park"])
        #expect(result.mode == .walking)
        #expect(!result.requiresCurrentLocation)
    }

    @Test(arguments: [("w", GoogleMapsRouteMode.walking), ("b", .cycling), ("d", .driving)])
    func legacyTravelModes(flag: String, expected: GoogleMapsRouteMode) throws {
        #expect(try plan("https://maps.google.com/?saddr=Start&daddr=End&dirflg=\(flag)").mode == expected)
    }

    @Test(arguments: [("0", GoogleMapsRouteMode.driving), ("1", .cycling), ("2", .walking)])
    func scopedDirectionsDataModes(flag: String, expected: GoogleMapsRouteMode) throws {
        // The !3e3 within the unrelated !1m message does not describe the directions.
        let result = try plan("https://www.google.com/maps/dir/Start/End/data=!4m5!4m4!1m2!1sTest!3e3!3e\(flag)")
        #expect(result.mode == expected)
    }

    @Test(arguments: [
        "https://maps.google.com/?saddr=Start&daddr=End&dirflg=r",
        "https://www.google.com/maps/dir/Start/End/data=!4m2!4m1!3e3",
        "https://www.google.com/maps/dir/?api=1&origin=Start&destination=End&travelmode=transit"
    ])
    func rejectsTransit(link: String) {
        #expect(throws: GoogleMapsRouteError.unsupportedTransit) { try plan(link) }
    }

    @Test func supportsDirectionsApiWaypointsAndMissingOrigin() throws {
        let result = try plan("https://www.google.com/maps/dir/?api=1&destination=End&waypoints=Park%20West%7CPark%20East&travelmode=bicycling")
        #expect(result.stops.map(\.name) == ["Park West", "Park East", "End"])
        #expect(result.requiresCurrentLocation)
        #expect(result.mode == .cycling)
    }

    @Test func placeAndSearchLinksSetCurrentLocationStart() throws {
        let place = try plan("https://www.google.com/maps/place/Example+Marsh/@47.5,-122.5,15z/data=!4m2!3d47.61!4d-122.20")
        #expect(place.requiresCurrentLocation)
        #expect(place.stops.count == 1)
        #expect(place.stops[0].name == "Example Marsh")
        #expect(place.stops[0].input == .coordinate(.init(latitude: 47.61, longitude: -122.20)))
        let search = try plan("https://www.google.com/maps/search/?api=1&query=Example%20Marsh")
        #expect(search.requiresCurrentLocation)
        #expect(search.stops[0].input == .place("Example Marsh"))
    }

    @Test func rejectsGarbageAndMissingStops() {
        #expect(throws: GoogleMapsRouteError.invalidLink) {
            try GoogleMapsRouteLinkParser.extractURL(from: "my hiking route")
        }
        #expect(throws: GoogleMapsRouteError.invalidLink) { try plan("https://www.google.com/maps/dir/Start//End/") }
        #expect(throws: GoogleMapsRouteError.invalidLink) { try plan("https://www.google.com/maps/dir/95,-122/Park/") }
        #expect(throws: GoogleMapsRouteError.unsupportedLink) { try plan("https://www.google.com/maps/@47.5,-122.5,15z") }
    }

    @Test(arguments: [
        "https://google.com.example.org/maps/dir/Start/End",
        "http://www.google.com/maps/dir/Start/End",
        "https://www.google.com:8080/maps/dir/Start/End",
        "https://www.google.com@192.168.0.1/maps/dir/Start/End",
        "https://example.org@www.google.com/maps/dir/Start/End",
        "https://www.google.com/url?url=https://maps.google.com/maps/dir/Start/End",
        "https://goo.gl/other/synthetic",
        "https://goo.gl/maps/../synthetic",
        "https://maps.app.goo.gl/redirect/synthetic"
    ])
    func rejectsNonMapsAndLookalikeURLs(link: String) {
        #expect(throws: GoogleMapsRouteError.unsupportedLink) {
            try GoogleMapsRouteLinkParser.extractURL(from: link)
        }
    }

    @Test func expandsBothShortLinkShapesAndUsesOnlyHeaders() async throws {
        var requests: [String] = []
        let final = "https://www.google.com/maps/dir/Start/End/data=!4m2!4m1!3e2"
        let redirects = GoogleMapsRedirectResolver { url, method in
            requests.append("\(method) \(url.absoluteString)")
            switch (url.host, method) {
            case ("maps.app.goo.gl", "HEAD"): return .init(status: 405, location: nil)
            case ("maps.app.goo.gl", "GET"): return .init(status: 302, location: "https://goo.gl/maps/SyntheticSecondHop")
            case ("goo.gl", "HEAD"): return .init(status: 301, location: final)
            default: Issue.record("Unexpected request"); return .init(status: 400, location: nil)
            }
        }
        let service = GoogleMapsRouteRebuilder(redirects: redirects)
        let extracted = try GoogleMapsRouteLinkParser.extractURL(from: "https://maps.app.goo.gl/SyntheticFirstHop")
        let result = try await service.plan(for: extracted)
        #expect(result.stops.map(\.name) == ["Start", "End"])
        #expect(requests == [
            "HEAD https://maps.app.goo.gl/SyntheticFirstHop",
            "GET https://maps.app.goo.gl/SyntheticFirstHop",
            "HEAD https://goo.gl/maps/SyntheticSecondHop"
        ])
        #expect(try await service.plan(for: GoogleMapsRouteLinkParser.extractURL(from: final)) == result)
        #expect(requests.count == 3)
    }

    @Test(arguments: ["https://127.0.0.1:8080/private", "https://google.com.example.org/maps/dir/A/B"])
    func validatesEveryRedirectBeforeRequesting(link: String) async throws {
        let short = try GoogleMapsRouteLinkParser.extractURL(from: "https://maps.app.goo.gl/Synthetic")
        var requested: [URL] = []
        let resolver = GoogleMapsRedirectResolver { url, _ in
            requested.append(url)
            return .init(status: 302, location: link)
        }
        await #expect(throws: GoogleMapsRouteError.unsupportedLink) { try await resolver.expandedURL(short) }
        #expect(requested == [short])
    }

    @Test func boundsRedirectCyclesAndHopCount() async throws {
        let short = try GoogleMapsRouteLinkParser.extractURL(from: "https://maps.app.goo.gl/Synthetic")
        var requests = 0
        let cycle = GoogleMapsRedirectResolver { _, _ in
            requests += 1
            return .init(status: 302, location: "/Synthetic")
        }
        await #expect(throws: GoogleMapsRouteError.redirectFailed) { try await cycle.expandedURL(short) }
        #expect(requests == 1)
        requests = 0
        let chain = GoogleMapsRedirectResolver { _, _ in
            requests += 1
            return .init(status: 302, location: "/Synthetic\(requests)")
        }
        await #expect(throws: GoogleMapsRouteError.redirectFailed) { try await chain.expandedURL(short) }
        #expect(requests == 5)
    }

    @Test func differentiatesUnresolvedStopOfflineAndRateLimit() async throws {
        let short = try GoogleMapsRouteLinkParser.extractURL(from: "https://goo.gl/maps/Synthetic")
        let limited = GoogleMapsRedirectResolver { _, _ in .init(status: 429, location: nil) }
        await #expect(throws: GoogleMapsRouteError.rateLimited) { try await limited.expandedURL(short) }
        let offline = GoogleMapsRouteRebuilder(search: { _, _ in throw URLError(.notConnectedToInternet) })
        let stop = try GoogleMapsDirectionsParser.stop(named: "Missing Park")
        await #expect(throws: GoogleMapsRouteError.offline) { try await offline.resolve(stop) }
        let unresolved = GoogleMapsRouteRebuilder(search: { _, _ in nil })
        await #expect(throws: GoogleMapsRouteError.stopNotFound) { try await unresolved.resolve(stop) }
        let coordinate = try GoogleMapsDirectionsParser.stop(named: "47.61,-122.2")
        #expect(try await unresolved.resolve(coordinate) == RouteCoordinate(latitude: 47.61, longitude: -122.2))
    }

    @Test func rebuildsJustTheOrderedLegsAndUsesWalkingForDrivingLinks() async throws {
        let start = RouteCoordinate(latitude: 47.61, longitude: -122.20)
        let second = RouteCoordinate(latitude: 47.62, longitude: -122.21)
        let third = RouteCoordinate(latitude: 47.63, longitude: -122.22)
        var starts: [RouteCoordinate] = []
        var modes: [GoogleMapsRouteMode] = []
        let service = GoogleMapsRouteRebuilder(routeLeg: { start, end, mode in
            starts.append(start)
            modes.append(mode)
            return [start, end]
        })
        let rebuilt = try await service.rebuild(stops: [start, second, second, third, start], mode: .driving)
        #expect(rebuilt == [start, second, third, start])
        #expect(starts == [start, second, third])
        #expect(modes == [.walking, .walking, .walking])
        _ = try await service.rebuild(stops: [start, third], mode: .cycling)
        #expect(modes.last == .cycling)
    }
}
