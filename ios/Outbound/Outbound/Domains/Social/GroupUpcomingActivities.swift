import Foundation

/// A Group's dates stay occurrence-owned; this is only a projection of its summary.
struct GroupUpcomingActivity: Identifiable {
    let next: GroupActivityEventDTO
    var laterDates: [GroupActivityEventDTO]
    var id: String { next.id }
}

enum GroupUpcomingActivities {
    static func rows(_ activities: [GroupActivityEventDTO], now: Date) -> [GroupUpcomingActivity] {
        var familyIndexes: [String: Int] = [:]
        var rows: [GroupUpcomingActivity] = []
        let ordered = activities.enumerated().sorted {
            $0.element.startsAt == $1.element.startsAt ? $0.offset < $1.offset : $0.element.startsAt < $1.element.startsAt
        }.map(\.element)
        for activity in ordered {
            guard ["scheduled", "active"].contains(activity.status) else { continue }
            // Missing identity is deliberately treated as a one-off for old/cached payloads.
            guard let family = activity.seriesFamilyId ?? activity.seriesId else {
                rows.append(.init(next: activity, laterDates: []))
                continue
            }
            guard activity.endsAt.map({ $0 > now }) ?? true else { continue }
            if let index = familyIndexes[family] {
                rows[index].laterDates.append(activity)
            } else {
                familyIndexes[family] = rows.count
                rows.append(.init(next: activity, laterDates: []))
            }
        }
        return rows
    }

    static func nextExpiry(_ activities: [GroupActivityEventDTO], now: Date) -> Date? {
        activities.filter { ($0.seriesFamilyId ?? $0.seriesId) != nil && ["scheduled", "active"].contains($0.status) }
            .compactMap(\.endsAt).filter { $0 > now }.min()
    }
}
