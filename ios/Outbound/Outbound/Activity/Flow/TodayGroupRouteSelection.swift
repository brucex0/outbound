import Foundation

/// Reversible geometry selection for one checked Today event. Solo preferences
/// remain owned by ActivityLaunchPreferenceStore and are never written here.
struct TodayGroupRouteSelection {
    private(set) var eventID: String?
    private(set) var isGroupLinked = false
    private(set) var previousRoute: PreparedRoute?
    private(set) var previousRouteName: String?
    private(set) var groupRoute: PreparedRoute?
    private(set) var requestID = UUID()
    private(set) var isLoading = false
    private(set) var failed = false
    private var mayAutoSelect = false

    var awaitsAutomaticSelection: Bool { isLoading && mayAutoSelect }

    func canRetry(for eventID: String) -> Bool {
        self.eventID == eventID && failed && !isLoading
    }

    mutating func begin(eventID: String, currentRoute: PreparedRoute?, routeName: String? = nil, isGroupLinked: Bool = false) -> UUID {
        self.eventID = eventID
        self.isGroupLinked = isGroupLinked
        previousRoute = currentRoute
        previousRouteName = routeName
        groupRoute = nil
        mayAutoSelect = currentRoute == nil && routeName == nil
        isLoading = true; failed = false; requestID = UUID()
        return requestID
    }
    mutating func retry() -> UUID {
        isLoading = true; failed = false; requestID = UUID()
        return requestID
    }
    mutating func userChangedRoute() { mayAutoSelect = false }
    mutating func receive(_ route: PreparedRoute?, request: UUID, currentRoute: PreparedRoute?) -> PreparedRoute? {
        guard request == requestID, eventID != nil else { return nil }
        isLoading = false; failed = false
        groupRoute = route.flatMap { $0.isUsableForGuidance ? $0 : nil }
        guard mayAutoSelect, currentRoute == nil else { return nil }
        mayAutoSelect = false
        return groupRoute
    }
    mutating func fail(request: UUID) {
        guard request == requestID, eventID != nil else { return }
        isLoading = false; failed = true
    }
    mutating func cancelPending() { isLoading = false; requestID = UUID() }
    mutating func reset() { self = Self() }

    func offersGroupRoute(currentRoute: PreparedRoute?) -> Bool {
        guard let groupRoute else { return false }
        guard let currentRoute else { return true }
        return !Self.sameSelection(groupRoute, currentRoute)
    }
    static func sameSelection(_ lhs: PreparedRoute, _ rhs: PreparedRoute) -> Bool {
        lhs.id == rhs.id && lhs.source == rhs.source && lhs.direction == rhs.direction && lhs.points == rhs.points
    }
}

// Route-only restoration must retain workout/goal changes made while joined.
extension SessionIntent {
    func replacingRouteSelection(route: PreparedRoute?, name: String?) -> SessionIntent {
        SessionIntent(id: id, sport: sport, title: title, detail: detail, guideLine: guideLine, startLabel: startLabel,
            targetDistanceMeters: targetDistanceMeters, targetDurationSeconds: targetDurationSeconds, targetCalories: targetCalories,
            estimatedDistanceMeters: estimatedDistanceMeters, estimatedDurationSeconds: estimatedDurationSeconds,
            allowsCalorieGoal: allowsCalorieGoal, routeName: name, preparedRoute: route, activityTypeOverride: activityTypeOverride,
            workoutSteps: workoutSteps, coachingTarget: coachingTarget, workoutReference: workoutReference,
            workoutCues: workoutCues, raceIntent: raceIntent, activityEvent: activityEvent, startedFromWorkoutReminder: startedFromWorkoutReminder)
    }
}
