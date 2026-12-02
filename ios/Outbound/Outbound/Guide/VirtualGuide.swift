import Foundation
import Combine
import OSLog

enum GuideSpeechEvent {
    case didStart
    case didFinish
}

enum RouteGuidanceSpeechPriority: Equatable {
    case advisory
    case caution
    case arrival
}

private enum GuidanceMomentRole {
    case progress
    case form
    case hype
    case paceAdjustment
    case segment
    case breakStatus
    case finish
    case caution
}

private enum GoalMilestone: Hashable {
    case distanceOneThird
    case distanceHalfway
    case distanceTwoThirds
    case distanceLastUnit
    case distance300MetersRemaining
    case distance100MetersRemaining
    case distanceComplete
    case durationOneThird
    case durationHalfway
    case durationTwoThirds
    case durationLastFiveMinutes
    case durationLastMinute
    case durationComplete

    var isFinishCue: Bool {
        switch self {
        case .distance300MetersRemaining, .distance100MetersRemaining, .distanceComplete,
             .durationComplete:
            return true
        default:
            return false
        }
    }
}

private enum WorkoutCueTriggerState {
    case notReached
    case due
    case missed
}

// On-device real-time guide that analyzes active session snapshots and speaks
// short nudges through the configured SessionAnalysisProvider.
@MainActor
final class VirtualGuide: NSObject, ObservableObject {
    @Published var lastNudge: String = ""
    @Published private(set) var lastSpokenAnnouncement: String = ""
    @Published var latestAnalysis: SessionAnalysisResult?
    @Published var isAnalyzing = false
    @Published var providerName: String
    @Published private(set) var sessionReport: LiveGuidanceSessionReport = .empty

    private let provider: any SessionAnalysisProvider
    private let audioPlayer: any GuideAudioPlaying
    private let audioPack: any GuideAudioPackProviding
    private let cadencePacer = CadencePacer()
    private var pacerIntroductionSpeechActive = false
    private let momentDirector = LiveGuidanceDirector()
    private var coachingEnabled = true
    @Published private(set) var isSocialAudioPlaying = false
    private var socialRecordingCancellation: (() -> Void)?
    private var speechEnabled: Bool
    private var profile: GuideProfile?
    private var persona: GuidePersona?
    private var sessionIntent: SessionIntent?
    private var companionBrief: CompanionSessionBriefDTO?
    private var unitSystem: MeasurementUnitSystem = .metric
    private var snapshotHistory: [ActiveSessionSnapshot] = []
    private var analysisTask: Task<Void, Never>?
    private var sessionControlAudioPreloadTask: Task<Void, Never>?
    private var lastProgressAnnouncementElapsedSeconds: Int?
    private var lastProgressTimeMilestone = 0
    private var lastProgressDistanceMilestone = 0
    private var lastGuideSpeechElapsedSeconds: Int?
    private var isActive = false
    private var recentSpokenFingerprints: [String] = []
    private var recentSpokenMessages: [String] = []
    private var recentSpokenRoles: [GuidanceMomentRole] = []
    private var spokenGoalMilestones: Set<GoalMilestone> = []
    private var spokenTimedBoundaryCues: Set<String> = []
    private var activeTimedCountdownBoundaries: Set<Int> = []
    private var suppressedTimedCountdownBoundaries: Set<Int> = []
    private var lastObservedDistanceMilestone = 0
    private var lastObservedDistanceCheckpoint: (distanceMeters: Double, elapsedSeconds: Int)?
    private var latestDistanceCheckpointPace: Double?
    private var lastRouteGuidanceFingerprint: String?
    private var lastRouteGuidanceSpokenAt: Date?
    private var routeSpeechQuietUntil: Date?
    private var pendingMoment: DetectedLiveGuidanceMoment?
    private var queuedMoments: [DetectedLiveGuidanceMoment] = []
    private var processedWorkoutCueIDs: Set<String> = []
    private var routeDeferredWorkoutCueIDs: Set<String> = []
    private var lastWorkoutCueSnapshot: ActiveSessionSnapshot?
    private var didQueueInitialWorkoutInstruction = false

    private let maxRecentSpokenFingerprints = 4
    private let maxRecentSpokenMessages = 4
    private let maxRecentSpokenRoles = 4
    private let minimumProgressAnnouncementGapSeconds = 30
    private let minimumDistanceProgressElapsedSeconds = 30
    private let minimumProgressAnnouncementElapsedSeconds = 300
    private let minimumProgressAnnouncementDistanceMeters: Double = 400
    private let minimumGuideSpeechGapSeconds = 75
    private let minimumStatSpeechGapSeconds = 20
    private let maximumRunningProgressAverageSpeedMetersPerSecond: Double = 10
    private let maximumCyclingProgressAverageSpeedMetersPerSecond: Double = 25
    var speechEventHandler: ((GuideSpeechEvent) -> Void)?
    var guidanceEventHandler: ((LiveGuidanceTelemetryEvent) -> Void)?

    init(
        provider: (any SessionAnalysisProvider)? = nil,
        speechEnabled: Bool = true,
        audioPlayer: (any GuideAudioPlaying)? = nil,
        audioPack: (any GuideAudioPackProviding)? = nil
    ) {
        let selectedProvider = provider ?? SessionAnalysisProviderFactory.makePreferredProvider()
        self.provider = selectedProvider
        self.speechEnabled = speechEnabled
        self.audioPlayer = audioPlayer ?? GuideAudioPlayer()
        self.audioPack = audioPack ?? GuideAudioPackStore.shared
        providerName = selectedProvider.displayName
        super.init()
        self.audioPlayer.eventHandler = { [weak self] event in
            switch event {
            case .didStart:
                self?.cadencePacer.pauseForAnnouncement()
            case .didFinish:
                // A sequence can finish one voice and start another synchronously.
                // Recheck on the next actor turn so beats cannot slip between them.
                Task { @MainActor [weak self] in self?.cadencePacer.resumeAfterAnnouncement() }
            }
            self?.speechEventHandler?(event)
        }
        cadencePacer.introductionAudio = { [weak self] in
            self?.provider.pacerIntroduction?.audioData
        }
        cadencePacer.currentBlockReason = { [weak self] in
            guard let self else { return .audioDisabled }
            return self.pacerBlockReason
        }
        cadencePacer.eventHandler = { [weak self] result in
            guard let self else { return }
            if result == "introduction_started" {
                self.pacerIntroductionSpeechActive = true
                if let introduction = self.provider.pacerIntroduction {
                    self.lastNudge = introduction.message
                    self.lastSpokenAnnouncement = introduction.message
                }
                if let snapshot = self.snapshotHistory.last {
                    self.rememberGuideSpeech(at: snapshot.elapsedSeconds)
                }
                self.speechEventHandler?(.didStart)
            } else if self.pacerIntroductionSpeechActive,
                      ["introduction_completed", "introduction_interrupted", "introduction_failed"].contains(result) {
                self.pacerIntroductionSpeechActive = false
                self.speechEventHandler?(.didFinish)
            }
            self.guidanceEventHandler?(.pacerPlayback(result: result))
        }
        self.audioPlayer.playbackRouteHandler = { [weak self] route in
            self?.guidanceEventHandler?(.audioPlaybackRoute(route: route))
        }
    }

    func setCoachingEnabled(_ enabled: Bool) {
        guard coachingEnabled != enabled else { return }
        coachingEnabled = enabled
        // Discard in-flight advice so disabling coaching takes effect immediately.
        analysisTask?.cancel()
        pendingMoment = nil
        queuedMoments.removeAll()
        lastNudge = ""
        latestAnalysis = nil
        audioPlayer.stopSpeaking(at: .immediate)
    }

    func setSpeechEnabled(_ isEnabled: Bool) {
        speechEnabled = isEnabled
        if !isEnabled {
            cadencePacer.stop()
            audioPlayer.stopSpeaking(at: .immediate)
        }
    }

    @discardableResult
    func playVoiceCheer(_ recording: Data, completion: @escaping () -> Void) -> Bool {
        guard speechEnabled, !recording.isEmpty, !audioPlayer.isSpeaking else { return false }
        isSocialAudioPlaying = true
        let started = audioPlayer.playSequence([recording]) { [weak self] in self?.isSocialAudioPlaying = false; completion() }
        if !started { isSocialAudioPlaying = false }
        return started
    }

    var isPlayingSocialAudio: Bool { isSocialAudioPlaying && audioPlayer.isSpeaking }

    var canPlayVoiceCheers: Bool { speechEnabled && !audioPlayer.isSpeaking && socialRecordingCancellation == nil }

    func stopSocialAudio() {
        if isSocialAudioPlaying { isSocialAudioPlaying = false; audioPlayer.stopSpeaking(at: .immediate) }
    }
    func setSocialRecording(_ active: Bool, onInterruption: (() -> Void)? = nil) {
        socialRecordingCancellation = active ? onInterruption : nil
        if active { audioPlayer.stopSpeaking(at: .immediate); isSocialAudioPlaying = false }
    }
    private func prepareForGuideAudio() {
        let cancel = socialRecordingCancellation; socialRecordingCancellation = nil; cancel?()
        isSocialAudioPlaying = false
    }

    func activate(
        with profile: GuideProfile?,
        persona: GuidePersona? = nil,
        sessionIntent: SessionIntent? = nil,
        companionBrief: CompanionSessionBriefDTO? = nil,
        unitSystem: MeasurementUnitSystem = .metric,
        weatherSnapshot: RunningWeatherSnapshot? = nil,
        isIndoor: Bool = false,
        challenge: LiveGuidanceChallenge = .off,
        suppressedMomentTypes: Set<LiveGuidanceMomentType> = []
    ) {
        let activityType = (sessionIntent?.resolvedActivityType ?? .running).rawValue
        ActivityDiagnosticLog.notice(.lifecycle,
            "Guide activated speech_enabled=\(speechEnabled) ai_coach_enabled=\(coachingEnabled) running=\(activityType == ActivityType.running.rawValue)")
        guidanceEventHandler?(.eligibilityResolved(
            activityType: activityType,
            result: activityType == ActivityType.running.rawValue ? "running_ai_eligible" : "pacer_only"
        ))
        sessionControlAudioPreloadTask?.cancel()
        sessionControlAudioPreloadTask = Task { [audioPack] in
            await audioPack.preloadSelectedAudio()
        }
        self.profile = profile
        self.persona = persona
        self.sessionIntent = sessionIntent
        self.companionBrief = companionBrief
        self.unitSystem = unitSystem
        isActive = true
        cadencePacer.reset()
        snapshotHistory = []
        lastProgressAnnouncementElapsedSeconds = nil
        lastProgressTimeMilestone = 0
        lastProgressDistanceMilestone = 0
        lastGuideSpeechElapsedSeconds = nil
        recentSpokenFingerprints = []
        recentSpokenMessages = []
        recentSpokenRoles = []
        spokenGoalMilestones = []
        spokenTimedBoundaryCues = []
        activeTimedCountdownBoundaries = []
        suppressedTimedCountdownBoundaries = []
        lastObservedDistanceMilestone = 0
        lastObservedDistanceCheckpoint = nil
        latestDistanceCheckpointPace = nil
        lastRouteGuidanceFingerprint = nil
        lastRouteGuidanceSpokenAt = nil
        routeSpeechQuietUntil = nil
        pendingMoment = nil
        queuedMoments = []
        processedWorkoutCueIDs = []
        routeDeferredWorkoutCueIDs = []
        lastWorkoutCueSnapshot = nil
        didQueueInitialWorkoutInstruction = false
        lastNudge = sessionIntent.map { Self.initialNudge(for: $0, unitSystem: unitSystem) } ?? ""
        lastSpokenAnnouncement = ""
        latestAnalysis = nil
        sessionReport = LiveGuidanceSessionReport(
            coachingContract: persona?.coachingContract ?? .responsive,
            challenge: challenge,
            cues: []
        )
        momentDirector.reset(
            contract: persona?.coachingContract ?? .responsive,
            challenge: challenge,
            suppressedMomentTypes: suppressedMomentTypes
        )
        provider.beginSession(
            profile: profile,
            persona: persona,
            sessionIntent: sessionIntent,
            companionBrief: companionBrief,
            unitSystem: unitSystem,
            weatherSnapshot: weatherSnapshot,
            isIndoor: isIndoor
        )
    }

    func deactivate() {
        isActive = false
        cadencePacer.reset()
        sessionControlAudioPreloadTask?.cancel()
        sessionControlAudioPreloadTask = nil
        persona = nil
        sessionIntent = nil
        companionBrief = nil
        analysisTask?.cancel()
        analysisTask = nil
        isAnalyzing = false
        provider.endSession(report: sessionReport)
        audioPlayer.stopSpeaking(at: .immediate)
    }

    func finalizedSessionReport() -> LiveGuidanceSessionReport {
        let report = momentDirector.report(finalizing: true)
        sessionReport = report
        return report
    }

    func updateCompanionBrief(_ brief: CompanionSessionBriefDTO) {
        companionBrief = brief
    }

    func ingest(_ snapshot: ActiveSessionSnapshot) {
        guard isActive, snapshot.isActive else {
            cadencePacer.stop()
            return
        }

        snapshotHistory.append(snapshot)
        retainRecentLiveGuidanceHistory(&snapshotHistory, through: snapshot.elapsedSeconds)

        queueInitialWorkoutInstruction(for: snapshot)

        let runningSession = sessionIntent?.resolvedActivityType == .running
        if runningSession {
            queueWorkoutInstructions(for: snapshot)
        }
        announceProgressIfNeeded(for: snapshot)
        guard runningSession else { return }
        if !coachingEnabled {
            processPendingMoment(using: snapshot)
            cadencePacer.ingest(snapshot, intent: sessionIntent, allowed: pacerBlockReason == nil, blockReason: pacerBlockReason)
            return
        }
        momentDirector.suppressionHandler = { [weak self] reason in
            self?.guidanceEventHandler?(.momentSuppressed(reason: reason))
        }
        let update = momentDirector.ingest(snapshot, profile: profile, intent: sessionIntent)
        update.evaluatedCues.forEach { record in
            guidanceEventHandler?(.cueEvaluated(type: record.momentType, outcome: record.outcome))
        }
        sessionReport = momentDirector.report(finalizing: false)

        if let moment = update.nextMoment {
            if let direction = moment.speedChangeDirection {
                ActivityDiagnosticLog.notice(.lifecycle, "Sudden speed cue detected direction=\(direction > 0 ? "increase" : "decrease")")
                guidanceEventHandler?(.speedChange(direction: direction > 0 ? "increase" : "decrease", result: "detected"))
            }
            guidanceEventHandler?(.momentDetected(
                type: moment.type,
                contract: persona?.coachingContract ?? .responsive
            ))
            enqueue(moment)
        }
        queueWorkoutInstructions(for: snapshot, scheduledOnly: true)
        processPendingMoment(using: snapshot)
        cadencePacer.ingest(
            snapshot, intent: sessionIntent,
            allowed: pacerBlockReason == nil,
            blockReason: pacerBlockReason
        )
    }

    private var pacerBlockReason: CadencePacerBlockReason? {
        if !speechEnabled { return .audioDisabled }
        if persona?.coachingContract == .quiet { return .quiet }
        if audioPlayer.isSpeaking { return .speech }
        if isAnalyzing { return .analysis }
        if pendingMoment != nil || !queuedMoments.isEmpty { return .queuedCue }
        if routeSpeechQuietUntil.map({ $0 > Date() }) ?? false { return .routePriority }
        return nil
    }

    func handleRecordingStateTransition(
        from previousState: RecordingState,
        to state: RecordingState,
        autoPaused: Bool,
        snapshot: ActiveSessionSnapshot
    ) {
        if previousState != state {
            cadencePacer.suspend()
            momentDirector.resetPaceEvidence()
            snapshotHistory = []
            let paceTypes: Set<LiveGuidanceMomentType> = [.earlyOverpace, .paceAboveTarget, .paceBelowTarget, .paceInstability, .paceDrift, .targetLocked, .rhythmRecovery, .recoveryTooHard, .raceLateFade, .racePaceLocked]
            if let pendingMoment, paceTypes.contains(pendingMoment.type) { self.pendingMoment = nil }
            queuedMoments.removeAll { paceTypes.contains($0.type) }
        }
        guard isActive, autoPaused else { return }
        let momentType: LiveGuidanceMomentType
        let message: String
        let cueKey: String
        switch (previousState, state) {
        case (.active, .paused):
            momentType = .unexpectedStop
            message = String(localized: "live_guidance.auto_pause", defaultValue: "Workout paused.")
            cueKey = "workout.pause"
        case (.paused, .active):
            momentType = .resumeAfterBreak
            message = String(localized: "live_guidance.auto_resume", defaultValue: "Workout resumed.")
            cueKey = "workout.resume"
        default:
            return
        }

        guidanceEventHandler?(.momentDetected(
            type: momentType,
            contract: persona?.coachingContract ?? .responsive
        ))
        guard speak(message, urgency: .caution, role: .breakStatus, fixedCueKey: cueKey) else { return }
        rememberGuideSpeech(at: snapshot.elapsedSeconds)
        _ = momentDirector.recordSystemCue(type: momentType, elapsedSeconds: snapshot.elapsedSeconds)
        sessionReport = momentDirector.report(finalizing: false)
        guidanceEventHandler?(.cueSpoken(
            type: momentType,
            contract: persona?.coachingContract ?? .responsive
        ))
    }

    func announceStartCountdown() {
        guard speechEnabled else { return }
        let keys = ["countdown.three", "countdown.two", "countdown.one", "countdown.go"]
        Task { @MainActor [weak self] in
            guard let self else { return }
            var clips: [Data] = []
            // Countdown identity comes from its cue key. Display digits intentionally
            // differ from the reviewed spoken words in each locale.
            for key in keys {
                guard let data = await self.audioPack.audioData(for: key, transcript: nil) else {
                    self.reportCountdownAudioUnavailable(group: "start_countdown", reason: "audio_unavailable")
                    return
                }
                clips.append(data)
            }
            guard self.speechEnabled else { return }
            self.prepareForGuideAudio()
            _ = self.audioPlayer.playSequence(clips, completion: nil)
        }
    }

    func announceRouteGuidance(
        _ message: String,
        priority: RouteGuidanceSpeechPriority = .caution,
        semanticCueKey: String? = nil
    ) {
        guard isActive, !message.isEmpty else { return }
        lastNudge = message
        let fingerprint = normalizedFingerprint(for: message)
        if lastRouteGuidanceFingerprint == fingerprint,
           let lastRouteGuidanceSpokenAt,
           Date().timeIntervalSince(lastRouteGuidanceSpokenAt) < 90 {
            return
        }
        if priority == .advisory, speechEnabled, audioPlayer.isSpeaking {
            return
        }
        let urgency: SessionAnalysisUrgency = priority == .advisory ? .steady : .caution
        let defaultCueKey = switch priority {
        case .advisory: "route.advisory"
        case .caution: "route.caution"
        case .arrival: "route.arrival"
        }
        let cueKey = semanticCueKey ?? defaultCueKey
        if speak(
            message,
            urgency: urgency,
            role: priority == .advisory ? nil : .caution,
            fixedCueKey: cueKey
        ) {
            lastRouteGuidanceFingerprint = fingerprint
            lastRouteGuidanceSpokenAt = Date()
            routeSpeechQuietUntil = Date().addingTimeInterval(TimeInterval(minimumGuideSpeechGapSeconds))
            recentSpokenMessages.append(message)
            if recentSpokenMessages.count > maxRecentSpokenMessages {
                recentSpokenMessages.removeFirst(recentSpokenMessages.count - maxRecentSpokenMessages)
            }
        }
    }

    // MARK: - Private

    private func momentIsCurrent(_ moment: DetectedLiveGuidanceMoment, at snapshot: ActiveSessionSnapshot) -> Bool {
        let increasesEffort = [.finishOpportunity, .challengeStart, .paceBelowTarget, .paceDrift].contains(moment.type)
            || (moment.type == .paceInstability && moment.speedChangeDirection != 1)
        if increasesEffort,
           !LiveGuidanceDirector.allowsEffortIncrease(intent: sessionIntent, at: snapshot.elapsedSeconds) {
            momentDirector.recordPhaseSuppression(discarding: moment)
            return false
        }
        // A delayed main-set correction must not override a newly started cooldown.
        // Progress, route warnings, and current-phase recovery cues remain available.
        let phaseBoundTypes: Set<LiveGuidanceMomentType> = [
            .earlyOverpace, .paceAboveTarget, .paceBelowTarget, .paceInstability,
            .paceDrift, .targetLocked, .rhythmRecovery, .recoveryTooHard
        ]
        if phaseBoundTypes.contains(moment.type),
           sessionIntent?.activeCoachingSegment(at: moment.detectedAtElapsedSeconds)?.id
            != sessionIntent?.activeCoachingSegment(at: snapshot.elapsedSeconds)?.id {
            momentDirector.recordPhaseSuppression(discarding: moment)
            return false
        }
        return true
    }

    private func processPendingMoment(using snapshot: ActiveSessionSnapshot) {
        if let pendingMoment,
           !momentIsCurrent(pendingMoment, at: snapshot) || catalogInstructionHasEnded(pendingMoment, at: snapshot) {
            self.pendingMoment = nil
            advancePendingMoment()
            return
        }
        if let pendingMoment,
           [.earlyOverpace, .paceAboveTarget, .paceBelowTarget, .paceInstability, .paceDrift, .targetLocked, .rhythmRecovery, .recoveryTooHard, .raceLateFade, .racePaceLocked].contains(pendingMoment.type),
           snapshot.paceEvidenceTimestamp == nil || snapshot.elapsedSeconds - pendingMoment.detectedAtElapsedSeconds > 10 {
            self.pendingMoment = nil
            advancePendingMoment()
            return
        }
        guard let moment = pendingMoment,
              !isAnalyzing,
              routeSpeechQuietUntil.map({ Date() >= $0 }) ?? true,
              canSpeakPendingMoment(moment, at: snapshot.elapsedSeconds)
        else { return }

        if let direction = moment.speedChangeDirection {
            let key = direction > 0 ? "coach.speed_increase" : "coach.speed_decrease"
            let cue = audioPack.localAudioCue(for: key)
            let message = cue?.transcript ?? (direction > 0
                ? String(localized: "live_guidance.sudden_speed_increase", defaultValue: "You sped up too fast. Keep a steady pace and speed up gradually.")
                : String(localized: "live_guidance.sudden_speed_decrease", defaultValue: "Your speed dropped sharply. If you meant to keep running, return to your pace gradually."))
            let played = (cue != nil || !speechEnabled)
                && speak(message, urgency: .opportunity, role: .paceAdjustment, fixedCueKey: key, audioData: cue?.audioData)
            guidanceEventHandler?(.speedChange(direction: direction > 0 ? "increase" : "decrease", result: played ? "spoken" : "audio_unavailable"))
            if !played { ActivityDiagnosticLog.error(.lifecycle, "Sudden speed cue unavailable direction=\(direction > 0 ? "increase" : "decrease")") }
            if played {
                ActivityDiagnosticLog.notice(.lifecycle, "Sudden speed cue delivered direction=\(direction > 0 ? "increase" : "decrease") speech_enabled=\(speechEnabled)")
                lastNudge = message
                rememberGuideSpeech(at: snapshot.elapsedSeconds)
                recordSpokenMoment(moment, spokenAtElapsedSeconds: snapshot.elapsedSeconds)
            }
            pendingMoment = nil
            advancePendingMoment()
            return
        }
        pendingMoment = nil
        runAnalysis(for: snapshot, moment: moment)
    }

    private func runAnalysis(
        for snapshot: ActiveSessionSnapshot,
        moment: DetectedLiveGuidanceMoment
    ) {
        let request = SessionAnalysisRequest(
            profile: profile,
            persona: persona,
            snapshot: snapshot,
            recentSnapshots: snapshotHistory,
            sessionIntent: sessionIntent,
            companionBrief: companionBrief,
            momentType: moment.type,
            instructionID: moment.instructionID,
            preferredMessage: moment.preferredMessage,
            remainingDistanceMeters: moment.remainingDistanceMeters,
            routeGuidanceActive: routeSpeechQuietUntil.map { Date() < $0 } ?? false
        )
        isAnalyzing = true

        analysisTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isAnalyzing = false
                self.analysisTask = nil
            }

            do {
                let analysis = try await self.provider.analyze(request)
                guard !Task.isCancelled else { return }
                self.guidanceEventHandler?(.providerResult(
                    source: analysis.source,
                    result: analysis.result,
                    mode: analysis.effectiveMode,
                    accessReason: analysis.accessReason,
                    latency: analysis.latencyBucket
                ))
                self.apply(analysis, for: snapshot, moment: moment)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                ActivityDiagnosticLog.error(.lifecycle, "Coach analysis failed error=\(ActivityDiagnosticLog.errorCategory(error))")
                self.guidanceEventHandler?(.providerResult(
                    source: .cachedFallback,
                    result: .unavailable,
                    mode: .disabled,
                    accessReason: .featureDisabled,
                    latency: .fourSecondsPlus
                ))
                self.advancePendingMoment()
            }
        }
    }

    private func apply(
        _ analysis: SessionAnalysisResult,
        for snapshot: ActiveSessionSnapshot,
        moment: DetectedLiveGuidanceMoment
    ) {
        latestAnalysis = analysis
        let currentSnapshot = snapshotHistory.last ?? snapshot
        if !momentIsCurrent(moment, at: currentSnapshot) || catalogInstructionHasEnded(moment, at: currentSnapshot) {
            if pendingMoment == nil { advancePendingMoment() }
            return
        }
        // A route warning can arrive while cloud audio is being prepared.
        // Keep the workout instruction queued until the route has released speech.
        if moment.type == .workoutInstruction,
           routeSpeechQuietUntil.map({ Date() < $0 }) == true {
            enqueue(moment)
            return
        }
        guard analysis.expiresAt > Date() else {
            guidanceEventHandler?(.providerResult(
                source: analysis.source,
                result: .stale,
                mode: analysis.effectiveMode,
                accessReason: analysis.accessReason,
                latency: analysis.latencyBucket
            ))
            if pendingMoment == nil { advancePendingMoment() }
            return
        }
        let message = analysis.message.correctingPrematureCurrentDistanceClaims(
            currentDistanceMeters: snapshot.distanceMeters,
            unitSystem: unitSystem
        )
        guard !message.isEmpty, analysis.shouldSpeak else {
            if pendingMoment == nil { advancePendingMoment() }
            return
        }

        lastNudge = message

        let fingerprint = normalizedFingerprint(for: message)
        guard isWorkoutBoundaryMoment(moment.type)
                || !recentSpokenFingerprints.contains(fingerprint) else { return }
        guard isWorkoutBoundaryMoment(moment.type)
                || canSpeakGuideMoment(at: snapshot.elapsedSeconds, urgency: analysis.urgency) else {
            pendingMoment = DetectedLiveGuidanceMoment(
                type: moment.type,
                detectedAtElapsedSeconds: snapshot.elapsedSeconds,
                baselinePaceSecondsPerKilometer: moment.baselinePaceSecondsPerKilometer,
                targetPaceSecondsPerKilometer: moment.targetPaceSecondsPerKilometer,
                evaluationDelaySeconds: moment.evaluationDelaySeconds,
                preferredMessage: message,
                instructionID: moment.instructionID,
                remainingDistanceMeters: moment.remainingDistanceMeters
            )
            return
        }

        if speak(
            message,
            urgency: analysis.urgency,
            role: role(for: moment.type),
            fixedCueKey: analysis.fixedCueKey,
            audioData: analysis.audioData,
            audioStream: analysis.audioStream
        ) {
            if moment.instructionID?.hasPrefix("execution_coaching.") == true {
                guidanceEventHandler?(.executionCoaching(result: "spoken"))
            }
            recentSpokenFingerprints.append(fingerprint)
            if recentSpokenFingerprints.count > maxRecentSpokenFingerprints {
                recentSpokenFingerprints.removeFirst(recentSpokenFingerprints.count - maxRecentSpokenFingerprints)
            }
            recentSpokenMessages.append(message)
            if recentSpokenMessages.count > maxRecentSpokenMessages {
                recentSpokenMessages.removeFirst(recentSpokenMessages.count - maxRecentSpokenMessages)
            }
            rememberGuideSpeech(at: snapshot.elapsedSeconds)
            recordSpokenMoment(moment, spokenAtElapsedSeconds: snapshot.elapsedSeconds)
            if pendingMoment == nil { advancePendingMoment() }
        } else if audioPlayer.isSpeaking {
            pendingMoment = DetectedLiveGuidanceMoment(
                type: moment.type,
                detectedAtElapsedSeconds: snapshot.elapsedSeconds,
                baselinePaceSecondsPerKilometer: moment.baselinePaceSecondsPerKilometer,
                targetPaceSecondsPerKilometer: moment.targetPaceSecondsPerKilometer,
                evaluationDelaySeconds: moment.evaluationDelaySeconds,
                preferredMessage: message,
                instructionID: moment.instructionID,
                remainingDistanceMeters: moment.remainingDistanceMeters
            )
        } else {
            // Unavailable audio cannot improve through an unbounded per-snapshot retry.
            // Release the queue so later prepared instructions can still be delivered.
            if moment.instructionID?.hasPrefix("execution_coaching.") == true {
                guidanceEventHandler?(.executionCoaching(result: "audio_unavailable"))
            }
            guidanceEventHandler?(.fixedAudioUnavailable(cueGroup: "live_coaching", reason: "no_playable_audio"))
            ActivityDiagnosticLog.error(.lifecycle, "Coach playback unavailable moment=\(moment.type.rawValue) result=\(analysis.result.rawValue)")
            if pendingMoment == nil { advancePendingMoment() }
        }
    }

    private func recordSpokenMoment(
        _ moment: DetectedLiveGuidanceMoment,
        spokenAtElapsedSeconds: Int
    ) {
        let spokenMoment = DetectedLiveGuidanceMoment(
            type: moment.type,
            detectedAtElapsedSeconds: spokenAtElapsedSeconds,
            baselinePaceSecondsPerKilometer: moment.baselinePaceSecondsPerKilometer,
            targetPaceSecondsPerKilometer: moment.targetPaceSecondsPerKilometer,
            evaluationDelaySeconds: moment.evaluationDelaySeconds,
            preferredMessage: moment.preferredMessage,
            instructionID: moment.instructionID,
            remainingDistanceMeters: moment.remainingDistanceMeters
        )
        _ = momentDirector.recordSpoken(spokenMoment)
        sessionReport = momentDirector.report(finalizing: false)
        guidanceEventHandler?(.cueSpoken(
            type: moment.type,
            contract: persona?.coachingContract ?? .responsive
        ))
    }

    private func canSpeakPendingMoment(
        _ moment: DetectedLiveGuidanceMoment,
        at elapsedSeconds: Int
    ) -> Bool {
        if moment.speedChangeDirection != nil { return !audioPlayer.isSpeaking }
        if isWorkoutBoundaryMoment(moment.type) {
            // Countdown beats are fixed local clips, while the instruction for the
            // next segment is prepared independently. Keep the instruction queued
            // until the last countdown beat releases the audio path so a delayed
            // snapshot cannot turn "five" straight into the next-segment guide.
            return !audioPlayer.isSpeaking
        }
        if moment.type == .challengeComplete {
            return canSpeakProgressUpdate(at: elapsedSeconds)
        }
        return canSpeakGuideMoment(at: elapsedSeconds, urgency: .opportunity)
    }

    private func advancePendingMoment() {
        pendingMoment = queuedMoments.isEmpty ? nil : queuedMoments.removeFirst()
    }

    private func isWorkoutBoundaryMoment(_ type: LiveGuidanceMomentType) -> Bool {
        type == .workoutInstruction || type == .segmentTransition
    }

    private func role(for type: LiveGuidanceMomentType) -> GuidanceMomentRole {
        switch type {
        case .progress: .progress
        case .earlyOverpace, .paceAboveTarget, .paceBelowTarget, .paceInstability,
             .paceDrift, .recoveryTooHard, .raceLateFade: .paceAdjustment
        case .targetLocked, .rhythmRecovery, .crestRecovery,
             .challengeStart, .challengeComplete, .racePaceLocked, .raceLateStrength: .hype
        case .unexpectedStop, .resumeAfterBreak: .breakStatus
        case .climbStart: .form
        case .segmentTransition, .workoutInstruction, .raceStartRestraint,
             .raceHalfwayAssessment: .segment
        case .finishOpportunity, .raceFinalKilometer: .finish
        }
    }

    private static func fixedCueKey(for milestone: GoalMilestone) -> String {
        switch milestone {
        case .distanceOneThird, .durationOneThird: "progress.one_third"
        case .distanceHalfway, .durationHalfway: "progress.halfway"
        case .distanceTwoThirds, .durationTwoThirds: "progress.two_thirds"
        case .distanceLastUnit, .distance300MetersRemaining, .distance100MetersRemaining,
             .durationLastFiveMinutes, .durationLastMinute: "progress.finish_soon"
        case .distanceComplete, .durationComplete: "workout.complete"
        }
    }

    private static func countdownCueKey(for text: String) -> String? {
        switch text.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "5": "countdown.five"
        case "4": "countdown.four"
        case "3": "countdown.three"
        case "2": "countdown.two"
        case "1": "countdown.one"
        default: nil
        }
    }

    private func announceProgressIfNeeded(for snapshot: ActiveSessionSnapshot) {
        observeDistanceCheckpoint(for: snapshot)
        guard routeSpeechQuietUntil.map({ Date() >= $0 }) ?? true else { return }
        if announceTimedBoundaryIfNeeded(for: snapshot) {
            return
        }

        if let goalMilestone = nextGoalMilestone(for: snapshot) {
            let isFinishCue = goalMilestone.isFinishCue
            guard isFinishCue || canAnnounceProgress(at: snapshot.elapsedSeconds) else { return }
            guard isFinishCue || canSpeakProgressUpdate(at: snapshot.elapsedSeconds) else { return }

            let announcement = goalProgressAnnouncement(for: goalMilestone, snapshot: snapshot)
            if isFinishCue {
                if let remainingDistanceMeters = remainingDistanceForCloudVoice(goalMilestone) {
                    audioPlayer.stopSpeaking(at: .immediate)
                    spokenGoalMilestones.insert(goalMilestone)
                    rememberProgressMilestones(for: snapshot)
                    lastProgressAnnouncementElapsedSeconds = snapshot.elapsedSeconds
                    requestProgressAnalysis(
                        for: snapshot,
                        localAnnouncement: announcement,
                        remainingDistanceMeters: remainingDistanceMeters
                    )
                } else {
                    guard speakPriorityIfNeeded(
                        announcement,
                        isPriority: true,
                        fixedCueKey: Self.fixedCueKey(for: goalMilestone)
                    ) else { return }
                    spokenGoalMilestones.insert(goalMilestone)
                    rememberProgressMilestones(for: snapshot)
                    lastProgressAnnouncementElapsedSeconds = snapshot.elapsedSeconds
                    rememberGuideSpeech(at: snapshot.elapsedSeconds)
                }
            } else {
                spokenGoalMilestones.insert(goalMilestone)
                rememberProgressMilestones(for: snapshot)
                lastProgressAnnouncementElapsedSeconds = snapshot.elapsedSeconds
                requestProgressAnalysis(for: snapshot, localAnnouncement: announcement)
            }
            return
        }

        let timeInterval = currentProgressIntervalSeconds
        let distanceIntervalMeters = currentProgressDistanceIntervalMeters

        let nextTimeMilestone = snapshot.elapsedSeconds / timeInterval
        let nextDistanceMilestone = Int(snapshot.distanceMeters / distanceIntervalMeters)
        let reachedTimeMilestone = nextTimeMilestone > lastProgressTimeMilestone
        let reachedDistanceMilestone = (
            nextDistanceMilestone > lastProgressDistanceMilestone
            && hasReliableDistanceProgress(snapshot)
        )

        guard reachedTimeMilestone || reachedDistanceMilestone else { return }

        guard canAnnounceProgress(at: snapshot.elapsedSeconds) else { return }
        guard shouldSpeakProgressAnnouncement(for: snapshot, reachedDistanceMilestone: reachedDistanceMilestone) else {
            lastProgressTimeMilestone = max(lastProgressTimeMilestone, nextTimeMilestone)
            return
        }

        lastProgressTimeMilestone = nextTimeMilestone
        lastProgressDistanceMilestone = nextDistanceMilestone
        let checkpointPace = progressPace(
            for: snapshot,
            reachedDistanceMilestone: reachedDistanceMilestone
        )
        let includesAveragePace = reachedDistanceMilestone
            && nextDistanceMilestone > 0
            && Int((Double(nextDistanceMilestone) * distanceIntervalMeters).rounded()) % 5_000 == 0

        let announcement = progressAnnouncement(
            for: snapshot,
            pace: checkpointPace,
            includesAveragePace: includesAveragePace
        )
        lastProgressAnnouncementElapsedSeconds = snapshot.elapsedSeconds
        requestProgressAnalysis(for: snapshot, localAnnouncement: announcement)
    }

    private func queueWorkoutInstructions(for snapshot: ActiveSessionSnapshot, scheduledOnly: Bool = false) {
        defer { lastWorkoutCueSnapshot = snapshot }
        let catalogInstructions = (sessionIntent?.workoutCues ?? []).map {
            ScheduledGuideInstruction(id: $0.id, trigger: $0.trigger, message: $0.cue)
        }
        let scheduled = !coachingEnabled || persona?.coachingContract == .quiet ? [] : provider.scheduledInstructions
        let instructions = scheduledOnly ? scheduled : catalogInstructions
        for cue in instructions where !processedWorkoutCueIDs.contains(cue.id) {
            let state = workoutCueTriggerState(
                cue.trigger,
                previous: lastWorkoutCueSnapshot,
                current: snapshot,
                deferredForRoute: routeDeferredWorkoutCueIDs.contains(cue.id)
            )
            guard state != .notReached else { continue }
            guard state == .due else {
                processedWorkoutCueIDs.insert(cue.id)
                routeDeferredWorkoutCueIDs.remove(cue.id)
                continue
            }
            let scheduledTip = cue.id.hasPrefix("execution_coaching.")
            guard coachingEnabled || !scheduledTip else { continue }
            // Optional tips defer within their window; route, speech and measured corrections win.
            if scheduledTip {
                guard !audioPlayer.isSpeaking, !isAnalyzing, pendingMoment == nil,
                      lastGuideSpeechElapsedSeconds.map({ snapshot.elapsedSeconds - $0 >= 45 }) ?? true,
                      routeSpeechQuietUntil.map({ Date() >= $0 }) ?? true else { continue }
            }
            guard routeSpeechQuietUntil.map({ Date() >= $0 }) ?? true else {
                routeDeferredWorkoutCueIDs.insert(cue.id)
                continue
            }
            processedWorkoutCueIDs.insert(cue.id)
            routeDeferredWorkoutCueIDs.remove(cue.id)
            if scheduledTip { guidanceEventHandler?(.executionCoaching(result: "scheduled")) }

            // Catalog cues are already localized by withCatalogVersion. Keep the
            // selected instruction useful while cloud preparation is pending.
            let fallback = cue.message
            let moment = DetectedLiveGuidanceMoment(
                type: .workoutInstruction,
                detectedAtElapsedSeconds: snapshot.elapsedSeconds,
                evaluationDelaySeconds: 0,
                preferredMessage: fallback,
                instructionID: cue.id
            )
            guidanceEventHandler?(.momentDetected(
                type: moment.type,
                contract: persona?.coachingContract ?? .responsive
            ))
            enqueue(moment)
        }
    }

    private func queueInitialWorkoutInstruction(for snapshot: ActiveSessionSnapshot) {
        guard !didQueueInitialWorkoutInstruction else { return }
        didQueueInitialWorkoutInstruction = true
        guard snapshot.elapsedSeconds <= 20,
              sessionIntent?.resolvedActivityType == .running,
              sessionIntent?.raceIntent == nil,
              sessionIntent?.workoutReference?.source != "standalone_catalog",
              sessionIntent?.workoutCues.isEmpty == true,
              let firstStep = sessionIntent?.workoutSteps.first(where: { $0.durationSeconds > 0 })
        else { return }

        let instruction = initialWorkoutInstruction(for: firstStep)
        lastNudge = instruction
        let moment = DetectedLiveGuidanceMoment(
            type: .workoutInstruction,
            detectedAtElapsedSeconds: snapshot.elapsedSeconds,
            evaluationDelaySeconds: 0,
            preferredMessage: instruction,
            instructionID: "workout.phase.start"
        )
        guidanceEventHandler?(.momentDetected(
            type: moment.type,
            contract: persona?.coachingContract ?? .responsive
        ))
        enqueue(moment)
    }

    private func initialWorkoutInstruction(for step: SessionIntentStep) -> String {
        if let instruction = step.transitionInstruction?.trimmingCharacters(in: .whitespacesAndNewlines),
           !instruction.isEmpty,
           AppLanguage.current == .english {
            return instruction
        }
        switch step.coachingTarget?.phase {
        case .warmup:
            return String(localized: "live_guidance.workout_start.warmup", defaultValue: "Begin with an easy warm-up and build gradually.")
        case .work:
            return String(localized: "live_guidance.workout_start.work", defaultValue: "Start the work effort under control and settle into the prescribed effort.")
        case .recovery:
            return String(localized: "live_guidance.transition.recovery", defaultValue: "Ease into recovery and let your breathing settle.")
        case .walk:
            return String(localized: "live_guidance.transition.walk", defaultValue: "Shift into the walk and let the effort settle.")
        case .cooldown:
            return String(localized: "live_guidance.transition.cooldown", defaultValue: "Bring the effort down smoothly for your cooldown.")
        default:
            return String(localized: "live_guidance.transition.default", defaultValue: "Adjust gradually to the next segment’s prescribed effort.")
        }
    }

    private func workoutCueTriggerState(
        _ trigger: SessionWorkoutCueTrigger,
        previous: ActiveSessionSnapshot?,
        current: ActiveSessionSnapshot,
        deferredForRoute: Bool = false
    ) -> WorkoutCueTriggerState {
        guard !workoutCueHasEnded(trigger, at: current) else { return .missed }
        switch trigger.type {
        case .elapsedTime:
            guard let start = trigger.startSeconds else { return .missed }
            guard current.elapsedSeconds >= start else { return .notReached }
            if start == 0, previous == nil { return current.elapsedSeconds <= 20 ? .due : .missed }
            guard current.elapsedSeconds - start <= 20
                    || (deferredForRoute && trigger.endSeconds != nil) else { return .missed }
            return .due
        case .distance:
            guard let start = trigger.startMeters else { return .missed }
            if start == 0, previous == nil { return current.distanceMeters <= 75 ? .due : .missed }
            guard current.distanceMeters >= start else { return .notReached }
            guard current.distanceMeters - start <= 75
                    || (deferredForRoute && trigger.endMeters != nil) else { return .missed }
            guard hasReliableDistanceProgress(current) else { return .notReached }
            return .due
        }
    }

    private func workoutCueHasEnded(_ trigger: SessionWorkoutCueTrigger, at snapshot: ActiveSessionSnapshot) -> Bool {
        switch trigger.type {
        case .elapsedTime:
            trigger.endSeconds.map { snapshot.elapsedSeconds >= $0 } ?? false
        case .distance:
            trigger.endMeters.map { snapshot.distanceMeters >= $0 } ?? false
        }
    }

    private func catalogInstructionHasEnded(_ moment: DetectedLiveGuidanceMoment, at snapshot: ActiveSessionSnapshot) -> Bool {
        guard let instructionID = moment.instructionID,
              let cue = sessionIntent?.workoutCues.first(where: { $0.id == instructionID }) else { return false }
        return workoutCueHasEnded(cue.trigger, at: snapshot)
    }

    private func enqueue(_ moment: DetectedLiveGuidanceMoment) {
        if pendingMoment == nil {
            pendingMoment = moment
        } else if moment.speedChangeDirection != nil, pendingMoment.map({ !isWorkoutBoundaryMoment($0.type) }) == true {
            // Replace an older ordinary correction; workout instructions retain priority.
            pendingMoment = moment
        } else if isWorkoutBoundaryMoment(moment.type),
                  pendingMoment.map({ !isWorkoutBoundaryMoment($0.type) }) == true,
                  !queuedMoments.contains(where: { sameQueueKey($0, moment) }) {
            queuedMoments.insert(pendingMoment!, at: 0)
            pendingMoment = moment
        } else if !sameQueueKey(pendingMoment!, moment),
                  !queuedMoments.contains(where: { sameQueueKey($0, moment) }) {
            queuedMoments.append(moment)
        }
    }

    private func sameQueueKey(
        _ left: DetectedLiveGuidanceMoment,
        _ right: DetectedLiveGuidanceMoment
    ) -> Bool {
        if let leftID = left.instructionID, let rightID = right.instructionID {
            return leftID == rightID
        }
        return left.instructionID == nil && right.instructionID == nil && left.type == right.type
    }

    private func requestProgressAnalysis(
        for snapshot: ActiveSessionSnapshot,
        localAnnouncement: String,
        remainingDistanceMeters: Double? = nil
    ) {
        lastNudge = localAnnouncement
        let moment = DetectedLiveGuidanceMoment(
            type: .progress,
            detectedAtElapsedSeconds: snapshot.elapsedSeconds,
            preferredMessage: localAnnouncement,
            remainingDistanceMeters: remainingDistanceMeters
        )
        guidanceEventHandler?(.momentDetected(
            type: .progress,
            contract: persona?.coachingContract ?? .responsive
        ))
        enqueue(moment)
        processPendingMoment(using: snapshot)
    }

    private func remainingDistanceForCloudVoice(_ milestone: GoalMilestone) -> Double? {
        switch milestone {
        case .distance300MetersRemaining:
            unitSystem == .metric ? 300 : 402.336
        case .distance100MetersRemaining:
            unitSystem == .metric ? 100 : 160.9344
        default:
            nil
        }
    }

    private func canAnnounceProgress(at elapsedSeconds: Int) -> Bool {
        guard let lastProgressAnnouncementElapsedSeconds else { return true }
        return elapsedSeconds - lastProgressAnnouncementElapsedSeconds >= minimumProgressAnnouncementGapSeconds
    }

    private func shouldSpeakProgressAnnouncement(
        for snapshot: ActiveSessionSnapshot,
        reachedDistanceMilestone: Bool
    ) -> Bool {
        if reachedDistanceMilestone {
            return canSpeakProgressUpdate(at: snapshot.elapsedSeconds)
        }

        guard snapshot.elapsedSeconds >= minimumProgressAnnouncementElapsedSeconds else { return false }
        guard snapshot.distanceMeters >= minimumProgressAnnouncementDistanceMeters else { return false }
        return canSpeakProgressUpdate(at: snapshot.elapsedSeconds)
    }

    private func rememberProgressMilestones(for snapshot: ActiveSessionSnapshot) {
        lastProgressTimeMilestone = snapshot.elapsedSeconds / currentProgressIntervalSeconds
        lastProgressDistanceMilestone = Int(snapshot.distanceMeters / currentProgressDistanceIntervalMeters)
    }

    private func nextGoalMilestone(for snapshot: ActiveSessionSnapshot) -> GoalMilestone? {
        if let distanceMilestone = nextDistanceGoalMilestone(for: snapshot) {
            return distanceMilestone
        }

        return nextDurationGoalMilestone(for: snapshot)
    }

    private func nextDistanceGoalMilestone(for snapshot: ActiveSessionSnapshot) -> GoalMilestone? {
        guard let targetDistance = sessionIntent?.resolvedTargetDistanceMeters, targetDistance > 0 else {
            return nil
        }
        guard hasReliableDistanceProgress(snapshot) else {
            return nil
        }

        let progress = snapshot.distanceMeters / targetDistance
        let remaining = targetDistance - snapshot.distanceMeters
        let lastUnitMeters = preferredLastDistanceUnitMeters
        let shortDistanceMeters = unitSystem == .metric ? 100.0 : 160.9344
        let mediumDistanceMeters = unitSystem == .metric ? 300.0 : 402.336
        let candidates: [(GoalMilestone, Bool)] = [
            (.distanceComplete, progress >= 1),
            (.distance100MetersRemaining, targetDistance > shortDistanceMeters * 4 && remaining > 0 && remaining <= shortDistanceMeters),
            (.distance300MetersRemaining, targetDistance > mediumDistanceMeters * 2 && remaining > shortDistanceMeters && remaining <= mediumDistanceMeters),
            (.distanceLastUnit, targetDistance > lastUnitMeters * 1.5 && remaining > 0 && remaining <= lastUnitMeters),
            (.distanceTwoThirds, progress >= 2.0 / 3.0),
            (.distanceHalfway, progress >= 0.5),
            (.distanceOneThird, progress >= 1.0 / 3.0)
        ]

        return candidates.first { milestone, isReached in
            isReached && !spokenGoalMilestones.contains(milestone)
        }?.0
    }

    private func nextDurationGoalMilestone(for snapshot: ActiveSessionSnapshot) -> GoalMilestone? {
        guard let targetDuration = sessionIntent?.resolvedTargetDurationSeconds, targetDuration > 0 else {
            return nil
        }

        let progress = Double(snapshot.elapsedSeconds) / Double(targetDuration)
        let remaining = targetDuration - snapshot.elapsedSeconds
        let candidates: [(GoalMilestone, Bool)] = [
            (.durationComplete, progress >= 1),
            (.durationLastMinute, targetDuration > 120 && remaining > 0 && remaining <= 60),
            (.durationLastFiveMinutes, targetDuration > 600 && remaining > 60 && remaining <= 300),
            (.durationTwoThirds, progress >= 2.0 / 3.0),
            (.durationHalfway, progress >= 0.5),
            (.durationOneThird, progress >= 1.0 / 3.0)
        ]

        return candidates.first { milestone, isReached in
            isReached && !spokenGoalMilestones.contains(milestone)
        }?.0
    }

    private func goalProgressAnnouncement(
        for milestone: GoalMilestone,
        snapshot: ActiveSessionSnapshot
    ) -> String {
        let message = switch milestone {
        case .distanceOneThird:
            String(localized: "live_guidance.goal.distance_one_third", defaultValue: "One third of your distance goal is complete.")
        case .distanceHalfway:
            String(localized: "live_guidance.goal.distance_halfway", defaultValue: "You are halfway to your distance goal.")
        case .distanceTwoThirds:
            String(localized: "live_guidance.goal.distance_two_thirds", defaultValue: "Two thirds of your distance goal are complete.")
        case .distanceLastUnit:
            unitSystem == .imperial
                ? String(localized: "live_guidance.goal.last_mile", defaultValue: "One mile remains to reach your distance goal.")
                : String(localized: "live_guidance.goal.last_kilometer", defaultValue: "One kilometer remains to reach your distance goal.")
        case .distance300MetersRemaining:
            "\(unitSystem.spokenDistanceString(meters: unitSystem == .metric ? 300 : 402.336)) to go."
        case .distance100MetersRemaining:
            "\(unitSystem.spokenDistanceString(meters: unitSystem == .metric ? 100 : 160.9344)) to go."
        case .distanceComplete:
            String(localized: "live_guidance.goal.distance_complete", defaultValue: "Distance goal reached. Reduce effort gradually.")
        case .durationOneThird:
            String(localized: "live_guidance.goal.one_third_time", defaultValue: "One third of your time goal done.")
        case .durationHalfway:
            String(localized: "live_guidance.goal.time_halfway", defaultValue: "You are halfway to your time goal.")
        case .durationTwoThirds:
            String(localized: "live_guidance.goal.time_two_thirds", defaultValue: "Two thirds of your time goal are complete.")
        case .durationLastFiveMinutes:
            String(localized: "live_guidance.goal.five_minutes_left", defaultValue: "Five minutes left to reach your time goal.")
        case .durationLastMinute:
            String(localized: "live_guidance.goal.time_last_minute", defaultValue: "One minute remains to reach your time goal.")
        case .durationComplete:
            String(localized: "live_guidance.goal.time_complete", defaultValue: "Time goal reached. Reduce effort gradually.")
        }

        switch milestone {
        case .distanceHalfway, .distanceTwoThirds, .distanceComplete,
             .durationHalfway, .durationTwoThirds, .durationComplete:
            let summary = keyProgressSummary(for: snapshot)
            return summary.isEmpty ? message : "\(message) \(summary)"
        default:
            return message
        }
    }

    private func announceTimedBoundaryIfNeeded(for snapshot: ActiveSessionSnapshot) -> Bool {
        guard var cue = nextTimedBoundaryCue(at: snapshot.elapsedSeconds) else { return false }
        if cue.isSegmentTransition {
            spokenTimedBoundaryCues.insert(cue.id)
            if let authoredCue = sessionIntent?.workoutCues.first(where: {
                $0.trigger.type == .elapsedTime
                    && $0.trigger.startSeconds == cue.boundarySeconds
            }) {
                processedWorkoutCueIDs.insert(authoredCue.id)
            }
            lastProgressAnnouncementElapsedSeconds = snapshot.elapsedSeconds
            let moment = DetectedLiveGuidanceMoment(
                type: .segmentTransition,
                detectedAtElapsedSeconds: snapshot.elapsedSeconds,
                evaluationDelaySeconds: 0,
                preferredMessage: cue.text
            )
            guidanceEventHandler?(.momentDetected(
                type: moment.type,
                contract: persona?.coachingContract ?? .responsive
            ))
            enqueue(moment)
            return true
        }
        if cue.isCompletion {
            let summary = keyProgressSummary(for: snapshot)
            if !summary.isEmpty {
                cue.text += " \(summary)"
            }
        }
        if let countdownCueKey = Self.countdownCueKey(for: cue.text) {
            guard prepareTimedCountdownCue(
                countdownCueKey,
                boundarySeconds: cue.boundarySeconds
            ) else { return true }
            spokenTimedBoundaryCues.insert(cue.id)
            lastProgressAnnouncementElapsedSeconds = snapshot.elapsedSeconds
            rememberGuideSpeech(at: snapshot.elapsedSeconds)
            return true
        }
        audioPlayer.stopSpeaking(at: .immediate)
        let cueKey = cue.isCompletion ? "workout.complete"
            : cue.isSegmentTransition ? "workout.segment_start"
            : Self.countdownCueKey(for: cue.text)
        guard speak(
            cue.text,
            urgency: .opportunity,
            role: cue.isCompletion ? .finish : .segment,
            fixedCueKey: cueKey
        ) else {
            return false
        }
        spokenTimedBoundaryCues.insert(cue.id)
        lastProgressAnnouncementElapsedSeconds = snapshot.elapsedSeconds
        rememberGuideSpeech(at: snapshot.elapsedSeconds)
        if cue.isCompletion {
            spokenGoalMilestones.insert(.durationComplete)
        }
        return true
    }

    private func prepareTimedCountdownCue(
        _ cueKey: String,
        boundarySeconds: Int
    ) -> Bool {
        guard !suppressedTimedCountdownBoundaries.contains(boundarySeconds) else { return false }

        if cueKey == "countdown.five" {
            guard audioPack.localAudioSequence(
                for: GuideAudioPackStore.segmentCountdownCueKeys
            ) != nil else {
                suppressTimedCountdown(at: boundarySeconds, reason: "audio_unavailable")
                return false
            }
            activeTimedCountdownBoundaries.insert(boundarySeconds)
        } else if !activeTimedCountdownBoundaries.contains(boundarySeconds) {
            suppressTimedCountdown(at: boundarySeconds, reason: "late_start")
            return false
        }

        // Use the semantic key, not the numeric display text, just as at start.
        guard let data = audioPack.localAudioData(for: cueKey, transcript: nil) else {
            suppressTimedCountdown(at: boundarySeconds, reason: "audio_unavailable")
            return false
        }
        prepareForGuideAudio()
        return audioPlayer.play(data, interrupt: true)
    }

    private func suppressTimedCountdown(at boundarySeconds: Int, reason: String) {
        guard suppressedTimedCountdownBoundaries.insert(boundarySeconds).inserted else { return }
        activeTimedCountdownBoundaries.remove(boundarySeconds)
        reportCountdownAudioUnavailable(group: "segment_countdown", reason: reason)
    }

    private func reportCountdownAudioUnavailable(group: String, reason: String) {
        if reason == "audio_unavailable" {
            Logger(subsystem: "plainstride.outbound", category: "GuideAudio")
                .error("Countdown audio lookup failed group=\(group, privacy: .public) reason=\(reason, privacy: .public)")
        }
        guidanceEventHandler?(.fixedAudioUnavailable(cueGroup: group, reason: reason))
    }

    private func nextTimedBoundaryCue(
        at elapsedSeconds: Int
    ) -> (
        id: String,
        text: String,
        isCompletion: Bool,
        isSegmentTransition: Bool,
        boundarySeconds: Int
    )? {
        guard let sessionIntent else { return nil }
        let steps = sessionIntent.workoutSteps.filter { $0.durationSeconds > 0 }
        let boundaries: [(seconds: Int, nextStep: SessionIntentStep?)]
        if steps.isEmpty {
            guard let duration = sessionIntent.resolvedTargetDurationSeconds, duration > 0 else { return nil }
            boundaries = [(duration, nil)]
        } else {
            var cumulative = 0
            boundaries = steps.enumerated().map { index, step in
                cumulative += step.durationSeconds
                return (cumulative, index + 1 < steps.count ? steps[index + 1] : nil)
            }
        }

        for (index, boundary) in boundaries.enumerated() {
            if suppressedTimedCountdownBoundaries.contains(boundary.seconds), elapsedSeconds < boundary.seconds {
                continue
            }
            let remaining = boundary.seconds - elapsedSeconds
            let usesBreakCountdown = boundary.nextStep.map(usesBreakCountdown) ?? steps.isEmpty
            let transitionLeadSeconds = min(max(boundary.nextStep?.transitionLeadSeconds ?? 5, 1), 30)
            if usesBreakCountdown, (1...5).contains(remaining) {
                let id = "boundary-\(index)-count-\(remaining)"
                if !spokenTimedBoundaryCues.contains(id) {
                    return (id, "\(remaining)", false, false, boundary.seconds)
                }
            } else if let nextStep = boundary.nextStep,
                      !usesBreakCountdown,
                      (1...transitionLeadSeconds).contains(remaining) {
                let id = "boundary-\(index)-transition"
                if !spokenTimedBoundaryCues.contains(id) {
                    return (
                        id,
                        transitionInstruction(for: nextStep),
                        false,
                        true,
                        boundary.seconds
                    )
                }
            } else if remaining <= 0 {
                let id = boundary.nextStep == nil
                    ? "boundary-\(index)-complete"
                    : "boundary-\(index)-transition"
                guard !spokenTimedBoundaryCues.contains(id) else { continue }
                if let nextStep = boundary.nextStep {
                    return (
                        id,
                        transitionInstruction(for: nextStep),
                        false,
                        true,
                        boundary.seconds
                    )
                }
                return (id, String(localized: "live_guidance.workout_complete", defaultValue: "Workout complete. Ease down smoothly."), true, false, boundary.seconds)
            }
        }
        return nil
    }

    private func usesBreakCountdown(_ step: SessionIntentStep) -> Bool {
        if let policy = step.transitionCountdown {
            return policy == .fiveSecond
        }
        return step.coachingTarget.map { [.recovery, .walk].contains($0.phase) } ?? false
    }

    private func transitionInstruction(for step: SessionIntentStep) -> String {
        if AppLanguage.current == .english,
           let instruction = step.transitionInstruction?.trimmingCharacters(in: .whitespacesAndNewlines),
           !instruction.isEmpty {
            return instruction
        }
        let fallback = switch step.coachingTarget?.phase {
        case .warmup:
            String(localized: "live_guidance.workout_start.warmup", defaultValue: "Begin with an easy warm-up and build gradually.")
        case .recovery:
            String(localized: "live_guidance.transition.recovery", defaultValue: "Ease into recovery and let your breathing settle.")
        case .walk:
            String(localized: "live_guidance.transition.walk", defaultValue: "Shift into the walk and let the effort settle.")
        case .cooldown:
            String(localized: "live_guidance.transition.cooldown", defaultValue: "Bring the effort down smoothly for your cooldown.")
        case .work:
            String(localized: "live_guidance.transition.work", defaultValue: "Build into the next effort with control.")
        default:
            String(localized: "live_guidance.transition.default", defaultValue: "Adjust gradually to the next segment’s prescribed effort.")
        }
        guard AppLanguage.current == .english, !step.label.isEmpty else { return fallback }
        return "\(fallback) \(step.label)."
    }

    private func speakPriorityIfNeeded(
        _ text: String,
        isPriority: Bool,
        fixedCueKey: String? = nil
    ) -> Bool {
        if isPriority {
            audioPlayer.stopSpeaking(at: .immediate)
        }
        return speak(
            text,
            urgency: isPriority ? .opportunity : .steady,
            role: isPriority ? .finish : .progress,
            fixedCueKey: fixedCueKey
        )
    }

    private var preferredLastDistanceUnitMeters: Double {
        unitSystem == .imperial ? 1_609.344 : 1_000
    }

    private func hasReliableDistanceProgress(_ snapshot: ActiveSessionSnapshot) -> Bool {
        guard snapshot.distanceMeters > 0 else { return false }
        guard snapshot.elapsedSeconds >= minimumDistanceProgressElapsedSeconds else { return false }

        let averageSpeed = snapshot.distanceMeters / Double(max(snapshot.elapsedSeconds, 1))
        return averageSpeed <= maximumReliableProgressAverageSpeedMetersPerSecond
    }

    private var maximumReliableProgressAverageSpeedMetersPerSecond: Double {
        switch persona?.template.sport ?? sessionIntent?.sport ?? .run {
        case .run, .walk, .hike, .swim, .strength, .mobility:
            return maximumRunningProgressAverageSpeedMetersPerSecond
        case .bike:
            return maximumCyclingProgressAverageSpeedMetersPerSecond
        }
    }

    private func progressAnnouncement(
        for snapshot: ActiveSessionSnapshot,
        pace: Double?,
        includesAveragePace: Bool = false
    ) -> String {
        var parts: [String] = []

        if snapshot.distanceMeters >= minimumProgressAnnouncementDistanceMeters {
            parts.append("\(unitSystem.spokenDistanceString(meters: snapshot.distanceMeters)).")
        }

        if snapshot.elapsedSeconds >= 60 {
            parts.append("\(snapshot.elapsedSeconds.conversationalDurationString).")
        }

        if let pace {
            parts.append("\(paceLabel) \(unitSystem.spokenPaceString(secondsPerKilometer: pace)).")
        } else {
            parts.append(paceSettlingAnnouncement)
        }

        if includesAveragePace, let averagePace = averagePace(for: snapshot) {
            parts.append(averagePaceAnnouncement(averagePace))
        }

        return parts.isEmpty ? "Settle in and keep it easy." : parts.joined(separator: " ")
    }

    private func progressPace(
        for snapshot: ActiveSessionSnapshot,
        reachedDistanceMilestone: Bool
    ) -> Double? {
        reachedDistanceMilestone
            ? latestDistanceCheckpointPace ?? snapshot.currentPaceSecsPerKm
            : snapshot.currentPaceSecsPerKm
    }

    private func observeDistanceCheckpoint(for snapshot: ActiveSessionSnapshot) {
        let milestone = Int(snapshot.distanceMeters / currentProgressDistanceIntervalMeters)
        guard milestone > lastObservedDistanceMilestone else { return }

        let previous = lastObservedDistanceCheckpoint ?? (distanceMeters: 0, elapsedSeconds: 0)
        let distanceDelta = snapshot.distanceMeters - previous.distanceMeters
        let elapsedDelta = snapshot.elapsedSeconds - previous.elapsedSeconds
        if distanceDelta >= currentProgressDistanceIntervalMeters * 0.75,
           elapsedDelta > 0 {
            latestDistanceCheckpointPace = snapshot.activityType.plausibleAveragePace(
                durationSeconds: Double(elapsedDelta),
                distanceMeters: distanceDelta
            )
        } else {
            latestDistanceCheckpointPace = snapshot.currentPaceSecsPerKm
        }

        lastObservedDistanceMilestone = milestone
        lastObservedDistanceCheckpoint = (snapshot.distanceMeters, snapshot.elapsedSeconds)
    }

    private func averagePace(for snapshot: ActiveSessionSnapshot) -> Double? {
        guard hasReliableDistanceProgress(snapshot),
              snapshot.distanceMeters >= minimumProgressAnnouncementDistanceMeters
        else {
            return nil
        }
        return snapshot.averagePaceSecsPerKm
    }

    private func keyProgressSummary(for snapshot: ActiveSessionSnapshot) -> String {
        var parts: [String] = []
        if snapshot.distanceMeters >= minimumProgressAnnouncementDistanceMeters {
            parts.append("\(unitSystem.spokenDistanceString(meters: snapshot.distanceMeters)).")
        }
        if snapshot.elapsedSeconds >= 60 {
            parts.append("\(snapshot.elapsedSeconds.conversationalDurationString).")
        }
        if let averagePace = averagePace(for: snapshot) {
            parts.append(averagePaceAnnouncement(averagePace))
        }
        return parts.joined(separator: " ")
    }

    private var paceLabel: String {
        switch AppLanguage.current {
        case .english: "Pace"
        case .spanish: "Ritmo"
        case .simplifiedChinese: "配速"
        }
    }

    private var paceSettlingAnnouncement: String {
        switch AppLanguage.current {
        case .english: "Pace still settling."
        case .spanish: "El ritmo todavía se está estabilizando."
        case .simplifiedChinese: "配速仍在稳定中。"
        }
    }

    private func averagePaceAnnouncement(_ pace: Double) -> String {
        switch AppLanguage.current {
        case .english: "Average pace \(unitSystem.spokenPaceString(secondsPerKilometer: pace))."
        case .spanish: "Ritmo medio \(unitSystem.spokenPaceString(secondsPerKilometer: pace))."
        case .simplifiedChinese: "平均配速 \(unitSystem.spokenPaceString(secondsPerKilometer: pace))。"
        }
    }

    @discardableResult
    private func speak(
        _ text: String,
        urgency: SessionAnalysisUrgency = .steady,
        role: GuidanceMomentRole? = nil,
        fixedCueKey: String? = nil,
        audioData: Data? = nil,
        audioStream: LiveCoachPCMStream? = nil
    ) -> Bool {
        let announcement = spokenText(for: text)
        if speechEnabled, audioPlayer.isSpeaking {
            guard urgency == .caution else { return false }
            audioPlayer.stopSpeaking(at: .currentCue)
        }

        lastSpokenAnnouncement = announcement
        if let role {
            rememberSpokenRole(role)
        }
        guard speechEnabled else { return true }
        prepareForGuideAudio()
        if let audioStream {
            audioStream.setFirstAudioHandler { [weak self] firstAudioAt in
                #if DEBUG
                let milliseconds = Int((firstAudioAt.timeIntervalSince(audioStream.requestStartedAt) * 1_000).rounded())
                print("[LiveCoach] device_to_first_audio_ms=\(milliseconds)")
                #endif
                Task { @MainActor in
                    self?.guidanceEventHandler?(.audioFirstByte(
                        source: .dynamicGeneration,
                        latency: LiveCoachLatencyBucket(seconds: firstAudioAt.timeIntervalSince(audioStream.requestStartedAt))
                    ))
                }
            }
            return audioPlayer.play(
                audioStream,
                fallbackData: audioData,
                interrupt: urgency == .caution
            )
        } else if let audioData {
            return audioPlayer.play(audioData, interrupt: urgency == .caution)
        }
        if let data = audioPack.localAudioData(
            for: fixedCueKey ?? "",
            transcript: announcement
        ) {
            return audioPlayer.play(data, interrupt: urgency == .caution)
        }
        return false
    }

    private func canSpeakGuideMoment(
        at elapsedSeconds: Int,
        urgency: SessionAnalysisUrgency = .steady
    ) -> Bool {
        guard urgency != .caution else { return true }
        guard let lastGuideSpeechElapsedSeconds else { return true }
        return elapsedSeconds - lastGuideSpeechElapsedSeconds >= minimumGuideSpeechGapSeconds
    }

    private func canSpeakProgressUpdate(at elapsedSeconds: Int) -> Bool {
        guard let lastGuideSpeechElapsedSeconds else { return true }
        return elapsedSeconds - lastGuideSpeechElapsedSeconds >= minimumStatSpeechGapSeconds
    }

    private func rememberGuideSpeech(at elapsedSeconds: Int) {
        lastGuideSpeechElapsedSeconds = elapsedSeconds
    }

    private func rememberSpokenRole(_ role: GuidanceMomentRole) {
        recentSpokenRoles.append(role)
        if recentSpokenRoles.count > maxRecentSpokenRoles {
            recentSpokenRoles.removeFirst(recentSpokenRoles.count - maxRecentSpokenRoles)
        }
    }

    private var currentProgressIntervalSeconds: Int {
        provider.progressPolicy?.announceEverySeconds
            ?? persona?.nudgeFrequency.progressAnnouncementIntervalSeconds
            ?? 180
    }

    private var currentProgressDistanceIntervalMeters: Double {
        if let planned = provider.progressPolicy?.announceEveryMeters { return planned }
        return switch persona?.template.sport ?? .run {
        case .run, .walk, .hike, .swim, .strength, .mobility:
            unitSystem == .imperial ? 1_609.344 : 1_000
        case .bike:
            unitSystem == .imperial ? 8_046.72 : 5_000
        }
    }

    private func spokenText(for message: String) -> String {
        message
            .replacingOccurrences(of: ";", with: ", ")
            .replacingOccurrences(of: "—", with: ", ")
    }

    private func normalizedFingerprint(for message: String) -> String {
        message
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func initialNudge(
        for intent: SessionIntent,
        unitSystem: MeasurementUnitSystem
    ) -> String {
        var parts = [intent.guideLine]

        if let targetDistance = intent.resolvedTargetDistanceMeters {
            parts.append("Goal: \(unitSystem.spokenDistanceString(meters: targetDistance)).")
        } else if let targetDuration = intent.resolvedTargetDurationSeconds {
            parts.append("Goal: \(spokenDuration(targetDuration)).")
        } else if let routeName = intent.routeName, !routeName.isEmpty {
            parts.append("Route: \(routeName).")
        }

        return parts.joined(separator: " ")
    }

    private static func spokenDuration(_ seconds: Int) -> String {
        if seconds >= 3600, seconds % 3600 == 0 {
            return "\(seconds / 3600) hours"
        }

        if seconds >= 3600 {
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            return minutes > 0 ? "\(hours) hours \(minutes) minutes" : "\(hours) hours"
        }

        let minutes = max(1, Int((Double(seconds) / 60.0).rounded()))
        return "\(minutes) minutes"
    }
}
