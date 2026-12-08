import Foundation
import Testing
@testable import Outbound

@MainActor
struct OpenGroupRoomRestorationTests {
    private func room() -> ActivityEventDTO {
        .init(kind: "adhoc", capabilities: .init(canInvite: true, canClose: true, mapJoin: true, directInvite: true),
              id: "room", title: "Run together", startsAt: Date().addingTimeInterval(-60),
              endsAt: Date().addingTimeInterval(3600), locationName: nil, paceNote: nil, group: nil,
              creator: .init(id: "host", displayName: "Host", avatarUrl: nil), groups: [], compatibility: nil,
              currentUserGoing: true, status: "active")
    }

    @Test func restoresOnlyJoinedOpenUnfinishedDirectRooms() {
        let eligible = room()
        #expect(LiveGroupStore.canRestoreRoom(eligible))
        #expect(!LiveGroupStore.canRestoreRoom(eligible, completed: true))
        var event = eligible
        event.currentUserGoing = false
        #expect(!LiveGroupStore.canRestoreRoom(event))
        event = eligible; event.currentUserOutcome = "finished"
        #expect(!LiveGroupStore.canRestoreRoom(event))
        event = eligible; event.closedAt = Date()
        #expect(!LiveGroupStore.canRestoreRoom(event))
        for status in ["completed", "cancelled", "reconciling"] {
            event = eligible; event.status = status
            #expect(!LiveGroupStore.canRestoreRoom(event))
        }
        event = eligible; event.endsAt = Date().addingTimeInterval(-1)
        #expect(!LiveGroupStore.canRestoreRoom(event))
        event = eligible; event.endsAt = nil
        #expect(!LiveGroupStore.canRestoreRoom(event))
        event = eligible; event.kind = "scheduled"
        #expect(!LiveGroupStore.canRestoreRoom(event))
        event = eligible; event.capabilities = nil
        #expect(!LiveGroupStore.canRestoreRoom(event))
    }
}
