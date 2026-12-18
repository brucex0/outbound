import Foundation

nonisolated struct WeeklyStreak: Codable, Equatable, Sendable {
    let currentWeeks: Int
    let longestWeeks: Int
    let activeDaysThisWeek: Int
    let targetDays: Int
    let lastQualifiedWeekStart: Date?

    static func isCurrentWeek(at now: Date, weekStart: Date, weekEnd: Date) -> Bool {
        weekStart <= now && now < weekEnd
    }

    struct LocalProjection: Sendable {
        let streak: WeeklyStreak
        let nextUpdate: Date
    }

    /// Local-only accounts supply complete saved start dates and a Gregorian Monday calendar.
    static func localProjection(startDates: [Date], now: Date, calendar: Calendar) -> LocalProjection? {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now) else { return nil }

        let targetDays = 2
        var nextUpdate = thisWeek.end
        var daysByWeek: [Date: Set<Date>] = [:]
        for start in startDates {
            if start > now {
                nextUpdate = min(nextUpdate, start)
                continue
            }
            guard let week = calendar.dateInterval(of: .weekOfYear, for: start) else { continue }
            daysByWeek[week.start, default: []].insert(calendar.startOfDay(for: start))
        }

        var currentRun = 0
        var longestRun = 0
        var lastQualifiedWeek: Date?
        for week in daysByWeek.keys.sorted() where (daysByWeek[week]?.count ?? 0) >= targetDays {
            let previousWeek = calendar.dateInterval(of: .weekOfYear, for: week.addingTimeInterval(-1))?.start
            currentRun = lastQualifiedWeek != nil && lastQualifiedWeek == previousWeek ? currentRun + 1 : 1
            longestRun = max(longestRun, currentRun)
            lastQualifiedWeek = week
        }

        let previousWeek = calendar.dateInterval(of: .weekOfYear, for: thisWeek.start.addingTimeInterval(-1))?.start
        let keepsStreak = lastQualifiedWeek != nil && (lastQualifiedWeek == thisWeek.start || lastQualifiedWeek == previousWeek)

        return LocalProjection(
            streak: WeeklyStreak(
                currentWeeks: keepsStreak ? currentRun : 0,
                longestWeeks: longestRun,
                activeDaysThisWeek: daysByWeek[thisWeek.start]?.count ?? 0,
                targetDays: targetDays,
                lastQualifiedWeekStart: lastQualifiedWeek
            ),
            nextUpdate: nextUpdate
        )
    }
}
