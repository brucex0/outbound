import Foundation
import Testing
@testable import Outbound

struct TodayActionRailHintTests {
    @Test func exhaustedPriorToolbarRevisionGetsFreshBudget() {
        let suite = "TodayActionRailHintTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(3, forKey: "today.action_rail.started_runs.v1.runner")

        let store = TodayActionRailHintStore(defaults: defaults)
        for _ in 0..<3 {
            #expect(store.shouldShowLabels(accountID: "runner"))
            store.recordRunStarted(accountID: "runner")
        }
        let restored = TodayActionRailHintStore(defaults: defaults)
        #expect(!restored.shouldShowLabels(accountID: "runner"))
        #expect(restored.shouldShowLabels(accountID: "other"))
    }

    @Test func firstThreeRunSetupsRemainEligibleAcrossStoreRecreation() {
        let suite = "TodayActionRailHintTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for _ in 0..<3 {
            let store = TodayActionRailHintStore(defaults: defaults)
            // Repeated page reads consume nothing, including after a restart.
            #expect(store.shouldShowLabels(accountID: "runner"))
            #expect(store.shouldShowLabels(accountID: "runner"))
            store.recordRunStarted(accountID: "runner")
        }
        let restored = TodayActionRailHintStore(defaults: defaults)
        #expect(!restored.shouldShowLabels(accountID: "runner"))
        restored.recordRunStarted(accountID: "runner")
        #expect(!restored.shouldShowLabels(accountID: "runner"))
        #expect(restored.shouldShowLabels(accountID: "other"))
    }
}

struct TodayActionRailPreferenceTests {
    @Test func defaultToggleRecreationAndAccountIsolation() {
        let suite = "TodayActionRailPreferenceTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TodayActionRailPreferenceStore(defaults: defaults)
        #expect(store.isExpanded(accountID: "runner"))
        #expect(store.isExpanded(accountID: "runner"))
        #expect(!store.toggle(accountID: "runner"))
        let restored = TodayActionRailPreferenceStore(defaults: defaults)
        #expect(!restored.isExpanded(accountID: "runner"))
        #expect(restored.isExpanded(accountID: "other"))
        #expect(restored.isExpanded(accountID: nil))
        // Eligibility has no mutation API: modal/navigation/run projections can
        // repeatedly read the same preference without writing a new choice.
        for _ in 0..<5 { #expect(!restored.isExpanded(accountID: "runner")) }
        #expect(restored.toggle(accountID: "runner"))
        #expect(TodayActionRailPreferenceStore(defaults: defaults).isExpanded(accountID: "runner"))
    }
}
