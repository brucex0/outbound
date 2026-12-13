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
    @Test func publishingRequiresTheRecordingEventToMatchTheMap() {
        #expect(!LiveGroupStore.canPublish(recordingEventID: nil, mapEventID: "event-a"))
        #expect(!LiveGroupStore.canPublish(recordingEventID: "event-b", mapEventID: "event-a"))
        #expect(LiveGroupStore.canPublish(recordingEventID: "event-a", mapEventID: "event-a"))
    }

    @Test func sanitizedMembershipClearsCachedGPSAndRetainsRoster() throws {
        let store = LiveGroupStore()
        store.reconcileParticipants([person()])
        let response = LiveGroupSessionResponse(locationAuthorizationVersion: 1, id: "session", activityEventId: "event", status: "active",
            title: nil, sport: nil, creatorUserId: "owner", currentUserId: "me",
            startedAt: Date(), expiresAt: Date().addingTimeInterval(3600), endedAt: nil,
            activityEventKind: "scheduled", eventClosedAt: nil,
            capabilities: .init(canInvite: false, canClose: false, mapJoin: true, directInvite: false),
            participants: [LiveGroupParticipantResponse(id: "participant", userId: "runner", displayName: "Runner",
                status: "active", joinedAt: Date(), leftAt: nil, lastLocationAt: nil,
                lastLocation: nil, lastActivitySnapshot: nil)])
        store.apply(response)
        #expect(store.participants.count == 1)
        #expect(store.participants.first?.displayName == "Runner")
        #expect(store.participants.first?.coordinate == nil)
        #expect(store.participants.first?.distanceM == nil)
        #expect(store.visibleParticipants.isEmpty)
        #expect(!store.isSharing)
    }

    @Test func cachedGPSExpiresAfterThirtySecondsWithoutAnAuthorizedSnapshot() {
        let store = LiveGroupStore()
        let now = ContinuousClock.now
        store.reconcileParticipants([person()])
        store.recordAuthorizedSnapshot(now: now)
        store.expireAuthorizedSnapshot(now: now.advanced(by: .seconds(29)))
        #expect(store.participants.first?.coordinate != nil)
        store.expireAuthorizedSnapshot(now: now.advanced(by: .seconds(30)))
        #expect(store.participants.count == 1)
        #expect(store.participants.first?.displayName == "Runner")
        #expect(store.participants.first?.coordinate == nil)
        #expect(store.participants.first?.lastLocationAt == nil)
        #expect(store.participants.first?.distanceM == nil)
    }

    @Test func snapshotsWithoutTheAuthorizationContractFailClosed() {
        let store = LiveGroupStore()
        let now = Date()
        for version in [nil, 0, 2] as [Int?] {
            store.reconcileParticipants([person()])
            store.apply(.init(locationAuthorizationVersion: version,
                id: "session", activityEventId: "event", status: "active", title: nil, sport: nil,
                creatorUserId: "owner", currentUserId: "me", startedAt: now,
                expiresAt: now.addingTimeInterval(3600), endedAt: nil, activityEventKind: "scheduled",
                eventClosedAt: nil, capabilities: .init(canInvite: false, canClose: false, mapJoin: true, directInvite: false),
                participants: [.init(id: "peer", userId: "peer", displayName: "Peer", status: "active",
                    joinedAt: now, leftAt: nil, lastLocationAt: now,
                    lastLocation: .init(latitude: 47, longitude: -122, altitudeM: nil, accuracyM: 5),
                    lastActivitySnapshot: nil)]))
            #expect(store.visibleParticipants.isEmpty)
            #expect(store.participants.first?.displayName == "Peer")
            #expect(store.participants.first?.coordinate == nil)
            #expect(!store.isSharing)
        }
    }

}
