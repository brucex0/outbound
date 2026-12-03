import Foundation
import Testing
@testable import Outbound

struct TodayActionRailHintTests {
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
