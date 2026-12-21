import Foundation
import Testing
@testable import Outbound

@MainActor struct RouteFinderTests {
    private func summary(_ id: String = "race-1", access: String = "verified_public", geometry: Bool = true, revision: String = "rev-2026") throws -> RouteFindSummary {
        let data: [String: Any] = ["id": id, "source": "race_course", "name": "Tokyo Marathon", "activityType": "running", "distanceM": 42195,
            "isSaved": false, "race": ["year": 2026, "distanceCategory": "marathon", "city": "Tokyo", "revisionId": revision,
                "sourceUrl": "https://example.org/course", "access": access, "hasGeometry": geometry],
            "points": [["latitude": 35.6895, "longitude": 139.6917], ["latitude": 35.6905, "longitude": 139.6927]], "routeShape": "point_to_point"]
        return try JSONDecoder().decode(RouteFindSummary.self, from: JSONSerialization.data(withJSONObject: data))
    }
    @Test func raceWireEligibilityPreservesOrderedGeometryAndTypedSource() throws {
        let verified = try summary()
        let route = try #require(verified.preparedRace)
        #expect(route.source == .raceCourse)
        #expect(route.points.first?.latitude == 35.6895)
        #expect(route.points.last?.latitude == 35.6905)
        #expect(route.provenance?.trailId == "rev-2026")
        #expect(route.preservesWorkoutContext)
        #expect(try summary(access: "race_day_only").preparedRace == nil)
        #expect(try summary(access: "unknown").preparedRace == nil)
        #expect(try summary(geometry: false).preparedRace == nil)
        #expect(try summary(access: "unknown").previewRace != nil)
    }
    @Test func serverRankingDeduplicatesAndOnlyEnrichesMatchingRaceRevision() throws {
        let first = try summary("remote-first"), second = try summary("race-1")
        let local = try #require(second.preparedRace)
        let merged = RouteFindItem.merge([first, second, second], local: [local], request: .init(q: "Tokyo"))
        #expect(merged.map(\.summary.id) == ["remote-first", "race-1"])
        #expect(merged[1].summary.isSaved)
        #expect(merged[1].local == local)
        let revised = try summary(revision: "rev-2027")
        let changed = RouteFindItem.merge([revised], local: [local], request: .init(q: "Tokyo"))
        #expect(changed.count == 1)
        #expect(changed[0].local == nil)
        #expect(!changed[0].summary.isSaved)
    }
    @Test func destinationRanksMatchingPrivateAndCatalogStartsTogether() {
        let center = RouteFindRequest.Near(latitude: 46.3523, longitude: -124.0549, radiusKm: 10)
        let catalog = RouteFindSummary(id: "remote", source: "community", name: "Beach loop", activityType: "running",
            distanceM: 20_000, elevationGainM: nil, start: nil, isSaved: true, distanceFromSearchM: 3_000,
            race: nil, points: nil, routeShape: "loop")
        let nearest = PreparedRoute(id: "private-near", name: "Beach private", points: [
            .init(latitude: 46.36, longitude: -124.0549), .init(latitude: 46.40, longitude: -124.0549)
        ], source: .imported)
        let farther = PreparedRoute(id: "private-farther", name: "Beach farther", points: [
            .init(latitude: 46.40, longitude: -124.0549), .init(latitude: 46.41, longitude: -124.0549)
        ], source: .imported)
        let outside = PreparedRoute(id: "private-outside", name: "Beach elsewhere", points: [
            .init(latitude: 47.61, longitude: -122.20), .init(latitude: 47.62, longitude: -122.20)
        ], source: .imported)
        let local = [farther, outside, nearest]
        let scoped = RouteFindItem.merge([catalog], local: local, request: .init(q: "Beach", savedOnly: true, near: center))
        #expect(scoped.map(\.summary.id) == [nearest.id, catalog.id, farther.id])
        #expect(scoped[0].summary.distanceFromSearchM.map { $0 < 3_000 } == true)
        let narrowed = RouteFindItem.merge([], local: local, request: .init(q: "farther", near: center))
        #expect(narrowed.map(\.summary.id) == [farther.id])
        let global = RouteFindItem.merge([catalog], local: local, request: .init(q: "Beach"))
        #expect(global.map(\.summary.id) == [catalog.id, farther.id, outside.id, nearest.id])
    }

    @Test func resultsMatchTheirDestinationAndRemainVisibleDuringPagination() {
        let store = RouteFinderStore()
        defer { store.cancel() }
        store.search = { _ in .init(routes: [], nextCursor: nil) }
        let near = RouteFindRequest(near: .init(latitude: 46.3523, longitude: -124.0549, radiusKm: 10))
        store.load(near, local: [])
        #expect(store.matchesResults(for: near))
        store.cancel()
        #expect(!store.matchesResults(for: .init()))
        #expect(!store.matchesResults(for: .init(savedOnly: true, near: near.near)))
        var page = near
        page.cursor = "next-page"
        store.load(page, local: [], append: true)
        #expect(store.matchesResults(for: near))
    }

    @Test func namedRequestOmitsLocationAndWorkoutTargetAndAllowsCombinedFilters() throws {
        let request = RouteFindRequest(q: "Tokyo 2026", savedOnly: true, raceOnly: true)
        let body = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(body["q"] as? String == "Tokyo 2026")
        #expect(body["near"] == nil)
        #expect(body["targetDistanceM"] == nil)
        #expect(body["savedOnly"] as? Bool == true)
        #expect(body["raceOnly"] as? Bool == true)
    }
    @Test func historicalRaceRemovalPinsRevisionAndInvalidatesSavedSearchWithoutCreatingBookmarks() async throws {
        var saved = try summary(); saved.isSaved = true
        let store = RouteFinderStore()
        var removals: [(String, String)] = []
        store.search = { _ in .init(routes: [saved], nextCursor: nil) }
        store.removeRaceBookmark = { removals.append(($0, $1)) }
        store.load(.init(savedOnly: true), local: [])
        for _ in 0..<20 where store.loading { await Task.yield() }
        #expect(store.items.count == 1)
        #expect(try await store.removeSavedRace(saved))
        #expect(removals.count == 1)
        #expect(removals.first?.0 == saved.id)
        #expect(removals.first?.1 == "rev-2026")
        #expect(store.items.isEmpty)
        let unpinned = try summary()
        #expect(try await store.removeSavedRace(unpinned) == false)
        #expect(removals.count == 1, "An unpinned discovery has no bookmark mutation")
        var fetches = 0
        store.search = { _ in fetches += 1; return .init(routes: [], nextCursor: nil) }
        store.load(.init(savedOnly: true), local: [])
        for _ in 0..<20 where store.loading { await Task.yield() }
        #expect(fetches == 1, "Removal invalidates cached saved coverage")
    }

    @Test func savedLocalMutationsSurviveInFlightSearchAndCacheReads() async throws {
        let store = RouteFinderStore()
        let race = try summary()
        store.search = { _ in
            try await Task.sleep(for: .milliseconds(30))
            return .init(routes: [race], nextCursor: nil)
        }
        let points = try #require(race.points)
        let original = PreparedRoute(id: "private", name: "Original", points: points, source: .imported)
        let renamed = PreparedRoute(id: "private", name: "Renamed", points: points, source: .imported)
        let request = RouteFindRequest(savedOnly: true)
        store.load(request, local: [original])
        #expect(store.items.map(\.summary.name) == ["Original"])
        store.updateLocal([renamed])
        #expect(store.items.map(\.summary.name) == ["Renamed"])
        for _ in 0..<30 where store.loading { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.items.map(\.summary.name) == ["Tokyo Marathon", "Renamed"])
        store.updateLocal([])
        #expect(store.items.map(\.summary.name) == ["Tokyo Marathon"])
        store.load(request, local: [])
        #expect(store.items.map(\.summary.name) == ["Tokyo Marathon"])
    }

    @Test func staleSearchCannotOverwriteNewerResultsAndUnsaveUpdatesSavedCoverage() async throws {
        let old = try summary("old"), new = try summary("new")
        let store = RouteFinderStore()
        store.search = { request in
            if request.q == "old" { try? await Task.sleep(for: .milliseconds(120)); return .init(routes: [old], nextCursor: "old-page") }
            return .init(routes: [new], nextCursor: nil)
        }
        store.load(.init(q: "old"), local: [])
        await Task.yield()
        store.load(.init(q: "new", savedOnly: true), local: [])
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.items.map(\.summary.id) == ["new"])
        #expect(store.nextCursor == nil)
        store.updateSaved(new.identity, saved: false)
        #expect(store.items.isEmpty)
    }
}
