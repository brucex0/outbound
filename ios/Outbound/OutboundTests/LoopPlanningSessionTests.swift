import Foundation
import Testing
@testable import Outbound

@MainActor struct LoopPlanningSessionTests {
    private let origin = LoopPlanningCoordinate(latitude: 47.6101, longitude: -122.2015)

    @Test func explicitSaveRequiresFreshAuthoredVersionAndNeverSavesBaselineOrFallback() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        session.enableMapFirst(sharedCreateDrafts: true); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        #expect(!session.canSaveAuthoredRoute(session.candidates[0]))
        session.showCreate(); session.generate()
        try await settle { !session.busy }
        let original = try #require(session.candidates.first)
        #expect(session.canSaveAuthoredRoute(original))
        session.showNearby(); session.showCreate()
        #expect(session.canSaveAuthoredRoute(original), "Returning to the current authored draft retains Save")
        let firstCopy = try #require(session.authoredRouteToSave(original, named: "Private version"))
        #expect(firstCopy.id != original.id)
        session.markAuthoredRouteSaved(original)
        #expect(!session.canSaveAuthoredRoute(original))
        session.customize(original)
        #expect(session.candidates.isEmpty)
        session.generate(); try await settle { !session.busy }
        #expect(!session.canSaveAuthoredRoute(session.candidates[0]), "Unchanged customized geometry is not a new version")
        session.applyDistance("8"); session.generate()
        try await settle { !session.busy }
        let changed = try #require(session.candidates.first)
        #expect(session.canSaveAuthoredRoute(changed))
        let nextCopy = try #require(session.authoredRouteToSave(changed, named: "Changed version"))
        #expect(nextCopy.id != firstCopy.id, "Reused provider IDs must never overwrite a saved version")
        #expect(nextCopy.attribution?.contains(original.attribution) == true)
        repository.fail = true; session.generate()
        try await settle { !session.busy }
        #expect(session.candidates.allSatisfy { !session.canSaveAuthoredRoute($0) }, "Cached failure fallback is historical geometry")
        session.cancel()
    }

    @Test func persistedGeometryAndRestoredAttachmentsAreNotNewAuthoredVersions() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        session.enableMapFirst(sharedCreateDrafts: true); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        session.showCreate(); session.generate(); try await settle { !session.busy }
        let candidate = try #require(session.candidates.first)
        let route = candidate.preparedRoute(named: "Existing saved", activity: .running)
        session.registerSavedGeometry([route])
        #expect(!session.canSaveAuthoredRoute(candidate))
        session.restoreSelection(route)
        #expect(!session.canSaveAuthoredRoute(session.candidates[0]))
        session.cancel()
    }

    @Test func eventMeetupSeedsFindWithoutReplacingRestoredAttachment() throws {
        let session = makeSession(Repository(), Location())
        let route = PreparedRoute(id: "event-original", name: "Event course", points: [
            .init(latitude: 47.6, longitude: -122.3), .init(latitude: 47.602, longitude: -122.302)
        ], source: .imported, activityType: .running, direction: .reverse)
        let meetup = LoopPlanningPlace(id: UUID(), name: "Event meetup", coordinate: origin)
        session.restoreSelection(route, defaultStart: meetup)
        session.enableMapFirst(sharedCreateDrafts: true)
        #expect(session.start == origin)
        #expect(session.startLabel == meetup.name)
        #expect(session.restoredRoute == route)
        #expect(session.candidates[0].points.first?.latitude == route.directedPoints.first?.latitude)
        #expect(session.canUse(session.candidates[0]))
        #expect(!session.canSaveAuthoredRoute(session.candidates[0]))
        session.cancel()
    }

    @Test func unsupportedSportUsesSharedFindAndLimitedCreateWithoutGeneration() async throws {
        let repository = Repository()
        let session = LoopPlanningSession(activity: .cycling, distanceM: nil, units: .metric,
            repository: repository, placeSearch: Places(), location: Location(), isCurrentAccount: { true })
        session.enableMapFirst(sharedCreateDrafts: true)
        session.showCreate()
        #expect(!session.showingNearby && !session.supported && !session.canGenerate)
        session.enableMapFirst(sharedCreateDrafts: true)
        #expect(!session.showingNearby, "Returning to Social must not reset the retained mode")
        session.generate()
        #expect(repository.requests.isEmpty)
        session.showNearby()
        #expect(session.showingNearby)
        session.cancel()
    }

    @Test func createDraftRequiresExplicitGenerationAndRestoresNearbyInputs() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        session.enableMapFirst(sharedCreateDrafts: true); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        let nearby = session.candidates
        session.showCreate()
        let moved = LoopPlanningCoordinate(latitude: 47.63, longitude: -122.22)
        session.setStart(moved)
        session.applyDistance("8")
        let waypoint = LoopPlanningPlace(id: UUID(), name: "Synthetic waypoint", coordinate: moved)
        session.applyOptions(waypoints: [waypoint], lessClimbing: true, shape: "loop")
        #expect(repository.requests.isEmpty)
        #expect(session.waypoints == [waypoint])
        session.showNearby()
        #expect(session.start == origin)
        #expect(session.distanceM == 5000)
        #expect(session.candidates.map(\.id) == nearby.map(\.id))
        #expect(repository.nearbyRequests.count == 1)
        session.showCreate()
        #expect(session.start == moved)
        #expect(session.distanceM == 8000)
        #expect(session.waypoints == [waypoint])
        #expect(repository.requests.isEmpty)
        session.generate()
        try await settle { !session.busy }
        #expect(repository.requests.count == 1)
        #expect(repository.requests[0].waypoints.count == 1)
        session.cancel()
    }

    @Test func customizationUsesActualDistanceAndLeavesSourceUnchanged() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        session.enableMapFirst(sharedCreateDrafts: true); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        session.showCreate(); session.generate()
        try await settle { !session.busy }
        #expect(!session.candidates.isEmpty)
        session.showNearby()
        let nearby = try #require(session.candidates.first)
        session.customize(nearby)
        #expect(session.candidates.isEmpty)
        #expect(!session.resultsCurrent)
        let route = PreparedRoute(id: "long-source", name: "Synthetic source", points: [
            .init(latitude: 47, longitude: -122), .init(latitude: 48, longitude: -122)
        ], source: .imported, activityType: .running)
        session.showSaved(initial: [route], load: { [route] })
        try await settle { !session.savedLoading }
        let original = try #require(session.candidates.first)
        #expect(original.distanceM > 50000)
        session.customize(original)
        #expect(!session.showingSaved && !session.showingNearby)
        #expect(session.distanceM == 50000)
        #expect(session.start == original.points.first)
        #expect(session.candidates.isEmpty)
        #expect(session.restoredRoute == nil)
        #expect(repository.requests.count == 1)
        session.showSaved(initial: [route], load: { [route] })
        try await settle { !session.savedLoading }
        #expect(session.savedRoute(for: session.candidates[0])?.id == route.id)
        #expect(session.candidates[0].points == original.points)
        session.cancel()
    }

    @Test func settledCreateDeckSurvivesModesWithoutAnotherRequest() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        session.enableMapFirst(sharedCreateDrafts: true); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        session.showCreate(); session.generate()
        try await settle { !session.busy }
        let generated = session.candidates
        #expect(!generated.isEmpty)
        let requestCount = repository.requests.count
        session.showSaved(load: { [] })
        try await settle { !session.savedLoading }
        session.showCreate()
        #expect(session.candidates.map(\.id) == generated.map(\.id))
        #expect(session.canUse(session.candidates[0]))
        session.showNearby(); session.showCreate()
        #expect(session.candidates.map(\.id) == generated.map(\.id))
        #expect(repository.requests.count == requestCount)
        session.applyDistance("8")
        #expect(session.candidates.isEmpty)
        session.showSaved(load: { [] })
        try await settle { !session.savedLoading }
        session.showCreate()
        #expect(session.candidates.isEmpty)
        #expect(repository.requests.count == requestCount)
        session.cancel()
    }

    @Test func savedFinderKeepsFarDifferentSportAndDirectionWithoutLocation() async throws {
        let session = makeSession(Repository(), Location())
        let route = PreparedRoute(id: "far-cycling", name: "Far cycling", points: [
            .init(latitude: 49.28, longitude: -123.12), .init(latitude: 49.29, longitude: -123.13)
        ], source: .imported, activityType: .cycling, direction: .reverse, attribution: "Fixture attribution")
        session.enableMapFirst()
        session.showSaved(initial: [route], load: { [route, route] })
        #expect(session.canUse(session.candidates[0]), "Cached Saved works before network and without GPS")
        try await settle { !session.savedLoading }
        #expect(session.candidates.count == 1)
        let candidate = try #require(session.candidates.first)
        #expect(session.savedRoute(for: candidate)?.activityType == .cycling)
        #expect(session.savedRoute(for: candidate)?.direction == .reverse)
        #expect(session.candidates[0].points.first?.latitude == 49.29)
        session.reverseSaved(candidate)
        #expect(session.savedRoute(for: session.candidates[0])?.direction == .forward)
        #expect(session.candidates[0].points.first?.latitude == 49.28)
        session.showNearby()
        #expect(!session.showingSaved)
        #expect(session.savedRoute(for: candidate) == nil)
        session.cancel()
    }

    @Test func savedRefreshAndGenerationFailureKeepCanonicalReverseSelection() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        session.enableMapFirst(); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        let route = PreparedRoute(id: "private", name: "Private", points: [
            .init(latitude: 49.28, longitude: -123.12), .init(latitude: 49.29, longitude: -123.13)
        ], source: .imported, activityType: .cycling)
        session.showSaved(initial: [route], load: {
            try await Task.sleep(for: .milliseconds(30))
            return [route]
        })
        session.reverseSaved(session.candidates[0])
        try await settle { !session.savedLoading }
        #expect(session.savedRoute(for: session.candidates[0])?.direction == .reverse)
        session.showSaved(load: { throw CommunityRouteStore.FinderSavedReadFailure(routes: [route]) })
        try await settle { !session.savedLoading }
        #expect(session.savedFailed)
        session.showSaved(initial: [], load: { [route] })
        #expect(session.candidates.first?.canonicalDirection == .reverse)
        try await settle { !session.savedLoading }
        #expect(!session.savedFailed)
        #expect(session.candidates.first?.canonicalDirection == .reverse)
        repository.fail = true
        session.generate()
        try await settle { !session.busy }
        #expect(session.showingSaved)
        #expect(session.savedRoute(for: session.candidates[0])?.activityType == .cycling)
        #expect(session.savedRoute(for: session.candidates[0])?.direction == .reverse)
        #expect(session.canUse(session.candidates[0]))
        repository.fail = false
        session.generate()
        try await settle { !session.busy }
        #expect(!session.showingSaved)
        #expect(!session.showingNearby)
        #expect(session.candidates.allSatisfy { $0.source == .generated })
        session.showNearby()
        #expect(session.showingNearby)
        session.cancel()
    }

    @Test func inlineGarminPayloadKeepsCanonicalCoordinatesAndFallbackSport() throws {
        let route = PreparedRoute(id: "private", name: "  Local  ", points: [
            .init(latitude: 49.28, longitude: -123.12, altitude: 10), .init(latitude: 49.29, longitude: -123.13)
        ], source: .imported, direction: .reverse, attribution: "Private attribution")
        let payload = try #require(GarminInlineCourse(route: route, fallbackActivity: .walking))
        #expect(payload.name == "Local")
        #expect(payload.activityType == "walking")
        #expect(payload.coordinates.first == [-123.12, 49.28, 10])
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
        #expect(json["attribution"] == nil)
        let longName = PreparedRoute(id: "x", name: String(repeating: "🚲", count: 65), points: route.points, source: .imported)
        #expect(GarminInlineCourse(route: longName, fallbackActivity: .cycling) == nil)
        let invalid = PreparedRoute(id: "x", name: "Invalid", points: [.init(latitude: .nan, longitude: 1), route.points[1]], source: .imported)
        #expect(GarminInlineCourse(route: invalid, fallbackActivity: .running) == nil)
        let points = (0..<12_000).map { RouteCoordinate(latitude: 49.28 + Double($0) * 0.000001, longitude: -123.12) }
        let long = PreparedRoute(id: "long", name: "Long track", points: points, source: .imported)
        let bounded = try #require(GarminInlineCourse(route: long, fallbackActivity: .running))
        #expect(bounded.coordinates.count <= 10_000)
        #expect(bounded.coordinates.first == [-123.12, 49.28])
        #expect(bounded.coordinates.last == [points.last!.longitude, points.last!.latitude])
    }

    @Test func communityCandidatePreservesCanonicalExportDirectionAndPreview() {
        let finish = LoopPlanningCoordinate(latitude: 47.62, longitude: -122.21)
        let start = LoopPlanningRequest.Coordinate(.init(latitude: finish.latitude, longitude: finish.longitude))
        var candidate = LoopPlanningCandidate(id: "canonical-course", name: "Fixture", points: [finish, origin], distanceM: 1_500,
                                              elevationGainM: 25, deviationFraction: 0, requestedStart: start, snappedStart: start,
                                              attribution: "", source: .community, elevationLossM: 10, canonicalDirection: .reverse)
        let route = candidate.preparedRoute(named: "Fixture", activity: .running)
        #expect(route.id == candidate.id)
        #expect(route.direction == .reverse)
        #expect(route.source == .community)
        #expect(route.points.first?.latitude == origin.latitude)
        #expect(route.directedPoints.first?.latitude == finish.latitude)
        #expect(route.directedElevationGainM == candidate.elevationGainM)
        #expect(route.elevationGainM == candidate.elevationLossM)

        candidate.canonicalDirection = nil
        let forwardRoute = candidate.preparedRoute(named: "Fixture", activity: .running)
        #expect(forwardRoute.direction == .forward)
        #expect(forwardRoute.points == route.directedPoints)
        #expect(forwardRoute.directedElevationGainM == candidate.elevationGainM)
    }

    @Test func wholeCardActionsRequireIdleAlignedCurrentDeck() {
        let first = LoopPlanningCardIdentity(id: "first", points: [origin])
        let second = LoopPlanningCardIdentity(id: "second", points: [.init(latitude: 48, longitude: -122)])
        let deck = [first, second]
        let page = LoopPlanningCardPageIdentity(deck: deck, candidateID: "first")
        #expect(page != LoopPlanningCardPageIdentity(deck: Array(deck.reversed()), candidateID: "first"))
        #expect(page != LoopPlanningCardPageIdentity(deck: [.init(id: "first", points: []), second], candidateID: "first"))
        func allowed(_ index: Int = 0, selected: Int = 0, idle: Bool = true, target: String? = "first",
                     aligned: String? = "first", settled: String? = "first", current: [LoopPlanningCardIdentity]? = nil) -> Bool {
            settledLoopPlanningCard(index: index, candidateID: deck[index].id, selectedIndex: selected,
                idle: idle, targetID: target, alignedID: aligned, settledID: settled, renderedDeck: deck, currentDeck: current ?? deck)
        }
        #expect(allowed())
        #expect(!allowed(idle: false))
        #expect(!allowed(target: "second")) // A programmatic target is not proof of settlement.
        #expect(!allowed(aligned: nil))
        #expect(!allowed(settled: "second"))
        #expect(!allowed(current: Array(deck.reversed())))
        #expect(!allowed(current: [.init(id: "first", points: []), second])) // Same ID, replacement geometry.
        #expect(!allowed(1, selected: 0, target: "second", aligned: "second", settled: "second"))
        #expect(allowed(1, selected: 1, target: "second", aligned: "second", settled: "second"))
        #expect(allowed()) // Interrupted paging may settle back on the original card.
    }
    @Test func mapFirstStartsNearbyAndGenerationHasIndependentSources() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        session.enableMapFirst(); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        #expect(repository.requests.isEmpty)
        #expect(session.showingNearby)
        #expect(session.candidates.map(\.id) == ["saved-nearby"])
        #expect(session.canUse(session.candidates[0]), "Whole nearby routes do not inherit strict generator intent gates")
        session.generate(reuseExisting: true)
        try await settle { !session.busy }
        #expect(!session.showingNearby)
        #expect(repository.requests.count == 1)
        #expect(session.candidates.allSatisfy { $0.id != "saved-nearby" })
        let sharedIntent = session.nearbyIntentRevision
        session.applyOptions(waypoints: [], lessClimbing: true, shape: "loop")
        #expect(session.nearbyIntentRevision == sharedIntent, "Options keep the Nearby camera and selection intent")
        #expect(session.showingNearby)
        #expect(session.candidates.map(\.id) == ["saved-nearby"])
        session.generate()
        try await settle { !session.busy }
        #expect(!session.showingNearby)
        session.showNearby()
        #expect(session.showingNearby)
        #expect(session.candidates.map(\.id) == ["saved-nearby"])
        session.generate()
        try await settle { !session.busy }
        let generatedCount = repository.requests.count
        session.applyDistance("7")
        #expect(session.nearbyIntentRevision != sharedIntent, "A shared distance edit invalidates the Nearby camera and selection")
        #expect(session.candidates.isEmpty, "A shared input commit clears generated geometry before nearby can use relaxed gates")
        try await settle { !session.nearbyLoading }
        #expect(repository.requests.count == generatedCount, "Committed edits refresh nearby and wait for explicit Generate")
        session.cancel()
    }

    @Test func currentLocationRetainsPreviewUntilReplacementAndRejectsStaleUse() async throws {
        let repository = Repository(), location = Location()
        let session = makeSession(repository, location)
        session.enableMapFirst(); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        let old = session.candidates[0]
        location.hold = true; repository.holdNearby = true
        session.requestLocation()
        #expect(session.candidates.map(\.id) == [old.id])
        #expect(!session.canUse(old))
        try await settle { location.pending != nil }
        location.finish(.init(latitude: origin.latitude + 0.1, longitude: origin.longitude))
        try await settle { repository.pendingNearby != nil }
        #expect(session.candidates.map(\.id) == [old.id])
        #expect(!session.canUse(old))
        repository.finishNearby()
        try await settle { !session.nearbyLoading }
        #expect(session.candidates[0].points != old.points)
        #expect(session.canUse(session.candidates[0]))
        #expect(!session.canUse(old), "A reused route ID must reject the old geometry")
        session.generate()
        try await settle { !session.busy }
        let generated = session.candidates
        session.requestLocation()
        #expect(session.candidates.map(\.id) == generated.map(\.id))
        #expect(!session.showingNearby, "Retained generated previews must keep their source mode")
        #expect(!session.canUse(generated[0]))
        session.suspendRequests()
        #expect(session.candidates.map(\.id) == generated.map(\.id))
        #expect(session.canUse(generated[0]), "Cancel before a new fix retains the confirmed intent")
        session.cancel()
    }

    @Test func currentLocationFailuresKeepConfirmedPreviewAndEmptyReplacementSettles() async throws {
        let repository = Repository(), location = Location()
        let session = makeSession(repository, location)
        session.enableMapFirst(); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        let old = session.candidates[0]
        location.fail = true
        session.requestLocation()
        session.requestLocation() // A repeated tap must not replace prior usability with pending state.
        try await settle { !session.locating }
        #expect(session.candidates.map(\.id) == [old.id])
        #expect(session.canUse(old))
        #expect(!session.locationUnavailable)
        location.fail = false; repository.failNearby = true
        session.requestLocation()
        try await settle { !session.locating && !session.nearbyLoading }
        #expect(session.candidates.map(\.id) == [old.id])
        #expect(!session.canUse(old), "Lookup failure after a new start must not re-enable stale geometry")
        repository.failNearby = false; repository.holdNearby = true
        session.loadNearby()
        try await settle { repository.pendingNearby != nil }
        repository.takeNearby()?.resume(returning: [])
        try await settle { !session.nearbyLoading }
        #expect(session.candidates.isEmpty)
        #expect(session.showingNearby)
        session.cancel()
    }

    @Test func generatedPreviewSurvivesNearbyReplacementFailureAndRetry() async throws {
        let repository = Repository(), location = Location()
        let session = makeSession(repository, location)
        session.enableMapFirst(); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        session.generate()
        try await settle { !session.busy }
        let generated = session.candidates.map(\.id)
        repository.failNearby = true
        session.requestLocation()
        try await settle { !session.locating && !session.nearbyLoading }
        #expect(!session.showingNearby)
        #expect(session.candidates.map(\.id) == generated)
        #expect(!session.resultsCurrent)
        session.generate()
        #expect(session.busy)
        session.loadNearby()
        #expect(!session.nearbyLoading, "Retry must not redirect an in-flight Generate into Nearby")
        try await settle { !session.busy }
        session.requestLocation()
        try await settle { !session.locating && !session.nearbyLoading }
        repository.failNearby = false
        session.loadNearby()
        try await settle { !session.nearbyLoading }
        #expect(session.showingNearby)
        #expect(session.candidates.map(\.id) == ["saved-nearby"])
        #expect(session.canUse(session.candidates[0]))
        session.cancel()
    }

    @Test func nearbyDiscoveryUsesGenerousLengthRelevanceAndKeepsAllMatches() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        repository.nearbyLengths = [500, 3499, 3500, 6500, 6501] + Array(repeating: 5000, count: 12)
        session.enableMapFirst(); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        #expect(session.candidates.count == 14, "The deck retains all relevant whole routes without a map marker cap")
        #expect(session.candidates.allSatisfy { (3500...6500).contains($0.distanceM) })
        #expect(session.candidates.allSatisfy { session.canUse($0) }, "Discovery does not require generator loop/start matching")
        repository.nearbyLengths = [700, 1000, 1300, 1301]
        session.applyDistance("1")
        try await settle { !session.nearbyLoading }
        #expect(session.candidates.map(\.distanceM) == [700, 1000, 1300], "Whole shorter routes stay eligible for an appropriate target")
        session.cancel()
        let restored = makeSession(repository, Location())
        restored.restoreSelection(.init(id: "explicit-short", name: "Attached short trail", points: [
            .init(latitude: origin.latitude, longitude: origin.longitude),
            .init(latitude: origin.latitude + 0.0045, longitude: origin.longitude)], source: .imported))
        restored.enableMapFirst(); restored.resumeRequests()
        #expect(restored.candidates.map(\.id) == ["explicit-short"])
        #expect(restored.canUse(restored.candidates[0]), "An explicitly attached whole route previews independently of discovery relevance")
        let lookupCount = repository.nearbyRequests.count
        restored.showNearby()
        #expect(!restored.canUse(restored.candidates[0]), "Explicit Nearby must fetch discovery beyond the attachment snapshot")
        try await settle { !restored.nearbyLoading }
        #expect(repository.nearbyRequests.count == lookupCount + 1)
        #expect(restored.candidates.isEmpty)
        restored.showNearby()
        #expect(repository.nearbyRequests.count == lookupCount + 1, "Settled Nearby does not reload unnecessarily")
        restored.cancel()
    }

    @Test func optionsPreserveInflightNearbyButSharedInputsRejectLateResult() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        repository.holdNearby = true
        session.enableMapFirst(); session.setStart(origin)
        try await settle { repository.pendingNearby != nil }
        session.applyOptions(waypoints: [], lessClimbing: true, shape: "loop")
        #expect(session.nearbyLoading)
        #expect(repository.nearbyRequests.count == 1)
        repository.finishNearby()
        try await settle { !session.nearbyLoading }
        #expect(session.candidates.map(\.id) == ["saved-nearby"])
        session.setStart(origin)
        try await settle { repository.pendingNearby != nil }
        let old = repository.takeNearby()
        let changed = LoopPlanningCoordinate(latitude: origin.latitude + 0.1, longitude: origin.longitude)
        let previousIntent = session.nearbyIntentRevision
        session.setStart(changed)
        #expect(session.nearbyIntentRevision != previousIntent)
        try await settle { repository.pendingNearby != nil }
        old?.resume(returning: [])
        await Task.yield()
        #expect(session.nearbyLoading, "A cancelled old lookup cannot settle the new shared-input request")
        repository.finishNearby()
        try await settle { !session.nearbyLoading }
        #expect(session.candidates.first?.requestedStart.latitude == changed.latitude)
        session.cancel()
    }

    @Test func nearbyFailureOffersRetry() async throws {
        let repository = Repository(), session = makeSession(repository, Location())
        repository.failNearby = true
        session.enableMapFirst(); session.setStart(origin)
        try await settle { !session.nearbyLoading }
        #expect(session.nearbyFailed)
        repository.failNearby = false
        session.loadNearby()
        try await settle { !session.nearbyLoading }
        #expect(!session.nearbyFailed && !session.candidates.isEmpty)
        session.cancel()
    }

    @Test func mapFirstCapabilityIsOptionalAndIndependent() throws {
        let missing = try JSONDecoder().decode(RoutePlanningCapabilities.self, from: Data(#"{"hybridEnabled":false,"publicRoutesEnabled":true}"#.utf8))
        #expect(missing.mapFirstRouteFinderEnabled != true)
        let enabled = try JSONDecoder().decode(RoutePlanningCapabilities.self, from: Data(#"{"hybridEnabled":false,"publicRoutesEnabled":false,"mapFirstRouteFinderEnabled":true}"#.utf8))
        #expect(enabled.mapFirstRouteFinderEnabled == true)
        #expect(enabled.publicRoutesEnabled == false)
    }

    @Test func allConfirmedStartsReuseNearbyActualGeometry() async throws {
        let repository = Repository(), location = Location()
        location.point = origin
        let session = makeSession(repository, location)
        session.requestLocation(trigger: .initialLocation)
        try await settle { session.resultsCurrent }
        #expect(repository.requests.count == 1)
        let jitter = LoopPlanningCoordinate(latitude: origin.latitude + 0.0001, longitude: origin.longitude)
        location.point = jitter
        session.requestLocation()
        try await settle { !session.locating && session.resultsCurrent }
        #expect(repository.requests.count == 1)
        #expect(session.candidates.first?.requestedStart.latitude == jitter.latitude)
        session.setStart(.init(latitude: jitter.latitude + 0.00005, longitude: jitter.longitude))
        try await settle { session.resultsCurrent }
        #expect(repository.requests.count == 1, "Explicit starts also reuse geometry within 50 meters")
        session.cancel()
    }

    @Test func nearbyGPSCannotReuseGeometryBeyondTheStartSnapLimit() async throws {
        let repository = Repository(), location = Location()
        repository.longitudeOffset = 0.00325 // About 244 m east at this latitude.
        location.point = origin
        let session = makeSession(repository, location)
        session.requestLocation(trigger: .initialLocation)
        try await settle { session.resultsCurrent }
        location.point = .init(latitude: origin.latitude, longitude: origin.longitude - 0.0002) // About 15 m west.
        session.requestLocation()
        try await settle { !session.locating && session.resultsCurrent }
        #expect(repository.requests.count == 2, "Nearby GPS alone must not bypass the 50 m actual-start cache bound")
        session.cancel()
    }

    @Test func partialCacheRetainsGeometryWhileRequestingMissingChoices() async throws {
        let repository = Repository(), location = Location()
        repository.candidateCount = 1
        let session = makeSession(repository, location)
        session.setStart(origin)
        try await settle { session.resultsCurrent && !session.busy }
        let geometry = session.candidates[0].points
        session.setStart(origin)
        try await settle { session.resultsCurrent && !session.busy }
        #expect(repository.requests.count == 2, "One cached choice still needs a provider refill")
        #expect(session.candidates[0].points == geometry)
        session.cancel()
    }

    @Test func cancellingUnchangedMapDraftKeepsResultsWithoutGeneration() async throws {
        let repository = Repository(), location = Location()
        let session = makeSession(repository, location)
        session.setStart(origin)
        try await settle { session.resultsCurrent && !session.busy }
        let geometry = session.candidates.map(\.points)
        session.beginChoosingPoint()
        session.cancelChoosingPoint()
        #expect(session.resultsCurrent && session.candidates.map(\.points) == geometry)
        #expect(repository.requests.count == 1)
        session.beginChoosingPoint()
        session.setStart(.init(latitude: origin.latitude + 0.01, longitude: origin.longitude))
        try await settle { session.resultsCurrent && !session.busy }
        #expect(repository.requests.count == 2, "Committing a new pin generates exactly once")
        session.cancel()
    }

    @Test func pendingLocationAndOptionalPinWaitForTheAcceptedStart() async throws {
        let repository = Repository(), location = Location()
        location.point = origin
        let session = makeSession(repository, location)
        session.requestLocation(trigger: .initialLocation)
        try await settle { session.resultsCurrent }
        location.hold = true
        session.requestLocation()
        session.applyDistance("10")
        #expect(repository.requests.count == 1)
        try await settle { location.pending != nil }
        location.finish(origin)
        try await settle { session.resultsCurrent }
        #expect(repository.requests.count == 2)
        #expect(repository.requests.last?.targetDistanceM == 10000)
        session.beginChoosingPoint()
        session.applyDistance("3")
        #expect(repository.requests.count == 2)
        #expect(!session.resultsCurrent)
        session.cancelChoosingPoint()
        try await settle { session.resultsCurrent }
        #expect(repository.requests.last?.targetDistanceM == 3000)
        session.cancel()
        #expect(session.candidates.isEmpty && session.start == nil && session.waypoints.isEmpty)
    }

    @Test func rateLimitNeverMakesOldGeometrySelectable() async throws {
        let repository = Repository(), location = Location()
        let session = makeSession(repository, location)
        session.setStart(origin)
        try await settle { session.resultsCurrent }
        repository.fail = true
        session.applyDistance("10")
        try await settle { session.generationUnavailable }
        #expect(session.rateLimited)
        #expect(!session.resultsCurrent)
        #expect(session.candidates.isEmpty)
        session.cancel()
    }

    @Test func fallbackCustomizationSeedSurvivesFirstMountAndReturnWithoutGeneration() async throws {
        let location = Location()
        location.hold = true
        let source = PreparedRoute(id: "named-source", name: "Named route", points: [
            .init(latitude: 47.61, longitude: -122.20), .init(latitude: 47.64, longitude: -122.20)
        ], source: .imported, activityType: .running)
        let opening = LoopPlanningPresentation(activity: .running, distanceM: 8000, units: .metric,
            initialStart: .init(id: UUID(), name: "Old start", coordinate: origin), location: location)
        #expect(opening.prepareCustomization(source))
        #expect(!opening.session.mapFirstEnabled)
        let seed = opening.session.start, distance = opening.session.distanceM
        opening.startIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        #expect(seed?.latitude == source.points[0].latitude)
        #expect(opening.session.start == seed)
        #expect(distance != 8000)
        #expect(opening.session.generation == nil)
        #expect(opening.session.canGenerate)
        #expect(location.pending == nil)
        opening.session.applyDistance("6")
        #expect(opening.session.distanceM == 6000)
        #expect(opening.session.generation == nil)
        opening.suspendRequests(); opening.activateRequests(); opening.startIfNeeded()
        #expect(opening.session.start == seed)
        #expect(opening.session.distanceM == 6000)
        #expect(opening.session.generation == nil)
        #expect(location.pending == nil)
        #expect(opening.session.candidates.isEmpty)
        #expect(opening.session.restoredRoute == nil)
        opening.cancel()
    }

    @Test func dismissingSavedRoutesDiscardsItsUnappliedDraft() {
        let points = [RouteCoordinate(latitude: 47.61, longitude: -122.20), RouteCoordinate(latitude: 47.62, longitude: -122.20), RouteCoordinate(latitude: 47.61, longitude: -122.20)]
        let committed = PreparedRoute(id: "attached", name: "Attached", points: points, source: .imported)
        let unapplied = PreparedRoute(id: "draft", name: "Draft", points: points, source: .imported)
        let opening = CommunityRouteSelectionDraft(initialSelection: committed, usesLaunchPreferences: false)
        opening.chooseImportedRoute(unapplied)
        #expect(opening.selectedRoute?.id == unapplied.id)
        opening.cancel()
        #expect(!opening.canConfirm)
        let reopened = CommunityRouteSelectionDraft(initialSelection: committed, usesLaunchPreferences: false)
        #expect(reopened.selectedRoute?.id == committed.id)
    }

    @Test func identicalSubmittedTextDoesNotCancelItsPlaceSearch() async throws {
        let search = DeferredPlaces(), location = Location()
        location.hold = true
        let session = LoopPlanningSession(activity: .running, distanceM: nil, units: .metric, repository: Repository(),
            placeSearch: search, location: location, isCurrentAccount: { true })
        session.requestLocation(trigger: .initialLocation)
        session.search("fixture address")
        session.queryChanged("fixture address") // Delayed SwiftUI publication of the submitted draft.
        try await settle { search.pending != nil && location.pending != nil }
        location.finish(origin)
        try await settle { session.start != nil }
        #expect(session.placeSearchState == .loading, "A late GPS fix must not cancel the independent address query")
        search.finish([.init(id: UUID(), name: "Fixture", coordinate: origin)])
        try await settle { session.placeSearchState == .ready }
        #expect(session.places.count == 1)
        session.search("second submitted draft")
        try await settle { search.pending != nil }
        session.queryChanged("different draft")
        #expect(session.places.isEmpty && session.placeSearchState == .loading)
        search.finish([.init(id: UUID(), name: "Stale", coordinate: origin)])
        await Task.yield()
        #expect(session.places.isEmpty && session.placeSearchState == .loading)
        try await settle { search.pending != nil }
        search.finish([.init(id: UUID(), name: "Current draft", coordinate: origin)])
        try await settle { session.placeSearchState == .ready }
        #expect(session.places.map(\.name) == ["Current draft"])
        session.cancel()
    }

    @Test func namesakePlaceSelectionWaitsForExactResolutionAndDiscardsCancelledResult() async throws {
        let search = DeferredPlaces(), resolution = DeferredPlaceResolution()
        let session = LoopPlanningSession(activity: .running, distanceM: nil, units: .metric, repository: Repository(),
            placeSearch: search, location: Location(), isCurrentAccount: { true })
        let first = LoopPlanningPlace(id: UUID(), name: "Fixture", coordinate: origin, address: "First region")
        let second = LoopPlanningPlace(id: UUID(), name: "Fixture",
            coordinate: .init(latitude: 49, longitude: -123), address: "Second region")
        let match = LoopPlanningPlaceMatch(name: second.name, address: second.address) { try await resolution.resolve() }
        let matches = [LoopPlanningPlaceMatch(first), match]
        var chosen: LoopPlanningPlace?

        session.search("fixture")
        try await settle { search.pending != nil }
        search.finishMatches(matches)
        try await settle { session.placeSearchState == .ready }
        #expect(session.places.map(\.address) == [first.address, second.address])
        #expect(chosen == nil)

        session.selectPlace(match.id) { chosen = $0 }
        try await settle { resolution.pending != nil }
        #expect(session.placeSearchState == .resolving(match.id))
        #expect(chosen == nil)
        session.search("new query")
        resolution.finish(.success(second))
        try await settle { search.pending != nil }
        #expect(chosen == nil)
        search.finishMatches([])
        try await settle { session.placeSearchState == .empty }

        session.search("fixture")
        try await settle { search.pending != nil }
        search.finishMatches(matches)
        try await settle { session.placeSearchState == .ready }
        session.selectPlace(match.id) { chosen = $0 }
        try await settle { resolution.pending != nil }
        resolution.finish(.failure(URLError(.notConnectedToInternet)))
        try await settle { session.placeSearchState == .selectionFailed(match.id) }
        #expect(session.places.count == 2)
        #expect(chosen == nil)

        session.selectPlace(match.id) { chosen = $0 }
        try await settle { resolution.pending != nil }
        resolution.finish(.success(second))
        try await settle { chosen != nil }
        #expect(chosen == second)
        #expect(session.placeSearchState == .idle)
    }

    @Test(arguments: [1000.0, 10000.0, 50000.0])
    func suppliedWorkoutDistanceStaysExactInImperialUnits(_ meters: Double) async throws {
        let repository = Repository()
        let session = LoopPlanningSession(activity: .running, distanceM: meters, units: .imperial, repository: repository,
            placeSearch: Places(), location: Location(), isCurrentAccount: { true })
        session.setStart(origin)
        try await settle { session.resultsCurrent }
        #expect(repository.requests.last?.targetDistanceM == meters)
        #expect(session.validDistanceText(session.distanceText))
        session.applyDistance(session.distanceText)
        #expect(session.distanceM == meters && repository.requests.count == 1)
        session.applyDistance("3")
        try await settle { session.resultsCurrent }
        #expect(repository.requests.last?.targetDistanceM == MeasurementUnitSystem.imperial.distanceMeters(from: 3))
        session.cancel()
    }

    @Test func explicitRefreshBypassesCacheAndFailureRetainsIt() async throws {
        let repository = Repository(), location = Location()
        let session = makeSession(repository, location)
        session.setStart(origin)
        try await settle { session.resultsCurrent }
        let original = Dictionary(uniqueKeysWithValues: session.candidates.map { ($0.id, $0.points) })
        repository.fail = true
        session.generate() // New routes explicitly attempts the provider.
        try await settle { session.generationUnavailable }
        #expect(repository.requests.count == 2)
        #expect(session.resultsCurrent)
        #expect(Dictionary(uniqueKeysWithValues: session.candidates.map { ($0.id, $0.points) }) == original)
        #expect(session.toast != nil)
        session.setStart(origin)
        try await settle { session.resultsCurrent }
        #expect(repository.requests.count == 2, "A failed refresh must not erase the previous successful cache")
        session.cancel()
    }

    @Test func reopeningUsesPersistentPortWithoutAnyRepositoryCalls() async throws {
        let cache = MemoryCache(), repository = Repository(), location = Location()
        let first = LoopPlanningSession(activity: .running, distanceM: nil, units: .metric, repository: repository,
            placeSearch: Places(), location: location, cache: cache, isCurrentAccount: { true })
        first.setStart(origin)
        try await settle { first.resultsCurrent }
        first.cancel()
        repository.fail = true
        let reopened = LoopPlanningSession(activity: .running, distanceM: nil, units: .metric, repository: repository,
            placeSearch: Places(), location: location, cache: cache, isCurrentAccount: { true })
        reopened.setStart(origin)
        try await settle { reopened.resultsCurrent }
        #expect(repository.requests.count == 1 && repository.existingCount == 2,
                "Reopening still refreshes saved/community lookup while cached geometry avoids generation")
        #expect(reopened.cacheEvent?.result == "hit")
        reopened.applyDistance("5.2")
        try await settle { reopened.resultsCurrent }
        #expect(repository.requests.count == 1)
        #expect(abs(reopened.candidates[0].deviationFraction - (5000.0/5200 - 1)) < 0.00001)
        reopened.cancel()
    }

    @Test func lateCacheLookupCannotReplaceNewInputOrClosedSession() async throws {
        let cache = DeferredCache(), repository = Repository(), location = Location()
        let session = LoopPlanningSession(activity: .running, distanceM: nil, units: .metric, repository: repository,
            placeSearch: Places(), location: location, cache: cache, isCurrentAccount: { true })
        session.setStart(origin)
        try await settle { awaitableCount(cache) == 1 }
        session.applyDistance("10")
        try await settle { awaitableCount(cache) == 2 }
        cache.finishFirst()
        await Task.yield()
        #expect(repository.requests.isEmpty)
        cache.finishFirst()
        try await settle { session.resultsCurrent }
        #expect(repository.requests.count == 1 && repository.requests[0].targetDistanceM == 10000)
        session.setStart(origin)
        try await settle { awaitableCount(cache) == 1 }
        session.cancel(); cache.finishFirst()
        await Task.yield()
        #expect(session.candidates.isEmpty && repository.requests.count == 1)
    }
    private func awaitableCount(_ cache: DeferredCache) -> Int { cache.pending.count }
    private final class DeferredCache: LoopPlanningCache, @unchecked Sendable {
        var pending: [CheckedContinuation<LoopPlanningCacheRead, Error>] = []
        nonisolated func load(account: ActivityAccountContext) async throws -> LoopPlanningCacheRead {
            try await withCheckedThrowingContinuation { continuation in
                Task { @MainActor in self.pending.append(continuation) }
            }
        }
        nonisolated func store(_ routes: [LoopPlanningCandidate], request: LoopPlanningRequest, account: ActivityAccountContext) async throws {}
        func finishFirst() { pending.removeFirst().resume(returning: .init(entries: [])) }
    }
    private actor MemoryCache: LoopPlanningCache {
        var entries: [LoopPlanningCacheEntry] = []
        func load(account: ActivityAccountContext) -> LoopPlanningCacheRead { .init(entries: entries) }
        func store(_ routes: [LoopPlanningCandidate], request: LoopPlanningRequest, account: ActivityAccountContext) {
            entries += routes.map { .init(storedAt: Date(), request: request, route: $0) }
        }
    }

    private func makeSession(_ repository: Repository, _ location: Location) -> LoopPlanningSession {
        .init(activity: .running, distanceM: nil, units: .metric, repository: repository,
              placeSearch: Places(), location: location, isCurrentAccount: { true })
    }
    private func settle(_ ready: () -> Bool) async throws {
        for _ in 0..<200 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Planner command did not settle")
    }

    private final class Repository: LoopPlanningRepository {
        var requests: [LoopPlanningRequest] = []
        var candidateCount = 3
        var longitudeOffset = 0.0
        var fail = false
        var existingCount = 0
        var nearbyRequests: [LoopPlanningRequest] = []
        var holdNearby = false
        var nearbyLengths: [Double]?
        var failNearby = false
        var pendingNearby: CheckedContinuation<[LoopPlanningCandidate], Error>?
        var heldCandidates: [LoopPlanningCandidate] = []
        func takeNearby() -> CheckedContinuation<[LoopPlanningCandidate], Error>? {
            let pending = pendingNearby; pendingNearby = nil; return pending
        }
        func finishNearby() { takeNearby()?.resume(returning: heldCandidates) }
        func nearby(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate] {
            nearbyRequests.append(request)
            if failNearby { throw APIError.http(statusCode: 503, message: "fixture", code: nil) }
            let point = LoopPlanningCoordinate(latitude: request.start.latitude, longitude: request.start.longitude)
            if let nearbyLengths {
                return nearbyLengths.enumerated().map { index, length in
                    .init(id: "nearby-\(index)", name: "Whole route", points: [point, .init(latitude: point.latitude + length / 111195, longitude: point.longitude)],
                          distanceM: length, elevationGainM: nil, deviationFraction: 0, requestedStart: request.start,
                          snappedStart: request.start, attribution: "Fixture", source: .community)
                }
            }
            let found: [LoopPlanningCandidate] = [.init(id: "saved-nearby", name: "Saved trail", points: [point, .init(latitude: point.latitude + request.targetDistanceM / 111195, longitude: point.longitude)],
                distanceM: request.targetDistanceM, elevationGainM: nil, deviationFraction: 0, requestedStart: request.start,
                snappedStart: request.start, attribution: "Fixture", source: .generated, saved: true)]
            if holdNearby {
                heldCandidates = found
                return try await withCheckedThrowingContinuation { pendingNearby = $0 }
            }
            return found
        }
        func existing(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate] { existingCount += 1; return [] }
        func generate(_ request: LoopPlanningRequest) async throws -> [LoopPlanningCandidate] {
            requests.append(request)
            if fail { throw APIError.http(statusCode: 429, message: "fixture", code: nil) }
            let radius = request.targetDistanceM / (2 * Double.pi)
            // Automatic generation fills to three diverse choices. Supply a
            // complete cache so these tests isolate reuse rather than refill.
            return (0..<candidateCount).map { index in
                let rotation = Double(index) * 2 * Double.pi / 3
                let points = (0...180).map { step in
                    let angle = Double(step) * 2 * Double.pi / 180
                    let x = radius * (cos(angle) - 1), y = radius * sin(angle)
                    return LoopPlanningCoordinate(latitude: request.start.latitude + (x * cos(rotation) - y * sin(rotation)) / 111320,
                        longitude: request.start.longitude + longitudeOffset + (x * sin(rotation) + y * cos(rotation)) / (111320 * cos(request.start.latitude * Double.pi / 180)))
                }
                return .init(id: "fixture-\(index)", name: nil, points: points, distanceM: request.targetDistanceM,
                    elevationGainM: 10, deviationFraction: 0, requestedStart: request.start,
                    snappedStart: .init(points[0]), attribution: "Fixture", source: .generated)
            }
        }
    }
    private final class Location: LoopPlanningLocationProvider {
        var point = LoopPlanningCoordinate(latitude: 0, longitude: 0)
        var hold = false
        var fail = false
        var pending: CheckedContinuation<LoopPlanningCoordinate, Error>?
        func locate() async throws -> LoopPlanningCoordinate {
            if fail { throw URLError(.notConnectedToInternet) }
            if !hold { return point }
            return try await withCheckedThrowingContinuation { pending = $0 }
        }
        func finish(_ point: LoopPlanningCoordinate) { let current = pending; pending = nil; current?.resume(returning: point) }
        func cancel() { let current = pending; pending = nil; current?.resume(throwing: CancellationError()) }
    }
    private final class DeferredPlaces: LoopPlanningPlaceSearch {
        var pending: CheckedContinuation<[LoopPlanningPlaceMatch], Error>?
        func search(_ query: String) async throws -> [LoopPlanningPlaceMatch] {
            try await withCheckedThrowingContinuation { pending = $0 }
        }
        func parks(near: LoopPlanningCoordinate) async throws -> [LoopPlanningPlace] { [] }
        func finish(_ places: [LoopPlanningPlace]) { finishMatches(places.map(LoopPlanningPlaceMatch.init)) }
        func finishMatches(_ matches: [LoopPlanningPlaceMatch]) {
            let current = pending
            pending = nil
            current?.resume(returning: matches)
        }
    }
    private final class DeferredPlaceResolution {
        var pending: CheckedContinuation<LoopPlanningPlace, Error>?
        func resolve() async throws -> LoopPlanningPlace {
            try await withCheckedThrowingContinuation { pending = $0 }
        }
        func finish(_ result: Result<LoopPlanningPlace, Error>) {
            let current = pending
            pending = nil
            current?.resume(with: result)
        }
    }
    private struct Places: LoopPlanningPlaceSearch {
        func search(_ query: String) async throws -> [LoopPlanningPlaceMatch] { [] }
        func parks(near: LoopPlanningCoordinate) async throws -> [LoopPlanningPlace] { [] }
    }
}
