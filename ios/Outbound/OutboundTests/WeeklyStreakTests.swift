import Foundation
import Testing
@testable import Outbound

@MainActor
struct WeeklyStreakTests {
    @Test func distinctDaysRemainExactAboveTargetAndFutureStartsWait() throws {
        let now = try date("2026-12-17T18:00:00Z")
        let starts = try dates([
            "2026-12-14T17:00:00Z", "2026-12-14T22:00:00Z",
            "2026-12-15T17:00:00Z", "2026-12-16T17:00:00Z",
            "2026-12-17T19:00:00Z", "2026-12-21T08:00:00Z",
        ])
        let result = try projection(starts, now: now)
        #expect(result.streak.activeDaysThisWeek == 3)
        #expect(result.streak.currentWeeks == 1)
        #expect(result.streak.longestWeeks == 1)
        #expect(result.nextUpdate == (try date("2026-12-17T19:00:00Z")))
    }

    @Test func currentOpenWeekPreservesRunAcrossDSTUntilAClosedWeekMisses() throws {
        let starts = try dates([
            "2026-03-03T01:00:00Z", "2026-03-08T08:00:00Z",
            "2026-03-09T07:00:00Z", "2026-03-14T18:00:00Z",
            "2026-03-22T18:00:00Z",
        ])
        let sunday = try projection(starts, now: date("2026-03-23T06:59:59Z"))
        #expect(sunday.streak.currentWeeks == 2)
        #expect(sunday.streak.activeDaysThisWeek == 1)
        #expect(sunday.nextUpdate == (try date("2026-03-23T07:00:00Z")))

        let monday = try projection(starts, now: sunday.nextUpdate)
        #expect(monday.streak.currentWeeks == 0)
        #expect(monday.streak.activeDaysThisWeek == 0)
        #expect(monday.streak.longestWeeks == 2)
        #expect(monday.streak.lastQualifiedWeekStart == (try date("2026-03-09T07:00:00Z")))
    }

    @Test func backdatedActivitiesAndRemovingASavedDayRebuildHistory() throws {
        let now = try date("2026-12-18T18:00:00Z")
        let starts = try dates([
            "2026-12-01T17:00:00Z", "2026-12-02T17:00:00Z",
            "2026-12-08T17:00:00Z",
            "2026-12-15T17:00:00Z", "2026-12-16T17:00:00Z",
        ])
        let lateStart = try date("2026-12-09T17:00:00Z")
        #expect(try projection(starts, now: now).streak.longestWeeks == 1)
        #expect(try projection(starts + [lateStart], now: now).streak.longestWeeks == 3)
        let afterDelete = try projection(Array(starts.dropLast()) + [lateStart], now: now).streak
        #expect(afterDelete.currentWeeks == 2)
        #expect(afterDelete.activeDaysThisWeek == 1)
    }

    @Test func cachedWeekIsValidFromMondayToExclusiveMondayInTheSnapshotZone() throws {
        let start = try date("2026-12-14T08:00:00Z")
        let end = try date("2026-12-21T08:00:00Z")
        #expect(!WeeklyStreak.isCurrentWeek(at: start.addingTimeInterval(-1), weekStart: start, weekEnd: end))
        #expect(WeeklyStreak.isCurrentWeek(at: start, weekStart: start, weekEnd: end))
        #expect(WeeklyStreak.isCurrentWeek(at: end.addingTimeInterval(-1), weekStart: start, weekEnd: end))
        #expect(!WeeklyStreak.isCurrentWeek(at: end, weekStart: start, weekEnd: end))
    }

    @Test func streakDecodesFromTheAccountSnapshotAndSurvivesCacheRoundTrip() throws {
        let now = try date("2026-12-18T18:00:00Z")
        let weekStart = try date("2026-12-14T08:00:00Z")
        let weekEnd = try date("2026-12-21T08:00:00Z")
        let all = ProgressStatsEngine.snapshot(from: [], now: now)
        let legacySnapshot = AccountStatisticsSnapshot(
            algorithmVersion: 1, revision: 5, computedAt: now,
            timeZone: "America/Los_Angeles", firstWeekday: 2, status: "complete",
            all: all, sports: [:], lifetime: all.currentWeek, currentWeek: all.currentWeek,
            weeklyRunGoal: nil, weeklyStreak: nil, weekStart: weekStart, weekEnd: weekEnd,
            gear: [:], includesDirectGarminActivities: nil, includesGarminActivities: true, outboundActivityCount: 0
        )
        let serverEncoder = JSONEncoder()
        serverEncoder.dateEncodingStrategy = .iso8601
        let serverDecoder = JSONDecoder()
        serverDecoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            let text = try value.decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            guard let date = formatter.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid ISO 8601 date")
            }
            return date
        }
        let oldResponse = try serverEncoder.encode(legacySnapshot)
        #expect(try serverDecoder.decode(AccountStatisticsSnapshot.self, from: oldResponse).weeklyStreak == nil)

        var response = try #require(JSONSerialization.jsonObject(with: oldResponse) as? [String: Any])
        response["weeklyStreak"] = [
            "currentWeeks": 2, "longestWeeks": 5, "activeDaysThisWeek": 3, "targetDays": 2,
            "lastQualifiedWeekStart": "2026-12-14T08:00:00.000Z",
        ]
        let incoming = try serverDecoder.decode(
            AccountStatisticsSnapshot.self, from: JSONSerialization.data(withJSONObject: response)
        )
        let durable = try JSONDecoder().decode(AccountStatisticsSnapshot.self, from: JSONEncoder().encode(incoming))
        #expect(durable.weeklyStreak == WeeklyStreak(
            currentWeeks: 2, longestWeeks: 5, activeDaysThisWeek: 3, targetDays: 2, lastQualifiedWeekStart: weekStart
        ))
        #expect(durable.weekEnd == weekEnd)
        #expect(durable.includesGarminActivities == true)
    }

    private func projection(_ startDates: [Date], now: Date) throws -> WeeklyStreak.LocalProjection {
        try #require(WeeklyStreak.localProjection(
            startDates: startDates,
            now: now,
            calendar: PlanningCalendarContext.accountCalendar(timeZone: "America/Los_Angeles")
        ))
    }

    private func dates(_ values: [String]) throws -> [Date] {
        try values.map(date)
    }

    private func date(_ value: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: value))
    }
}
