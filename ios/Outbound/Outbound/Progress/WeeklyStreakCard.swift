import SwiftUI

struct WeeklyStreakCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.outboundTheme) private var theme

    let streak: WeeklyStreak
    var showsCurrentWeek = true
    let hasSavedActivityHistory: Bool
    let onExposure: () async -> Void

    var body: some View {
        OutboundCard {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                Text(String(localized: "progress.streak.title", defaultValue: "Weekly streak"))
                    .outboundTextStyle(.sectionHeading)
                    .accessibilityAddTraits(.isHeader)

                if showsCurrentWeek {
                    VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                        Text(weeklyProgress)
                            .outboundTextStyle(.body)
                        ProgressView(
                            value: Double(min(streak.activeDaysThisWeek, streak.targetDays)),
                            total: Double(streak.targetDays)
                        )
                        .tint(theme.accentColor)
                        .accessibilityHidden(true)
                    }

                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: OutboundSpacing.standard))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: OutboundSpacing.standard))
                    layout {
                        metric(
                            String(localized: "progress.streak.current", defaultValue: "Current streak"),
                            weeks: streak.currentWeeks
                        )
                        metric(
                            String(localized: "progress.streak.best", defaultValue: "Best streak"),
                            weeks: streak.longestWeeks
                        )
                    }

                    if let encouragement {
                        Text(encouragement)
                            .outboundTextStyle(.supporting)
                    }
                } else {
                    metric(
                        String(localized: "progress.streak.last_synced_best", defaultValue: "Last synced best"),
                        weeks: streak.longestWeeks
                    )
                    Text(String(localized: "progress.streak.expired", defaultValue: "This week’s streak will show after your stats sync."))
                        .outboundTextStyle(.supporting)
                }
            }
        }
        .task { await onExposure() }
    }

    private var weeklyProgress: String {
        let activeDays = streak.activeDaysThisWeek
        if activeDays >= streak.targetDays {
            return String(localized: "progress.streak.goal_met", defaultValue: "\(activeDays) active days this week. Goal met.")
        }
        return String(localized: "progress.streak.active_days", defaultValue: "\(activeDays) of \(streak.targetDays) active days this week")
    }

    private var encouragement: String? {
        guard hasSavedActivityHistory, streak.currentWeeks == 0 else { return nil }
        if streak.activeDaysThisWeek == 0 {
            return String(localized: "progress.streak.start", defaultValue: "Save an activity to start your week.")
        }
        return String(localized: "progress.streak.one_more_day", defaultValue: "One more active day starts your streak.")
    }

    private func metric(_ label: String, weeks: Int) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(label)
                .outboundTextStyle(.supporting)
            Text(String(localized: "progress.streak.weeks", defaultValue: "\(weeks) weeks"))
                .outboundTextStyle(.metric)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct AccountWeeklyStreakSection: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var referenceDate = Date()

    let streak: WeeklyStreak
    let weekStart: Date
    let weekEnd: Date
    let hasSavedActivityHistory: Bool
    let onExposure: () async -> Void

    private struct Deadline: Equatable {
        let weekEnd: Date
        let scenePhase: ScenePhase
    }

    var body: some View {
        let deadline = Deadline(weekEnd: weekEnd, scenePhase: scenePhase)
        WeeklyStreakCard(
            streak: streak,
            showsCurrentWeek: WeeklyStreak.isCurrentWeek(at: referenceDate, weekStart: weekStart, weekEnd: weekEnd),
            hasSavedActivityHistory: hasSavedActivityHistory,
            onExposure: onExposure
        )
        .task(id: deadline) {
            referenceDate = Date()
            guard deadline.scenePhase == .active else { return }
            while !Task.isCancelled, referenceDate < deadline.weekEnd {
                do {
                    try await Task.sleep(for: .seconds(deadline.weekEnd.timeIntervalSince(referenceDate)))
                } catch {
                    // Leaving Progress or replacing this account period cancels the old deadline.
                    return
                }
                guard !Task.isCancelled else { return }
                referenceDate = Date()
            }
        }
    }
}

struct LocalWeeklyStreakSection: View {
    @ObservedObject var activityStore: ActivityStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var projection: WeeklyStreak.LocalProjection?
    @State private var timeZone = TimeZone.current
    let onExposure: () async -> Void

    private struct CalculationKey: Equatable {
        let activityRowsVersion: UInt64
        let accountContext: ActivityAccountContext
        let timeZone: TimeZone
        let shouldCalculate: Bool
    }

    private var calculationKey: CalculationKey {
        .init(
            activityRowsVersion: activityStore.activityRowsVersion,
            accountContext: activityStore.activityAccountContext,
            timeZone: timeZone,
            shouldCalculate: activityStore.hasLoadedActivities
                && activityStore.activityAccountContext == ActivityAccountBoundary.current
                && scenePhase == .active
        )
    }

    var body: some View {
        let key = calculationKey
        VStack(spacing: 0) {
            if activityStore.activityAccountContext == ActivityAccountBoundary.current,
               let projection, Date() < projection.nextUpdate {
                WeeklyStreakCard(
                    streak: projection.streak,
                    hasSavedActivityHistory: !activityStore.activities.isEmpty,
                    onExposure: onExposure
                )
            }
        }
        .task(id: key) {
            guard key.shouldCalculate else { return }
            let starts = activityStore.activities.map(\.startedAt)
            let calendar = PlanningCalendarContext.accountCalendar(timeZone: key.timeZone.identifier)
            while !Task.isCancelled {
                let calculation = Task.detached(priority: .utility) {
                    WeeklyStreak.localProjection(startDates: starts, now: Date(), calendar: calendar)
                }
                let result = await withTaskCancellationHandler {
                    await calculation.value
                } onCancel: {
                    calculation.cancel()
                }
                guard !Task.isCancelled, key == calculationKey,
                      AuthStore.currentUserId == nil, let result else { return }
                projection = result
                do {
                    try await Task.sleep(for: .seconds(max(0, result.nextUpdate.timeIntervalSinceNow)))
                } catch {
                    // Leaving Now or changing the calculation input cancels its scheduled update.
                    return
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            timeZone = .current
        }
    }
}
