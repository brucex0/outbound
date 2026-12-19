import SwiftUI

struct TodayWeeklyStreak: View {
    @EnvironmentObject private var activityStore: ActivityStore
    @Environment(\.analyticsManager) private var analytics
    @State private var displayedIntro: IntroDisplay?
    @State private var exposedAccount: ActivityAccountContext?
    @State private var dismissedAccount: ActivityAccountContext?
    let canExpose: Bool
    let openProgress: () -> Void

    private let preferences = WeeklyStreakPresentationPreferences()

    private struct IntroDisplay: Equatable {
        let account: ActivityAccountContext
        let intro: WeeklyStreak.TodayIntro
    }

    var body: some View {
        let account = ActivityAccountBoundary.current
        Group {
            if dismissedAccount != account, !preferences.isHiddenOnToday(owner: account.owner) {
                if AuthStore.currentUserId == nil {
                    LocalWeeklyStreakSection(activityStore: activityStore) { streak, includesGarmin in
                        rows(for: streak, includesGarmin: includesGarmin, account: account)
                    }
                } else if let snapshot = activityStore.currentAccountStatistics, let streak = snapshot.weeklyStreak {
                    AccountWeeklyStreakSection(streak: streak, weekStart: snapshot.weekStart, weekEnd: snapshot.weekEnd) { streak, isCurrent in
                        if isCurrent {
                            rows(for: streak, includesGarmin: snapshot.includesGarminActivities == true, account: account)
                        }
                    }
                }
            }
        }
        .onDisappear {
            displayedIntro = nil
            exposedAccount = nil
        }
    }

    @ViewBuilder
    private func rows(for streak: WeeklyStreak, includesGarmin: Bool, account: ActivityAccountContext) -> some View {
        let seen = preferences.hasSeenIntro(owner: account.owner)
        let offer = WeeklyStreak.TodayIntro(streak: streak)
        let intro = displayedIntro?.account == account ? displayedIntro?.intro : (canExpose && !seen ? offer : nil)

        if seen || offer != nil {
            ViewThatFits(in: .vertical) {
                if let intro {
                    streakCard(streak, intro: intro, includesGarmin: includesGarmin, account: account)
                }
                streakCard(streak, intro: nil, includesGarmin: includesGarmin, account: account)
                Color.clear.frame(height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func streakCard(
        _ streak: WeeklyStreak, intro: WeeklyStreak.TodayIntro?, includesGarmin: Bool, account: ActivityAccountContext
    ) -> some View {
        OutboundCard(contentPadding: 0) {
            HStack(spacing: 0) {
                Button {
                    guard account == ActivityAccountBoundary.current, !preferences.isHiddenOnToday(owner: account.owner) else { return }
                    track("opened")
                    displayedIntro = nil
                    openProgress()
                } label: {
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
                    .padding(.leading, OutboundSpacing.standard)
                    .padding(.trailing, OutboundSpacing.compact)
                    .padding(.vertical, OutboundSpacing.compact)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .outboundTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text(String(localized: "streak.today.hint", defaultValue: "Opens Progress")))
                .accessibilityIdentifier("today.weekly_streak")

                Button {
                    guard account == ActivityAccountBoundary.current, preferences.hideOnToday(owner: account.owner) else { return }
                    dismissedAccount = account
                    displayedIntro = nil
                    track("dismissed")
                } label: {
                    Image(systemName: "xmark")
                        .outboundTextStyle(.caption)
                        .outboundTapTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(localized: "streak.today.dismiss", defaultValue: "Hide weekly streak on Today")))
                .accessibilityIdentifier("today.weekly_streak.dismiss")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: canExpose, initial: true) { _, visible in
            if visible { recordVisibleRow(account: account, intro: intro) }
        }
        .onChange(of: intro) { _, intro in
            if canExpose { recordVisibleRow(account: account, intro: intro) }
        }
    }

    private func recordVisibleRow(account: ActivityAccountContext, intro: WeeklyStreak.TodayIntro?) {
        guard account == ActivityAccountBoundary.current, !preferences.isHiddenOnToday(owner: account.owner) else { return }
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

/// Give the workout and group lane its normal proposal. The optional streak
/// can choose a compact fit or yield using the space left above the dock.
struct TodayPeerLane: Layout {
    let availableHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (primary, streak, gap) = sizes(proposal: proposal, subviews: subviews)
        return CGSize(width: max(primary.width, streak.width), height: primary.height + gap + streak.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (primary, _, gap) = sizes(proposal: proposal, subviews: subviews)
        subviews[0].place(at: bounds.origin, proposal: proposal)
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + primary.height + gap),
                          proposal: streakProposal(width: proposal.width, primaryHeight: primary.height))
    }

    private func sizes(proposal: ProposedViewSize, subviews: Subviews) -> (CGSize, CGSize, CGFloat) {
        let primary = subviews[0].sizeThatFits(proposal)
        let streak = subviews[1].sizeThatFits(streakProposal(width: proposal.width, primaryHeight: primary.height))
        let gap = primary.height > 0 && streak.height > 0 ? OutboundSpacing.compact : 0
        return (primary, streak, gap)
    }

    private func streakProposal(width: CGFloat?, primaryHeight: CGFloat) -> ProposedViewSize {
        let gap = primaryHeight > 0 ? OutboundSpacing.compact : 0
        return ProposedViewSize(width: width, height: max(0, availableHeight - primaryHeight - gap))
    }
}
