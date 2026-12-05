import Foundation

/// Direct Garmin history remains outside cloud-coaching inputs pending audit.
nonisolated enum ActivityCloudCoachingPolicy {
    static func permits(_ activity: SavedActivity) -> Bool { activity.source.kind != .garmin }

    static func completedActivity(in activities: [SavedActivity], from day: Date, until tomorrow: Date) -> SavedActivity? {
        activities.first { permits($0) && $0.startedAt >= day && $0.startedAt < tomorrow }
    }
}
