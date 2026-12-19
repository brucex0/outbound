import SwiftUI

struct TodayWeeklyStreak: View {
    @EnvironmentObject private var activityStore: ActivityStore
    @Environment(\.analyticsManager) private var analytics
    @State private var displayedIntro: IntroDisplay?
    @State private var exposedAccount: ActivityAccountContext?
    let canExpose: Bool
    let hasPeerCards: Bool
    let openProgress: () -> Void

    private let preferences = WeeklyStreakPresentationPreferences()

    private struct IntroDisplay: Equatable {
        let account: ActivityAccountContext
        let intro: WeeklyStreak.TodayIntro
    }

    var body: some View {
        Group {
            if AuthStore.currentUserId == nil {
                LocalWeeklyStreakSection(activityStore: activityStore) { streak, includesGarmin in
                    row(for: streak, includesGarmin: includesGarmin)
                }
            } else if let snapshot = activityStore.currentAccountStatistics, let streak = snapshot.weeklyStreak {
                AccountWeeklyStreakSection(streak: streak, weekStart: snapshot.weekStart, weekEnd: snapshot.weekEnd) { streak, isCurrent in
                    if isCurrent { row(for: streak, includesGarmin: snapshot.includesGarminActivities == true) }
                }
            }
        }
        .onDisappear {
            displayedIntro = nil
            exposedAccount = nil
        }
    }

    @ViewBuilder
    private func row(for streak: WeeklyStreak, includesGarmin: Bool) -> some View {
        let account = ActivityAccountBoundary.current
        let seen = preferences.hasSeenIntro(owner: account.owner)
        let offer = WeeklyStreak.TodayIntro(streak: streak)
        let intro = displayedIntro?.account == account ? displayedIntro?.intro : (canExpose && !seen ? offer : nil)

        if seen || offer != nil {
            Button {
                track("opened")
                displayedIntro = nil
                openProgress()
            } label: {
                OutboundCard(contentPadding: OutboundSpacing.compact) {
                    HStack(spacing: OutboundSpacing.compact) {
                        Image(systemName: "flame")
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
                            if let intro {
                                Text(introTitle(intro))
                                    .outboundTextStyle(.sectionHeading)
                                Text(intro == .firstActiveDay && streak.activeDaysThisWeek < streak.targetDays
                                     ? String(localized: "progress.streak.active_days", defaultValue: "\(streak.activeDaysThisWeek) of \(streak.targetDays) active days this week")
                                     : status(streak))
                                    .outboundTextStyle(.supporting)
                            } else {
                                Text(String(localized: "streak.today.summary", defaultValue: "\(headline(streak)) · \(status(streak))"))
                                    .outboundTextStyle(.supporting)
                            }
                            GarminStatisticsAttribution(includesGarminActivities: includesGarmin)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .outboundTextStyle(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, OutboundSpacing.compact)
                    .frame(minHeight: 32)
                }
                .outboundTapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(String(localized: "streak.today.hint", defaultValue: "Opens Progress")))
            .accessibilityIdentifier("today.weekly_streak")
            .onChange(of: canExpose, initial: true) { _, visible in
                if visible { recordVisibleRow(account: account, intro: intro) }
            }
            .onChange(of: intro) { _, intro in
                if canExpose { recordVisibleRow(account: account, intro: intro) }
            }
            .padding(.top, hasPeerCards ? OutboundSpacing.compact : 0)
        }
    }

    private func recordVisibleRow(account: ActivityAccountContext, intro: WeeklyStreak.TodayIntro?) {
        guard account == ActivityAccountBoundary.current else { return }
        if exposedAccount != account {
            exposedAccount = account
            track("shown")
        }
        guard let intro, preferences.markIntroShown(owner: account.owner) else { return }
        displayedIntro = IntroDisplay(account: account, intro: intro)
        track("intro_shown")
    }

    private func introTitle(_ intro: WeeklyStreak.TodayIntro) -> String {
        switch intro {
        case .current(let weeks):
            String(localized: "streak.today.intro.current", defaultValue: "You’ve already built a \(weeks)-week streak")
        case .best(let weeks):
            weeks == 1
                ? String(localized: "streak.today.intro.best_one", defaultValue: "Your best streak is 1 week")
                : String(localized: "streak.today.intro.best", defaultValue: "Your best streak is \(weeks) weeks")
        case .firstActiveDay:
            String(localized: "progress.streak.title", defaultValue: "Weekly streak")
        }
    }

    private func headline(_ streak: WeeklyStreak) -> String {
        if streak.currentWeeks > 0 {
            return String(localized: "streak.today.current", defaultValue: "\(streak.currentWeeks)-week streak")
        }
        return String(localized: "progress.streak.title", defaultValue: "Weekly streak")
    }

    private func status(_ streak: WeeklyStreak) -> String {
        if streak.activeDaysThisWeek >= streak.targetDays {
            return String(localized: "streak.today.counted", defaultValue: "This week counted")
        }
        return String(localized: "streak.today.active_days", defaultValue: "\(streak.activeDaysThisWeek) of \(streak.targetDays) active days")
    }

    private func track(_ result: String) {
        Task {
            await analytics?.track(.init(.featureExposed, properties: [
                .feature: .string("weekly_streak"), .entrySource: .string("today"), .result: .string(result)
            ]))
        }
    }
}
