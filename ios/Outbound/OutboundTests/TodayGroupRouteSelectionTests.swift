import Foundation
import Testing
@testable import Outbound

struct TodayGroupRouteSelectionTests {
    private func route(_ id: String = "group", direction: RouteDirection = .forward) -> PreparedRoute {
        PreparedRoute(id: id, name: id, points: [.init(latitude: 47.6, longitude: -122.3), .init(latitude: 47.61, longitude: -122.3)], source: .imported, direction: direction)
    }
    @Test func autoSelectionRequiresNoPreparedOrNamedChoice() {
        var draft = TodayGroupRouteSelection()
        let group = route()
        let request = draft.begin(eventID: "event", currentRoute: nil)
        #expect(draft.receive(group, request: request, currentRoute: nil) == group)
        #expect(!draft.isLoading)
        #expect(!draft.offersGroupRoute(currentRoute: group.preservingWorkoutContext()))
        let own = route("own", direction: .reverse)
        let other = draft.begin(eventID: "event", currentRoute: own)
        #expect(draft.receive(group, request: other, currentRoute: own) == nil)
        #expect(draft.previousRoute == own)
        #expect(draft.offersGroupRoute(currentRoute: own))
        let named = draft.begin(eventID: "event", currentRoute: nil, routeName: "Deliberate route")
        #expect(draft.receive(group, request: named, currentRoute: nil) == nil)
        #expect(draft.previousRouteName == "Deliberate route")
    }
    @Test func staleUnjoinedSwitchedAndEditedRepliesCannotAutoSelect() {
        var draft = TodayGroupRouteSelection()
        let old = draft.begin(eventID: "old", currentRoute: nil)
        draft.reset()
        #expect(draft.receive(route(), request: old, currentRoute: nil) == nil)
        let first = draft.begin(eventID: "first", currentRoute: nil)
        let next = draft.begin(eventID: "next", currentRoute: nil)
        #expect(draft.receive(route(), request: first, currentRoute: nil) == nil)
        #expect(draft.isLoading)
        draft.userChangedRoute()
        #expect(draft.receive(route(), request: next, currentRoute: nil) == nil)
        #expect(draft.offersGroupRoute(currentRoute: nil))
    }
    @Test func failuresAndNoRouteRetainOriginalChoiceAndCanRetry() {
        var draft = TodayGroupRouteSelection()
        let own = route("own", direction: .reverse)
        let request = draft.begin(eventID: "event", currentRoute: own)
        draft.fail(request: request)
        #expect(draft.failed && !draft.isLoading)
        #expect(draft.previousRoute == own)
        let retry = draft.retry()
        #expect(draft.receive(nil, request: retry, currentRoute: own) == nil)
        #expect(!draft.failed && !draft.isLoading && !draft.offersGroupRoute(currentRoute: own))
        #expect(draft.previousRoute == own)
    }
    @Test func pendingFailedAndRouteLessReadsDoNotOfferRouteChoiceAndRetryIsEventScoped() {
        var draft = TodayGroupRouteSelection()
        let own = route("own")
        let pending = draft.begin(eventID: "event", currentRoute: own)
        #expect(!draft.offersGroupRoute(currentRoute: own))
        #expect(!draft.canRetry(for: "event"))
        draft.fail(request: pending)
        #expect(!draft.offersGroupRoute(currentRoute: own))
        #expect(draft.canRetry(for: "event"))
        #expect(!draft.canRetry(for: "different-event"))
        let retry = draft.retry()
        #expect(!draft.canRetry(for: "event"))
        #expect(draft.receive(nil, request: retry, currentRoute: own) == nil)
        #expect(!draft.failed && !draft.isLoading)
        #expect(!draft.offersGroupRoute(currentRoute: own))
        #expect(!draft.canRetry(for: "event"))
        #expect(draft.previousRoute == own)
        let empty = draft.begin(eventID: "next", currentRoute: nil)
        let invalid = PreparedRoute(id: "invalid", name: "No usable geometry", points: [], source: .imported)
        #expect(draft.receive(invalid, request: empty, currentRoute: nil) == nil)
        #expect(!draft.failed && !draft.isLoading && !draft.awaitsAutomaticSelection)
        #expect(!draft.offersGroupRoute(currentRoute: nil))
    }

    @Test func directionSourceAndGeometryArePartOfSelectionIdentity() {
        let forward = route()
        #expect(!TodayGroupRouteSelection.sameSelection(forward, forward.withDirection(.reverse)))
        let changed = PreparedRoute(id: forward.id, name: forward.name, points: Array(forward.points.reversed()), source: forward.source)
        #expect(!TodayGroupRouteSelection.sameSelection(forward, changed))
        #expect(TodayGroupRouteSelection.sameSelection(forward, forward.preservingWorkoutContext()))
    }
    @Test func optionalAlternativeCanCompleteBeforeRecordingCommit() {
        var draft = TodayGroupRouteSelection()
        let own = route("own")
        let pending = draft.begin(eventID: "event", currentRoute: own)
        #expect(!draft.awaitsAutomaticSelection)
        // Preflight/countdown keeps the request alive; the selected route stays own.
        #expect(draft.receive(route(), request: pending, currentRoute: own) == nil)
        #expect(draft.offersGroupRoute(currentRoute: own))
        let next = draft.retry()
        draft.cancelPending() // Actual recorder commitment invalidates late work.
        #expect(!draft.isLoading)
        #expect(draft.receive(nil, request: next, currentRoute: own) == nil)
        #expect(draft.groupRoute != nil)
    }

    @Test func routeRestorationPreservesCurrentWorkoutGoal() {
        let current = SessionIntent.freestyleRun.replacingGoal(.timeSeconds(900), unitSystem: .metric)
        let restored = current.replacingRouteSelection(route: route("own", direction: .reverse), name: "Own route")
        #expect(restored.activityGoal == current.activityGoal)
        #expect(restored.id == current.id)
        #expect(restored.preparedRoute?.direction == .reverse)
        #expect(restored.routeName == "Own route")
    }
}
