import Foundation

/// A durable acknowledgement of a new recording, scoped to this account session.
nonisolated struct RecordedActivityAcceptance: Equatable {
    let account: ActivityAccountContext
    let activityID: UUID
    let sessionID: UUID
    let startedAt: Date
    let statisticsRevision: Int
}

nonisolated extension WeeklyStreak {
    enum TodayIntro: Equatable {
        case current(weeks: Int)
        case best(weeks: Int)
        case firstActiveDay

        init?(streak: WeeklyStreak) {
            if streak.currentWeeks > 0 {
                self = .current(weeks: streak.currentWeeks)
            } else if streak.longestWeeks > 0 {
                self = .best(weeks: streak.longestWeeks)
            } else if streak.activeDaysThisWeek > 0 {
                self = .firstActiveDay
            } else {
                return nil
            }
        }
    }

    struct Celebration: Equatable, Sendable {
        let weekStart: Date
        let weeks: Int
        let isFirstStreakWeek: Bool

        let isMilestone: Bool
        let includesGarmin: Bool

        init?(before: WeeklyStreak, after: WeeklyStreak, weekStart: Date, includesGarmin: Bool = false) {
            guard before.activeDaysThisWeek == 1, before.targetDays == 2,
                  after.activeDaysThisWeek == 2, after.targetDays == 2,
                  after.lastQualifiedWeekStart == weekStart,
                  after.currentWeeks - 1 == before.currentWeeks else { return nil }
            self.weekStart = weekStart
            self.includesGarmin = includesGarmin
            weeks = after.currentWeeks
            isFirstStreakWeek = weeks == 1 && before.longestWeeks == 0
            isMilestone = isFirstStreakWeek || (weeks == 4 && before.longestWeeks < 4)
        }
    }

    struct LocalActivity: Hashable, Sendable {
        let id: UUID
        let startedAt: Date
        let sessionID: UUID?
        let isFromGarmin: Bool

        init(id: UUID, startedAt: Date, sessionID: UUID? = nil, isFromGarmin: Bool = false) {
            self.id = id
            self.startedAt = startedAt
            self.sessionID = sessionID
            self.isFromGarmin = isFromGarmin
        }

        init(_ activity: SavedActivity) {
            self.init(
                id: activity.id, startedAt: activity.startedAt, sessionID: activity.recordingSession?.sessionUUID,
                isFromGarmin: activity.source.kind == .garmin || activity.source.kind == .garminViaHealth
            )
        }

        static func includesGarmin(in activities: [Self], through now: Date) -> Bool {
            activities.contains { $0.isFromGarmin && $0.startedAt <= now }
        }
    }

    static func localCelebration(
        saved: LocalActivity,
        before: [LocalActivity],
        after: [LocalActivity],
        now: Date,
        calendar: Calendar
    ) -> Celebration? {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now),
              isCurrentWeek(at: saved.startedAt, weekStart: week.start, weekEnd: week.end),
              after.contains(saved),
              !before.contains(where: { $0.id == saved.id || (saved.sessionID != nil && $0.sessionID == saved.sessionID) }),
              Set(after.filter { $0.id != saved.id }) == Set(before),
              let baseline = localProjection(startDates: before.map(\.startedAt), now: now, calendar: calendar),
              let updated = localProjection(startDates: after.map(\.startedAt), now: now, calendar: calendar)
        else { return nil }

        return Celebration(before: baseline.streak, after: updated.streak, weekStart: week.start,
                           includesGarmin: LocalActivity.includesGarmin(in: after, through: now))
    }

    struct AccountCandidate: Equatable {
        let account: ActivityAccountContext
        let activityID: UUID
        let sessionID: UUID
        let startedAt: Date
        let baseline: WeeklyStreak
        let revision: Int
        let computedAt: Date
        let timeZone: String
        let weekStart: Date
        let weekEnd: Date

        init?(saved: LocalActivity, account: ActivityAccountContext, before: AccountStatisticsSnapshot, now: Date) {
            guard let streak = before.weeklyStreak, streak.activeDaysThisWeek == 1,
                  let sessionID = saved.sessionID,
                  isCurrentWeek(at: now, weekStart: before.weekStart, weekEnd: before.weekEnd) else { return nil }
            self.account = account
            activityID = saved.id
            self.sessionID = sessionID
            startedAt = saved.startedAt
            baseline = streak
            revision = before.revision
            computedAt = before.computedAt
            timeZone = before.timeZone
            weekStart = before.weekStart
            weekEnd = before.weekEnd
        }

        func celebration(
            acceptance: RecordedActivityAcceptance?,
            after: AccountStatisticsSnapshot?,
            account currentAccount: ActivityAccountContext,
            now: Date
        ) -> Celebration? {
            // Adjacent revisions isolate this exact create from imports, edits, deletes,
            // and other devices. Compare on the same calendar day so no previously
            // future-dated activity can add a different qualifying day as time passes.
            guard let acceptance, let after, let streak = after.weeklyStreak,
                  account == currentAccount, acceptance.account == currentAccount,
                  acceptance.activityID == activityID, acceptance.sessionID == sessionID,
                  acceptance.startedAt == startedAt,
                  acceptance.statisticsRevision - 1 == revision, after.revision == acceptance.statisticsRevision,
                  after.timeZone == timeZone, after.weekStart == weekStart, after.weekEnd == weekEnd,
                  after.computedAt >= computedAt, after.computedAt >= startedAt,
                  isCurrentWeek(at: now, weekStart: weekStart, weekEnd: weekEnd),
                  isCurrentWeek(at: startedAt, weekStart: weekStart, weekEnd: weekEnd),
                  let zone = TimeZone(identifier: timeZone)
            else { return nil }

            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            guard calendar.isDate(computedAt, inSameDayAs: after.computedAt),
                  calendar.isDate(startedAt, inSameDayAs: after.computedAt) else { return nil }
            return Celebration(before: baseline, after: streak, weekStart: weekStart,
                               includesGarmin: after.includesGarminActivities == true)
        }
    }
}

@MainActor
final class WeeklyStreakPresentationPreferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func hasSeenIntro(owner: String) -> Bool {
        defaults.bool(forKey: "weekly_streak.today_intro.v1.\(owner)")
    }

    @discardableResult
    func markIntroShown(owner: String) -> Bool {
        guard !hasSeenIntro(owner: owner) else { return false }
        defaults.set(true, forKey: "weekly_streak.today_intro.v1.\(owner)")
        return true
    }

    func isHiddenOnToday(owner: String) -> Bool {
        defaults.bool(forKey: "weekly_streak.today_hidden.v1.\(owner)")
    }

    @discardableResult
    func hideOnToday(owner: String) -> Bool {
        guard !isHiddenOnToday(owner: owner) else { return false }
        defaults.set(true, forKey: "weekly_streak.today_hidden.v1.\(owner)")
        return true
    }

    func lastCelebratedWeek(owner: String) -> Date? {
        defaults.object(forKey: "weekly_streak.last_celebrated_week.v1.\(owner)") as? Date
    }

    @discardableResult
    func markCelebrationShown(_ weekStart: Date, owner: String) -> Bool {
        if let previous = lastCelebratedWeek(owner: owner), previous >= weekStart { return false }
        defaults.set(weekStart, forKey: "weekly_streak.last_celebrated_week.v1.\(owner)")
        return true
    }
}
