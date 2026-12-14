import Foundation

nonisolated struct GarminInlineCourse: Encodable {
    let name: String
    let activityType: String
    let coordinates: [[Double]]

    init?(route: PreparedRoute, fallbackActivity: ActivityType) {
        let name = route.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let activity = route.activityType ?? fallbackActivity
        guard !name.isEmpty, name.utf16.count <= 128,
              [ActivityType.running, .walking, .cycling, .hiking].contains(activity),
              route.hasValidCanonicalGeometry,
              route.quality?.restricted != true,
              let points = RouteWorkingGeometry.navigationPoints(route.points, maximumCount: 10_000) else { return nil }
        self.name = name
        activityType = activity.rawValue
        coordinates = points.map { point in
            var values = [point.longitude, point.latitude]
            if let altitude = point.altitude { values.append(altitude) }
            return values
        }
    }
}
