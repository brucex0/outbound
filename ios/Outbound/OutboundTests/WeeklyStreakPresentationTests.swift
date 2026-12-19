import Foundation
import Testing
@testable import Outbound

@MainActor
struct WeeklyStreakPresentationTests {
    @Test func introductionDistinguishesExistingHistoryFromFirstOrMissingDay() {
        #expect(WeeklyStreak.TodayIntro(streak: streak(weeks: 6, best: 7, days: 1)) == .current(weeks: 6))
        #expect(WeeklyStreak.TodayIntro(streak: streak(weeks: 0, best: 5, days: 0)) == .best(weeks: 5))
        #expect(WeeklyStreak.TodayIntro(streak: streak(weeks: 0, best: 0, days: 1)) == .firstActiveDay)
        #expect(WeeklyStreak.TodayIntro(streak: streak(weeks: 0, best: 0, days: 0)) == nil)
    }

    @Test func displayConsumptionIsScopedAndSurvivesPreferenceOwnerRecreation() throws {
        let suite = "weekly-streak-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = WeeklyStreakPresentationPreferences(defaults: defaults)
        #expect(!preferences.hasSeenIntro(owner: "guest"))
        #expect(preferences.markIntroShown(owner: "account:a"))
        #expect(!preferences.markIntroShown(owner: "account:a"))
        #expect(preferences.markCelebrationShown(weekStart, owner: "account:a"))

        let reloaded = WeeklyStreakPresentationPreferences(defaults: defaults)
        #expect(reloaded.hasSeenIntro(owner: "account:a"))
        #expect(!reloaded.hasSeenIntro(owner: "account:b"))
        #expect(!reloaded.hasSeenIntro(owner: "guest"))
        #expect(!reloaded.markCelebrationShown(weekStart, owner: "account:a"))
        #expect(reloaded.markCelebrationShown(weekStart, owner: "guest"))
        #expect(reloaded.markCelebrationShown(weekEnd, owner: "account:a"))
    }

    @Test func todayDismissalPersistsPerOwnerIndependentlyOfIntroAndRecap() throws {
        let suite = "weekly-streak-dismissal-tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = WeeklyStreakPresentationPreferences(defaults: defaults)

        #expect(!preferences.isHiddenOnToday(owner: "account:a"))
        #expect(preferences.hideOnToday(owner: "account:a"))
        #expect(!preferences.hideOnToday(owner: "account:a"))
        #expect(!preferences.hasSeenIntro(owner: "account:a"))
        #expect(preferences.lastCelebratedWeek(owner: "account:a") == nil)

        let reloaded = WeeklyStreakPresentationPreferences(defaults: defaults)
        #expect(reloaded.isHiddenOnToday(owner: "account:a"))
        #expect(!reloaded.isHiddenOnToday(owner: "account:b"))
        #expect(!reloaded.isHiddenOnToday(owner: "guest"))
        #expect(reloaded.hideOnToday(owner: "guest"))
        #expect(!preferences.isHiddenOnToday(owner: "account:b"))
    }

    @Test func analyticsAcceptsOnlyDocumentedWeeklyStreakEntrySourcesAndResults() {
        func validated(feature: String = "weekly_streak", source: String, result: String) -> Bool {
            ProductAnalyticsSchema.validatedProperties(for: .init(.featureExposed, properties: [
                .feature: .string(feature), .entrySource: .string(source), .result: .string(result)
            ])) != nil
        }

        for result in ["shown", "intro_shown", "opened", "dismissed"] {
            #expect(validated(source: "today", result: result))
        }
        #expect(validated(source: "post_save", result: "celebrated"))
        #expect(!validated(source: "today", result: "celebrated"))
        #expect(!validated(source: "post_save", result: "dismissed"))
        #expect(!validated(source: "another_source", result: "dismissed"))
        #expect(!validated(feature: "different_feature", source: "today", result: "dismissed"))
        #expect(ProductAnalyticsSchema.validatedProperties(for: .init(.featureExposed, properties: [
            .feature: .string("weekly_streak")
        ])) != nil)
    }

    @Test func localRecapRequiresOnlyTheNewRecordingOnTheSecondDistinctDay() throws {
        let first = activity(daysAfterMonday: 0, isFromGarmin: true)
        let second = activity(daysAfterMonday: 2)
        let sameDay = activity(daysAfterMonday: 0)
        let third = activity(daysAfterMonday: 3)
        let recoveredDuplicate = WeeklyStreak.LocalActivity(id: UUID(), startedAt: second.startedAt, sessionID: first.sessionID)

        #expect(local(saved: first, before: [], after: [first]) == nil)
        #expect(local(saved: sameDay, before: [first], after: [sameDay, first]) == nil)
        #expect(local(saved: third, before: [first, second], after: [third, second, first]) == nil)
        #expect(local(saved: third, before: [first], after: [third, second, first]) == nil)
        #expect(local(saved: second, before: [first, second], after: [second, first]) == nil)
        #expect(local(saved: recoveredDuplicate, before: [first], after: [recoveredDuplicate, first]) == nil)
        let celebration = try #require(local(saved: second, before: [first], after: [second, first]))
        #expect(celebration.weeks == 1)
        #expect(celebration.includesGarmin)
        #expect(celebration.isMilestone)
    }

    @Test func restartingAfterAnEarlierStreakIsNotTheFirstStreakWeek() throws {
        let celebration = try #require(WeeklyStreak.Celebration(
            before: streak(weeks: 0, best: 4, days: 1),
            after: streak(weeks: 1, best: 4, days: 2),
            weekStart: weekStart
        ))
        #expect(!celebration.isFirstStreakWeek)
        #expect(!celebration.isMilestone)

        let repeatedFourWeeks = try #require(WeeklyStreak.Celebration(
            before: streak(weeks: 3, best: 4, days: 1),
            after: streak(weeks: 4, best: 4, days: 2),
            weekStart: weekStart
        ))
        #expect(!repeatedFourWeeks.isMilestone)
    }

    @Test func signedInRecapRequiresExactDurableCreationAndAdjacentAcceptedStatistics() throws {
        let before = snapshot(revision: 21, computedAt: now, streak: streak(weeks: 3, best: 3, days: 1))
        let saved = activity(daysAfterMonday: 3)
        let candidate = try #require(WeeklyStreak.AccountCandidate(saved: saved, account: account, before: before, now: now))
        let after = snapshot(revision: 22, computedAt: now.addingTimeInterval(60), streak: streak(weeks: 4, best: 4, days: 2), includesGarmin: true)
        let receipt = receipt(for: saved, revision: 22)
        let celebration = try #require(candidate.celebration(acceptance: receipt, after: after, account: account, now: now))
        #expect(celebration.weeks == 4)
        #expect(celebration.includesGarmin)
        #expect(celebration.isMilestone)

        #expect(candidate.celebration(acceptance: nil, after: after, account: account, now: now) == nil)
        #expect(candidate.celebration(acceptance: receipt, after: before, account: account, now: now) == nil)
        #expect(candidate.celebration(acceptance: receipt, after: after, account: .init(owner: account.owner, epoch: 4), now: now) == nil)
        #expect(candidate.celebration(acceptance: receipt, after: after, account: account, now: weekEnd) == nil)

        let otherSave = self.receipt(for: activity(daysAfterMonday: 3), revision: 22)
        #expect(candidate.celebration(acceptance: otherSave, after: after, account: account, now: now) == nil)
        let later = snapshot(revision: 23, computedAt: now.addingTimeInterval(120), streak: streak(weeks: 4, best: 4, days: 2))
        #expect(candidate.celebration(acceptance: receipt, after: later, account: account, now: now) == nil)
        #expect(candidate.celebration(acceptance: self.receipt(for: saved, revision: 23), after: later, account: account, now: now) == nil)

        let nextDay = snapshot(revision: 22, computedAt: now.addingTimeInterval(86_400), streak: streak(weeks: 4, best: 4, days: 2))
        #expect(candidate.celebration(acceptance: receipt, after: nextDay, account: account, now: now) == nil)
        let sameDaySave = snapshot(revision: 22, computedAt: now.addingTimeInterval(60), streak: streak(weeks: 3, best: 3, days: 1))
        #expect(candidate.celebration(acceptance: receipt, after: sameDaySave, account: account, now: now) == nil)
    }

    private let account = ActivityAccountContext(owner: "account:runner", epoch: 3)
    private var calendar: Calendar { PlanningCalendarContext.accountCalendar(timeZone: "America/Los_Angeles") }
    private var weekStart: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 14))! }
    private var weekEnd: Date { calendar.date(byAdding: .day, value: 7, to: weekStart)! }
    private var now: Date { weekStart.addingTimeInterval(3 * 86_400 + 12 * 3_600) }

    private func activity(daysAfterMonday: Int, isFromGarmin: Bool = false) -> WeeklyStreak.LocalActivity {
        .init(id: UUID(), startedAt: weekStart.addingTimeInterval(Double(daysAfterMonday * 86_400)),
              sessionID: UUID(), isFromGarmin: isFromGarmin)
    }

    private func streak(weeks: Int, best: Int, days: Int) -> WeeklyStreak {
        .init(currentWeeks: weeks, longestWeeks: best, activeDaysThisWeek: days,
              targetDays: 2, lastQualifiedWeekStart: days >= 2 ? weekStart : nil)
    }

    private func local(saved: WeeklyStreak.LocalActivity, before: [WeeklyStreak.LocalActivity], after: [WeeklyStreak.LocalActivity]) -> WeeklyStreak.Celebration? {
        WeeklyStreak.localCelebration(saved: saved, before: before, after: after, now: now, calendar: calendar)
    }

    private func snapshot(revision: Int, computedAt: Date, streak: WeeklyStreak, includesGarmin: Bool = false) -> AccountStatisticsSnapshot {
        let statistics = ProgressStatsEngine.snapshot(from: [], now: computedAt)
        return AccountStatisticsSnapshot(
            algorithmVersion: 1, revision: revision, computedAt: computedAt, timeZone: calendar.timeZone.identifier,
            firstWeekday: 2, status: "complete", all: statistics, sports: [:],
            lifetime: statistics.currentWeek, currentWeek: statistics.currentWeek, weeklyRunGoal: nil,
            weeklyStreak: streak, weekStart: weekStart, weekEnd: weekEnd, gear: [:],
            includesDirectGarminActivities: nil, includesGarminActivities: includesGarmin, outboundActivityCount: 0
        )
    }

    private func receipt(for saved: WeeklyStreak.LocalActivity, revision: Int) -> RecordedActivityAcceptance {
        .init(account: account, activityID: saved.id, sessionID: saved.sessionID!,
              startedAt: saved.startedAt, statisticsRevision: revision)
    }
}
