import Foundation

enum ActivityGoal: Codable, Hashable {
    case freestyle
    case distanceMeters(Double)
    case timeSeconds(Int)
    case calories(Int)

    private enum Kind: String, Codable {
        case freestyle
        case distance
        case time
        case calories
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        switch kind {
        case .freestyle:
            self = .freestyle
        case .distance:
            self = .distanceMeters(try container.decode(Double.self, forKey: .value))
        case .time:
            self = .timeSeconds(try container.decode(Int.self, forKey: .value))
        case .calories:
            self = .calories(try container.decode(Int.self, forKey: .value))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .freestyle:
            try container.encode(Kind.freestyle, forKey: .kind)
        case .distanceMeters(let meters):
            try container.encode(Kind.distance, forKey: .kind)
            try container.encode(meters, forKey: .value)
        case .timeSeconds(let seconds):
            try container.encode(Kind.time, forKey: .kind)
            try container.encode(seconds, forKey: .value)
        case .calories(let calories):
            try container.encode(Kind.calories, forKey: .kind)
            try container.encode(calories, forKey: .value)
        }
    }

    var isFreestyle: Bool {
        if case .freestyle = self { return true }
        return false
    }

    var targetDistanceMeters: Double? {
        if case .distanceMeters(let meters) = self { return meters }
        return nil
    }

    var targetDurationSeconds: Int? {
        if case .timeSeconds(let seconds) = self { return seconds }
        return nil
    }

    var targetCalories: Int? {
        if case .calories(let calories) = self { return calories }
        return nil
    }

    func label(unitSystem: MeasurementUnitSystem) -> String {
        switch self {
        case .freestyle:
            return String(localized: "activity.goal.freestyle", defaultValue: "Freestyle")
        case .distanceMeters(let meters):
            let value = unitSystem.distanceValue(meters: meters)
            return unitSystem.distanceString(
                meters: meters,
                fractionDigits: value.rounded() == value ? 0 : 1
            )
        case .timeSeconds(let seconds):
            return Self.durationLabel(seconds: seconds)
        case .calories(let calories):
            return String(
                format: String(localized: "activity.goal.calories.format", defaultValue: "%d kcal"),
                locale: .autoupdatingCurrent,
                calories
            )
        }
    }

    func startLabel(for sport: SportType) -> String {
        let sportName = sport.displayName
        switch self {
        case .freestyle:
            return String(format: String(localized: "activity.goal.start.freestyle.format", defaultValue: "Start %@"), locale: .autoupdatingCurrent, sportName)
        case .distanceMeters(let meters):
            let distance = Self.metricDistanceLabel(meters: meters)
            return String(format: String(localized: "activity.goal.start.distance.format", defaultValue: "Start %@ %@"), locale: .autoupdatingCurrent, distance, sportName)
        case .timeSeconds(let seconds):
            let duration = Self.durationLabel(seconds: seconds)
            return String(format: String(localized: "activity.goal.start.duration.format", defaultValue: "Start %@ %@"), locale: .autoupdatingCurrent, duration, sportName)
        case .calories:
            let energy = label(unitSystem: .metric)
            return String(format: String(localized: "activity.goal.start.calories.format", defaultValue: "Start %@ %@"), locale: .autoupdatingCurrent, energy, sportName)
        }
    }

    func title(for sport: SportType) -> String {
        switch self {
        case .freestyle:
            return sport.displayName
        case .distanceMeters(let meters):
            return "\(Self.metricDistanceLabel(meters: meters)) \(sport.displayName.lowercased())"
        case .timeSeconds(let seconds):
            return "\(Self.durationLabel(seconds: seconds)) \(sport.displayName.lowercased())"
        case .calories(let calories):
            return "\(calories) kcal \(sport.displayName.lowercased())"
        }
    }

    func detail(for sport: SportType, unitSystem: MeasurementUnitSystem) -> String {
        switch self {
        case .freestyle:
            return "\(sport.displayName) • no preset target"
        case .distanceMeters:
            return "\(sport.displayName) • \(label(unitSystem: unitSystem)) goal"
        case .timeSeconds, .calories:
            return "\(sport.displayName) • \(label(unitSystem: unitSystem)) goal"
        }
    }

    private static func metricDistanceLabel(meters: Double) -> String {
        let kilometers = meters / 1000
        if kilometers.rounded() == kilometers {
            return "\(Int(kilometers))K"
        }
        return String(format: "%.1fK", kilometers)
            .replacingOccurrences(of: #"\.0K$"#, with: "K", options: .regularExpression)
    }

    private static func durationLabel(seconds: Int) -> String {
        if seconds < 3600 {
            return "\(max(1, seconds / 60)) min"
        }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return minutes == 0 ? "\(hours) hr" : "\(hours) hr \(minutes) min"
    }
}

extension SessionIntent {
    var activityGoal: ActivityGoal {
        if let calories = resolvedTargetCalories {
            return .calories(calories)
        }
        if let distance = resolvedTargetDistanceMeters {
            return .distanceMeters(distance)
        }
        if let duration = resolvedTargetDurationSeconds {
            return .timeSeconds(duration)
        }
        return .freestyle
    }

    func replacingGoal(_ goal: ActivityGoal, unitSystem: MeasurementUnitSystem) -> SessionIntent {
        let usesCalories = goal.targetCalories != nil
        let performedReference = goal == activityGoal ? workoutReference : workoutReference?.locallyModified()
        if preparedRoute != nil {
            return SessionIntent(
                id: id,
                sport: sport,
                title: title,
                detail: detail,
                guideLine: guideLine,
                startLabel: startLabel,
                targetDistanceMeters: goal.targetDistanceMeters,
                targetDurationSeconds: goal.targetDurationSeconds,
                targetCalories: goal.targetCalories,
                estimatedDistanceMeters: usesCalories ? estimatedDistanceMeters : nil,
                estimatedDurationSeconds: usesCalories ? estimatedDurationSeconds : nil,
                allowsCalorieGoal: allowsCalorieGoal,
                routeName: routeName,
                preparedRoute: preparedRoute,
                activityTypeOverride: activityTypeOverride,
                workoutSteps: usesCalories ? [] : workoutSteps,
                coachingTarget: coachingTarget,
                workoutReference: performedReference,
                workoutCues: usesCalories ? [] : workoutCues,
                raceIntent: usesCalories ? nil : raceIntent,
                activityEvent: activityEvent,
                startedFromWorkoutReminder: startedFromWorkoutReminder
            )
        }
        return SessionIntent(
            id: "\(sport.rawValue)-\(goalID(for: goal))",
            sport: sport,
            title: goal.title(for: sport),
            detail: goal.detail(for: sport, unitSystem: unitSystem),
            guideLine: guideLine(for: goal),
            startLabel: goal.startLabel(for: sport),
            targetDistanceMeters: goal.targetDistanceMeters,
            targetDurationSeconds: goal.targetDurationSeconds,
            targetCalories: goal.targetCalories,
            estimatedDistanceMeters: usesCalories ? estimatedDistanceMeters : nil,
            estimatedDurationSeconds: usesCalories ? estimatedDurationSeconds : nil,
            allowsCalorieGoal: allowsCalorieGoal,
            routeName: routeName,
            preparedRoute: preparedRoute,
            activityTypeOverride: activityTypeOverride,
            workoutSteps: usesCalories ? [] : workoutSteps,
            coachingTarget: coachingTarget,
            workoutReference: performedReference,
            workoutCues: usesCalories ? [] : workoutCues,
            raceIntent: usesCalories ? nil : raceIntent,
            activityEvent: activityEvent,
            startedFromWorkoutReminder: startedFromWorkoutReminder
        )
    }

    func replacingCalorieGoal(
        _ estimate: PlannedCalorieEstimate,
        unitSystem: MeasurementUnitSystem
    ) -> SessionIntent {
        let base = replacingGoal(.calories(estimate.targetCalories), unitSystem: unitSystem)
        return SessionIntent(
            id: base.id,
            sport: base.sport,
            title: base.title,
            detail: base.detail,
            guideLine: base.guideLine,
            startLabel: base.startLabel,
            targetCalories: estimate.targetCalories,
            estimatedDistanceMeters: estimate.distanceMeters,
            estimatedDurationSeconds: estimate.durationSeconds,
            allowsCalorieGoal: base.allowsCalorieGoal,
            routeName: base.routeName,
            preparedRoute: base.preparedRoute,
            activityTypeOverride: base.activityTypeOverride,
            workoutSteps: [],
            coachingTarget: base.coachingTarget,
            workoutReference: base.workoutReference,
            workoutCues: [],
            raceIntent: nil,
            activityEvent: base.activityEvent,
            startedFromWorkoutReminder: base.startedFromWorkoutReminder
        )
    }

    private func goalID(for goal: ActivityGoal) -> String {
        switch goal {
        case .freestyle:
            return "freestyle"
        case .distanceMeters(let meters):
            return "distance-\(Int(meters.rounded()))"
        case .timeSeconds(let seconds):
            return "time-\(seconds)"
        case .calories(let calories):
            return "calories-\(calories)"
        }
    }

    private func guideLine(for goal: ActivityGoal) -> String {
        switch goal {
        case .freestyle:
            return String(localized: "activity.goal.companion.freestyle", defaultValue: "No pressure. Just start where you are.")
        case .distanceMeters:
            return String(localized: "activity.goal.companion.distance", defaultValue: "You picked the distance. Settle in, then let the rhythm do its work.")
        case .timeSeconds:
            return String(localized: "activity.goal.companion.duration", defaultValue: "You picked the window. Keep it simple and stay present.")
        case .calories:
            return String(localized: "activity.goal.companion.calories", defaultValue: "Keep the effort steady and let the energy add up naturally.")
        }
    }
}

// A workout ends after its full authored structure, including recovery/cooldown.
// Mixed-unit cues have no single absolute endpoint; never invent a total for them.
extension SessionIntent {
    var workoutPauseAtGoalTarget: ActivityGoal? {
        if !workoutSteps.isEmpty && workoutSteps.allSatisfy({ $0.durationSeconds > 0 }) {
            return .timeSeconds(workoutSteps.reduce(0) { $0 + $1.durationSeconds })
        }
        if !workoutCues.isEmpty {
            if workoutCues.allSatisfy({ $0.trigger.type == .distance && ($0.trigger.endMeters ?? 0) > 0 }) {
                return workoutCues.compactMap(\.trigger.endMeters).max().map(ActivityGoal.distanceMeters)
            }
            if workoutCues.allSatisfy({ $0.trigger.type == .elapsedTime && ($0.trigger.endSeconds ?? 0) > 0 }) {
                return workoutCues.compactMap(\.trigger.endSeconds).max().map(ActivityGoal.timeSeconds)
            }
            return nil
        }
        guard !workoutSteps.contains(where: { $0.durationSeconds > 0 }) else { return nil }
        return activityGoal.isFreestyle ? nil : activityGoal
    }
}
