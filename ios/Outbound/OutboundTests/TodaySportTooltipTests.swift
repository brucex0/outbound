import Foundation
import Testing
@testable import Outbound

@MainActor
struct TodaySportTooltipTests {
    private func settle() async throws { try await Task.sleep(for: .milliseconds(180)) }

    @Test func revisedTrialIgnoresOldStatesAndSpentDailyBudgetButWaitsForConsent() async throws {
        let suite = "TodaySportTooltipTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for version in [1, 2] {
            defaults.set(true, forKey: "tooltip.today_sport_selector.dismissed.v\(version)")
            defaults.set(1, forKey: "tooltip.today_sport_selector.presentations.v\(version)")
        }
        let date = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        defaults.set("\(date.year!)-\(date.month!)-\(date.day!)", forKey: "tooltip.daily.stamp.v1")
        defaults.set(1, forKey: "tooltip.daily.count.v1")
        let coordinator = TooltipCoordinator(analyticsManager: AnalyticsManager(), defaults: defaults)
        let consent = UUID()
        coordinator.setDiscoveryPresentationSuspended(true, owner: consent)
        coordinator.request(.todaySportSelector)
        try await settle()
        #expect(!coordinator.isPresented(.todaySportSelector))
        coordinator.setDiscoveryPresentationSuspended(false, owner: consent)
        try await settle()
        #expect(coordinator.isPresented(.todaySportSelector))
        #expect(defaults.integer(forKey: "tooltip.today_sport_selector.presentations.v3") == 0)
        coordinator.recordDisplayed(.todaySportSelector)
        #expect(defaults.integer(forKey: "tooltip.today_sport_selector.presentations.v3") == 1)
        #expect(defaults.integer(forKey: "tooltip.daily.count.v1") == 1)
    }

    @Test func displayOccursOncePerSessionForThreeSessionsIncludingRecreationAndWithdrawal() async throws {
        let suite = "TodaySportTooltipTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for launch in 1...3 {
            let session = "launch-\(launch)"
            let coordinator = TooltipCoordinator(analyticsManager: AnalyticsManager(), defaults: defaults, sessionID: session)
            coordinator.request(.todaySportSelector)
            try await settle()
            #expect(coordinator.isPresented(.todaySportSelector))
            coordinator.recordDisplayed(.todaySportSelector)
            coordinator.recordDisplayed(.todaySportSelector)
            #expect(defaults.integer(forKey: "tooltip.today_sport_selector.presentations.v3") == launch)
            // Dismissal and transient withdrawal both keep this launch consumed.
            if launch == 2 { coordinator.withdraw(.todaySportSelector) }
            else { coordinator.dismiss(.todaySportSelector, outcome: "opened") }
            coordinator.request(.todaySportSelector)
            try await settle()
            #expect(!coordinator.isPresented(.todaySportSelector))
            let restored = TooltipCoordinator(analyticsManager: AnalyticsManager(), defaults: defaults, sessionID: session)
            #expect(!restored.canEventuallyPresent(.todaySportSelector))
        }
        let fourth = TooltipCoordinator(analyticsManager: AnalyticsManager(), defaults: defaults, sessionID: "launch-4")
        fourth.request(.todaySportSelector)
        try await settle()
        #expect(!fourth.isPresented(.todaySportSelector))
    }

    @Test func unseenOpeningWithdrawalAndConsentDoNotConsumeSession() async throws {
        let suite = "TodaySportTooltipTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = TooltipCoordinator(analyticsManager: AnalyticsManager(), defaults: defaults)
        coordinator.request(.todaySportSelector)
        coordinator.dismiss(.todaySportSelector, outcome: "opened")
        try await settle()
        #expect(!coordinator.isPresented(.todaySportSelector))
        #expect(coordinator.canEventuallyPresent(.todaySportSelector))
        coordinator.request(.todaySportSelector)
        try await settle()
        coordinator.withdraw(.todaySportSelector)
        #expect(defaults.integer(forKey: "tooltip.today_sport_selector.presentations.v3") == 0)
        coordinator.request(.todaySportSelector)
        try await settle()
        let consent = UUID()
        coordinator.setDiscoveryPresentationSuspended(true, owner: consent)
        #expect(!coordinator.isPresented(.todaySportSelector))
        coordinator.setDiscoveryPresentationSuspended(false, owner: consent)
        try await settle()
        #expect(coordinator.isPresented(.todaySportSelector))
        coordinator.recordDisplayed(.todaySportSelector)
        coordinator.setDiscoveryPresentationSuspended(true, owner: consent)
        coordinator.setDiscoveryPresentationSuspended(false, owner: consent)
        try await settle()
        #expect(!coordinator.isPresented(.todaySportSelector), "A displayed session cannot reappear after consent")
    }

    @Test func pendingInstructionSurvivesAnotherTipAndExistingTipsKeepTheirPolicy() async throws {
        let suite = "TodaySportTooltipTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = TooltipCoordinator(analyticsManager: AnalyticsManager(), defaults: defaults)
        let blocker = AppTooltip(id: "test_blocker", analyticsFeature: "test_blocker", priority: 800,
                                 maximumPresentations: 1, delay: .zero, budget: .contextual, legacyDismissedKey: nil)
        coordinator.request(blocker)
        coordinator.request(.todaySportSelector)
        try await settle()
        #expect(coordinator.isPresented(blocker))
        coordinator.dismiss(blocker)
        try await settle()
        #expect(coordinator.isPresented(.todaySportSelector))
        coordinator.dismiss(.musicDiscovery, outcome: "opened")
        #expect(!coordinator.canEventuallyPresent(.musicDiscovery))
    }

    @Test func moreTipWaitsForSportAndRetiresWhenOptionsOpen() async throws {
        let suite = "TodayMoreTooltipTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = TooltipCoordinator(analyticsManager: AnalyticsManager(), defaults: defaults)
        coordinator.request(.todayMoreOptions)
        coordinator.request(.todaySportSelector)
        try await settle()
        #expect(coordinator.isPresented(.todaySportSelector))
        coordinator.recordDisplayed(.todaySportSelector)
        coordinator.dismiss(.todaySportSelector)
        try await settle()
        #expect(coordinator.isPresented(.todayMoreOptions))
        coordinator.dismiss(.todayMoreOptions, outcome: "opened")
        #expect(!coordinator.canEventuallyPresent(.todayMoreOptions))
        #expect(defaults.integer(forKey: "tooltip.today_more_options.presentations.v1") == 0)
        let relaunched = TooltipCoordinator(analyticsManager: AnalyticsManager(), defaults: defaults, sessionID: "new-launch")
        #expect(!relaunched.canEventuallyPresent(.todayMoreOptions))
        #expect(relaunched.canEventuallyPresent(.todaySportSelector))
    }
}
