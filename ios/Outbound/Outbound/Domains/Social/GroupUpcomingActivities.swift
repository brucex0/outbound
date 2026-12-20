import Foundation

/// A Group's dates stay occurrence-owned; this is only a projection of its summary.
struct GroupUpcomingActivity: Identifiable {
    let next: GroupActivityEventDTO
    var laterDates: [GroupActivityEventDTO]
    var id: String { next.id }
}

enum GroupUpcomingActivities {
    struct Day: Identifiable {
        let date: Date
        let activities: [GroupActivityEventDTO]
        var id: Date { date }
    }

    static func agenda(_ activities: [GroupActivityEventDTO], now: Date, calendar: Calendar) -> [Day] {
        let eligible = scheduledActivities(activities).filter { $0.endsAt.map { $0 > now } ?? true }
        return Dictionary(grouping: eligible) { calendar.startOfDay(for: $0.startsAt) }
            .sorted { $0.key < $1.key }
            .map { Day(date: $0.key, activities: $0.value) }
    }

    static func rows(_ activities: [GroupActivityEventDTO], now: Date) -> [GroupUpcomingActivity] {
        var familyIndexes: [String: Int] = [:]
        var rows: [GroupUpcomingActivity] = []
        for activity in scheduledActivities(activities) {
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

    static func agendaExpiryDates(_ activities: [GroupActivityEventDTO]) -> [Date] {
        Set(activities.filter(isScheduled).compactMap(\.endsAt)).sorted()
    }

    static func nextExpiry(_ activities: [GroupActivityEventDTO], now: Date) -> Date? {
        activities.filter { isScheduled($0) && ($0.seriesFamilyId ?? $0.seriesId) != nil }
            .compactMap(\.endsAt).filter { $0 > now }.min()
    }

    private static func scheduledActivities(_ activities: [GroupActivityEventDTO]) -> [GroupActivityEventDTO] {
        activities.filter(isScheduled).enumerated().sorted {
            $0.element.startsAt == $1.element.startsAt ? $0.offset < $1.offset : $0.element.startsAt < $1.element.startsAt
        }.map(\.element)
    }

    private static func isScheduled(_ activity: GroupActivityEventDTO) -> Bool {
        ["scheduled", "active"].contains(activity.status)
    }
}
