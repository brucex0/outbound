import Foundation

extension SessionIntent {
    static func watchInitiated(_ identity: PlainstrideWorkoutIdentity) -> SessionIntent {
        let activityType = ActivityType(identity.activity)
        let sport = SportType(activityType: activityType)
        return SessionIntent(
            id: "watch-active-\(identity.activity.rawValue)",
            sport: sport,
            title: String(localized: "watch.phone.active_title", defaultValue: "Apple Watch workout"),
            detail: String(localized: "watch.phone.active_detail", defaultValue: "Recording from Apple Watch"),
            guideLine: String(localized: "watch.phone.active_guide", defaultValue: "Your watch is measuring the workout while Plainstride handles the live experience."),
            startLabel: String(localized: "common.resume", defaultValue: "Resume"),
            activityTypeOverride: activityType
        )
    }
}

private extension ActivityType {
    init(_ activity: PlainstrideWorkoutActivity) {
        self = switch activity {
        case .running: .running
        case .walking: .walking
        case .cycling: .cycling
        case .hiking: .hiking
        case .swimming: .swimming
        case .strength: .strengthTraining
        case .mobility: .mobility
        }
    }
}
