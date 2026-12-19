import SwiftUI

struct TodayWeeklyStreak: View {
    @EnvironmentObject private var activityStore: ActivityStore
    @Environment(\.analyticsManager) private var analytics
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var displayedIntro: IntroDisplay?
    @State private var exposedAccount: ActivityAccountContext?
    @State private var dismissedAccount: ActivityAccountContext?
    let canExpose: Bool
    let openProgress: () -> Void

    private let preferences = WeeklyStreakPresentationPreferences()
    private let closeTargetSize: CGFloat = 44
    private let chevronHeight: CGFloat = 24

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
            ZStack(alignment: .topTrailing) {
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
                    }
                    .padding(.leading, OutboundSpacing.standard)
                    .padding(.trailing, closeTargetSize)
                    .padding(.vertical, OutboundSpacing.compact)
                    .frame(maxWidth: .infinity, minHeight: closeTargetSize + chevronHeight, alignment: .leading)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "chevron.forward")
                            .outboundTextStyle(.caption)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundStyle(.secondary)
                            .frame(width: closeTargetSize, height: chevronHeight)
                            .accessibilityHidden(true)
                    }
                    .contentShape(ProgressHitShape(closeTargetSize: closeTargetSize, layoutDirection: layoutDirection))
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
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: closeTargetSize, height: closeTargetSize)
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

    /// The content and chevron open Progress. The close button has its own
    /// square in the trailing column, so the two actions never share a hit point.
    private struct ProgressHitShape: Shape {
        let closeTargetSize: CGFloat
        let layoutDirection: LayoutDirection

        func path(in rect: CGRect) -> Path {
            let width = min(closeTargetSize, rect.width)
            let height = min(closeTargetSize, rect.height)
            let isLeftToRight = layoutDirection == .leftToRight
            var path = Path()
            path.addRect(CGRect(x: rect.minX + (isLeftToRight ? 0 : width), y: rect.minY,
                                width: rect.width - width, height: height))
            path.addRect(CGRect(x: rect.minX, y: rect.minY + height, width: rect.width, height: rect.height - height))
            return path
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

/// Keep the workout and group cards anchored above the dock while the streak
/// uses only the remaining map space directly below the top controls.
struct TodayPeerLane: Layout {
    let streakTopInset: CGFloat?
    let bottomControlInset: CGFloat
    let minimumRouteViewportHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let height = proposal.height.flatMap { $0.isFinite ? $0 : nil }
        if let width, let height { return CGSize(width: width, height: height) }
        let primary = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: height))
        return CGSize(width: width ?? primary.width, height: height ?? primary.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let lane = ProposedViewSize(bounds.size)
        let primary = subviews[0].sizeThatFits(lane)
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.maxY - primary.height),
                          anchor: .top, proposal: lane)

        let top = streakTopInset ?? 0
        let bottom = max(primary.height, bottomControlInset)
        let framingGaps = OutboundSpacing.compact + ActivityLaunchLayout.mapUtilityAttributionGap
        let remaining = streakTopInset == nil ? 0
            : max(0, bounds.height - top - bottom - framingGaps - minimumRouteViewportHeight)
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + top),
                          anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: remaining))
    }
}
