import Combine
import CoreLocation
import Foundation
import Testing
@testable import Outbound

@MainActor
struct LiveGroupParticipantObservationTests {
    private func person(latitude: Double = 47.61, age: Double = 0, distance: Double = 100,
                        pace: Double = 400, accuracy: Double = 8, status: String = "active",
                        name: String = "Runner", id: String = "participant") -> LiveGroupParticipant {
        .init(id: id, userId: "runner", displayName: name, status: status,
              joinedAt: Date(timeIntervalSince1970: 100), leftAt: status == "left" ? Date(timeIntervalSince1970: 200) : nil,
              lastLocationAt: Date(timeIntervalSince1970: 1000 + age),
              coordinate: .init(latitude: latitude, longitude: -122.33),
              distanceM: distance, paceSecondsPerKM: pace, isCurrentUser: false, accuracyMeters: accuracy)
    }

    @Test func telemetryNotifiesParticipantUIWithoutInvalidatingRoomPresentation() {
        let store = LiveGroupStore()
        store.reconcileParticipants([person()])
        var roomChanges = 0
        var participantChanges = 0
        let room = store.objectWillChange.sink { roomChanges += 1 }
        let participants = store.participantState.objectWillChange.sink { participantChanges += 1 }
        defer { room.cancel(); participants.cancel() }
        let moved = person(latitude: 47.62, age: 1, distance: 150, pace: 390, accuracy: 12)
        store.reconcileParticipants([moved])
        #expect(store.participants == [moved])
        #expect(roomChanges == 0)
        #expect(participantChanges == 1)
        store.reconcileParticipants([moved])
        #expect(roomChanges == 0)
        #expect(participantChanges == 1, "An equal checkpoint is quiet for both observation scopes")
    }

    @Test func membershipAndStatusStillNotifyRoomConsumers() {
        let store = LiveGroupStore()
        store.reconcileParticipants([person()])
        var roomChanges = 0
        let observation = store.objectWillChange.sink { roomChanges += 1 }
        defer { observation.cancel() }
        store.reconcileParticipants([person(status: "stale")])
        #expect(roomChanges == 1)
        store.reconcileParticipants([person(status: "left")])
        #expect(roomChanges == 2)
        store.reconcileParticipants([person(name: "Updated name", id: "new-participation")])
        #expect(roomChanges == 3)
        store.reconcileParticipants([])
        #expect(roomChanges == 4)
    }
}
