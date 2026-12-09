import Foundation
import Testing
@testable import Outbound

struct WatchSessionIdentityTests {
    private func identity(_ origin: PlainstrideWorkoutOrigin) -> PlainstrideWorkoutIdentity {
        .init(activity: .running, isIndoor: true, origin: origin, canonicalStartDate: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @MainActor
    @Test func watchFirstWaitsForWatchUUIDAndRejectsUnrelatedOrReorderedMessages() throws {
        let coordinator = PhoneWorkoutSessionCoordinator()
        coordinator.sendHandshake()
        #expect(coordinator.currentSessionUUID == nil)
        let watchUUID = UUID()
        func receive(_ kind: PlainstrideWorkoutMessageKind, sequence: UInt64, uuid: UUID? = nil, identity: PlainstrideWorkoutIdentity? = nil) throws {
            coordinator.process([try PlainstrideWorkoutCodec.encode(.init(sessionUUID: uuid ?? watchUUID,
                sequenceNumber: sequence, originDevice: .appleWatch, kind: kind, identity: identity))])
        }
        // Neither telemetry nor controls may establish identity before the Watch's announcement.
        try receive(.pause, sequence: 50)
        #expect(coordinator.currentSessionUUID == nil)
        try receive(.sessionIdentity, sequence: 1, identity: identity(.appleWatch))
        #expect(coordinator.currentSessionUUID == watchUUID)
        #expect(coordinator.incomingWatchSession?.sessionUUID == watchUUID)
        #expect(coordinator.recordingMetadata()?.healthKitOwnership == .appleWatchPrimary)
        try receive(.resume, sequence: 2)
        try receive(.pause, sequence: 999, uuid: UUID())
        try receive(.pause, sequence: 1)
        #expect(coordinator.lifecycle == .active)
        try receive(.pause, sequence: 3)
        #expect(coordinator.lifecycle == .paused)
        coordinator.sendHandshake()
        #expect(coordinator.currentSessionUUID == watchUUID)
    }

    @MainActor
    @Test func phoneFirstKeepsExplicitUUIDAndIgnoresConflictingWatchIdentity() throws {
        let coordinator = PhoneWorkoutSessionCoordinator()
        let phoneUUID = UUID()
        coordinator.preparePhoneFirst(activityType: .running, isIndoor: true, sessionUUID: phoneUUID, startWatchApp: false)
        let unrelated = PlainstrideWorkoutMessage(sessionUUID: UUID(), sequenceNumber: 100,
            originDevice: .appleWatch, kind: .sessionIdentity, identity: identity(.appleWatch))
        coordinator.process([try PlainstrideWorkoutCodec.encode(unrelated)])
        #expect(coordinator.currentSessionUUID == phoneUUID)
        #expect(!coordinator.watchOwnsHealthKitPersistence)
        #expect(coordinator.incomingWatchSession == nil)
        let accepted = PlainstrideWorkoutMessage(sessionUUID: phoneUUID, sequenceNumber: 1,
            originDevice: .appleWatch, kind: .startReadiness, identity: identity(.iPhone), lifecycle: .active)
        coordinator.process([try PlainstrideWorkoutCodec.encode(accepted)])
        #expect(coordinator.currentSessionUUID == phoneUUID)
        #expect(coordinator.watchOwnsHealthKitPersistence)
        #expect(coordinator.lifecycle == .active)
    }

    @Test func onlyProvisionalPhoneLaunchedWatchAdoptsPhoneHandshake() {
        let message = PlainstrideWorkoutMessage(sessionUUID: UUID(), sequenceNumber: 1, originDevice: .iPhone,
            kind: .handshake, identity: identity(.iPhone))
        #expect(PlainstrideWorkoutHandshake.canAdoptPhoneIdentity(origin: .iPhone, lastRemoteSequence: 0, message: message))
        #expect(!PlainstrideWorkoutHandshake.canAdoptPhoneIdentity(origin: .appleWatch, lastRemoteSequence: 0, message: message))
        #expect(!PlainstrideWorkoutHandshake.canAdoptPhoneIdentity(origin: .iPhone, lastRemoteSequence: 1, message: message))
        let unannounced = PlainstrideWorkoutMessage(sessionUUID: UUID(), sequenceNumber: 1, originDevice: .iPhone, kind: .handshake)
        #expect(!PlainstrideWorkoutHandshake.canAdoptPhoneIdentity(origin: .iPhone, lastRemoteSequence: 0, message: unannounced))
    }
}
