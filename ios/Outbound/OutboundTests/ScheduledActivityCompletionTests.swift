import Foundation
import Testing
@testable import Outbound

struct ScheduledActivityCompletionTests {
    @MainActor
    @Test func scheduledCompletionRequiresDurableEventLinkedSaveAndSurvivesReload() async throws {
        let eventID = "scheduled-completion-" + UUID().uuidString
        let defaults = UserDefaults.standard
        let legacyKey = "group.recording.completed.\(AuthStore.currentUserId ?? "signed-out")"
        let prior = defaults.object(forKey: legacyKey)
        defaults.set([eventID], forKey: legacyKey)
        defer {
            if let prior { defaults.set(prior, forKey: legacyKey) }
            else { defaults.removeObject(forKey: legacyKey) }
        }
        let store = ActivityStore(healthDetailsLoader: { _ in .empty })
        await store.activateAccount()
        // Finish-before-Save markers do not establish a saved activity. This
        // covers legacy stops, discarded reviews and failed-save attempts.
        #expect(!store.hasSavedActivity(forEventID: eventID))
        #expect(ActivityFlowStore.shared.hasCompletedEvent(eventID))

        let start = Date()
        let saved = SavedActivity(id: UUID(), title: "Scheduled completion fixture", guideNudge: "", reflection: nil,
            createdAt: start, startedAt: start, endedAt: start.addingTimeInterval(600),
            durationSecs: 600, distanceM: 1000, avgPace: nil, activityEventID: eventID,
            route: nil, photos: [], sync: nil)
        // Persist locally, without a network response or server outcome.
        try await ActivityPersistence.shared.replaceOrInsert(saved)
        let reopened = ActivityStore(healthDetailsLoader: { _ in .empty })
        await reopened.activateAccount()
        #expect(reopened.hasSavedActivity(forEventID: eventID))
        #expect(!reopened.hasSavedActivity(forEventID: eventID + "-other"))
        try await ActivityPersistence.shared.delete(saved)
    }
}
