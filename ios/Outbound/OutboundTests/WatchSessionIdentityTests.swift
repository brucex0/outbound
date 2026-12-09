import Foundation
import HealthKit
import Testing
@testable import Outbound

@Suite(.serialized)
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
    @Test func tooShortWatchAcknowledgementFinishesNormallyAndRestoresPhoneHealthWriteBack() throws {
        let coordinator = PhoneWorkoutSessionCoordinator()
        let uuid = UUID()
        func receive(_ message: PlainstrideWorkoutMessage) throws {
            coordinator.process([try PlainstrideWorkoutCodec.encode(message)])
        }
        try receive(.init(sessionUUID: uuid, sequenceNumber: 1, originDevice: .appleWatch,
                          kind: .sessionIdentity, identity: identity(.appleWatch)))
        #expect(coordinator.watchOwnsHealthKitPersistence)
        try receive(.init(sessionUUID: uuid, sequenceNumber: 2, originDevice: .appleWatch,
                          kind: .savedWorkout, lifecycle: .finished, errorCategory: "too_short"))
        #expect(coordinator.lifecycle == .finished)
        #expect(!coordinator.watchOwnsHealthKitPersistence)
        #expect(coordinator.savedWorkoutExternalReference == nil)
        #expect(coordinator.recordingMetadata()?.healthKitOwnership == .phoneWriteBack)
        coordinator.clearCompletedSession()
        #expect(coordinator.currentSessionUUID == nil)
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

    @MainActor
    @Test func overlappingStartAdoptsInPlacePreservingSamplesAndJournal() async throws {
        ActiveSessionJournal.clear(reason: .discarded)
        let coordinator = PhoneWorkoutSessionCoordinator()
        let recorder = ActivityRecorder(locationManager: LocationManager())
        coordinator.bind(recorder: recorder)
        defer { _ = recorder.finish(); ActiveSessionJournal.clear(reason: .discarded) }
        coordinator.preparePhoneFirst(activityType: .running, isIndoor: false, companionType: .dog, startWatchApp: false)
        let provisional = try #require(coordinator.currentSessionUUID)
        recorder.seedLiveRunForUITest(elapsedSeconds: 10)
        recorder.updateRecordingSessionMetadata(try #require(coordinator.recordingMetadata()))
        recorder.updateLiveGroupRecoveryContext(sessionID: "overlap-group")
        recorder.attachActivityEvent(.init(id: "overlap-event", title: "Synthetic group", role: "runner",
            attendanceMode: nil, organizerName: "Fixture"))
        let priorPoints = recorder.locationManager.trackPoints
        let priorDistance = recorder.distanceMeters
        let watchID = UUID()
        let start = Date().addingTimeInterval(-20)
        let watchIdentity = PlainstrideWorkoutIdentity(activity: .running, isIndoor: false,
            origin: .appleWatch, canonicalStartDate: start)
        try receive(coordinator, uuid: watchID, sequence: 1, identity: watchIdentity, lifecycle: .paused)
        #expect(coordinator.currentSessionUUID == watchID)
        #expect(coordinator.incomingWatchSession == nil)
        #expect(recorder.state == .paused)
        #expect(recorder.recordingSessionMetadata?.sessionUUID == watchID)
        #expect(recorder.recordingSessionMetadata?.preservesPhoneRoute == true)
        #expect(recorder.distanceMeters == priorDistance)
        #expect(recorder.locationManager.trackPoints == priorPoints)
        #expect(recorder.heartRate == 152)
        let journal = try #require(ActiveSessionJournal.load())
        #expect(journal.sessionMetadata?.sessionUUID == watchID)
        #expect(journal.startedAt == start)
        #expect(journal.liveGroupSessionID == "overlap-group")
        #expect(journal.activityEvent?.id == "overlap-event")
        // A delayed provisional echo and a second independent Watch start cannot steal it.
        try receive(coordinator, uuid: provisional, sequence: 99, identity: identity(.iPhone), lifecycle: .active)
        try receive(coordinator, uuid: UUID(), sequence: 100, identity: watchIdentity, lifecycle: .active)
        #expect(coordinator.currentSessionUUID == watchID)
        #expect(recorder.state == .paused)
        let store = ActivityStore(healthDetailsLoader: { _ in .empty })
        await store.activateAccount()
        coordinator.bind(activityStore: store)
        let before = store.activities.count
        _ = recorder.finish()
        // An acknowledgement after the real phone finish belongs to its review;
        // it must not take the pre-start auto-save path and create a second row.
        coordinator.process([try PlainstrideWorkoutCodec.encode(.init(sessionUUID: watchID, sequenceNumber: 2,
            originDevice: .appleWatch, kind: .savedWorkout,
            finalMetrics: .init(averageBPM: 152, maximumBPM: 170, timeInZones: [], elapsedTime: 20,
                distanceMeters: priorDistance, activeEnergyKilocalories: 100), lifecycle: .finished,
            externalWorkoutReference: UUID().uuidString))])
        for _ in 0..<10 { await Task.yield() }
        #expect(!coordinator.watchFinishedBeforePhoneStart)
        #expect(store.activities.count == before)
    }

    @MainActor
    @Test func countdownAdoptionWaitsForPhoneIntentAndGroupStart() throws {
        ActiveSessionJournal.clear(reason: .discarded)
        let coordinator = PhoneWorkoutSessionCoordinator()
        let recorder = ActivityRecorder(locationManager: LocationManager())
        coordinator.bind(recorder: recorder)
        defer { _ = recorder.finish(); ActiveSessionJournal.clear(reason: .discarded) }
        coordinator.preparePhoneFirst(activityType: .running, isIndoor: true, startWatchApp: false)
        let watchID = UUID()
        let start = Date().addingTimeInterval(-5)
        let watchIdentity = PlainstrideWorkoutIdentity(activity: .running, isIndoor: true,
            origin: .appleWatch, canonicalStartDate: start)
        // The first identity can precede readiness; it cannot claim a pending phone launch yet.
        coordinator.process([try PlainstrideWorkoutCodec.encode(.init(sessionUUID: watchID, sequenceNumber: 1,
            originDevice: .appleWatch, kind: .sessionIdentity, identity: watchIdentity))])
        #expect(coordinator.currentSessionUUID != watchID)
        coordinator.process([try PlainstrideWorkoutCodec.encode(.init(sessionUUID: watchID, sequenceNumber: 2,
            originDevice: .appleWatch, kind: .startReadiness, identity: watchIdentity, lifecycle: .paused))])
        #expect(recorder.state == .idle)
        #expect(coordinator.incomingWatchSession == nil)
        let prescription = SessionWorkoutRecoverySnapshot(SessionIntent.freestyleRun)
        recorder.start(activityType: .running, isIndoor: true, canonicalStartDate: coordinator.canonicalStartDate,
            sessionMetadata: coordinator.recordingMetadata(), workoutSnapshot: prescription, liveGroupSessionID: "countdown-group")
        coordinator.markPhoneRecorderStarted()
        let journal = try #require(ActiveSessionJournal.load())
        #expect(journal.sessionMetadata?.sessionUUID == watchID)
        #expect(journal.startedAt == start)
        #expect(journal.workoutSnapshot != nil)
        #expect(journal.liveGroupSessionID == "countdown-group")
        #expect(recorder.state == .paused)
    }

    @MainActor
    @Test func watchFinishingDuringPhoneCountdownCannotStartRecorder() throws {
        ActiveSessionJournal.clear(reason: .discarded)
        let coordinator = PhoneWorkoutSessionCoordinator()
        let recorder = ActivityRecorder(locationManager: LocationManager())
        coordinator.bind(recorder: recorder)
        defer { ActiveSessionJournal.clear(reason: .discarded) }
        coordinator.preparePhoneFirst(activityType: .running, isIndoor: true, startWatchApp: false)
        let watchID = UUID()
        try receive(coordinator, uuid: watchID, sequence: 1,
            identity: .init(activity: .running, isIndoor: true, origin: .appleWatch,
                canonicalStartDate: Date().addingTimeInterval(-5)), lifecycle: .active)
        #expect(!coordinator.watchFinishedBeforePhoneStart)
        coordinator.process([try PlainstrideWorkoutCodec.encode(.init(sessionUUID: watchID, sequenceNumber: 2,
            originDevice: .appleWatch, kind: .finishRequest))])
        #expect(coordinator.watchFinishedBeforePhoneStart)
        #expect(recorder.state == .idle)
        #expect(coordinator.incomingWatchSession == nil)
        coordinator.process([try PlainstrideWorkoutCodec.encode(.init(sessionUUID: watchID, sequenceNumber: 3,
            originDevice: .appleWatch, kind: .savedWorkout, lifecycle: .finished,
            externalWorkoutReference: UUID().uuidString))])
        #expect(coordinator.watchFinishedBeforePhoneStart)
        #expect(recorder.state == .idle)
        // With no phone review and no bound store/save callback, a later fresh
        // Watch start still retires the terminal countdown identity.
        let nextID = UUID()
        try receive(coordinator, uuid: nextID, sequence: 1,
            identity: .init(activity: .running, isIndoor: false, origin: .appleWatch,
                canonicalStartDate: Date()), lifecycle: .active)
        #expect(coordinator.currentSessionUUID == nextID)
        #expect(recorder.state == .active)
        _ = recorder.finish()
    }

    @MainActor
    @Test func incompatibleOrStaleWatchLaunchCannotReplacePhone() throws {
        for variant in ["sport", "indoor", "old", "future", "finished", "missing_start", "confirmed"] {
            let coordinator = PhoneWorkoutSessionCoordinator()
            coordinator.preparePhoneFirst(activityType: .running, isIndoor: true, startWatchApp: false)
            let phoneID = try #require(coordinator.currentSessionUUID)
            if variant == "confirmed" {
                try receive(coordinator, uuid: phoneID, sequence: 1,
                    identity: identity(.iPhone), lifecycle: .active)
            }
            let watchIdentity = PlainstrideWorkoutIdentity(activity: variant == "sport" ? .cycling : .running,
                isIndoor: variant != "indoor", origin: .appleWatch,
                canonicalStartDate: variant == "missing_start" ? nil : Date().addingTimeInterval(variant == "old" ? -60 : variant == "future" ? 10 : -5))
            try receive(coordinator, uuid: UUID(), sequence: 99, identity: watchIdentity,
                lifecycle: variant == "finished" ? .finished : .active)
            #expect(coordinator.currentSessionUUID == phoneID)
            #expect(coordinator.incomingWatchSession == nil)
        }
    }

    @MainActor
    @Test func adoptedRouteSurvivesConfirmedHealthEnrichmentAndMetadataCopies() throws {
        ActiveSessionJournal.clear(reason: .discarded)
        let recorder = ActivityRecorder(locationManager: LocationManager())
        defer { _ = recorder.finish(); ActiveSessionJournal.clear(reason: .discarded) }
        recorder.seedLiveRunForUITest(elapsedSeconds: 10)
        let route = SavedRoute.original(from: [recorder.locationManager.trackPoints])
        let metadata = ActivityRecordingSessionMetadata(sessionUUID: UUID(), origin: .appleWatch,
            recordingDevice: .appleWatch, healthKitOwnership: .appleWatchPrimary,
            healthKitWorkoutExternalReference: nil, preservesPhoneRoute: true)
        let now = Date()
        let saved = SavedActivity(id: UUID(), title: "Overlap route", guideNudge: "", reflection: nil,
            createdAt: now, startedAt: now.addingTimeInterval(-20), endedAt: now, durationSecs: 20,
            distanceM: 1000, avgPace: nil, recordingSession: metadata, route: route, photos: [], sync: nil)
        let reference = UUID().uuidString
        let enriched = saved.withHealthKitWorkoutReference(reference)
            .withImportedHealth(health: nil, energy: 100, route: SavedRoute(points: Array(route.points.reversed())), distance: 2000)
        #expect(enriched.route == route)
        #expect(enriched.distanceM == 1000)
        #expect(enriched.energyKilocalories == 100)
        #expect(enriched.recordingSession?.preservesPhoneRoute == true)
        #expect(enriched.recordingSession?.healthKitWorkoutExternalReference == reference)
        let decoded = try JSONDecoder().decode(ActivityRecordingSessionMetadata.self,
            from: JSONEncoder().encode(try #require(enriched.recordingSession)))
        #expect(decoded.preservesPhoneRoute == true)
    }

    @MainActor
    private func receive(_ coordinator: PhoneWorkoutSessionCoordinator, uuid: UUID, sequence: UInt64,
                         identity: PlainstrideWorkoutIdentity, lifecycle: PlainstrideWorkoutLifecycle) throws {
        coordinator.process([try PlainstrideWorkoutCodec.encode(.init(sessionUUID: uuid, sequenceNumber: sequence,
            originDevice: .appleWatch, kind: .sessionIdentity, identity: identity, lifecycle: lifecycle))])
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
