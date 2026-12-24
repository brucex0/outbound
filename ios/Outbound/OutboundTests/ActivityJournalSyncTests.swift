import Foundation
import Testing
@testable import Outbound

struct ActivityJournalSyncTests {
    @Test func conflictRebasesIndependentChangesAndClearsOnlyTheKnownNote() throws {
        let baseline = ActivityJournalServerValue(revision: 1, mutationId: UUID(), note: "Trail loop", tags: ["Trail"])
        let otherDevice = ActivityJournalServerValue(revision: 2, mutationId: UUID(),
            note: "Trail loop\n\nPassed the ferry", tags: ["Trail", "Travel"])
        var state = ActivityJournalSyncState(server: baseline, pending: true)
        let clear = ActivityJournalMutation(baseRevision: 1, entry: .init())
        let entry = try state.finish(.init(result: .conflict, journal: otherDevice), sent: clear, local: nil)
        #expect(entry == ActivityJournalEntry(note: "Passed the ferry", tags: ["Travel"]))
        #expect(state.pending)
        #expect(state.server == otherDevice)
    }

    @Test func lostResponseDoesNotDuplicateANoteThatAnotherDeviceKept() throws {
        let initial = ActivityJournalMutation(baseRevision: 0, entry: .init(note: "Took the bridge", tags: ["Bridge"]))
        let observed = ActivityJournalServerValue(revision: 2, mutationId: UUID(),
            note: "Left early\n\nTook the bridge\n\nStopped for water", tags: ["Bridge", "Water"])
        var state = ActivityJournalSyncState(pending: true, attempt: initial)
        let result = ActivityJournalMutationResult(result: .conflict, journal: observed)
        #expect(try state.finish(result, sent: initial, local: initial.entry) == observed.entry)
        #expect(!state.pending)

        var newerState = ActivityJournalSyncState(pending: true, attempt: initial)
        let newer = ActivityJournalEntry(note: "Took the wooden bridge")
        let merged = try newerState.finish(result, sent: initial, local: newer)
        #expect(merged == ActivityJournalEntry(note: "Left early\n\nTook the wooden bridge\n\nStopped for water", tags: ["Water"]))
        #expect(newerState.pending)
    }

    @Test func retriesPreserveMutationIdentityAndClearPayloadAcrossCoding() throws {
        let mutation = ActivityJournalMutation(baseRevision: 3, entry: .init())
        let state = ActivityJournalSyncState(pending: true, attempt: mutation)
        let restored = try JSONDecoder().decode(ActivityJournalSyncState.self, from: JSONEncoder().encode(state))
        #expect(restored.attempt == mutation)
        let payload = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(restored.attempt)) as? [String: Any])
        #expect(payload["baseRevision"] as? Int == 3)
        #expect(payload["mutationId"] as? String == mutation.mutationId.uuidString)
        #expect(payload["note"] as? String == "")
        #expect(payload["tags"] as? [String] == [])
    }
}
