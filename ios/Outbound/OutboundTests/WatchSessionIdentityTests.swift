import Foundation
import HealthKit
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

    @MainActor
    @Test func completedReviewReleasesIdentityAndKeepsRecorderForNextWatchRun() throws {
        let coordinator = PhoneWorkoutSessionCoordinator()
        let recorder = ActivityRecorder(locationManager: LocationManager())
        coordinator.bind(recorder: recorder)
        defer {
            if recorder.state != .idle { _ = recorder.finish() }
            ActiveSessionJournal.clear(reason: .discarded)
        }
        let firstUUID = UUID()
        let secondUUID = UUID()
        func receive(_ kind: PlainstrideWorkoutMessageKind, uuid: UUID, sequence: UInt64,
                     lifecycle: PlainstrideWorkoutLifecycle? = nil, reference: String? = nil) throws {
            coordinator.process([try PlainstrideWorkoutCodec.encode(.init(
                sessionUUID: uuid, sequenceNumber: sequence, originDevice: .appleWatch, kind: kind,
                identity: kind == .sessionIdentity ? identity(.appleWatch) : nil,
                lifecycle: lifecycle, externalWorkoutReference: reference))])
        }
        try receive(.sessionIdentity, uuid: firstUUID, sequence: 1, lifecycle: .active)
        #expect(recorder.state == .active)
        let firstMetadata = recorder.recordingSessionMetadata
        try receive(.finishRequest, uuid: firstUUID, sequence: 2)
        _ = recorder.finish()
        // Rebinding or a duplicate identity during review cannot restart the old run.
        coordinator.bind(recorder: recorder)
        try receive(.resume, uuid: firstUUID, sequence: 3)
        try receive(.pause, uuid: firstUUID, sequence: 4)
        try receive(.lifecycleState, uuid: firstUUID, sequence: 5, lifecycle: .active)
        try receive(.lifecycleState, uuid: firstUUID, sequence: 6, lifecycle: .paused)
        try receive(.sessionIdentity, uuid: firstUUID, sequence: 7, lifecycle: .active)
        #expect(recorder.state == .idle)
        #expect(coordinator.lifecycle == .finishing)
        coordinator.clearCompletedSession()
        #expect(coordinator.currentSessionUUID == nil)
        #expect(coordinator.incomingWatchSession == nil)
        coordinator.bind(recorder: recorder)
        #expect(coordinator.currentSessionUUID == nil)
        // Old identity and controls cannot establish or poison the next run.
        try receive(.sessionIdentity, uuid: firstUUID, sequence: 99, lifecycle: .active)
        try receive(.pause, uuid: firstUUID, sequence: 100)
        #expect(coordinator.currentSessionUUID == nil)
        try receive(.sessionIdentity, uuid: secondUUID, sequence: 1, lifecycle: .active)
        #expect(coordinator.currentSessionUUID == secondUUID)
        #expect(coordinator.incomingWatchSession?.sessionUUID == secondUUID)
        #expect(recorder.state == .active)
        #expect(recorder.recordingSessionMetadata?.sessionUUID == secondUUID)
        let finishToken = coordinator.finishRequestToken
        let reference = UUID().uuidString
        try receive(.savedWorkout, uuid: firstUUID, sequence: 8, lifecycle: .finished, reference: reference)
        #expect(coordinator.hasConfirmedWatchHealthSave(for: firstMetadata))
        #expect(coordinator.savedWorkoutExternalReference == nil)
        #expect(coordinator.currentSessionUUID == secondUUID)
        #expect(coordinator.lifecycle == .active)
        #expect(coordinator.finishRequestToken == finishToken)
        #expect(recorder.state == .active)
        #expect(recorder.recordingSessionMetadata?.sessionUUID == secondUUID)
        // A reordered failure must not erase the prior successful acknowledgement.
        try receive(.savedWorkout, uuid: firstUUID, sequence: 7, lifecycle: .failed)
        #expect(coordinator.hasConfirmedWatchHealthSave(for: firstMetadata))
    }

    @MainActor
    @Test func clearedConfirmedOrFailedWatchSessionCannotReplay() throws {
        for didSave in [true, false] {
            let coordinator = PhoneWorkoutSessionCoordinator()
            let uuid = UUID()
            func receive(_ kind: PlainstrideWorkoutMessageKind, sequence: UInt64) throws {
                coordinator.process([try PlainstrideWorkoutCodec.encode(.init(
                    sessionUUID: uuid, sequenceNumber: sequence, originDevice: .appleWatch, kind: kind,
                    identity: kind == .sessionIdentity ? identity(.appleWatch) : nil,
                    lifecycle: kind == .savedWorkout ? (didSave ? .finished : .failed) : .active,
                    externalWorkoutReference: kind == .savedWorkout && didSave ? UUID().uuidString : nil))])
            }
            try receive(.sessionIdentity, sequence: 1)
            try receive(.savedWorkout, sequence: 2)
            let stateBeforeLateEnd = coordinator.lifecycle
            coordinator.process([try PlainstrideWorkoutCodec.encode(.init(
                sessionUUID: uuid, sequenceNumber: 3, originDevice: .appleWatch,
                kind: .lifecycleState, lifecycle: .finishing))])
            #expect(coordinator.lifecycle == stateBeforeLateEnd)
            coordinator.clearCompletedSession()
            try receive(.sessionIdentity, sequence: 4)
            #expect(coordinator.currentSessionUUID == nil)
            #expect(coordinator.incomingWatchSession == nil)
        }
    }

    @MainActor
    @Test func normalWatchFinishDoesNotReportConnectionFailure() throws {
        let cases: [(PlainstrideWorkoutLifecycle, HKWorkoutSessionState, Bool)] = [
            (.active, .running, true), (.paused, .paused, true),
            // Native teardown can precede the phone's queued lifecycle message.
            (.active, .ended, false), (.active, .stopped, false),
            (.paused, .ended, false), (.paused, .stopped, false),
            (.finishing, .running, false), (.finished, .running, false), (.failed, .running, false)
        ]
        for (lifecycle, nativeState, shouldWarn) in cases {
            for operation in ["mirror_failure", "mirror_disconnect"] {
                let coordinator = PhoneWorkoutSessionCoordinator()
                coordinator.process([try PlainstrideWorkoutCodec.encode(.init(
                    sessionUUID: UUID(), sequenceNumber: 1, originDevice: .appleWatch,
                    kind: .sessionIdentity, identity: identity(.appleWatch), lifecycle: lifecycle))])
                coordinator.handleMirrorDisconnection(nativeState: nativeState,
                    error: operation == "mirror_failure" ? NSError(domain: HKError.errorDomain, code: 100) : nil,
                    operation: operation)
                #expect((coordinator.connection == .disconnected) == shouldWarn)
                #expect((coordinator.toastMessage != nil) == shouldWarn)
                #expect(coordinator.lifecycle == lifecycle)
            }
        }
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
