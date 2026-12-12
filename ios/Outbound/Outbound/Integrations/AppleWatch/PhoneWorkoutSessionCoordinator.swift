import Combine
import Foundation
import HealthKit

struct WatchInitiatedSession: Equatable {
    let sessionUUID: UUID
    let identity: PlainstrideWorkoutIdentity
}

@MainActor
final class PhoneWorkoutSessionCoordinator: NSObject, ObservableObject {
    static let shared = PhoneWorkoutSessionCoordinator()
    static let preparationTimeout: TimeInterval = 6

    @Published private(set) var connection: PlainstrideWorkoutConnection = .unavailable
    @Published private(set) var lifecycle: PlainstrideWorkoutLifecycle = .ready
    @Published private(set) var origin: PlainstrideWorkoutOrigin?
    @Published private(set) var latestMetrics: PlainstrideLiveMetrics?
    @Published private(set) var finalMetrics: PlainstrideFinalWorkoutMetrics?
    @Published private(set) var isWatchAvailable = false
    @Published private(set) var currentSessionUUID: UUID?
    @Published private(set) var watchOwnsHealthKitPersistence = false
    @Published private(set) var savedWorkoutExternalReference: String?
    @Published private(set) var incomingWatchSession: WatchInitiatedSession?
    @Published private(set) var finishRequestToken = 0
    @Published private(set) var toastMessage: String?

    private let healthStore = HKHealthStore()
    private weak var recorder: ActivityRecorder?
    private weak var activityStore: ActivityStore?
    private var mirroredSession: HKWorkoutSession?
    private let retiredMirroredTransports = NSHashTable<HKWorkoutSession>.weakObjects()

    private var isCompletingSession: Bool {
        [.finishing, .finished, .failed].contains(lifecycle)
    }
    private var pendingIdentity: PlainstrideWorkoutIdentity?
    // Only an explicitly initiated, still-unconfirmed phone launch may reconcile
    // the short Watch-first/phone-Start race. Recovery never creates this token.
    private struct PhoneLaunchAttempt {
        let sessionUUID: UUID
        let requestedAt: Date
        let activity: PlainstrideWorkoutActivity
        let isIndoor: Bool
        let companionType: String?
    }
    private var phoneLaunchAttempt: PhoneLaunchAttempt?
    private var adoptedPhoneLaunch = false
    // Retain the countdown cancellation signal across asynchronous save/retirement
    // until another explicit phone launch; SwiftUI may observe finish later.
    private var endedPhoneCountdown = false
    private var reportedConflictingWatchSessions: Set<UUID> = []
    static let overlappingLaunchWindow: TimeInterval = 30
    private var awaitingMirroredIdentity = false
    private var mirroredConnectionIsReconnection = false
    private var nextSequence: UInt64 = 0
    private var lastRemoteSequence: UInt64 = 0
    private var preparationTimeoutTask: Task<Void, Never>?
    private var analyticsManager: AnalyticsManager?
    private var receivedFirstHeartRate = false
    private var hasTrackedConnectionAttempt = false
    private var hasTrackedWorkoutOrigin = false
    private var installedHandler = false
    private var pendingWatchAutoSave: PendingWatchAutoSave?
    // Completed phone reviews must release the live UUID immediately. Retain only
    // exact-session save acknowledgements; old controls/metrics cannot reach a new run.
    private struct CompletedWatchSession {
        var lastSequence: UInt64
        var externalReference: String?
        var transport: HKWorkoutSession?
    }
    private var completedWatchSessions: [UUID: CompletedWatchSession] = [:]

    private struct PendingWatchAutoSave {
        let sessionUUID: UUID
        let identity: PlainstrideWorkoutIdentity
        let finalMetrics: PlainstrideFinalWorkoutMetrics
        let externalReference: String?
    }

    override init() {
        super.init()
    }

    var canonicalStartDate: Date? { pendingIdentity?.canonicalStartDate }
    private var adoptedLaunchHasNotRecorded: Bool {
        adoptedPhoneLaunch && recorder?.state == .idle && recorder?.recordingSessionMetadata?.sessionUUID != currentSessionUUID
    }
    var watchFinishedBeforePhoneStart: Bool { endedPhoneCountdown && recorder?.state == .idle }

    func recordingMetadata(externalReference: String? = nil) -> ActivityRecordingSessionMetadata? {
        guard let sessionUUID = currentSessionUUID else { return nil }
        let sessionOrigin: ActivityRecordingSessionMetadata.Origin = origin == .appleWatch ? .appleWatch : .iPhone
        return ActivityRecordingSessionMetadata(
            sessionUUID: sessionUUID,
            origin: sessionOrigin,
            recordingDevice: watchOwnsHealthKitPersistence ? .appleWatch : .phoneOnly,
            healthKitOwnership: watchOwnsHealthKitPersistence ? .appleWatchPrimary : .phoneWriteBack,
            healthKitWorkoutExternalReference: externalReference ?? savedWorkoutExternalReference,
            preservesPhoneRoute: adoptedPhoneLaunch ? true :
                (recorder?.recordingSessionMetadata?.sessionUUID == sessionUUID ? recorder?.recordingSessionMetadata?.preservesPhoneRoute : nil)
        )
    }

    /// References come only from a successful Watch save acknowledgement or an
    /// exact session-UUID Health import, never from sport/time overlap guesses.
    func hasConfirmedWatchHealthSave(for metadata: ActivityRecordingSessionMetadata?) -> Bool {
        guard let metadata else { return false }
        if metadata.healthKitOwnership == .appleWatchPrimary,
           let reference = metadata.healthKitWorkoutExternalReference,
           UUID(uuidString: reference) != nil {
            return true
        }
        // Include an acknowledgement that arrived after the local activity save.
        let reference = currentSessionUUID == metadata.sessionUUID
            ? savedWorkoutExternalReference
            : completedWatchSessions[metadata.sessionUUID]?.externalReference
        return reference.flatMap(UUID.init(uuidString:)) != nil
    }

    func configureAnalytics(_ manager: AnalyticsManager) {
        analyticsManager = manager
    }

    /// Install during UIApplication launch. HealthKit may invoke this on a background queue
    /// and may repeat it while recovering the same mirrored workout.
    func installMirroringHandler() {
        guard !installedHandler else { return }
        installedHandler = true
        healthStore.workoutSessionMirroringStartHandler = { session in
            Task { @MainActor in
                PhoneWorkoutSessionCoordinator.shared.acceptMirroredSession(session)
            }
        }
    }

    func bind(recorder: ActivityRecorder) {
        self.recorder = recorder
        if currentSessionUUID == nil,
           let metadata = recorder.recordingSessionMetadata,
           metadata.healthKitOwnership == .appleWatchPrimary,
           completedWatchSessions[metadata.sessionUUID] == nil {
            currentSessionUUID = metadata.sessionUUID
            origin = metadata.origin == .appleWatch ? .appleWatch : .iPhone
            watchOwnsHealthKitPersistence = true
            adoptedPhoneLaunch = metadata.preservesPhoneRoute == true
            lifecycle = recorder.recoveredWatchLifecycle ?? .recovering
            lastRemoteSequence = recorder.recoveredWatchMessageSequence ?? 0
            connection = .connecting
        }
        guard let incomingWatchSession,
              recorder.state == .idle else { return }
        startPhoneRecorder(for: incomingWatchSession)
    }

    func bind(activityStore: ActivityStore) {
        self.activityStore = activityStore
        flushPendingWatchAutoSave()
    }

    private func flushPendingWatchAutoSave() {
        guard let pendingWatchAutoSave else { return }
        Task { @MainActor in
            let saved = await activityStore?.saveWatchWorkoutIfNeeded(
                sessionUUID: pendingWatchAutoSave.sessionUUID,
                identity: pendingWatchAutoSave.identity,
                finalMetrics: pendingWatchAutoSave.finalMetrics,
                externalReference: pendingWatchAutoSave.externalReference
            )
            if saved != nil {
                if self.pendingWatchAutoSave?.sessionUUID == pendingWatchAutoSave.sessionUUID {
                    self.pendingWatchAutoSave = nil
                }
                if self.currentSessionUUID == pendingWatchAutoSave.sessionUUID, self.adoptedLaunchHasNotRecorded {
                    self.clearCompletedSession()
                }
            }
        }
    }

    func preparePhoneFirst(
        activityType: ActivityType,
        isIndoor: Bool,
        companionType: ActivityCompanionType? = nil,
        sessionUUID: UUID = UUID(),
        startWatchApp: Bool = true
    ) {
        resetForNewSession(sessionUUID: sessionUUID)
        phoneLaunchAttempt = PhoneLaunchAttempt(sessionUUID: sessionUUID, requestedAt: Date(),
            activity: PlainstrideWorkoutActivity(activityType), isIndoor: isIndoor,
            companionType: companionType?.rawValue)
        if !startWatchApp {
            pendingIdentity = nil
            connection = .unavailable
            origin = .iPhone
            lifecycle = .ready
            track(.watchWorkoutOrigin, [.sourceType: .string("iphone")])
            return
        }
        origin = .iPhone
        pendingIdentity = PlainstrideWorkoutIdentity(
            activity: PlainstrideWorkoutActivity(activityType),
            isIndoor: isIndoor,
            origin: .iPhone,
            canonicalStartDate: nil,
            companionType: companionType?.rawValue
        )
        lifecycle = .preparing
        connection = .connecting
        toastMessage = String(
            localized: "watch.connecting.toast",
            defaultValue: "Connecting to Apple Watch…"
        )
        track(.watchConnectionAttempted, [.sourceType: .string("iphone")])
        track(.watchWorkoutOrigin, [.sourceType: .string("iphone")])
        hasTrackedConnectionAttempt = true
        hasTrackedWorkoutOrigin = true

#if DEBUG && targetEnvironment(simulator)
        if let uiTestWatchMode {
            uiTestWatchLaunchCount += 1
            if uiTestWatchMode == "overlap" { return }
            if uiTestWatchMode == "timeout" {
                startPreparationTimeout()
            } else if uiTestWatchMode == "unavailable" {
                fallback(errorCategory: "watch_unavailable")
            } else {
                isWatchAvailable = true
                uiTestReceiveWatchMessage(.startReadiness, identity: pendingIdentity, lifecycle: .active)
                uiTestReceiveWatchMessage(.liveMetrics, metrics: Self.uiTestMetrics)
            }
            return
        }
#endif
        healthStore.startWatchApp(with: Self.configuration(activityType, isIndoor: isIndoor)) { success, error in
            Task { @MainActor in
                let coordinator = PhoneWorkoutSessionCoordinator.shared
                if success {
                    coordinator.isWatchAvailable = true
                    coordinator.startPreparationTimeout()
                } else {
                    coordinator.fallback(errorCategory: Self.errorCategory(error))
                }
            }
        }
    }

    func cancelPreparation() {
        preparationTimeoutTask?.cancel()
        preparationTimeoutTask = nil
        if mirroredSession != nil, !adoptedPhoneLaunch { requestFinish(source: "iphone") }
        resetTransientState()
    }

    func requestPause(autoTriggered: Bool = false, distanceGoalMeters: Double? = nil, source: String = "iphone") {
        guard lifecycle == .active || recorder?.state == .active else { return }
        send(kind: .pause)
        lifecycle = .paused
        recorder?.pause(autoTriggered: autoTriggered, distanceGoalMeters: distanceGoalMeters)
        track(.watchControlUsed, [.sourceType: .string(source), .control: .string("pause")])
    }

    func requestResume(source: String = "iphone") {
        guard lifecycle == .paused || recorder?.state == .paused else { return }
        send(kind: .resume)
        lifecycle = .active
        recorder?.resume()
        track(.watchControlUsed, [.sourceType: .string(source), .control: .string("resume")])
    }

    func requestFinish(source: String = "iphone") {
        guard lifecycle != .finishing, lifecycle != .finished else { return }
        lifecycle = .finishing
        send(kind: .finishRequest)
        track(.watchControlUsed, [.sourceType: .string(source), .control: .string("finish")])
    }

    func markPhoneRecorderStarted() {
        if lifecycle == .ready || lifecycle == .preparing { lifecycle = .active }
        // A paused Watch can be adopted during the phone countdown. Start all
        // phone intent/group bookkeeping normally, then mirror its pause state.
        if adoptedPhoneLaunch, lifecycle == .paused { recorder?.pause() }
    }

    func clearCompletedSession() {
        incomingWatchSession = nil
        let awaitingSave = watchOwnsHealthKitPersistence && savedWorkoutExternalReference == nil && lifecycle != .failed
        if let sessionUUID = currentSessionUUID {
            completedWatchSessions[sessionUUID] = CompletedWatchSession(
                lastSequence: lastRemoteSequence,
                externalReference: savedWorkoutExternalReference,
                transport: awaitingSave ? mirroredSession : nil
            )
        }
        let completedTransport = mirroredSession
        if let completedTransport { retiredMirroredTransports.add(completedTransport) }
        resetTransientState()
        // Keep the completed transport listening for a late save acknowledgement.
        // Its UUID is retired, so it can no longer establish or control a live run.
        if awaitingSave { completedTransport?.delegate = self }
    }

    private func acceptMirroredSession(_ session: HKWorkoutSession) {
        guard !retiredMirroredTransports.contains(session) else { return }
        if mirroredSession === session {
            sendHandshake()
            return
        }
        // Retire the previous no-review countdown before installing the new
        // transport. Clearing it on the new identity would detach/retire this
        // incoming mirror instead of the old completed mirror.
        if adoptedLaunchHasNotRecorded, isCompletingSession { clearCompletedSession() }
        let isReconnection = connection == .disconnected
        if !hasTrackedConnectionAttempt {
            track(.watchConnectionAttempted, [.sourceType: .string("apple_watch")])
            hasTrackedConnectionAttempt = true
        }
        mirroredSession?.delegate = nil
        mirroredSession = session
        session.delegate = self
        // A mirror transport alone does not establish workout identity or Health
        // ownership. Keep preparation/reconnect pending until a matching identity.
        awaitingMirroredIdentity = true
        mirroredConnectionIsReconnection = isReconnection
        isWatchAvailable = true
        connection = .connecting
        sendHandshake()
    }

    private func confirmMirroredIdentity() {
        preparationTimeoutTask?.cancel()
        preparationTimeoutTask = nil
        guard awaitingMirroredIdentity else { return }
        awaitingMirroredIdentity = false
        toastMessage = String(
            localized: mirroredConnectionIsReconnection ? "watch.reconnected.toast" : "watch.connected.toast",
            defaultValue: mirroredConnectionIsReconnection ? "Apple Watch reconnected." : "Heart rate connected."
        )
        // A Watch-first identity may arrive before or after the mirror callback.
        // Acknowledge only after adoption, without a handshake/identity echo loop.
        sendHandshake()
        track(.watchConnectionResult, [
            .sourceType: .string(origin?.rawValue ?? "apple_watch"),
            .result: .string("success")
        ])
        if mirroredConnectionIsReconnection {
            track(.watchReconnected, [
                .sourceType: .string(origin?.rawValue ?? "apple_watch"),
                .result: .string("success")
            ])
        }
    }

    func sendHandshake() {
        // Phone-first already owns its UUID. Watch-first must retain the Watch's
        // UUID; inventing one here causes both peers to reject each other forever.
        guard currentSessionUUID != nil, pendingIdentity != nil || watchOwnsHealthKitPersistence else { return }
        send(kind: .handshake, identity: pendingIdentity, connection: .connected)
    }

    func process(_ dataItems: [Data]) {
        for data in dataItems {
            guard let message = try? PlainstrideWorkoutCodec.decode(data),
                  message.originDevice == .appleWatch else { continue }

            if completedWatchSessions[message.sessionUUID] != nil {
                processCompletedSession(message)
                continue
            }

            // A Watch completed before the phone ever recorded. With no phone
            // review to release it, a subsequent validated Watch start retires
            // the old UUID even if its save acknowledgement was lost.
            if adoptedLaunchHasNotRecorded, isCompletingSession,
               message.sessionUUID != currentSessionUUID,
               [.sessionIdentity, .startReadiness].contains(message.kind),
               message.identity?.origin == .appleWatch,
               message.lifecycle == .active || message.lifecycle == .paused {
                clearCompletedSession()
            }
            if let currentSessionUUID, message.sessionUUID != currentSessionUUID {
                guard [.sessionIdentity, .startReadiness].contains(message.kind),
                      message.identity?.origin == .appleWatch else { continue }
                guard adoptOverlappingWatchLaunch(message) else {
                    reportConflictingWatchLaunch(message)
                    continue
                }
            }
            if currentSessionUUID == nil {
                guard [.sessionIdentity, .startReadiness].contains(message.kind),
                      message.identity?.origin == .appleWatch,
                      recorder == nil || recorder?.state == .idle else { continue }
                currentSessionUUID = message.sessionUUID
            }
            guard message.sessionUUID == currentSessionUUID,
                  message.sequenceNumber > lastRemoteSequence else { continue }
            lastRemoteSequence = message.sequenceNumber
            defer {
                recorder?.updateWatchRecoveryState(
                    lifecycle: lifecycle,
                    lastReceivedSequence: message.sequenceNumber
                )
            }

            switch message.kind {
            case .controlUsed:
                let allowed = ["lap", "auto_lap", "goal_reached", "zone_alert", "pace_alert", "repeat_last"]
                if let control = message.errorCategory, allowed.contains(control) {
                    track(.watchControlUsed, [.sourceType: .string("apple_watch"), .control: .string(control)])
                }

            case .sessionIdentity, .startReadiness:
                guard let identity = message.identity, !isCompletingSession else { continue }
                pendingIdentity = identity
                origin = identity.origin
                if !hasTrackedWorkoutOrigin {
                    track(.watchWorkoutOrigin, [.sourceType: .string(identity.origin.rawValue)])
                    hasTrackedWorkoutOrigin = true
                }
                watchOwnsHealthKitPersistence = true
                phoneLaunchAttempt = nil
                if let metadata = recordingMetadata() {
                    recorder?.updateRecordingSessionMetadata(metadata)
                }
                confirmMirroredIdentity()
                lifecycle = message.lifecycle ?? lifecycle
                connection = .connected
                if adoptedPhoneLaunch, lifecycle == .paused { recorder?.pause() }
                if identity.origin == .appleWatch, !adoptedPhoneLaunch,
                   let sessionUUID = currentSessionUUID {
                    let incoming = WatchInitiatedSession(sessionUUID: sessionUUID, identity: identity)
                    incomingWatchSession = incoming
                    startPhoneRecorder(for: incoming)
                }
            case .liveMetrics:
                guard let metrics = message.metrics else { continue }
                latestMetrics = metrics
                if let bpm = metrics.currentBPM, let sampledAt = metrics.sampledAt {
                    let accepted = recorder?.ingestHeartRate(
                        bpm: bpm,
                        sampledAt: sampledAt,
                        source: .appleWatch
                    ) ?? false
                    if accepted, !receivedFirstHeartRate {
                        receivedFirstHeartRate = true
                        track(.watchFirstLiveHeartRateReceived, [.sourceType: .string("apple_watch")])
                    }
                }
            case .pause:
                guard !isCompletingSession else { continue }
                lifecycle = .paused
                recorder?.pause()
                track(.watchControlUsed, [
                    .sourceType: .string("apple_watch"),
                    .control: .string("pause")
                ])
            case .resume:
                guard !isCompletingSession else { continue }
                lifecycle = .active
                recorder?.resume()
                track(.watchControlUsed, [
                    .sourceType: .string("apple_watch"),
                    .control: .string("resume")
                ])
            case .finishRequest:
                guard !isCompletingSession else { continue }
                if adoptedLaunchHasNotRecorded { endedPhoneCountdown = true }
                lifecycle = .finishing
                finishRequestToken &+= 1
                track(.watchControlUsed, [
                    .sourceType: .string("apple_watch"),
                    .control: .string("finish")
                ])
            case .finalMetrics:
                if let final = message.finalMetrics {
                    finalMetrics = final
                    recorder?.applyFinalHeartRateMetrics(final)
                }
            case .savedWorkout:
                if adoptedLaunchHasNotRecorded { endedPhoneCountdown = true }
                if let final = message.finalMetrics {
                    finalMetrics = final
                    recorder?.applyFinalHeartRateMetrics(final)
                }
                savedWorkoutExternalReference = message.externalWorkoutReference
                if message.externalWorkoutReference == nil {
                    watchOwnsHealthKitPersistence = false
                    if let metadata = recordingMetadata() {
                        recorder?.updateRecordingSessionMetadata(metadata)
                    }
                }
                if let externalReference = message.externalWorkoutReference,
                   let sessionUUID = currentSessionUUID {
                    Task {
                        await activityStore?.attachHealthKitWorkoutReference(
                            sessionUUID: sessionUUID,
                            externalReference: externalReference
                        )
                    }
                }
                if recorder == nil || adoptedLaunchHasNotRecorded,
                   let sessionUUID = currentSessionUUID,
                   let identity = pendingIdentity,
                   let completedMetrics = message.finalMetrics ?? finalMetrics {
                    let pending = PendingWatchAutoSave(
                        sessionUUID: sessionUUID,
                        identity: identity,
                        finalMetrics: completedMetrics,
                        externalReference: message.externalWorkoutReference
                    )
                    pendingWatchAutoSave = pending
                    flushPendingWatchAutoSave()
                }
                lifecycle = message.lifecycle
                    ?? (message.externalWorkoutReference == nil ? .failed : .finished)
                finishRequestToken &+= 1
                var saveProperties: [ProductPropertyKey: AnalyticsValue] = [
                    .sourceType: .string("apple_watch"),
                    .result: .string(message.errorCategory == "too_short" && message.lifecycle == .finished ? "skipped_too_short" : (message.externalWorkoutReference == nil ? "failure" : "success"))
                ]
                if let category = message.errorCategory {
                    saveProperties[.errorCategory] = .string(category)
                }
                track(.watchWorkoutSaveResult, saveProperties)
            case .recoverableError:
                toastMessage = String(
                    localized: "watch.error.continuing",
                    defaultValue: "Apple Watch connection changed — your workout is still recording."
                )
            case .connectionState:
                connection = message.connection ?? connection
            case .lifecycleState:
                applyRemoteLifecycle(message.lifecycle)
            case .handshake:
                break
            }
        }
    }

    private func reportConflictingWatchLaunch(_ message: PlainstrideWorkoutMessage) {
        guard phoneLaunchAttempt != nil,
              [.sessionIdentity, .startReadiness].contains(message.kind),
              message.identity?.origin == .appleWatch,
              message.lifecycle == .active || message.lifecycle == .paused,
              reportedConflictingWatchSessions.insert(message.sessionUUID).inserted else { return }
        toastMessage = String(localized: "watch.overlap.conflict", defaultValue:
            "A different workout is running on Apple Watch. This iPhone workout will continue separately.", table: "WatchOverlap")
        ActivityDiagnosticLog.notice(.healthKit, "Watch identity conflict retained_phone_session=true")
        track(.watchConnectionResult, [.sourceType: .string("apple_watch"),
            .result: .string("failure"), .errorCategory: .string("incompatible_launch")])
    }

    /// Keep the existing phone surface, intent, samples and GPS journal. A
    /// canonical Watch identity is accepted only for the same fresh launch; it
    /// cannot take over an established, recovered, confirmed or different run.
    private func adoptOverlappingWatchLaunch(_ message: PlainstrideWorkoutMessage) -> Bool {
        guard [.sessionIdentity, .startReadiness].contains(message.kind),
              let identity = message.identity, identity.origin == .appleWatch,
              let startedAt = identity.canonicalStartDate,
              message.lifecycle == .active || message.lifecycle == .paused,
              let attempt = phoneLaunchAttempt,
              attempt.sessionUUID == currentSessionUUID,
              !watchOwnsHealthKitPersistence, !isCompletingSession,
              Date().timeIntervalSince(attempt.requestedAt) <= Self.overlappingLaunchWindow,
              startedAt <= attempt.requestedAt,
              attempt.requestedAt.timeIntervalSince(startedAt) <= Self.overlappingLaunchWindow,
              identity.activity == attempt.activity, identity.isIndoor == attempt.isIndoor,
              identity.companionType == nil || attempt.companionType == nil || identity.companionType == attempt.companionType,
              recorder?.recoveredSession != true,
              recorder?.recoveredAwaitingSave != true else {
            ActivityDiagnosticLog.notice(.healthKit, "Watch identity conflict ignored reason=not_compatible_fresh_launch")
            return false
        }
        if let recorder, recorder.state != .idle {
            guard recorder.recordingSessionMetadata?.sessionUUID == attempt.sessionUUID,
                  recorder.activityType == ActivityType(identity.activity),
                  recorder.isIndoor == identity.isIndoor,
                  recorder.adoptCanonicalWatchStart(startedAt, metadata: ActivityRecordingSessionMetadata(
                    sessionUUID: message.sessionUUID, origin: .appleWatch, recordingDevice: .appleWatch,
                    healthKitOwnership: .appleWatchPrimary, healthKitWorkoutExternalReference: nil,
                    preservesPhoneRoute: true)) else { return false }
        }
        // Retire the provisional UUID so delayed phone-launch readiness cannot
        // rewrite ownership or sequence ordering after the Watch adoption.
        completedWatchSessions[attempt.sessionUUID] = CompletedWatchSession(lastSequence: 0)
        currentSessionUUID = message.sessionUUID
        lastRemoteSequence = 0
        nextSequence = 0
        adoptedPhoneLaunch = true
        phoneLaunchAttempt = nil
        ActivityDiagnosticLog.notice(.healthKit, "Watch overlapping launch adopted recorder_active=\(recorder?.state != .idle)")
        track(.watchConnectionResult, [.sourceType: .string("apple_watch"),
            .result: .string("success")])
        return true
    }

    /// Both failure and disconnection delegates can run during normal Watch
    /// teardown, before the mirrored finish message reaches the phone.
    func handleMirrorDisconnection(nativeState: HKWorkoutSessionState, error: Error?, operation: String) {
        guard !isCompletingSession, nativeState != .ended, nativeState != .stopped else { return }
        connection = .disconnected
        toastMessage = String(
            localized: "watch.disconnected.toast",
            defaultValue: "Apple Watch disconnected — phone recording continues."
        )
        let category = Self.errorCategory(error)
        ActivityDiagnosticLog.error(.healthKit,
            "Watch mirror connection lost operation=\(operation) native_state=\(nativeState.rawValue) lifecycle=\(lifecycle.rawValue) error=\(category)")
        track(.watchDisconnected, [
            .sourceType: .string("apple_watch"),
            .result: .string("failure"),
            .errorCategory: .string(category)
        ])
    }

    private func releaseCompletedTransport(_ transport: HKWorkoutSession) {
        for sessionUUID in Array(completedWatchSessions.keys) {
            guard completedWatchSessions[sessionUUID]?.transport === transport else { continue }
            completedWatchSessions[sessionUUID]?.transport = nil
            transport.delegate = nil
        }
    }

    private func processCompletedSession(_ message: PlainstrideWorkoutMessage) {
        guard message.kind == .savedWorkout,
              var completed = completedWatchSessions[message.sessionUUID],
              message.sequenceNumber > completed.lastSequence else { return }
        completed.lastSequence = message.sequenceNumber
        completed.externalReference = message.externalWorkoutReference
        completed.transport?.delegate = nil
        completed.transport = nil
        completedWatchSessions[message.sessionUUID] = completed
        if let externalReference = message.externalWorkoutReference {
            Task { [weak self] in
                await self?.activityStore?.attachHealthKitWorkoutReference(
                    sessionUUID: message.sessionUUID,
                    externalReference: externalReference
                )
            }
        }
        // The phone review was already saved or discarded. Never auto-save it
        // again, publish its final metrics, or finish the current recorder.
        var properties: [ProductPropertyKey: AnalyticsValue] = [
            .sourceType: .string("apple_watch"),
            .result: .string(message.errorCategory == "too_short" && message.lifecycle == .finished ? "skipped_too_short" : (message.externalWorkoutReference == nil ? "failure" : "success"))
        ]
        if let category = message.errorCategory { properties[.errorCategory] = .string(category) }
        track(.watchWorkoutSaveResult, properties)
    }

    private func applyRemoteLifecycle(_ state: PlainstrideWorkoutLifecycle?) {
        guard let state else { return }
        // Completion is monotonic until the review explicitly clears the session.
        // Native .ended can arrive after the Watch's successful save, and delayed
        // controls must not turn an idle review back into a live recording.
        if isCompletingSession {
            guard lifecycle == .finishing, state == .finished || state == .failed else { return }
        }
        if adoptedLaunchHasNotRecorded, [.finishing, .finished, .failed].contains(state) {
            endedPhoneCountdown = true
        }
        lifecycle = state
        switch state {
        case .active:
            if recorder?.state == .paused { recorder?.resume() }
        case .paused:
            if recorder?.state == .active { recorder?.pause() }
        case .finishing, .finished:
            finishRequestToken &+= 1
        default: break
        }
    }

    private func startPhoneRecorder(for incoming: WatchInitiatedSession) {
        guard !isCompletingSession, let recorder, recorder.state == .idle else { return }
        recorder.start(
            activityType: ActivityType(incoming.identity.activity),
            isIndoor: incoming.identity.isIndoor,
            routeGuidance: nil,
            canonicalStartDate: incoming.identity.canonicalStartDate,
            sessionMetadata: ActivityRecordingSessionMetadata(
                sessionUUID: incoming.sessionUUID,
                origin: .appleWatch,
                recordingDevice: .appleWatch,
                healthKitOwnership: .appleWatchPrimary,
                healthKitWorkoutExternalReference: nil
            ),
            companionType: ActivityCompanionType(safeDecoding: incoming.identity.companionType)
        )
    }

    private func send(
        kind: PlainstrideWorkoutMessageKind,
        identity: PlainstrideWorkoutIdentity? = nil,
        connection: PlainstrideWorkoutConnection? = nil
    ) {
#if DEBUG && targetEnvironment(simulator)
        if let uiTestWatchMode {
            guard ["connected", "save_failure", "watch_first", "overlap"].contains(uiTestWatchMode) else { return }
            uiTestOutboundControls.append(kind.rawValue)
            if kind == .finishRequest {
                Task { @MainActor in
                    // Deliver completion asynchronously like a remote Watch, after
                    // RecordView has had a chance to produce its phone summary.
                    await Task.yield()
                    uiTestReceiveWatchMessage(.savedWorkout, lifecycle: uiTestWatchMode == "save_failure" ? .failed : .finished,
                        externalReference: uiTestWatchMode == "save_failure" ? nil : "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")
                }
            }
            return
        }
#endif
        guard let mirroredSession, let currentSessionUUID else { return }
        nextSequence &+= 1
        let message = PlainstrideWorkoutMessage(
            sessionUUID: currentSessionUUID,
            sequenceNumber: nextSequence,
            originDevice: .iPhone,
            kind: kind,
            identity: identity,
            connection: connection
        )
        guard let data = try? PlainstrideWorkoutCodec.encode(message) else { return }
        mirroredSession.sendToRemoteWorkoutSession(data: data) { _, _ in }
    }

    private func startPreparationTimeout() {
        preparationTimeoutTask?.cancel()
        preparationTimeoutTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.preparationTimeout))
            guard !Task.isCancelled, connection != .connected else { return }
            fallback(errorCategory: "timeout")
        }
    }

    private func fallback(errorCategory: String) {
        preparationTimeoutTask?.cancel()
        preparationTimeoutTask = nil
        connection = .unavailable
        lifecycle = .ready
        watchOwnsHealthKitPersistence = false
        isWatchAvailable = false
        toastMessage = String(
            localized: "watch.phone_only.toast",
            defaultValue: "Apple Watch unavailable — continuing without live heart rate."
        )
        track(.watchConnectionResult, [
            .sourceType: .string("iphone"),
            .result: .string("fallback"),
            .errorCategory: .string(errorCategory)
        ])
        track(.watchPhoneOnlyFallback, [
            .sourceType: .string("iphone"),
            .result: .string("fallback"),
            .errorCategory: .string(errorCategory)
        ])
    }

    private func resetForNewSession(sessionUUID: UUID) {
        endedPhoneCountdown = false
        phoneLaunchAttempt = nil
        adoptedPhoneLaunch = false
        reportedConflictingWatchSessions = []
        preparationTimeoutTask?.cancel()
        awaitingMirroredIdentity = false
        mirroredConnectionIsReconnection = false
        currentSessionUUID = sessionUUID
        nextSequence = 0
        lastRemoteSequence = 0
        latestMetrics = nil
        finalMetrics = nil
        savedWorkoutExternalReference = nil
        pendingWatchAutoSave = nil
        receivedFirstHeartRate = false
        hasTrackedConnectionAttempt = false
        hasTrackedWorkoutOrigin = false
        watchOwnsHealthKitPersistence = false
        toastMessage = nil
    }

    private func resetTransientState() {
        phoneLaunchAttempt = nil
        adoptedPhoneLaunch = false
        reportedConflictingWatchSessions = []
        preparationTimeoutTask?.cancel()
        preparationTimeoutTask = nil
        mirroredSession?.delegate = nil
        mirroredSession = nil
        pendingIdentity = nil
        awaitingMirroredIdentity = false
        mirroredConnectionIsReconnection = false
        currentSessionUUID = nil
        origin = nil
        connection = .unavailable
        lifecycle = .ready
        latestMetrics = nil
        finalMetrics = nil
        watchOwnsHealthKitPersistence = false
        isWatchAvailable = false
        savedWorkoutExternalReference = nil
        nextSequence = 0
        lastRemoteSequence = 0
        receivedFirstHeartRate = false
        hasTrackedConnectionAttempt = false
        hasTrackedWorkoutOrigin = false
    }

    private func track(_ name: ProductEventName, _ properties: [ProductPropertyKey: AnalyticsValue] = [:]) {
        guard let analyticsManager else { return }
        Task { await analyticsManager.track(.init(name, properties: properties)) }
    }

#if DEBUG && targetEnvironment(simulator)
    // Explicit seeded UI-test transport. No simulator fixture or entry point is
    // compiled into physical-device or Release builds.
    private var uiTestWatchMode: String?
    private var uiTestRemoteSequence: UInt64 = 0
    private(set) var uiTestSessionUUID: UUID?
    @Published private(set) var uiTestWatchLaunchCount = 0
    @Published private(set) var uiTestOutboundControls: [String] = []

    func configureWatchFirstFlowUITest() -> Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard uiTestWatchMode == nil,
              arguments.contains("-OutboundUITestSeedData"),
              let index = arguments.firstIndex(of: "-OutboundUITestWatchScenario"),
              arguments.indices.contains(index + 1), arguments[index + 1] == "watch_first" else { return false }
        resetTransientState()
        uiTestWatchMode = "watch_first"
        uiTestSessionUUID = UUID()
        return true
    }

    func configureWatchFlowUITest(recorder: ActivityRecorder) {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-OutboundUITestSeedData"),
              let index = arguments.firstIndex(of: "-OutboundUITestWatchScenario"),
              arguments.indices.contains(index + 1),
              ["connected", "unavailable", "timeout", "phone_only", "save_failure", "overlap"].contains(arguments[index + 1]) else { return }
        resetTransientState()
        uiTestWatchMode = arguments[index + 1]
        uiTestRemoteSequence = 0
        uiTestWatchLaunchCount = 0
        uiTestOutboundControls = []
        bind(recorder: recorder)
        preparePhoneFirst(activityType: .running, isIndoor: uiTestWatchMode != "overlap", startWatchApp: uiTestWatchMode != "phone_only")
        uiTestSessionUUID = uiTestWatchMode == "overlap" ? UUID() : currentSessionUUID
        if let metadata = recordingMetadata() { recorder.updateRecordingSessionMetadata(metadata) }
        markPhoneRecorderStarted()
    }

    var watchFlowUITestReport: String {
        "connection=\(connection.rawValue);lifecycle=\(lifecycle.rawValue);ownership=\(recordingMetadata()?.healthKitOwnership.rawValue ?? "none");heart=\(latestMetrics?.currentBPM ?? 0);phone_heart=\(recorder?.heartRate ?? 0);indoor=\(recorder?.isIndoor == true);auto_pause=\(recorder?.autoPauseEnabled == true);launches=\(uiTestWatchLaunchCount);reference=\(savedWorkoutExternalReference == nil ? "none" : "saved");route_preserved=\(recorder?.recordingSessionMetadata?.preservesPhoneRoute == true);outbound=\(uiTestOutboundControls.joined(separator: ","))"
    }

    func watchFlowUITestAction(_ action: String) {
        guard uiTestWatchMode != nil else { return }
        switch action {
        case "start":
            guard (uiTestWatchMode == "watch_first" && currentSessionUUID == nil) || uiTestWatchMode == "overlap" else { return }
            let identity = PlainstrideWorkoutIdentity(activity: .running,
                isIndoor: uiTestWatchMode == "watch_first" && ProcessInfo.processInfo.arguments.contains("-OutboundUITestWatchIndoor"),
                origin: .appleWatch, canonicalStartDate: Date().addingTimeInterval(uiTestWatchMode == "overlap" ? -20 : -600))
            uiTestReceiveWatchMessage(.sessionIdentity, identity: identity, lifecycle: .active, sessionID: uiTestSessionUUID)
            uiTestReceiveWatchMessage(.startReadiness, identity: identity, lifecycle: .active)
            uiTestReceiveWatchMessage(.liveMetrics, metrics: Self.uiTestMetrics)
        case "pause": uiTestReceiveWatchMessage(.pause)
        case "resume": uiTestReceiveWatchMessage(.resume)
        case "disconnect": uiTestReceiveWatchMessage(.connectionState, connection: .disconnected)
        case "reconnect": uiTestReceiveWatchMessage(.connectionState, connection: .connected)
        case "stale":
            // An old sequence and a different session must both be rejected.
            uiTestReceiveWatchMessage(.pause, sequence: uiTestRemoteSequence)
            uiTestReceiveWatchMessage(.pause, sessionID: UUID())
        default: break
        }
    }

    private static var uiTestMetrics: PlainstrideLiveMetrics {
        PlainstrideLiveMetrics(currentBPM: 166, sampledAt: Date(), averageBPM: 160, maximumBPM: 178,
            currentZone: 4, effort: .hard, timeInZones: [.init(zone: 4, seconds: 600)],
            elapsedTime: 2753, distanceMeters: 7820, activeEnergyKilocalories: 500)
    }

    private func uiTestReceiveWatchMessage(_ kind: PlainstrideWorkoutMessageKind,
        identity: PlainstrideWorkoutIdentity? = nil, metrics: PlainstrideLiveMetrics? = nil,
        lifecycle: PlainstrideWorkoutLifecycle? = nil, connection: PlainstrideWorkoutConnection? = nil,
        externalReference: String? = nil, sequence: UInt64? = nil, sessionID: UUID? = nil) {
        guard let sessionUUID = sessionID ?? currentSessionUUID else { return }
        uiTestRemoteSequence += 1
        let message = PlainstrideWorkoutMessage(sessionUUID: sessionUUID,
            sequenceNumber: sequence ?? uiTestRemoteSequence, originDevice: .appleWatch, kind: kind,
            identity: identity, metrics: metrics, lifecycle: lifecycle, connection: connection,
            externalWorkoutReference: externalReference)
        do { process([try PlainstrideWorkoutCodec.encode(message)]) }
        catch { preconditionFailure("Invalid seeded Watch message encoding") }
    }
#endif

    private static func configuration(_ activityType: ActivityType, isIndoor: Bool) -> HKWorkoutConfiguration {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = switch activityType {
        case .running: .running
        case .walking: .walking
        case .cycling: .cycling
        case .hiking: .hiking
        case .swimming: .swimming
        case .strengthTraining: .traditionalStrengthTraining
        case .mobility: .flexibility
        }
        configuration.locationType = isIndoor ? .indoor : .outdoor
        return configuration
    }

    private static func errorCategory(_ error: Error?) -> String {
        guard let error else { return "unavailable" }
        let nsError = error as NSError
        if nsError.domain == HKError.errorDomain {
            switch HKError.Code(rawValue: nsError.code) {
            case .errorAuthorizationDenied: return "authorization_denied"
            case .errorHealthDataUnavailable: return "health_unavailable"
            case .errorAnotherWorkoutSessionStarted: return "workout_active"
            default: return "healthkit"
            }
        }
        return "connection"
    }
}

extension PhoneWorkoutSessionCoordinator: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor in
            guard self.mirroredSession === workoutSession, self.watchOwnsHealthKitPersistence, !self.awaitingMirroredIdentity else { return }
            switch toState {
            case .running: applyRemoteLifecycle(.active)
            case .paused: applyRemoteLifecycle(.paused)
            case .ended: applyRemoteLifecycle(.finishing)
            default: break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.mirroredSession === workoutSession else {
                releaseCompletedTransport(workoutSession)
                return
            }
            handleMirrorDisconnection(nativeState: workoutSession.state, error: error, operation: "mirror_failure")
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didReceiveDataFromRemoteWorkoutSession data: [Data]
    ) {
        Task { @MainActor in
            if self.mirroredSession === workoutSession {
                process(data)
            } else if self.completedWatchSessions.values.contains(where: { $0.transport === workoutSession }) {
                // A late callback on a retired transport may reconcile its own
                // completed session only, even after a new transport is active.
                let retiredData = data.filter { item in
                    guard let message = try? PlainstrideWorkoutCodec.decode(item),
                          self.completedWatchSessions[message.sessionUUID]?.transport === workoutSession else { return false }
                    return true
                }
                process(retiredData)
            }
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didDisconnectFromRemoteDeviceWithError error: Error?
    ) {
        Task { @MainActor in
            guard self.mirroredSession === workoutSession else {
                releaseCompletedTransport(workoutSession)
                return
            }
            handleMirrorDisconnection(nativeState: workoutSession.state, error: error, operation: "mirror_disconnect")
        }
    }
}

private extension PlainstrideWorkoutActivity {
    init(_ activityType: ActivityType) {
        self = switch activityType {
        case .running: .running
        case .walking: .walking
        case .cycling: .cycling
        case .hiking: .hiking
        case .swimming: .swimming
        case .strengthTraining: .strength
        case .mobility: .mobility
        }
    }
}

private extension ActivityType {
    init(_ activity: PlainstrideWorkoutActivity) {
        self = switch activity {
        case .running: .running
        case .walking: .walking
        case .cycling: .cycling
        case .hiking: .hiking
        case .swimming: .swimming
        case .strength: .strengthTraining
        case .mobility: .mobility
        }
    }
}
